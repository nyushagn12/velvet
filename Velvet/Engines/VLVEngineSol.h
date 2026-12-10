#import "VLVEngine.h"

NS_ASSUME_NONNULL_BEGIN

/// Experimental engine: hardware/service passthrough (GPU, HID), multi-OS
/// targets (iOS 27 / iOS 18) and instruction translation for instructions the
/// A11 does not implement natively. Unstable by design.
@interface VLVEngineSol : VLVEngine
- (instancetype)init;
@end

NS_ASSUME_NONNULL_END
