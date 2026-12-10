#import "VLVBooter.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import "VLVProcess.h"
#include <TargetConditionals.h>

NSString *const VLVBooterErrorDomain = @"com.hxrizxn.velvet.booter";

static VLVProcess *gProcess;

#if TARGET_OS_SIMULATOR && !VLV_REAL_TRANSPORT
static BOOL gSimulatorBooting = NO;
static NSUInteger gSimulatorToken = 0;
#endif

@implementation VLVBooter

+ (BOOL)isAvailable
{
#if TARGET_OS_SIMULATOR && !VLV_REAL_TRANSPORT
    return YES; // Stubbed: the UI flow must remain testable without a jailbreak.
#else
    return VLVFindBooterTool() != nil;
#endif
}

+ (nullable NSString *)toolPath
{
#if TARGET_OS_SIMULATOR && !VLV_REAL_TRANSPORT
    return @"simulator-stub";
#else
    return VLVFindBooterTool();
#endif
}

+ (BOOL)isBooting
{
#if TARGET_OS_SIMULATOR && !VLV_REAL_TRANSPORT
    return gSimulatorBooting;
#else
    return gProcess.isRunning;
#endif
}

+ (void)bootRuntimeAtPath:(NSString *)runtimePath
                   target:(NSString *)targetID
                  profile:(NSString *)profileID
                   engine:(NSString *)engineID
                arguments:(NSArray<NSString *> *)arguments
               completion:(void (^)(BOOL success, NSError *_Nullable error))completion
{
    NSMutableArray<NSString *> *argv = [NSMutableArray arrayWithArray:@[
        @"--runtime", runtimePath,
        @"--target", targetID,
        @"--profile", profileID,
        @"--engine", engineID,
    ]];
    [argv addObjectsFromArray:arguments ?: @[]];

    VLVLog(@"Booter: %@ %@", engineID, [argv componentsJoinedByString:@" "]);

#if TARGET_OS_SIMULATOR && !VLV_REAL_TRANSPORT
    gSimulatorBooting = YES;
    gSimulatorToken++;
    NSUInteger token = gSimulatorToken;

    NSArray<NSString *> *lines = @[
        @"launchd_sim: resolving runtime root",
        @"launchd_sim: registering host mach ports",
        @"SimRenderServer: Metal XPC connected (stub)",
        @"SimFramebuffer: virtual display ready (stub)",
        @"SpringBoard: bootstrapping (stub)",
    ];
    for (NSUInteger index = 0; index < lines.count; index++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((index + 1) * 350 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
                           if (token != gSimulatorToken) {
                               return;
                           }
                           VLVLogRaw(lines[index]);
                       });
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       if (token != gSimulatorToken) {
                           return;
                       }
                       gSimulatorBooting = NO;
                       VLVLog(@"Booter: simulator stub boot completed.");
                       completion(YES, nil);
                   });
#else
    NSString *tool = VLVFindBooterTool();
    if (tool == nil) {
        NSString *message =
            @"The Sim26Booter helper is not installed. Install the companion package "
            @"(com.hxrizxn.velvet.booter), then try booting again.";
        VLVLog(@"Booter: %@", message);
        completion(NO, [NSError errorWithDomain:VLVBooterErrorDomain
                                           code:1
                                       userInfo:@{NSLocalizedDescriptionKey : message}]);
        return;
    }

    gProcess = [VLVProcess launch:tool
                        arguments:argv
                       completion:^(int status, NSString *output) {
                           for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
                               if (line.length > 0) {
                                   VLVLogRaw([@"sim26booter: " stringByAppendingString:line]);
                               }
                           }
                           gProcess = nil;
                           if (status == 0) {
                               VLVLog(@"Booter: helper exited cleanly.");
                               completion(YES, nil);
                           } else {
                               NSString *message =
                                   [NSString stringWithFormat:@"sim26booter exited with status %d.", status];
                               VLVLog(@"Booter: %@", message);
                               completion(NO, [NSError errorWithDomain:VLVBooterErrorDomain
                                                                  code:status
                                                              userInfo:@{NSLocalizedDescriptionKey : message}]);
                           }
                       }];
#endif
}

+ (void)stop
{
#if TARGET_OS_SIMULATOR && !VLV_REAL_TRANSPORT
    if (gSimulatorBooting) {
        gSimulatorToken++;
        gSimulatorBooting = NO;
        VLVLog(@"Booter: simulator stub boot stopped.");
    }
#else
    if (gProcess.isRunning) {
        VLVLog(@"Booter: terminating helper (pid %d).", gProcess.pid);
        [gProcess terminate];
        gProcess = nil;
    }
#endif
}

@end
