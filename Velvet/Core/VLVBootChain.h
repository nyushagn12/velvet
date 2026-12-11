#import <Foundation/Foundation.h>

@class VLVRuntimeInspection;
@class VLVSimulatorHome;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVBootChainErrorDomain;

typedef NS_ENUM(NSInteger, VLVBootPhase) {
    VLVBootPhaseInspectingRuntime = 0,
    VLVBootPhasePreparingDevice,
    VLVBootPhaseLaunching,
    VLVBootPhaseWaitingForSystem,
    VLVBootPhaseRunning,
};

typedef void (^VLVBootProgress)(VLVBootPhase phase, NSString *message);

/// Everything that happened during one boot attempt, including the exact
/// command line, so a failure can be diagnosed without a debugger.
@interface VLVBootReport : NSObject
@property (nonatomic, readonly) BOOL success;
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, readonly) VLVRuntimeInspection *inspection;
@property (nonatomic, readonly, nullable) VLVSimulatorHome *home;
@property (nonatomic, copy, readonly) NSString *commandLine;
@property (nonatomic, copy, readonly) NSArray<NSString *> *outputLines;
@property (nonatomic, readonly) NSTimeInterval duration;
- (NSString *)summaryText;
@end

/// The host half of the simulator boot chain:
///
///   1. inspect the `.simruntime` (launchd_sim, dyld_sim, platform, cache)
///   2. prepare the simulated device home and its launchd bootstrap job
///   3. spawn the helper and stream its output live
///   4. wait until a line reports the system is up (or the helper exits)
///
/// The helper keeps running as the supervisor after a successful boot, so
/// success is not "exited 0": it is "reported a running system".
@interface VLVBootChain : NSObject

+ (instancetype)chainWithRuntimePath:(NSString *)runtimePath
                      setupDirectory:(NSString *)setupDirectory
                            targetID:(NSString *)targetID
                          targetName:(NSString *)targetName
                       targetVersion:(NSString *)targetVersion
                           profileID:(NSString *)profileID
                            engineID:(NSString *)engineID
                     engineArguments:(NSArray<NSString *> *)engineArguments;

/// Seconds to wait for the system to report itself up. Defaults to 180.
@property (nonatomic) NSTimeInterval readinessTimeout;

/// Optional live progress. Called on the calling thread.
@property (nonatomic, copy, nullable) VLVBootProgress progress;

/// Runs synchronously; call from a background queue.
- (VLVBootReport *)runWithHelperPath:(NSString *)helperPath;

/// Terminates the helper (and with it the booted system).
- (void)stop;

/// YES when the helper is still running as supervisor.
@property (nonatomic, readonly) BOOL running;

/// PID of the helper process (the booted system's supervisor). 0 before launch.
@property (nonatomic, readonly) pid_t processIdentifier;

/// Waits until the helper and everything it spawned are gone (its output pipe
/// closes and the leader is reaped). YES when the tree is gone before `timeout`.
- (BOOL)waitForHelperExitWithTimeout:(NSTimeInterval)timeout;

/// Marker used by the helper: a line containing `VELVET_BOOT_READY`, or a
/// SpringBoard line reporting that it is up.
+ (BOOL)lineReportsSystemReady:(NSString *)line;

@end

NS_ASSUME_NONNULL_END
