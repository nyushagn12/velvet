#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread after a new line is appended.
FOUNDATION_EXPORT NSString *const VLVLogDidChangeNotification;

/// Appends a timestamped line to the in-memory ring and the on-disk log.
FOUNDATION_EXPORT void VLVLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// Appends a line without a timestamp prefix (process output, headers, ...).
FOUNDATION_EXPORT void VLVLogRaw(NSString *line);

/// Last 400 lines, newest last.
FOUNDATION_EXPORT NSArray<NSString *> *VLVLogSnapshot(void);

/// Full on-disk log, or an explanation when nothing has been logged yet.
FOUNDATION_EXPORT NSString *VLVLogFileContents(void);

FOUNDATION_EXPORT void VLVLogClear(void);

/// Records uncaught exceptions and fatal signals in the app log before the
/// process dies, so a crash leaves a breadcrumb the user can paste.
FOUNDATION_EXPORT void VLVLogInstallCrashLogger(void);

NS_ASSUME_NONNULL_END
