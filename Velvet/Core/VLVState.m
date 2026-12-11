#import "VLVState.h"
#import "VLVCatalog.h"
#import "VLVLog.h"
#import "VLVPaths.h"

NSString *const VLVStateDidChangeNotification = @"VLVStateDidChangeNotification";

static NSString *VLVSetupKey(NSString *targetID, NSString *engineID)
{
    return [NSString stringWithFormat:@"%@|%@", targetID, engineID];
}

@implementation VLVImageRecord

- (BOOL)existsOnDisk
{
    return self.payloadPath.length > 0 &&
           [[NSFileManager defaultManager] fileExistsAtPath:self.payloadPath];
}

@end

@implementation VLVSetupRecord

- (BOOL)existsOnDisk
{
    return self.runtimePath.length > 0 &&
           [[NSFileManager defaultManager] fileExistsAtPath:self.runtimePath];
}

@end

@interface VLVState ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *images;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *setups;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *sources;
@end

@implementation VLVState

+ (instancetype)shared
{
    static VLVState *state;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        state = [[VLVState alloc] init];
    });
    return state;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _images = [NSMutableDictionary dictionary];
        _setups = [NSMutableDictionary dictionary];
        _sources = [NSMutableDictionary dictionary];

        VLVSimulatorTarget *defaultTarget = [VLVCatalog targetWithIdentifier:@"ios26"] ?: VLVCatalog.targets.firstObject;
        VLVDeviceProfile *defaultProfile = VLVCatalog.profiles.firstObject;
        _activeTargetID = defaultTarget.identifier ?: @"ios26";
        _activeEngineID = @"solarium";
        _activeProfileID = defaultProfile.identifier ?: @"iPhone10,2";

        [self load];
        [self reconcileWithDisk];
    }
    return self;
}

#pragma mark - Persistence

- (void)load
{
    NSData *data = [NSData dataWithContentsOfFile:VLVStateFile()];
    if (data.length == 0) {
        return;
    }

    NSError *error = nil;
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![json isKindOfClass:[NSDictionary class]]) {
        VLVLog(@"State: ignoring unreadable state.json (%@).", error.localizedDescription);
        return;
    }

    NSDictionary *active = json[@"active"];
    if ([active isKindOfClass:[NSDictionary class]]) {
        NSString *target = active[@"target"];
        NSString *engine = active[@"engine"];
        NSString *profile = active[@"profile"];
        if ([target isKindOfClass:[NSString class]] && target.length > 0) {
            _activeTargetID = target;
        }
        if ([engine isKindOfClass:[NSString class]] && engine.length > 0) {
            _activeEngineID = engine;
        }
        if ([profile isKindOfClass:[NSString class]] && profile.length > 0) {
            _activeProfileID = profile;
        }
    }

    NSDictionary *images = json[@"images"];
    if ([images isKindOfClass:[NSDictionary class]]) {
        [images enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
            if ([key isKindOfClass:[NSString class]] && [value isKindOfClass:[NSDictionary class]]) {
                self.images[key] = value;
            }
        }];
    }

    NSDictionary *setups = json[@"setups"];
    if ([setups isKindOfClass:[NSDictionary class]]) {
        [setups enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
            if ([key isKindOfClass:[NSString class]] && [value isKindOfClass:[NSDictionary class]]) {
                self.setups[key] = value;
            }
        }];
    }

    NSDictionary *sources = json[@"sources"];
    if ([sources isKindOfClass:[NSDictionary class]]) {
        [sources enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
            if ([key isKindOfClass:[NSString class]] && [value isKindOfClass:[NSString class]] &&
                [value length] > 0) {
                self.sources[key] = value;
            }
        }];
    }
}

- (void)save
{
    @synchronized (self) {
        NSDictionary *json = @{
            @"version" : @1,
            @"active" : @{
                @"target" : self.activeTargetID ?: @"",
                @"engine" : self.activeEngineID ?: @"",
                @"profile" : self.activeProfileID ?: @"",
            },
            @"images" : [self.images copy],
            @"setups" : [self.setups copy],
            @"sources" : [self.sources copy],
        };

        VLVEnsureDirectory(VLVDataRoot(), NULL);
        NSError *error = nil;
        NSData *data = [NSJSONSerialization dataWithJSONObject:json
                                                       options:NSJSONWritingPrettyPrinted
                                                         error:&error];
        if (data == nil || ![data writeToFile:VLVStateFile() atomically:YES]) {
            VLVLog(@"State: could not save state.json (%@).", error.localizedDescription);
        }
    }
}

#pragma mark - Selections

- (void)setActiveTargetID:(NSString *)activeTargetID
{
    if (activeTargetID.length == 0 || [activeTargetID isEqualToString:_activeTargetID]) {
        return;
    }
    _activeTargetID = [activeTargetID copy];
    [self save];
    [self notifyChanged];
}

- (void)setActiveEngineID:(NSString *)activeEngineID
{
    if (activeEngineID.length == 0 || [activeEngineID isEqualToString:_activeEngineID]) {
        return;
    }
    _activeEngineID = [activeEngineID copy];
    [self save];
    [self notifyChanged];
}

- (void)setActiveProfileID:(NSString *)activeProfileID
{
    if (activeProfileID.length == 0 || [activeProfileID isEqualToString:_activeProfileID]) {
        return;
    }
    _activeProfileID = [activeProfileID copy];
    [self save];
    [self notifyChanged];
}

- (void)notifyChanged
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:VLVStateDidChangeNotification object:nil];
    });
}

#pragma mark - Images

