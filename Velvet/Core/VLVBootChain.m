#import "VLVBootChain.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import "VLVProcess.h"
#import "VLVRuntimeInspector.h"
#import "VLVSimulatorHome.h"
#include <math.h>

NSString *const VLVBootChainErrorDomain = @"com.hxrizxn.velvet.bootchain";

typedef NS_ENUM(NSInteger, VLVBootChainErrorCode) {
    VLVBootChainErrorRuntimeNotBootable = 1,
    VLVBootChainErrorHelperMissing = 2,
    VLVBootChainErrorDeviceHome = 3,
    VLVBootChainErrorSpawnFailed = 4,
    VLVBootChainErrorHelperFailed = 5,
    VLVBootChainErrorNotReady = 6,
};

static NSError *VLVChainError(VLVBootChainErrorCode code, NSString *message)
{
    return [NSError errorWithDomain:VLVBootChainErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}

#pragma mark - Report

@interface VLVBootReport ()
@property (nonatomic, readwrite) BOOL success;
@property (nonatomic, strong, readwrite, nullable) NSError *error;
@property (nonatomic, strong, readwrite) VLVRuntimeInspection *inspection;
@property (nonatomic, strong, readwrite, nullable) VLVSimulatorHome *home;
@property (nonatomic, copy, readwrite) NSString *commandLine;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *outputLines;
@property (nonatomic, readwrite) NSTimeInterval duration;
@end

@implementation VLVBootReport

- (instancetype)init
{
    self = [super init];
    if (self) {
        _commandLine = @"";
        _outputLines = @[];
    }
    return self;
}

- (NSString *)summaryText
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:self.success ? @"Boot succeeded." : @"Boot failed."];
    if (self.error != nil) {
        [lines addObject:self.error.localizedDescription];
    }
    [lines addObjectsFromArray:[self.inspection.reportText componentsSeparatedByString:@"\n"]];
    if (self.home != nil) {
        [lines addObject:[self.home reportText]];
    }
    [lines addObject:[@"Command: " stringByAppendingString:self.commandLine]];
    if (self.outputLines.count > 0) {
        [lines addObject:@"Output:"];
        [lines addObjectsFromArray:self.outputLines];
    }
    return [lines componentsJoinedByString:@"\n"];
}

@end

#pragma mark - Chain

@interface VLVBootChain ()
@property (nonatomic, copy) NSString *runtimePath;
@property (nonatomic, copy) NSString *setupDirectory;
@property (nonatomic, copy) NSString *targetID;
@property (nonatomic, copy) NSString *targetName;
@property (nonatomic, copy) NSString *targetVersion;
@property (nonatomic, copy) NSString *profileID;
@property (nonatomic, copy) NSString *engineID;
@property (nonatomic, copy) NSArray<NSString *> *engineArguments;
@property (nonatomic, strong, nullable) VLVProcess *process;
@property (nonatomic, strong) NSMutableArray<NSString *> *lines;
@property (nonatomic, strong) dispatch_semaphore_t readySignal;
@property (nonatomic, strong) dispatch_semaphore_t exitSignal;
@property (nonatomic, readwrite) BOOL running;
@property (nonatomic) int exitStatus;
@property (nonatomic) BOOL exitKnown;
@end

@implementation VLVBootChain

+ (instancetype)chainWithRuntimePath:(NSString *)runtimePath
                      setupDirectory:(NSString *)setupDirectory
                            targetID:(NSString *)targetID
                          targetName:(NSString *)targetName
                       targetVersion:(NSString *)targetVersion
                           profileID:(NSString *)profileID
                            engineID:(NSString *)engineID
                     engineArguments:(NSArray<NSString *> *)engineArguments
{
    VLVBootChain *chain = [[VLVBootChain alloc] init];
    chain.runtimePath = runtimePath;
    chain.setupDirectory = setupDirectory;
    chain.targetID = targetID;
    chain.targetName = targetName;
    chain.targetVersion = targetVersion;
    chain.profileID = profileID;
    chain.engineID = engineID;
    chain.engineArguments = engineArguments ?: @[];
    chain.readinessTimeout = 180;
    chain.lines = [NSMutableArray array];
    chain.readySignal = dispatch_semaphore_create(0);
    chain.exitSignal = dispatch_semaphore_create(0);
    chain.exitStatus = -1;
    return chain;
}

