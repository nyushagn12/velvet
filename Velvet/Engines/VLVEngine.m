#import "VLVEngine.h"
#import "VLVBooter.h"
#import "VLVCatalog.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import "VLVState.h"
#import "VLVZip.h"
#import "VLVEngineLegacy.h"
#import "VLVEngineSol.h"
#import "VLVEngineSolarium.h"

NSString *const VLVEngineErrorDomain = @"com.hxrizxn.velvet.engine";

typedef NS_ENUM(NSInteger, VLVEngineErrorCode) {
    VLVEngineErrorMissingPayload = 1,
    VLVEngineErrorUnsupportedFormat = 2,
    VLVEngineErrorNoRuntime = 3,
    VLVEngineErrorInvalidRuntime = 4,
    VLVEngineErrorNotEnoughSpace = 5,
    VLVEngineErrorIO = 6,
    VLVEngineErrorHelperMissing = 7,
};

static NSError *VLVEngineError(VLVEngineErrorCode code, NSString *message)
{
    return [NSError errorWithDomain:VLVEngineErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}

@interface VLVEngine ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, copy, readwrite) NSString *displayName;
@property (nonatomic, copy, readwrite) NSString *summary;
@property (nonatomic, readwrite, getter=isExperimental) BOOL experimental;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *supportedTargetIDs;
@end

@implementation VLVEngine

+ (NSArray<VLVEngine *> *)allEngines
{
    static NSArray<VLVEngine *> *engines;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        engines = @[
            [[VLVEngineSolarium alloc] init],
            [[VLVEngineLegacy alloc] init],
            [[VLVEngineSol alloc] init],
        ];
    });
    return engines;
}

+ (nullable VLVEngine *)engineWithIdentifier:(NSString *)identifier
{
    for (VLVEngine *engine in self.allEngines) {
        if ([engine.identifier isEqualToString:identifier]) {
            return engine;
        }
    }
    return nil;
}

- (instancetype)initWithIdentifier:(NSString *)identifier
                       displayName:(NSString *)displayName
                           summary:(NSString *)summary
                      experimental:(BOOL)experimental
                  supportedTargets:(NSArray<NSString *> *)supportedTargets
{
    self = [super init];
    if (self) {
        _identifier = [identifier copy];
        _displayName = [displayName copy];
        _summary = [summary copy];
        _experimental = experimental;
        _supportedTargetIDs = [supportedTargets copy];
    }
    return self;
}

- (BOOL)supportsTarget:(VLVSimulatorTarget *)target
{
    return [self.supportedTargetIDs containsObject:target.identifier];
}

#pragma mark - Preparation