- (nullable VLVImageRecord *)imageForTarget:(NSString *)targetID
{
    NSDictionary *dictionary = self.images[targetID];
    if (dictionary == nil) {
        return nil;
    }

    VLVImageRecord *record = [[VLVImageRecord alloc] init];
    record.targetID = targetID;
    record.payloadPath = dictionary[@"path"] ?: @"";
    record.size = [dictionary[@"size"] longLongValue];
    record.sha256 = dictionary[@"sha256"];
    record.downloadedAt = [dictionary[@"downloadedAt"] doubleValue];
    return record;
}

- (void)setImageRecord:(VLVImageRecord *)record
{
    if (record.targetID.length == 0) {
        return;
    }
    self.images[record.targetID] = @{
        @"path" : record.payloadPath ?: @"",
        @"size" : @(record.size),
        @"sha256" : record.sha256 ?: @"",
        @"downloadedAt" : @(record.downloadedAt),
    };
    [self save];
    [self notifyChanged];
}

- (void)removeImageForTarget:(NSString *)targetID
{
    VLVImageRecord *record = [self imageForTarget:targetID];
    if (record.payloadPath.length > 0) {
        VLVRemoveItem(record.payloadPath, NULL);
    }
    [self.images removeObjectForKey:targetID];
    [self save];
    [self notifyChanged];
}

#pragma mark - Download sources

- (nullable NSString *)sourceURLForTarget:(NSString *)targetID
{
    if (targetID.length == 0) {
        return nil;
    }
    return self.sources[targetID];
}

- (void)setSourceURL:(nullable NSString *)sourceURL forTarget:(NSString *)targetID
{
    if (targetID.length == 0) {
        return;
    }
    if (sourceURL.length == 0) {
        [self.sources removeObjectForKey:targetID];
    } else {
        self.sources[targetID] = [sourceURL copy];
    }
    [self save];
    [self notifyChanged];
}

#pragma mark - Setups

- (nullable VLVSetupRecord *)setupForTarget:(NSString *)targetID engine:(NSString *)engineID
{
    NSDictionary *dictionary = self.setups[VLVSetupKey(targetID, engineID)];
    if (dictionary == nil) {
        return nil;
    }

    VLVSetupRecord *record = [[VLVSetupRecord alloc] init];
    record.targetID = targetID;
    record.engineID = engineID;
    record.profileID = dictionary[@"profile"] ?: @"";
    record.runtimePath = dictionary[@"path"] ?: @"";
    record.completedAt = [dictionary[@"completedAt"] doubleValue];
    return record;
}

- (void)setSetupRecord:(VLVSetupRecord *)record
{
    if (record.targetID.length == 0 || record.engineID.length == 0) {
        return;
    }
    self.setups[VLVSetupKey(record.targetID, record.engineID)] = @{
        @"profile" : record.profileID ?: @"",
        @"path" : record.runtimePath ?: @"",
        @"completedAt" : @(record.completedAt),
    };
    [self save];
    [self notifyChanged];
}

- (void)removeSetupForTarget:(NSString *)targetID engine:(NSString *)engineID
{
    VLVSetupRecord *record = [self setupForTarget:targetID engine:engineID];
    if (record.runtimePath.length > 0) {
        VLVRemoveItem(record.runtimePath, NULL);
    }
    [self.setups removeObjectForKey:VLVSetupKey(targetID, engineID)];
    [self save];
    [self notifyChanged];
}

- (void)removeSetupsForTarget:(NSString *)targetID
{
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *key in self.setups) {
        if ([key hasPrefix:[targetID stringByAppendingString:@"|"]]) {
            [keys addObject:key];
        }
    }
    for (NSString *key in keys) {
        NSArray<NSString *> *parts = [key componentsSeparatedByString:@"|"];
        if (parts.count == 2) {
            [self removeSetupForTarget:parts[0] engine:parts[1]];
        }
    }
}

- (NSArray<VLVSetupRecord *> *)allSetups
{
    NSMutableArray<VLVSetupRecord *> *records = [NSMutableArray array];
    for (NSString *key in self.setups) {
        NSArray<NSString *> *parts = [key componentsSeparatedByString:@"|"];
        if (parts.count != 2) {
            continue;
        }
        VLVSetupRecord *record = [self setupForTarget:parts[0] engine:parts[1]];
        if (record) {
            [records addObject:record];
        }
    }
    [records sortUsingComparator:^NSComparisonResult(VLVSetupRecord *a, VLVSetupRecord *b) {
        return [a.targetID compare:b.targetID];
    }];
    return records;
}

#pragma mark - Maintenance

- (unsigned long long)totalBytesOnDisk
{
    unsigned long long total = 0;
    for (NSString *targetID in self.images) {
        VLVImageRecord *record = [self imageForTarget:targetID];
        total += VLVSizeOfItem(record.payloadPath);
    }
    for (VLVSetupRecord *record in self.allSetups) {
        total += VLVSizeOfItem(record.runtimePath);
    }
    return total;
}

- (void)reconcileWithDisk
{
    BOOL changed = NO;

    for (NSString *targetID in self.images.allKeys) {
        VLVImageRecord *record = [self imageForTarget:targetID];
        if (!record.existsOnDisk) {
            VLVLog(@"State: dropping missing payload for %@.", targetID);
            [self.images removeObjectForKey:targetID];
            changed = YES;
        }
    }

    for (NSString *key in self.setups.allKeys) {
        NSArray<NSString *> *parts = [key componentsSeparatedByString:@"|"];
        if (parts.count != 2) {
            continue;
        }
        VLVSetupRecord *record = [self setupForTarget:parts[0] engine:parts[1]];
        if (!record.existsOnDisk) {
            VLVLog(@"State: dropping missing runtime for %@ (%@).", parts[0], parts[1]);
            [self.setups removeObjectForKey:key];
            changed = YES;
        }
    }

    if (changed) {
        [self save];
    }
}

@end
