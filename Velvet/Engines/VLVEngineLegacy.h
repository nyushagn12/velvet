#import "VLVEngine.h"

NS_ASSUME_NONNULL_BEGIN

/// Original baseline boot path. Never modified: it is the safe fallback when
/// Solarium misbehaves on a particular runtime.
@interface VLVEngineLegacy : VLVEngine
- (instancetype)init;
@end

NS_ASSUME_NONNULL_END