- (BOOL)preparePayloadAtPath:(NSString *)payloadPath
                      target:(VLVSimulatorTarget *)target
                     profile:(VLVDeviceProfile *)profile
                 destination:(NSString *)destination
                 runtimePath:(NSString *_Nullable *_Nullable)runtimePath
                       error:(NSError *_Nullable *_Nullable)error
{
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:payloadPath isDirectory:&isDirectory]) {
        if (error) {
            *error = VLVEngineError(VLVEngineErrorMissingPayload,
                                    @"The downloaded payload is missing. Download it again.");
        }
        return NO;
    }

    unsigned long long payloadSize = VLVSizeOfItem(payloadPath);
    NSDictionary *filesystem = [fm attributesOfFileSystemForPath:VLVDataRoot() error:NULL];
    unsigned long long freeSpace = [filesystem[NSFileSystemFreeSize] unsignedLongLongValue];
    unsigned long long required = isDirectory ? payloadSize : payloadSize * 3;
    if (freeSpace > 0 && required > freeSpace) {
        if (error) {
            *error = VLVEngineError(VLVEngineErrorNotEnoughSpace,
                                    [NSString stringWithFormat:
                                                  @"Not enough free space. Need about %@, %@ available.",
                                                  VLVFormatBytes(required), VLVFormatBytes(freeSpace)]);
        }
        return NO;
    }

    if (!VLVEnsureDirectory(destination, error)) {
        return NO;
    }

    NSString *payloadRoot = [destination stringByAppendingPathComponent:@"Payload"];
    NSError *removeError = nil;
    if (!VLVRemoveItem(payloadRoot, &removeError)) {
        if (error) {
            *error = removeError;
        }
        return NO;
    }

    VLVLog(@"Setup: %@ using %@ on %@.", self.displayName, target.name, profile.name);

    if (isDirectory) {
        NSError *copyError = nil;
        unsigned long long started = (unsigned long long)[NSDate date].timeIntervalSince1970;
        // Keep the bundle's own name: the runtime bundle is located by its
        // .simruntime extension, so copying it to a generic "Payload" folder
        // would hide it from the lookup below.
        NSString *bundleName = payloadPath.lastPathComponent;
        if (bundleName.length == 0) {
            bundleName = @"Payload";
        }
        payloadRoot = [destination stringByAppendingPathComponent:bundleName];
        if (!VLVRemoveItem(payloadRoot, NULL)) {
            if (error) {
                *error = VLVEngineError(VLVEngineErrorIO,
                                        @"Could not replace the previous payload copy.");
            }
            return NO;
        }
        if (![fm copyItemAtPath:payloadPath toPath:payloadRoot error:&copyError]) {
            if (error) {
                *error = copyError;
            }
            return NO;
        }
        VLVLog(@"Setup: copied payload in %llus.", (unsigned long long)[NSDate date].timeIntervalSince1970 - started);
    } else {
        NSString *extension = payloadPath.pathExtension.lowercaseString;
        if ([extension isEqualToString:@"zip"]) {
            VLVLog(@"Setup: extracting archive…");
            if (![VLVZip extractArchiveAtPath:payloadPath toDirectory:payloadRoot error:error]) {
                return NO;
            }
            VLVLog(@"Setup: archive extracted.");
        } else {
            if (error) {
                *error = VLVEngineError(
                    VLVEngineErrorUnsupportedFormat,
                    [NSString stringWithFormat:
                                  @"Unsupported payload “.%@”. Provide a .simruntime bundle or a .zip archive.",
                                  extension.length ? extension : @"file"]);
            }
            return NO;
        }
    }

    NSString *runtime = [self findRuntimeBundleInDirectory:payloadRoot];
    if (runtime == nil) {
        if (error) {
            *error = VLVEngineError(VLVEngineErrorNoRuntime,
                                    @"No .simruntime bundle was found inside the payload.");
        }
        return NO;
    }

    if (![self validateRuntimeAtPath:runtime error:error]) {
        return NO;
    }

    if (![self writeOverlayForTarget:target profile:profile runtime:runtime error:error]) {
        return NO;
    }

    NSDictionary *marker = @{
        @"engine" : self.identifier,
        @"target" : target.identifier,
        @"profile" : profile.identifier,
        @"runtime" : runtime.lastPathComponent,
        @"preparedAt" : @([[NSDate date] timeIntervalSince1970]),
    };
    NSData *markerData = [NSJSONSerialization dataWithJSONObject:marker options:NSJSONWritingPrettyPrinted error:NULL];
    [markerData writeToFile:[destination stringByAppendingPathComponent:@"VelvetSetup.json"] atomically:YES];

    VLVLog(@"Setup: %@ ready at %@.", self.displayName, runtime.lastPathComponent);
    if (runtimePath) {
        *runtimePath = runtime;
    }
    return YES;
}

- (nullable NSString *)findRuntimeBundleInDirectory:(NSString *)directory
{
    if ([directory.pathExtension isEqualToString:@"simruntime"]) {
        return directory;
    }

    NSDirectoryEnumerator<NSString *> *enumerator = [[NSFileManager defaultManager] enumeratorAtPath:directory];
    for (NSString *relative in enumerator) {
        if ([relative.pathExtension isEqualToString:@"simruntime"]) {
            NSString *full = [directory stringByAppendingPathComponent:relative];
            BOOL isDirectory = NO;
            if ([[NSFileManager defaultManager] fileExistsAtPath:full isDirectory:&isDirectory] && isDirectory) {
                [enumerator skipDescendants];
                return full;
            }
        }
        if (enumerator.level > 3) {
            [enumerator skipDescendants];
        }
    }
    return nil;
}

