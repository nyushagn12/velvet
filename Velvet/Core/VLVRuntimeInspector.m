#import "VLVRuntimeInspector.h"

NSString *const VLVRuntimeInspectionErrorDomain = @"com.hxrizxn.velvet.runtime";

#pragma mark - Item

@interface VLVInspectionItem ()
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *detail;
@property (nonatomic, readwrite) VLVInspectionStatus status;
- (NSString *)statusText;
@end

@implementation VLVInspectionItem

+ (instancetype)itemWithTitle:(NSString *)title
                       detail:(NSString *)detail
                       status:(VLVInspectionStatus)status
{
    VLVInspectionItem *item = [[VLVInspectionItem alloc] init];
    item.title = title;
    item.detail = detail;
    item.status = status;
    return item;
}

- (NSString *)statusText
{
    switch (self.status) {
        case VLVInspectionStatusPass:
            return @"ok";
        case VLVInspectionStatusWarning:
            return @"warn";
        case VLVInspectionStatusFailure:
            return @"fail";
    }
    return @"?";
}

@end

#pragma mark - Inspection

static BOOL VLVPathIsDirectory(NSString *path)
{
    BOOL isDirectory = NO;
    BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory];
    return exists && isDirectory;
}

static BOOL VLVPathIsFile(NSString *path)
{
    BOOL isDirectory = NO;
    BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory];
    return exists && !isDirectory;
}

static NSString *VLVFirstExisting(NSArray<NSString *> *paths)
{
    for (NSString *path in paths) {
        if (VLVPathIsFile(path) || VLVPathIsDirectory(path)) {
            return path;
        }
    }
    return nil;
}

@interface VLVRuntimeInspection ()
@property (nonatomic, copy, readwrite) NSString *runtimePath;
@property (nonatomic, copy, readwrite) NSString *runtimeRoot;
@property (nonatomic, copy, readwrite, nullable) NSString *bundleIdentifier;
@property (nonatomic, copy, readwrite, nullable) NSString *runtimeVersion;
@property (nonatomic, copy, readwrite, nullable) NSString *platformName;
@property (nonatomic, strong) NSMutableArray<VLVInspectionItem *> *mutableItems;
@end

@implementation VLVRuntimeInspection

+ (instancetype)inspectRuntimeAtPath:(NSString *)runtimePath
{
    VLVRuntimeInspection *inspection = [[VLVRuntimeInspection alloc] init];
    inspection.runtimePath = runtimePath ?: @"";
    inspection.runtimeRoot =
        [inspection.runtimePath stringByAppendingPathComponent:@"Contents/Resources/RuntimeRoot"];
    inspection.mutableItems = [NSMutableArray array];
    [inspection performChecks];
    return inspection;
}

- (void)addTitle:(NSString *)title detail:(NSString *)detail status:(VLVInspectionStatus)status
{
    [self.mutableItems addObject:[VLVInspectionItem itemWithTitle:title detail:detail status:status]];
}

