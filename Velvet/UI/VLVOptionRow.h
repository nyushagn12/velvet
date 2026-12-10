#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Tappable row: section label, current value, optional badge and subtitle.
@interface VLVOptionRow : UIControl

@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *value;
@property (nonatomic, copy, nullable) NSString *subtitle;
/// Small pill shown next to the value, e.g. "EXPERIMENTAL".
@property (nonatomic, copy, nullable) NSString *badge;

/// Debug helper describing the labels and their frames.
- (NSString *)vlv_state;

@end

NS_ASSUME_NONNULL_END
