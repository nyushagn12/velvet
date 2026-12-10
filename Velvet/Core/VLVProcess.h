#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^VLVProcessCompletion)(int status, NSString *output);

/// Called on the process I/O queue for every complete line the child prints,
/// while it is still running. Boot logs are long lived, so the UI must see them
/// live; hop to the main queue before touching UIKit.
typedef void (^VLVProcessLineHandler)(NSString *line);

/// Minimal posix_spawn wrapper. NSTask is unavailable on iOS, so helpers are
/// launched directly and their combined stdout/stderr is captured.
@interface VLVProcess : NSObject

+ (instancetype)launch:(NSString *)executable
             arguments:(NSArray<NSString *> *)arguments
            completion:(VLVProcessCompletion)completion;

/// Same as above, plus extra environment variables and a live line callback.
/// The handler is invoked in order on the I/O queue, before the completion
/// block. `environment` is merged over the inherited environment.
+ (instancetype)launch:(NSString *)executable
             arguments:(NSArray<NSString *> *)arguments
           environment:(nullable NSDictionary<NSString *, NSString *> *)environment
           lineHandler:(nullable VLVProcessLineHandler)lineHandler
            completion:(VLVProcessCompletion)completion;

/// Runs to completion on the calling thread's queue. Returns NO when the
/// executable cannot be spawned.
+ (BOOL)runAndWait:(NSString *)executable
         arguments:(NSArray<NSString *> *)arguments
            status:(int *_Nullable)status
            output:(NSString *_Nullable *_Nullable)output
             error:(NSError *_Nullable *_Nullable)error;

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly) pid_t pid;
@property (nonatomic, readonly) NSString *executable;

/// Blocks until the child exits or the timeout elapses. Returns NO on timeout;
/// the child is left running, call -terminate then.
- (BOOL)waitWithTimeout:(NSTimeInterval)timeout;

- (void)terminate;

@end

NS_ASSUME_NONNULL_END
