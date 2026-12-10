#import "VLVSimulatorHome.h"
#import "VLVPaths.h"
#import "VLVSHA256.h"

NSString *const VLVSimulatorHomeErrorDomain = @"com.hxrizxn.velvet.home";

/// Deterministic UUIDv4-shaped identifier so one prepared runtime always boots
/// as the same simulated device.
static NSString *VLVDeviceUDIDForDirectory(NSString *directory)
{
    NSString *hash = [VLVSHA256 hashOfData:[directory dataUsingEncoding:NSUTF8StringEncoding]];
    if (hash.length < 32) {
        return @"00000000-0000-4000-8000-000000000000";
    }
    NSString *hex = hash.uppercaseString;
    NSString *p1 = [hex substringWithRange:NSMakeRange(0, 8)];
    NSString *p2 = [hex substringWithRange:NSMakeRange(8, 4)];
    NSString *p3 = [@"4" stringByAppendingString:[hex substringWithRange:NSMakeRange(13, 3)]];
    NSString *p4 = [@"8" stringByAppendingString:[hex substringWithRange:NSMakeRange(17, 3)]];
    NSString *p5 = [hex substringWithRange:NSMakeRange(20, 12)];
    return [NSString stringWithFormat:@"%@-%@-%@-%@-%@", p1, p2, p3, p4, p5];
}

@interface VLVSimulatorHome ()
@property (nonatomic, copy, readwrite) NSString *path;
@property (nonatomic, copy, readwrite) NSString *dataPath;
@property (nonatomic, copy, readwrite) NSString *bootstrapPath;
@property (nonatomic, copy, readwrite) NSString *udid;
@property (nonatomic, copy, readwrite) NSString *deviceName;
@property (nonatomic, copy, readwrite) NSString *targetVersion;
@property (nonatomic, strong) NSMutableArray<NSString *> *createdDirectories;
@end

@implementation VLVSimulatorHome

+ (instancetype)homeInDirectory:(NSString *)directory
                     deviceName:(NSString *)deviceName
                  targetVersion:(NSString *)version
{
    VLVSimulatorHome *home = [[VLVSimulatorHome alloc] init];
    home.path = directory;
    home.dataPath = [directory stringByAppendingPathComponent:@"data"];
    home.bootstrapPath =
        [home.dataPath stringByAppendingPathComponent:@"var/run/launchd_bootstrap.plist"];
    home.udid = VLVDeviceUDIDForDirectory(directory);
    home.deviceName = deviceName ?: @"Simulated iPhone";
    home.targetVersion = version ?: @"";
    home.createdDirectories = [NSMutableArray array];
    return home;
}

- (BOOL)prepareWithRuntimeRoot:(NSString *)runtimeRoot
               modelIdentifier:(NSString *)modelIdentifier
                         error:(NSError *_Nullable *_Nullable)error
{
    NSArray<NSString *> *directories = @[
        @"Containers/Bundle/Application",
        @"Containers/Data/Application",
        @"Containers/Shared/AppGroup",
        @"Library/Caches",
        @"Library/Preferences",
        @"Media",
        @"tmp",
        @"var/mobile/Library/Preferences",
        @"var/run",
    ];
    for (NSString *relative in directories) {
        NSString *path = [self.dataPath stringByAppendingPathComponent:relative];
        if (!VLVEnsureDirectory(path, error)) {
            return NO;
        }
        [self.createdDirectories addObject:relative];
    }

    NSDictionary<NSString *, NSString *> *environment =
        [self environmentWithRuntimeRoot:runtimeRoot modelIdentifier:modelIdentifier];

    NSString *launchd = [runtimeRoot stringByAppendingPathComponent:@"sbin/launchd_sim"];
    NSString *trampoline = [runtimeRoot stringByAppendingPathComponent:@"sbin/launchd_sim_trampoline"];
    BOOL hasTrampoline = [[NSFileManager defaultManager] fileExistsAtPath:trampoline];

    NSString *program = hasTrampoline ? trampoline : launchd;
    NSArray<NSString *> *programArguments = hasTrampoline
                                                ? @[ trampoline, launchd, self.bootstrapPath ]
                                                : @[ launchd, self.bootstrapPath ];

    NSDictionary *job = @{
        @"Label" : [NSString stringWithFormat:@"com.apple.CoreSimulator.SimDevice.%@", self.udid],
        @"Program" : program,
        @"ProgramArguments" : programArguments,
        @"EnvironmentVariables" : environment,
        @"LimitLoadToSessionType" : @"Background",
        @"LegacyTimers" : @YES,
        @"LaunchOnlyOnce" : @YES,
        @"POSIXSpawnType" : @"Interactive",
        @"MachServices" : @{
            [NSString stringWithFormat:@"com.apple.CoreSimulator.SimDevice.%@", self.udid] : @{
                @"ResetAtClose" : @YES,
            },
        },
    };

    NSError *serializationError = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:job
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:&serializationError];
    if (data == nil) {
        if (error) {
            *error = serializationError ?: [NSError
                errorWithDomain:VLVSimulatorHomeErrorDomain
                           code:1
                       userInfo:@{NSLocalizedDescriptionKey :
                                      @"Could not serialize the launchd bootstrap job."}];
        }
        return NO;
    }
    if (![data writeToFile:self.bootstrapPath atomically:YES]) {
        if (error) {
            *error = [NSError errorWithDomain:VLVSimulatorHomeErrorDomain
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey :
                                                    @"Could not write the launchd bootstrap job."}];
        }
        return NO;
    }
    return YES;
}

- (NSDictionary<NSString *, NSString *> *)environmentWithRuntimeRoot:(NSString *)runtimeRoot
                                                      modelIdentifier:(NSString *)modelIdentifier
{
    NSString *tmp = [self.dataPath stringByAppendingPathComponent:@"tmp"];
    return @{
        @"SIMULATOR_UDID" : self.udid,
        @"SIMULATOR_DEVICE_NAME" : self.deviceName,
        @"SIMULATOR_MODEL_IDENTIFIER" : modelIdentifier ?: @"",
        @"SIMULATOR_RUNTIME_VERSION" : self.targetVersion ?: @"",
        @"SIMULATOR_ROOT" : runtimeRoot ?: @"",
        @"SIMULATOR_DATA_DIRECTORY" : self.dataPath,
        @"HOME" : self.dataPath,
        @"TMPDIR" : [tmp stringByAppendingString:@"/"],
    };
}

- (NSString *)reportText
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"Device: %@ (%@)", self.deviceName, self.udid]];
    [lines addObject:[NSString stringWithFormat:@"Data: %@", self.dataPath]];
    [lines addObject:[NSString stringWithFormat:@"Bootstrap: %@", self.bootstrapPath.lastPathComponent]];
    return [lines componentsJoinedByString:@"\n"];
}

@end