- (void)performChecks
{
    if (self.runtimePath.length == 0 || !VLVPathIsDirectory(self.runtimePath)) {
        [self addTitle:@"Runtime bundle"
                detail:@"The .simruntime bundle is missing."
                status:VLVInspectionStatusFailure];
        return;
    }
    [self addTitle:@"Runtime bundle"
            detail:self.runtimePath.lastPathComponent
            status:VLVInspectionStatusPass];

    // Contents/Info.plist — identifies the runtime and the platform it targets.
    NSString *infoPath = [self.runtimePath stringByAppendingPathComponent:@"Contents/Info.plist"];
    NSDictionary *info = nil;
    if (!VLVPathIsFile(infoPath)) {
        [self addTitle:@"Info.plist"
                detail:@"Contents/Info.plist is missing."
                status:VLVInspectionStatusFailure];
    } else {
        NSData *data = [NSData dataWithContentsOfFile:infoPath];
        id parsed = data ? [NSPropertyListSerialization propertyListWithData:data
                                                                   options:NSPropertyListImmutable
                                                                    format:NULL
                                                                     error:NULL]
                         : nil;
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            info = parsed;
            [self addTitle:@"Info.plist" detail:@"parsed" status:VLVInspectionStatusPass];
        } else {
            [self addTitle:@"Info.plist"
                    detail:@"Contents/Info.plist could not be read."
                    status:VLVInspectionStatusFailure];
        }
    }

    self.bundleIdentifier = [info[@"CFBundleIdentifier"] isKindOfClass:[NSString class]]
                                ? info[@"CFBundleIdentifier"]
                                : nil;
    self.runtimeVersion = [info[@"CFBundleVersion"] isKindOfClass:[NSString class]]
                              ? info[@"CFBundleVersion"]
                              : nil;
    self.platformName = [info[@"DTPlatformName"] isKindOfClass:[NSString class]]
                            ? info[@"DTPlatformName"]
                            : nil;

    if (self.bundleIdentifier.length > 0) {
        BOOL looksLikeRuntime = [self.bundleIdentifier hasPrefix:@"com.apple.CoreSimulator.SimRuntime."];
        [self addTitle:@"Runtime identifier"
                detail:self.bundleIdentifier
                status:looksLikeRuntime ? VLVInspectionStatusPass : VLVInspectionStatusWarning];
    } else if (info != nil) {
        [self addTitle:@"Runtime identifier"
                detail:@"No CFBundleIdentifier; the bundle was not produced by Xcode."
                status:VLVInspectionStatusWarning];
    }

    if (self.platformName.length > 0) {
        BOOL simulator = [self.platformName isEqualToString:@"iphonesimulator"];
        [self addTitle:@"Target platform"
                detail:simulator ? @"iphonesimulator"
                                 : [NSString stringWithFormat:@"%@ (not a simulator runtime)",
                                                              self.platformName]
                status:simulator ? VLVInspectionStatusPass : VLVInspectionStatusFailure];
    } else if (info != nil) {
        [self addTitle:@"Target platform"
                detail:@"No DTPlatformName; assuming iphonesimulator."
                status:VLVInspectionStatusWarning];
    }

    // RuntimeRoot — the simulated filesystem the helper chroots into.
    if (!VLVPathIsDirectory(self.runtimeRoot)) {
        [self addTitle:@"Runtime root"
                detail:@"Contents/Resources/RuntimeRoot is missing."
                status:VLVInspectionStatusFailure];
        return;
    }
    [self addTitle:@"Runtime root" detail:@"Contents/Resources/RuntimeRoot"
            status:VLVInspectionStatusPass];

    // launchd_sim — the simulator's init. Without it there is nothing to boot.
    NSArray<NSString *> *launchdCandidates = @[
        [self.runtimeRoot stringByAppendingPathComponent:@"sbin/launchd_sim"],
        [self.runtimeRoot stringByAppendingPathComponent:@"sbin/launchd_sim_trampoline"],
    ];
    NSString *launchd = VLVFirstExisting(launchdCandidates);
    if (launchd == nil) {
        [self addTitle:@"launchd_sim"
                detail:@"RuntimeRoot/sbin/launchd_sim is missing."
                status:VLVInspectionStatusFailure];
    } else {
        BOOL executable = [[NSFileManager defaultManager] isExecutableFileAtPath:launchd];
        [self addTitle:@"launchd_sim"
                detail:executable ? launchd.lastPathComponent
                                  : [NSString stringWithFormat:@"%@ is not executable",
                                                               launchd.lastPathComponent]
                status:executable ? VLVInspectionStatusPass : VLVInspectionStatusFailure];
    }

    // dyld_sim — loads the simulated userland against the host kernel.
    NSArray<NSString *> *dyldPaths = @[
        [self.runtimeRoot stringByAppendingPathComponent:@"usr/lib/dyld_sim"],
        [self.runtimeRoot stringByAppendingPathComponent:@"usr/lib/dyld"],
    ];
    NSString *dyld = VLVFirstExisting(dyldPaths);
    if (dyld == nil) {
        [self addTitle:@"dyld_sim"
                detail:@"RuntimeRoot/usr/lib/dyld_sim is missing."
                status:VLVInspectionStatusFailure];
    } else {
        [self addTitle:@"dyld_sim" detail:dyld.lastPathComponent status:VLVInspectionStatusPass];
    }

    // Shared cache — a runtime without it boots only in the slow, unbundled path.
    NSArray<NSString *> *cacheDirectories = @[
        [self.runtimeRoot stringByAppendingPathComponent:@"System/Library/Caches/com.apple.dyld"],
        [self.runtimeRoot stringByAppendingPathComponent:@"System/Library/dyld"],
    ];
    NSString *cache = nil;
    for (NSString *directory in cacheDirectories) {
        NSArray<NSString *> *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory
                                                                                          error:NULL];
        for (NSString *entry in entries) {
            if ([entry hasPrefix:@"dyld_shared_cache"]) {
                cache = [directory stringByAppendingPathComponent:entry];
                break;
            }
        }
        if (cache != nil) {
            break;
        }
    }
    [self addTitle:@"Shared cache"
            detail:cache ? cache.lastPathComponent : @"No dyld shared cache; boot will be slow."
            status:cache ? VLVInspectionStatusPass : VLVInspectionStatusWarning];

    // SpringBoard — proves the runtime carries an actual system image.
    NSString *springboard = [self.runtimeRoot
                                stringByAppendingPathComponent:@"System/Library/CoreServices/SpringBoard.app"];
    [self addTitle:@"SpringBoard"
            detail:VLVPathIsDirectory(springboard) ? @"present" : @"SpringBoard.app is missing."
            status:VLVPathIsDirectory(springboard) ? VLVInspectionStatusPass
                                                   : VLVInspectionStatusWarning];
}

- (NSArray<VLVInspectionItem *> *)items
{
    return [self.mutableItems copy];
}

- (BOOL)isBootable
{
    return self.failures.count == 0;
}

- (NSArray<VLVInspectionItem *> *)failures
{
    NSMutableArray<VLVInspectionItem *> *failures = [NSMutableArray array];
    for (VLVInspectionItem *item in self.mutableItems) {
        if (item.status == VLVInspectionStatusFailure) {
            [failures addObject:item];
        }
    }
    return failures;
}

- (NSString *)failureSummary
{
    NSArray<VLVInspectionItem *> *failures = self.failures;
    if (failures.count == 0) {
        return @"The runtime looks usable.";
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (VLVInspectionItem *item in failures) {
        [parts addObject:[NSString stringWithFormat:@"%@ — %@", item.title, item.detail]];
    }
    return [parts componentsJoinedByString:@"\n"];
}

- (NSString *)reportText
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"Runtime: %@", self.runtimePath.lastPathComponent]];
    if (self.runtimeVersion.length > 0) {
        [lines addObject:[NSString stringWithFormat:@"Version: %@", self.runtimeVersion]];
    }
    for (VLVInspectionItem *item in self.mutableItems) {
        [lines addObject:[NSString stringWithFormat:@"%@ %@: %@",
                                                    [item statusText], item.title, item.detail]];
    }
    return [lines componentsJoinedByString:@"\n"];
}

@end
