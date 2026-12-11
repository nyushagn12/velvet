#import "VLVProcess.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <string.h>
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
/// Copies the filtered environment and applies `overrides` on top of it.
static char **VLVChildEnvironmentWithOverrides(NSDictionary<NSString *, NSString *> *overrides)
{
    size_t count = 0;
    char **base = VLVChildEnvironment();
    while (base[count] != NULL) {
        count++;
    }
    size_t extra = overrides.count;
    char **merged = calloc(count + extra + 1, sizeof(char *));
    size_t kept = 0;
    BOOL inheritedPath = NO;
    for (size_t index = 0; index < count; index++) {
        NSString *entry = [NSString stringWithUTF8String:base[index]] ?: @"";
        NSRange separator = [entry rangeOfString:@"="];
        NSString *key = separator.location == NSNotFound ? entry
                                                         : [entry substringToIndex:separator.location];
        if (overrides[key] != nil) {
            continue;
        }
        if ([key isEqualToString:@"PATH"] && entry.length > separator.location + 1) {
            inheritedPath = YES;
        }
        merged[kept++] = strdup(base[index]);
    }
    BOOL hasPath = inheritedPath;
    for (NSString *key in overrides) {
        NSString *pair = [NSString stringWithFormat:@"%@=%@", key, overrides[key]];
        merged[kept++] = strdup(pair.UTF8String);
        if ([key isEqualToString:@"PATH"]) {
            hasPath = YES;
        }
    }
    if (!hasPath) {
        // Apps launched from SpringBoard inherit a minimal environment, and the
        // PATH they do get may not resolve `sleep`, `ldid`, or anything the
        // helper shells out to. Prepend the rootless and system locations.
        NSString *path = [NSString stringWithFormat:@"%@:/usr/bin:/bin:/usr/sbin:/sbin",
                                                    VLVJBPath(@"usr/bin")];
        NSString *pair = [NSString stringWithFormat:@"PATH=%@", path];
        merged[kept++] = strdup(pair.UTF8String);
    } else {
        // A PATH that is present can still be useless (an app launched by
        // SpringBoard may only carry its bundle path). Always lead with the
        // directories that matter, keeping the inherited value afterwards.
        for (size_t index = 0; index < kept; index++) {
            NSString *entry = [NSString stringWithUTF8String:merged[index]] ?: @"";
            if (![entry hasPrefix:@"PATH="]) {
                continue;
            }
            NSString *path = [NSString stringWithFormat:@"%@:/usr/bin:/bin:/usr/sbin:/sbin:%@",
                                                        VLVJBPath(@"usr/bin"),
                                                        [entry substringFromIndex:5]];
            free(merged[index]);
            merged[index] = strdup(path.UTF8String);
            break;
        }
    }
    merged[kept] = NULL;
    return merged;
}

static void VLVFreeChildEnvironment(char **environment)
{
    if (environment == NULL) {
        return;
    }
    for (size_t index = 0; environment[index] != NULL; index++) {
        free(environment[index]);
    }
    free(environment);
}

static const NSUInteger VLVProcessOutputLimit = 256 * 1024;

@interface VLVProcess ()
@property (nonatomic, readwrite) pid_t pid;
@property (nonatomic, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, copy, readwrite) NSString *executable;
@property (nonatomic, copy) VLVProcessCompletion completion;
@property (nonatomic) BOOL terminating;
@property (nonatomic, copy, nullable) VLVProcessLineHandler lineHandler;
@property (nonatomic, strong) dispatch_semaphore_t exitSemaphore;
@end

@implementation VLVProcess

+ (instancetype)launch:(NSString *)executable
             arguments:(NSArray<NSString *> *)arguments
            completion:(VLVProcessCompletion)completion
{
    return [self launch:executable
              arguments:arguments
            environment:nil
            lineHandler:nil
             completion:completion];
}

