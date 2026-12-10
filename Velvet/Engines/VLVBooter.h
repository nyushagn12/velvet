#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVBooterErrorDomain;

/// Bridge to the `sim26booter` helper (boot contract v1).
///
/// The helper is shipped separately by the Sim26Booter companion package and is
/// expected to accept:
///
///   sim26booter --runtime <runtime path>
///               --target <target id>
///               --profile <profile id>
///               --engine <engine id>
///               [engine specific flags]
///
/// Velvet never fakes a successful boot: when the helper is missing the boot
/// step fails with an actionable message. On a stock iOS Simulator (Revyl) the
/// transport is replaced by a stub so the UI flow can still be exercised.
@interface VLVBooter : NSObject

/// YES when the device helper exists and is executable.
+ (BOOL)isAvailable;

+ (nullable NSString *)toolPath;

/// Runs the helper and streams its output into the Velvet log.
/// completion is delivered on the main queue.
+ (void)bootRuntimeAtPath:(NSString *)runtimePath
                   target:(NSString *)targetID
                  profile:(NSString *)profileID
                   engine:(NSString *)engineID
                arguments:(NSArray<NSString *> *)arguments
               completion:(void (^)(BOOL success, NSError *_Nullable error))completion;

/// Terminates a running helper, if any.
+ (void)stop;

+ (BOOL)isBooting;

@end

NS_ASSUME_NONNULL_END
