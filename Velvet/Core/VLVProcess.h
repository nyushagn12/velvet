#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^VLVProcessCompletion)(int status, NSString *output);

/// Minimal posix_spawn wrapper. NSTask is unavailable on iOS, so helpers are
/// launched directly and their combined stdout/stderr is captured.
@interface VLVProcess : NSObject

+ (instancetype)launch:(NSString *)executable
             arguments:(NSArray<NSString *> *)arguments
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

- (void)terminate;

@end

NS_ASSUME_NONNULL_END
