#import "VLVLog.h"
#import "VLVPaths.h"
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

NSString *const VLVLogDidChangeNotification = @"VLVLogDidChangeNotification";

static const NSUInteger VLVLogRingCapacity = 400;
static const unsigned long long VLVLogFileLimit = 512 * 1024;

static NSMutableArray<NSString *> *gRing;
static dispatch_queue_t gLogQueue;

static void VLVLogSetup(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gRing = [NSMutableArray arrayWithCapacity:VLVLogRingCapacity];
        gLogQueue = dispatch_queue_create("com.hxrizxn.velvet.log", DISPATCH_QUEUE_SERIAL);
        VLVEnsureDirectory([VLVLogFile() stringByDeletingLastPathComponent], NULL);
    });
}

static void VLVLogAppend(NSString *line)
{
    VLVLogSetup();
    dispatch_async(gLogQueue, ^{
        @synchronized (gRing) {
            [gRing addObject:line];
            while (gRing.count > VLVLogRingCapacity) {
                [gRing removeObjectAtIndex:0];
            }
        }

        NSString *file = VLVLogFile();
        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *attributes = [fm attributesOfItemAtPath:file error:NULL];
        if (attributes.fileSize > VLVLogFileLimit) {
            [fm removeItemAtPath:file error:NULL];
        }

        NSData *data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        if (![fm fileExistsAtPath:file]) {
            [data writeToFile:file atomically:YES];
        } else {
            NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:file];
            @try {
                [handle seekToEndOfFile];
                [handle writeData:data];
            } @catch (NSException *exception) {
                // A broken log file must never take the app down.
            } @finally {
                [handle closeFile];
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:VLVLogDidChangeNotification
                                                                object:nil];
        });
    });
}

void VLVLog(NSString *format, ...)
{
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss";
    });

    VLVLogAppend([NSString stringWithFormat:@"[%@] %@", [formatter stringFromDate:[NSDate date]], message]);
}

void VLVLogRaw(NSString *line)
{
    if (line.length == 0) {
        return;
    }
    VLVLogAppend(line);
}

/// The on-disk log path, captured once so the signal handler never allocates.
static char gCrashLogPath[1024];

static void VLVWriteCrashText(const char *text)
{
    int fd = open(gCrashLogPath, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd < 0) {
        return;
    }
    write(fd, text, strlen(text));
    close(fd);
}

static void VLVCrashSignalHandler(int number)
{
    char header[96];
    snprintf(header, sizeof(header), "\n[crash] fatal signal %d\n", number);
    VLVWriteCrashText(header);

    // Async-signal-safe: backtrace_symbols_fd writes straight to the fd.
    void *frames[64];
    int count = backtrace(frames, 64);
    int fd = open(gCrashLogPath, O_WRONLY | O_APPEND);
    if (fd >= 0) {
        backtrace_symbols_fd(frames, count, fd);
        close(fd);
    }

    signal(number, SIG_DFL);
    raise(number);
}

static void VLVLogUncaughtException(NSException *exception)
{
    NSString *text = [NSString stringWithFormat:
        @"\n[crash] uncaught %@: %@\n%@\n",
        exception.name ?: @"exception",
        exception.reason ?: @"(no reason)",
        [exception.callStackSymbols componentsJoinedByString:@"\n"]];
    VLVWriteCrashText(text.UTF8String);
}

void VLVLogInstallCrashLogger(void)
{
    VLVLogSetup();
    NSString *path = VLVLogFile();
    snprintf(gCrashLogPath, sizeof(gCrashLogPath), "%s", path.fileSystemRepresentation ?: "");

    VLVLog(@"Crash logger armed (pid %d, log %@).", getpid(), path);
    NSSetUncaughtExceptionHandler(&VLVLogUncaughtException);
    const int signals[] = { SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP };
    for (size_t index = 0; index < sizeof(signals) / sizeof(signals[0]); index++) {
        struct sigaction action;
        memset(&action, 0, sizeof(action));
        action.sa_handler = VLVCrashSignalHandler;
        sigemptyset(&action.sa_mask);
        action.sa_flags = SA_RESETHAND;
        sigaction(signals[index], &action, NULL);
    }
}

NSArray<NSString *> *VLVLogSnapshot(void)
{
    VLVLogSetup();
    @synchronized (gRing) {
        return [gRing copy];
    }
}

NSString *VLVLogFileContents(void)
{
    NSString *contents = [NSString stringWithContentsOfFile:VLVLogFile()
                                                   encoding:NSUTF8StringEncoding
                                                      error:NULL];
    if (contents.length == 0) {
        return @"No activity recorded yet.";
    }
    return contents;
}

void VLVLogClear(void)
{
    VLVLogSetup();
    dispatch_sync(gLogQueue, ^{
        @synchronized (gRing) {
            [gRing removeAllObjects];
        }
        [[NSFileManager defaultManager] removeItemAtPath:VLVLogFile() error:NULL];
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:VLVLogDidChangeNotification object:nil];
    });
}
