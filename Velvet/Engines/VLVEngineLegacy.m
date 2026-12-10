#import "VLVEngineLegacy.h"
#import "VLVCatalog.h"

@implementation VLVEngineLegacy

- (instancetype)init
{
    return [super initWithIdentifier:@"legacy"
                         displayName:@"Legacy"
                             summary:@"Original baseline boot path. Safe fallback."
                        experimental:NO
                    supportedTargets:@[ @"ios26" ]];
}

- (NSDictionary<NSString *, id> *)overlayInfoForTarget:(VLVSimulatorTarget *)target
                                                profile:(VLVDeviceProfile *)profile
{
    return @{
        @"mode" : @"legacy",
        @"memoryProfile" : @"conservative",
        @"passthrough" : @[],
    };
}

- (NSArray<NSString *> *)bootArgumentsForSetup:(VLVSetupRecord *)setup
                                       profile:(VLVDeviceProfile *)profile
                                        target:(VLVSimulatorTarget *)target
{
    return @[ @"--mode", @"legacy" ];
}

@end
