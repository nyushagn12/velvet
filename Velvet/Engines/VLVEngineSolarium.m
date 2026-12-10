#import "VLVEngineSolarium.h"
#import "VLVCatalog.h"

@implementation VLVEngineSolarium

- (instancetype)init
{
    return [super initWithIdentifier:@"solarium"
                         displayName:@"Solarium"
                             summary:@"Stability-tuned default for iOS 26."
                        experimental:NO
                    supportedTargets:@[ @"ios26" ]];
}

- (NSDictionary<NSString *, id> *)overlayInfoForTarget:(VLVSimulatorTarget *)target
                                                profile:(VLVDeviceProfile *)profile
{
    return @{
        @"mode" : @"stable",
        @"memoryProfile" : @"balanced",
        @"passthrough" : @[],
    };
}

- (NSArray<NSString *> *)bootArgumentsForSetup:(VLVSetupRecord *)setup
                                       profile:(VLVDeviceProfile *)profile
                                        target:(VLVSimulatorTarget *)target
{
    return @[ @"--mode", @"stable" ];
}

@end
