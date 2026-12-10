#import "VLVEngineSol.h"
#import "VLVCatalog.h"

@implementation VLVEngineSol

- (instancetype)init
{
    return [super initWithIdentifier:@"sol"
                         displayName:@"Sol"
                             summary:@"Experimental: passthrough, iOS 27 / iOS 18, translation."
                        experimental:YES
                    supportedTargets:@[ @"ios26", @"ios27", @"ios18" ]];
}

- (NSDictionary<NSString *, id> *)overlayInfoForTarget:(VLVSimulatorTarget *)target
                                                profile:(VLVDeviceProfile *)profile
{
    return @{
        @"mode" : @"experimental",
        @"memoryProfile" : @"aggressive",
        @"passthrough" : @[ @"gpu", @"hid" ],
        @"translateUnsupported" : @YES,
        @"targetVersion" : target.version ?: @"",
    };
}

- (NSArray<NSString *> *)bootArgumentsForSetup:(VLVSetupRecord *)setup
                                       profile:(VLVDeviceProfile *)profile
                                        target:(VLVSimulatorTarget *)target
{
    return @[
        @"--mode", @"experimental",
        @"--passthrough", @"gpu,hid",
        @"--translate-unsupported",
    ];
}

@end
