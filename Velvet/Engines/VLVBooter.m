#import "VLVBooter.h"
#import "VLVBootChain.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import "VLVProcess.h"
#include <TargetConditionals.h>

NSString *const VLVBooterErrorDomain = @"com.hxrizxn.velvet.booter";

static VLVBootChain *gChain;

#if TARGET_OS_SIMULATOR
static BOOL gSimulatorBooting = NO;
static NSUInteger gSimulatorToken = 0;
#endif

@implementation VLVBooter

+ (BOOL)isAvailable
{
#if TARGET_OS_SIMULATOR
    return YES; // Stubbed: the UI flow must remain testable without a jailbreak.
#else
    return VLVFindBooterTool() != nil;
#endif
}

+ (nullable NSString *)toolPath
{
#if TARGET_OS_SIMULATOR
    return @"simulator-stub";
#else
    return VLVFindBooterTool();
#endif
}

+ (BOOL)isBooting
{
#if TARGET_OS_SIMULATOR
    return gSimulatorBooting;
#else
    return gChain.running;
#endif
}

+ (void)bootRuntimeAtPath:(NSString *)runtimePath
           setupDirectory:(NSString *)setupDirectory
                   target:(NSString *)targetID
               targetName:(NSString *)targetName
            targetVersion:(NSString *)targetVersion
                  profile:(NSString *)profileID
                   engine:(NSString *)engineID
                arguments:(NSArray<NSString *> *)arguments
                 progress:(nullable void (^)(NSString *message))progress
               completion:(void (^)(BOOL success, NSError *_Nullable error))completion
{
#if TARGET_OS_SIMULATOR
    [self runSimulatorStubForTarget:targetName
                           progress:progress
                         completion:completion];
#else
    if (VLVFindBooterTool() == nil) {
        NSString *message =
            @"The Sim26Booter helper is not installed. Install the companion package "
            @"(com.hxrizxn.velvet.booter), then try booting again.";
        VLVLog(@"Booter: %@", message);
        completion(NO, [NSError errorWithDomain:VLVBooterErrorDomain
                                           code:1
                                       userInfo:@{NSLocalizedDescriptionKey : message}]);
        return;
    }

    VLVBootChain *chain = [VLVBootChain chainWithRuntimePath:runtimePath
                                             setupDirectory:setupDirectory
                                                   targetID:targetID
                                                 targetName:targetName
                                              targetVersion:targetVersion
                                                  profileID:profileID
                                                   engineID:engineID
                                            engineArguments:arguments];
    chain.progress = ^(VLVBootPhase phase, NSString *message) {
        if (progress) {
            dispatch_async(dispatch_get_main_queue(), ^{
                progress(message);
            });
        }
    };
    gChain = chain;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        VLVBootReport *report = [chain runWithHelperPath:VLVFindBooterTool() ?: @""];
        if (!report.success) {
            VLVLog(@"Boot: %@", report.error.localizedDescription ?: @"failed");
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gChain == chain) {
                gChain = nil;
            }
            completion(report.success, report.error);
        });
    });
#endif
}

#if TARGET_OS_SIMULATOR
/// Stock-simulator stand-in for the helper. Its output mirrors the real chain
/// (runtime inspection is skipped because there is no runtime to inspect) and it
/// reports the same readiness marker, so the UI flow is identical.
+ (void)runSimulatorStubForTarget:(NSString *)targetName
                         progress:(nullable void (^)(NSString *))progress
                       completion:(void (^)(BOOL, NSError *_Nullable))completion
{
    gSimulatorBooting = YES;
    gSimulatorToken++;
    NSUInteger token = gSimulatorToken;
    NSString *name = targetName.length > 0 ? targetName : @"the system";

    void (^report)(NSString *) = ^(NSString *message) {
        VLVLog(@"Boot: %@", message);
        if (progress) {
            progress(message);
        }
    };
    report(@"Preparing the simulated device.");
    report(@"Launching the boot helper (simulator stub).");

    NSArray<NSString *> *lines = @[
        @"launchd_sim: resolving runtime root",
        @"launchd_sim: registering host mach ports",
        @"SimRenderServer: Metal XPC connected",
        @"SimFramebuffer: virtual display ready",
        @"SpringBoard: running",
    ];
    for (NSUInteger index = 0; index < lines.count; index++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((index + 1) * 300 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
                           if (token != gSimulatorToken) {
                               return;
                           }
                           VLVLogRaw([@"sim26booter: " stringByAppendingString:lines[index]]);
                       });
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       if (token != gSimulatorToken) {
                           return;
                       }
                       gSimulatorBooting = NO;
                       VLVLogRaw(@"sim26booter: VELVET_BOOT_READY (simulator stub)");
                       report([NSString stringWithFormat:@"%@ reported running.", name]);
                       completion(YES, nil);
                   });
}
#endif

+ (void)stop
{
#if TARGET_OS_SIMULATOR
    if (gSimulatorBooting) {
        gSimulatorToken++;
        gSimulatorBooting = NO;
        VLVLog(@"Booter: simulator stub boot stopped.");
    }
#else
    [gChain stop];
    gChain = nil;
#endif
}

@end
