#import "VLVProcess.h"
#import "VLVLog.h"
#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static NSString *const VLVProcessErrorDomain = @"com.hxrizxn.velvet.process";

/// Child processes must not inherit dynamic-linker injections (debuggers, test
/// harnesses, simulator instrumentation): a helper that does not match the host
/// image refuses to load them and exits before doing any work.
static char **VLVChildEnvironment(void)
{
    static char **environment;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        size_t count = 0;
        while (environ[count] != NULL) {
            count++;
        }
        char **filtered = calloc(count + 1, sizeof(char *));
        size_t kept = 0;
        for (size_t index = 0; index < count; index++) {
            const char *entry = environ[index];
            if (strncmp(entry, "DYLD_", 5) == 0) {
                continue;
            }
            filtered[kept++] = strdup(entry);
        }
        filtered[kept] = NULL;
        environment = filtered;
    });
    return environment;
}
static const NSUInteger VLVProcessOutputLimit = 256 * 1024;

@interface VLVProcess ()
@property (nonatomic, readwrite) pid_t pid;
@property (nonatomic, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, copy, readwrite) NSString *executable;
@property (nonatomic, copy) VLVProcessCompletion completion;
@end

@implementation VLVProcess

+ (instancetype)launch:(NSString *)executable
             arguments:(NSArray<NSString *> *)arguments
            completion:(VLVProcessCompletion)completion
{
    VLVProcess *process = [[VLVProcess alloc] init];
    process.executable = executable;

    int fds[2] = {-1, -1};
    if (pipe(fds) != 0) {
        NSError *error = [NSError errorWithDomain:VLVProcessErrorDomain
                                             code:errno
                                         userInfo:@{NSLocalizedDescriptionKey : @"Could not create a pipe."}];
        completion(-1, error.localizedDescription);
        return process;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, fds[0]);
    posix_spawn_file_actions_addclose(&actions, fds[1]);

    NSMutableArray<NSString *> *argvStrings = [NSMutableArray arrayWithObject:executable.lastPathComponent];
    [argvStrings addObjectsFromArray:arguments ?: @[]];

    char **argv = calloc(argvStrings.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < argvStrings.count; i++) {
        argv[i] = strdup(argvStrings[i].UTF8String);
    }
    argv[argvStrings.count] = NULL;

    pid_t child = 0;
    int spawnResult = posix_spawn(&child, executable.fileSystemRepresentation, &actions, NULL, argv,
                                  VLVChildEnvironment());

    for (NSUInteger i = 0; i < argvStrings.count; i++) {
        free(argv[i]);
    }
    free(argv);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);

    if (spawnResult != 0) {
        close(fds[0]);
        NSString *message = [NSString stringWithFormat:@"Could not launch %@ (errno %d).",
                                                       executable.lastPathComponent, spawnResult];
        completion(-1, message);
        return process;
    }

    process.pid = child;
    process.running = YES;
    process.completion = completion;

    int readFD = fds[0];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableData *buffer = [NSMutableData data];
        uint8_t chunk[16 * 1024];
        for (;;) {
            ssize_t count = read(readFD, chunk, sizeof(chunk));
            if (count > 0) {
                [buffer appendBytes:chunk length:(NSUInteger)count];
                if (buffer.length > VLVProcessOutputLimit) {
                    [buffer replaceBytesInRange:NSMakeRange(0, buffer.length - VLVProcessOutputLimit)
                                      withBytes:NULL
                                         length:0];
                }
            } else if (count == 0) {
                break;
            } else if (errno != EINTR) {
                break;
            }
        }
        close(readFD);

        int status = 0;
        while (waitpid(child, &status, 0) == -1 && errno == EINTR) {
            // Retry on interrupt.
        }

        int exitCode = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
        NSString *output = [[NSString alloc] initWithData:buffer encoding:NSUTF8StringEncoding] ?: @"";

        process.running = NO;
        VLVProcessCompletion completionBlock = process.completion;
        process.completion = nil;
        if (completionBlock) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completionBlock(exitCode, output);
            });
        }
    });

    return process;
}

+ (BOOL)runAndWait:(NSString *)executable
         arguments:(NSArray<NSString *> *)arguments
            status:(int *_Nullable)status
            output:(NSString *_Nullable *_Nullable)output
             error:(NSError *_Nullable *_Nullable)error
{
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:executable]) {
        if (error) {
            *error = [NSError errorWithDomain:VLVProcessErrorDomain
                                         code:ENOENT
                                     userInfo:@{NSLocalizedDescriptionKey :
                                                    [NSString stringWithFormat:@"%@ is not installed.", executable]}];
        }
        return NO;
    }

    __block int result = 0;
    __block NSString *captured = nil;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [self launch:executable
       arguments:arguments
      completion:^(int code, NSString *text) {
          result = code;
          captured = text;
          dispatch_semaphore_signal(semaphore);
      }];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);

    if (status) {
        *status = result;
    }
    if (output) {
        *output = captured;
    }
    if (result != 0 && error) {
        *error = [NSError errorWithDomain:VLVProcessErrorDomain
                                     code:result
                                 userInfo:@{NSLocalizedDescriptionKey :
                                                captured.length ? captured : @"Command failed."}];
    }
    return YES;
}

- (void)terminate
{
    if (self.running && self.pid > 0) {
        kill(self.pid, SIGTERM);
    }
}

@end
