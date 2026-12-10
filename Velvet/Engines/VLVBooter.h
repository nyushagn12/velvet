#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVBooterErrorDomain;

/// Bridge to the `sim26booter` helper (boot contract v2).
///
/// The helper is shipped by the Sim26Booter companion package. Velvet inspects
/// the runtime, prepares the simulated device home, and then invokes:
///
///   sim26booter --runtime <path>
///               --target <target id>
///               --profile <profile id>
///               --engine <engine id>
///               --data <device data dir>
///               [engine specific flags]
///
/// The helper must print a line containing `VELVET_BOOT_READY` once the
/// simulated system is up, and may keep running as its supervisor.
///
/// Velvet never fakes a successful boot: on a real device a missing helper or an
/// unbootable runtime fails with an actionable message. On a stock iOS
/// Simulator (Revyl) the helper is replaced by a stub so the UI flow can be
/// exercised; the stub is labelled as such in the app footer.
@interface VLVBooter : NSObject

/// YES when the device helper exists and is executable.
+ (BOOL)isAvailable;

+ (nullable NSString *)toolPath;

/// Runs the boot chain. completion is delivered on the main queue.
+ (void)bootRuntimeAtPath:(NSString *)runtimePath
           setupDirectory:(NSString *)setupDirectory
                   target:(NSString *)targetID
               targetName:(NSString *)targetName
            targetVersion:(NSString *)targetVersion
                  profile:(NSString *)profileID
                   engine:(NSString *)engineID
                arguments:(NSArray<NSString *> *)arguments
                 progress:(nullable void (^)(NSString *message))progress
               completion:(void (^)(BOOL success, NSError *_Nullable error))completion;

/// Terminates a running helper, if any.
+ (void)stop;

+ (BOOL)isBooting;

@end

NS_ASSUME_NONNULL_END