- (BOOL)validateRuntimeAtPath:(NSString *)runtimePath error:(NSError *_Nullable *_Nullable)error
{
    NSString *contents = [runtimePath stringByAppendingPathComponent:@"Contents"];
    NSString *infoPlist = [contents stringByAppendingPathComponent:@"Info.plist"];
    NSString *runtimeRoot = [contents stringByAppendingPathComponent:@"Resources/RuntimeRoot"];

    BOOL isDirectory = NO;
    BOOL hasPlist = [[NSFileManager defaultManager] fileExistsAtPath:infoPlist isDirectory:&isDirectory] && !isDirectory;
    BOOL hasRoot = [[NSFileManager defaultManager] fileExistsAtPath:runtimeRoot isDirectory:&isDirectory] && isDirectory;
    if (!hasPlist && !hasRoot) {
        if (error) {
            *error = VLVEngineError(VLVEngineErrorInvalidRuntime,
                                    @"The runtime bundle is incomplete (Contents/Info.plist "
                                    @"and Resources/RuntimeRoot are both missing).");
        }
        return NO;
    }
    return YES;
}

- (BOOL)writeOverlayForTarget:(VLVSimulatorTarget *)target
                      profile:(VLVDeviceProfile *)profile
                      runtime:(NSString *)runtime
                        error:(NSError *_Nullable *_Nullable)error
{
    NSString *overlay = [runtime stringByAppendingPathComponent:@"Contents/Resources/VelvetOverlay"];
    if (!VLVEnsureDirectory(overlay, error)) {
        return NO;
    }

    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:@{
        @"engine" : self.identifier,
        @"engineName" : self.displayName,
        @"target" : target.identifier,
        @"profile" : profile.identifier,
        @"generatedAt" : @([[NSDate date] timeIntervalSince1970]),
    }];
    [info addEntriesFromDictionary:[self overlayInfoForTarget:target profile:profile]];

    NSData *data = [NSJSONSerialization dataWithJSONObject:info options:NSJSONWritingPrettyPrinted error:NULL];
    NSString *path = [overlay stringByAppendingPathComponent:@"engine.json"];
    if (![data writeToFile:path atomically:YES]) {
        if (error) {
            *error = VLVEngineError(VLVEngineErrorIO, @"Could not write the engine overlay.");
        }
        return NO;
    }
    return YES;
}

- (NSDictionary<NSString *, id> *)overlayInfoForTarget:(VLVSimulatorTarget *)target
                                                profile:(VLVDeviceProfile *)profile
{
    return @{@"mode" : self.identifier};
}

#pragma mark - Boot

- (NSArray<NSString *> *)bootArgumentsForSetup:(VLVSetupRecord *)setup
                                       profile:(VLVDeviceProfile *)profile
                                        target:(VLVSimulatorTarget *)target
{
    return @[];
}

- (BOOL)bootSetup:(VLVSetupRecord *)setup
          profile:(VLVDeviceProfile *)profile
           target:(VLVSimulatorTarget *)target
      completion:(void (^)(BOOL success, NSError *_Nullable error))completion
{
    if (!setup.existsOnDisk) {
        completion(NO, VLVEngineError(VLVEngineErrorMissingPayload,
                                      @"The prepared runtime is missing. Set it up again."));
        return NO;
    }

    if (![VLVBooter isAvailable]) {
        NSString *message =
            @"The Sim26Booter helper is not installed. Install the companion package "
            @"(com.hxrizxn.velvet.booter) to boot runtimes on this device.";
        completion(NO, VLVEngineError(VLVEngineErrorHelperMissing, message));
        return NO;
    }

    // The prepared runtime lives in <runtimes>/<target>-<engine>/Payload/…; the
    // simulated device home sits next to it so one setup owns one device.
    NSString *setupDirectory = [VLVRuntimesDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%@-%@", target.identifier, self.identifier]];

    NSArray<NSString *> *extra = [self bootArgumentsForSetup:setup profile:profile target:target];
    [VLVBooter bootRuntimeAtPath:setup.runtimePath
                  setupDirectory:setupDirectory
                          target:target.identifier
                      targetName:target.name
                   targetVersion:target.version
                         profile:profile.identifier
                          engine:self.identifier
                       arguments:extra
                        progress:nil
                      completion:completion];

    VLVLog(@"Boot: %@ requested for %@.", self.displayName, target.name);
    return YES;
}

@end