- (BOOL)running
{
    return self.process.isRunning;
}

- (pid_t)processIdentifier
{
    return self.process.pid;
}

- (void)reportProgress:(VLVBootPhase)phase message:(NSString *)message
{
    VLVLog(@"Boot: %@", message);
    if (self.progress) {
        self.progress(phase, message);
    }
}

- (void)recordLine:(NSString *)line
{
    if (line.length == 0) {
        return;
    }
    @synchronized (self.lines) {
        [self.lines addObject:line];
    }
    VLVLogRaw([@"sim26booter: " stringByAppendingString:line]);
    if ([VLVBootChain lineReportsSystemReady:line]) {
        dispatch_semaphore_signal(self.readySignal);
    }
}

- (VLVBootReport *)runWithHelperPath:(NSString *)helperPath
{
    NSDate *started = [NSDate date];
    VLVBootReport *report = [[VLVBootReport alloc] init];

    // 1. The runtime must carry launchd_sim, dyld_sim and a simulator platform
    //    before anything is spawned.
    VLVRuntimeInspection *inspection = [VLVRuntimeInspection inspectRuntimeAtPath:self.runtimePath];
    report.inspection = inspection;
    for (NSString *line in [inspection.reportText componentsSeparatedByString:@"\n"]) {
        VLVLogRaw([@"runtime: " stringByAppendingString:line]);
    }

    if (!inspection.isBootable) {
        NSString *message = [@"This runtime cannot boot.\n"
            stringByAppendingString:[inspection failureSummary]];
        report.error = VLVChainError(VLVBootChainErrorRuntimeNotBootable, message);
        report.duration = [[NSDate date] timeIntervalSinceDate:started];
        return report;
    }
    [self reportProgress:VLVBootPhaseInspectingRuntime
                 message:[NSString stringWithFormat:@"%@ looks bootable.",
                                                    self.runtimePath.lastPathComponent]];

    // 2. Helper present and executable.
    if (helperPath.length == 0 ||
        ![[NSFileManager defaultManager] isExecutableFileAtPath:helperPath]) {
        report.error = VLVChainError(
            VLVBootChainErrorHelperMissing,
            @"The Sim26Booter helper is not installed. Install the companion package "
            @"(com.hxrizxn.velvet.booter) to boot runtimes on this device.");
        report.duration = [[NSDate date] timeIntervalSinceDate:started];
        return report;
    }

    // 3. Device home + launchd bootstrap job.
    [self reportProgress:VLVBootPhasePreparingDevice message:@"Preparing the simulated device."];
    VLVSimulatorHome *home =
        [VLVSimulatorHome homeInDirectory:[self.setupDirectory stringByAppendingPathComponent:@"Device"]
                              deviceName:self.targetName.length > 0 ? self.targetName : self.profileID
                             targetVersion:self.targetVersion];
    NSError *homeError = nil;
    if (![home prepareWithRuntimeRoot:inspection.runtimeRoot
                      modelIdentifier:self.profileID
                                error:&homeError]) {
        report.error = homeError ?: VLVChainError(VLVBootChainErrorDeviceHome,
                                                 @"Could not prepare the simulated device.");
        report.home = home;
        report.duration = [[NSDate date] timeIntervalSinceDate:started];
        return report;
    }
    report.home = home;
    for (NSString *line in [[home reportText] componentsSeparatedByString:@"\n"]) {
        VLVLogRaw([@"device: " stringByAppendingString:line]);
    }

    // 4. Spawn. The contract keeps the original four arguments, then adds the
    //    device data directory, then the engine flags.
    NSMutableArray<NSString *> *argv = [NSMutableArray arrayWithArray:@[
        @"--runtime", self.runtimePath,
        @"--target", self.targetID,
        @"--profile", self.profileID,
        @"--engine", self.engineID,
        @"--data", home.dataPath,
    ]];
    [argv addObjectsFromArray:self.engineArguments];
    report.commandLine =
        [NSString stringWithFormat:@"%@ %@", helperPath.lastPathComponent,
                                   [argv componentsJoinedByString:@" "]];

    [self reportProgress:VLVBootPhaseLaunching
                 message:[NSString stringWithFormat:@"Launching %@.", helperPath.lastPathComponent]];

    __weak typeof(self) weakSelf = self;
    self.process = [VLVProcess launch:helperPath
                            arguments:argv
                          environment:[home environmentWithRuntimeRoot:inspection.runtimeRoot
                                                      modelIdentifier:self.profileID]
                          lineHandler:^(NSString *line) {
                              [weakSelf recordLine:line];
                          }
                           completion:^(int status, NSString *output) {
                               __strong typeof(weakSelf) self = weakSelf;
                               if (self == nil) {
                                   return;
                               }
                               self.exitStatus = status;
                               self.exitKnown = YES;
                               dispatch_semaphore_signal(self.exitSignal);
                           }];

    // 5. Wait for readiness, an exit, or the timeout.
    [self reportProgress:VLVBootPhaseWaitingForSystem
                 message:[NSString stringWithFormat:@"Waiting for %@ to report running.",
                                                    self.targetName.length > 0 ? self.targetName
                                                                              : @"the system"]];
    NSDate *deadline = [started dateByAddingTimeInterval:self.readinessTimeout];
    BOOL ready = NO;
    NSTimeInterval lastNote = 0;
    for (;;) {
        if (dispatch_semaphore_wait(self.readySignal,
                                    dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC)) == 0) {
            ready = YES;
            break;
        }
        if (!self.process.isRunning) {
            break;
        }
        NSTimeInterval waited = -[started timeIntervalSinceNow];
        if (waited - lastNote >= 5) {
            lastNote = waited;
            VLVLog(@"Boot: still waiting for %@ (%ds); helper pid %d is running.",
                   self.targetName.length > 0 ? self.targetName : @"the system",
                   (int)waited, self.process.pid);
        }
        if ([[NSDate date] compare:deadline] != NSOrderedAscending) {
            break;
        }
    }

    if (ready) {
        [self reportProgress:VLVBootPhaseRunning
                     message:[NSString stringWithFormat:@"%@ reported running.", self.targetName]];
        report.success = YES;
    } else if (!self.process.isRunning) {
        if (!self.exitKnown) {
            // posix_spawn refused the helper; the completion already delivered a
            // message, but there is no output to quote.
            dispatch_semaphore_wait(self.exitSignal, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
        }
        if (self.exitStatus == 0) {
            VLVLog(@"Boot: helper exited cleanly without a readiness line.");
            report.success = YES;
        } else {
            report.error = VLVChainError(
                VLVBootChainErrorHelperFailed,
                [NSString stringWithFormat:@"The helper exited with status %d before the system came up.",
                                           self.exitStatus]);
        }
    } else {
        [self reportProgress:VLVBootPhaseWaitingForSystem
                     message:@"Timed out; stopping the helper."];
        [self.process terminate];
        report.error = VLVChainError(
            VLVBootChainErrorNotReady,
            [NSString stringWithFormat:@"%@ did not report running within %ld seconds. The helper was stopped.",
                                       self.targetName.length > 0 ? self.targetName : @"The system",
                                       (long)llround(self.readinessTimeout)]);
    }

    @synchronized (self.lines) {
        report.outputLines = [self.lines copy];
    }
    if (!report.success && report.error != nil) {
        NSString *tail = [report.outputLines reverseObjectEnumerator].allObjects.firstObject;
        if (tail.length > 0) {
            VLVLog(@"Boot: last output was “%@”.", tail);
        }
    }
    report.duration = [[NSDate date] timeIntervalSinceDate:started];
    return report;
}

- (void)stop
{
    if (self.process.isRunning) {
        VLVLog(@"Boot: stopping the helper (pid %d).", self.process.pid);
        [self.process terminate];
    }
}

+ (BOOL)lineReportsSystemReady:(NSString *)line
{
    if ([line containsString:@"VELVET_BOOT_READY"]) {
        return YES;
    }
    NSString *lower = line.lowercaseString;
    if ([lower rangeOfString:@"springboard"].location == NSNotFound) {
        return NO;
    }
    for (NSString *marker in @[ @"ready", @"running", @"started", @"up and" ]) {
        if ([lower rangeOfString:marker].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

@end
