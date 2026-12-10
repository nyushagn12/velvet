#import "VLVCatalog.h"
#import "VLVLog.h"
#import "VLVPaths.h"

@interface VLVSimulatorTarget ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *version;
@property (nonatomic, copy, readwrite) NSString *notes;
@property (nonatomic, copy, readwrite, nullable) NSString *sourceURL;
@property (nonatomic, copy, readwrite, nullable) NSString *sha256;
@property (nonatomic, readwrite) long long expectedSize;
@property (nonatomic, copy, readwrite, nullable) NSString *requiredEngine;
@property (nonatomic, readwrite, getter=isExperimental) BOOL experimental;
@end

@implementation VLVSimulatorTarget

- (NSString *)detailText
{
    NSString *size = self.expectedSize > 0 ? VLVFormatBytes((unsigned long long)self.expectedSize)
                                           : @"size unknown";
    return [NSString stringWithFormat:@"iOS %@ · %@", self.version, size];
}

@end

@interface VLVDeviceProfile ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *notes;
@property (nonatomic, readwrite, getter=isExperimental) BOOL experimental;
@end

@implementation VLVDeviceProfile

- (NSString *)detailText
{
    return [NSString stringWithFormat:@"%@ · %@", self.name, self.identifier];
}

@end

@interface VLVCatalog ()
+ (nullable NSString *)string:(id)value fallback:(nullable NSString *)fallback;
@end

static NSArray<VLVSimulatorTarget *> *gTargets;
static NSArray<VLVDeviceProfile *> *gProfiles;
static dispatch_once_t gCatalogOnce;

@implementation VLVCatalog

+ (void)loadCatalog
{
    dispatch_once(&gCatalogOnce, ^{
        gTargets = @[];
        gProfiles = @[];

        NSURL *url = [[NSBundle mainBundle] URLForResource:@"catalog" withExtension:@"json"];
        if (url == nil) {
            VLVLog(@"Catalog: catalog.json is missing from the app bundle.");
            return;
        }

        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&error] : nil;
        if (![json isKindOfClass:[NSDictionary class]]) {
            VLVLog(@"Catalog: could not parse catalog.json (%@).", error.localizedDescription);
            return;
        }

        NSMutableArray<VLVSimulatorTarget *> *targets = [NSMutableArray array];
        for (NSDictionary *entry in json[@"targets"]) {
            if (![entry isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            VLVSimulatorTarget *target = [[VLVSimulatorTarget alloc] init];
            target.identifier = [self string:entry[@"id"] fallback:@""];
            target.name = [self string:entry[@"name"] fallback:target.identifier];
            target.version = [self string:entry[@"version"] fallback:@""];
            target.notes = [self string:entry[@"notes"] fallback:@""];
            target.sourceURL = [self string:entry[@"url"] fallback:nil];
            target.sha256 = [self string:entry[@"sha256"] fallback:nil];
            target.expectedSize = [entry[@"size"] longLongValue];
            target.requiredEngine = [self string:entry[@"requiredEngine"] fallback:nil];
            target.experimental = [entry[@"experimental"] boolValue];
            if (target.identifier.length > 0) {
                [targets addObject:target];
            }
        }

        NSMutableArray<VLVDeviceProfile *> *profiles = [NSMutableArray array];
        for (NSDictionary *entry in json[@"profiles"]) {
            if (![entry isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            VLVDeviceProfile *profile = [[VLVDeviceProfile alloc] init];
            profile.identifier = [self string:entry[@"id"] fallback:@""];
            profile.name = [self string:entry[@"name"] fallback:profile.identifier];
            profile.notes = [self string:entry[@"notes"] fallback:@""];
            profile.experimental = [entry[@"experimental"] boolValue];
            if (profile.identifier.length > 0) {
                [profiles addObject:profile];
            }
        }

        gTargets = targets.copy;
        gProfiles = profiles.copy;
        VLVLog(@"Catalog: %lu target(s), %lu profile(s).",
               (unsigned long)gTargets.count, (unsigned long)gProfiles.count);
    });
}

+ (nullable NSString *)string:(id)value fallback:(nullable NSString *)fallback
{
    if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
        return value;
    }
    return fallback;
}

+ (NSArray<VLVSimulatorTarget *> *)targets
{
    [self loadCatalog];
    return gTargets;
}

+ (NSArray<VLVDeviceProfile *> *)profiles
{
    [self loadCatalog];
    return gProfiles;
}

+ (nullable VLVSimulatorTarget *)targetWithIdentifier:(NSString *)identifier
{
    for (VLVSimulatorTarget *target in self.targets) {
        if ([target.identifier isEqualToString:identifier]) {
            return target;
        }
    }
    return nil;
}

+ (nullable VLVDeviceProfile *)profileWithIdentifier:(NSString *)identifier
{
    for (VLVDeviceProfile *profile in self.profiles) {
        if ([profile.identifier isEqualToString:identifier]) {
            return profile;
        }
    }
    return nil;
}

@end