+ (instancetype)launch:(NSString *)executable
             arguments:(NSArray<NSString *> *)arguments
           environment:(nullable NSDictionary<NSString *, NSString *> *)environment
           lineHandler:(nullable VLVProcessLineHandler)lineHandler
            completion:(VLVProcessCompletion)completion
{
    VLVProcess *process = [[VLVProcess alloc] init];
    process.executable = executable;
    process.lineHandler = lineHandler;
    process.exitSemaphore = dispatch_semaphore_create(0);

    int fds[2] = {-1, -1};
    if (pipe(fds) != 0) {
        NSError *error = [NSError errorWithDomain:VLVProcessErrorDomain
                                             code:errno
                                         userInfo:@{NSLocalizedDescriptionKey : @"Could not create a pipe."}];
        completion(-1, error.localizedDescription);
        dispatch_semaphore_signal(process.exitSemaphore);
        return process;
    }

    char **childEnvironment = VLVChildEnvironmentWithOverrides(environment);

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, fds[0]);
    posix_spawn_file_actions_addclose(&actions, fds[1]);

    // Put the child in its own process group: a supervisor helper spawns
    // launchd_sim and its services, and stopping the supervisor must stop the
    // whole tree, not just the leader (whose children keep the pipe open).
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_setpgroup(&attributes, 0);

    NSMutableArray<NSString *> *argvStrings = [NSMutableArray arrayWithObject:executable.lastPathComponent];
    [argvStrings addObjectsFromArray:arguments ?: @[]];

    char **argv = calloc(argvStrings.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < argvStrings.count; i++) {
        argv[i] = strdup(argvStrings[i].UTF8String);
    }
    argv[argvStrings.count] = NULL;

    pid_t child = 0;
    int spawnResult = posix_spawn(&child, executable.fileSystemRepresentation, &actions, &attributes,
                                  argv, childEnvironment);

    for (NSUInteger i = 0; i < argvStrings.count; i++) {
        free(argv[i]);
    }
    free(argv);
    VLVFreeChildEnvironment(childEnvironment);
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);

    if (spawnResult != 0) {
        close(fds[0]);
        NSString *message = [NSString stringWithFormat:@"Could not launch %@ (errno %d).",
                                                       executable.lastPathComponent, spawnResult];
        completion(-1, message);
        dispatch_semaphore_signal(process.exitSemaphore);
        return process;
    }

    process.pid = child;
    process.running = YES;
    process.completion = completion;
    VLVLog(@"Process: started %@ as pid %d.", executable.lastPathComponent, child);

    int readFD = fds[0];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableData *buffer = [NSMutableData data];
        NSMutableData *pending = [NSMutableData data];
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
                [pending appendBytes:chunk length:(NSUInteger)count];
                [self drainLinesFrom:pending handler:process.lineHandler];
            } else if (count == 0) {
                break;
            } else if (errno != EINTR) {
                break;
            }
        }
        close(readFD);

        if (pending.length > 0) {
            [self emitLine:pending handler:process.lineHandler];
            [pending setLength:0];
        }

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
        dispatch_semaphore_signal(process.exitSemaphore);
    });

    return process;
}

/// Splits `pending` on newlines, emitting every complete line and keeping the
/// trailing partial one for the next read.
+ (void)drainLinesFrom:(NSMutableData *)pending handler:(nullable VLVProcessLineHandler)handler
{
    if (handler == nil) {
        [pending setLength:0];
        return;
    }
    const uint8_t *bytes = pending.bytes;
    NSUInteger length = pending.length;
    NSUInteger consumed = 0;
    for (NSUInteger index = 0; index < length; index++) {
        if (bytes[index] != '\n') {
            continue;
        }
        NSData *line = [pending subdataWithRange:NSMakeRange(consumed, index - consumed)];
        [self emitLine:line handler:handler];
        consumed = index + 1;
    }
    if (consumed > 0) {
        NSData *rest = [pending subdataWithRange:NSMakeRange(consumed, pending.length - consumed)];
        [pending setData:rest];
    }
}

+ (void)emitLine:(NSData *)line handler:(nullable VLVProcessLineHandler)handler
{
    if (handler == nil) {
        return;
    }
    NSString *text = [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding];
    if (text == nil) {
        text = [[NSString alloc] initWithData:line encoding:NSISOLatin1StringEncoding] ?: @"";
    }
    while ([text hasSuffix:@"\r"]) {
        text = [text substringToIndex:text.length - 1];
    }
    handler(text);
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

- (BOOL)waitWithTimeout:(NSTimeInterval)timeout
{
    // `self.running` goes through isRunning, which reports NO as soon as a stop
    // is requested; this wait is about the OS process actually being gone.
    if (!_running) {
        return YES;
    }
    dispatch_time_t deadline =
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(timeout, 0) * NSEC_PER_SEC));
    return dispatch_semaphore_wait(self.exitSemaphore, deadline) == 0;
}

- (BOOL)isRunning
{
    // After a stop request the process is done as far as the app is concerned;
    // reaping happens on the I/O thread once every descendant closes the pipe.
    // NOTE: the property's getter *is* isRunning, so `self.running` here would
    // recurse forever; read the ivar.
    return _running && !self.terminating;
}

/// Signals the helper's whole process group. The group is created at spawn
/// time, so it holds launchd_sim and everything it starts.
- (void)signalGroup:(int)signalNumber label:(NSString *)label
{
    if (self.pid <= 0) {
        return;
    }
    // Negative pid: the helpers fork services, and stopping one must stop them.
    if (kill(-self.pid, signalNumber) != 0) {
        VLVLog(@"Process: %@ to group %d failed (%s); signalling pid %d only.",
               label, self.pid, strerror(errno), self.pid);
        kill(self.pid, signalNumber);
    } else {
        VLVLog(@"Process: sent %@ to %@ (group %d).", label,
               self.executable.lastPathComponent, self.pid);
    }
}

- (void)terminate
{
    if (!_running || self.pid <= 0) {
        return;
    }
    self.terminating = YES;
    [self signalGroup:SIGTERM label:@"SIGTERM"];

    // A shell that is waiting on a child defers SIGTERM until that child exits,
    // and a supervisor may ignore it for its own reasons. Force the issue.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                       __strong typeof(weakSelf) self = weakSelf;
                       if (self == nil || !self->_running) {
                           return;
                       }
                       VLVLog(@"Process: %@ did not stop, killing it.",
                              self.executable.lastPathComponent);
                       [self signalGroup:SIGKILL label:@"SIGKILL"];
                   });
}

@end
