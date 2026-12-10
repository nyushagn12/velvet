#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Velvet's dark, minimal palette and typography.
@interface VLVTheme : NSObject

+ (UIColor *)background;
+ (UIColor *)card;
+ (UIColor *)cardPressed;
+ (UIColor *)border;
+ (UIColor *)accent;
+ (UIColor *)accentDim;
+ (UIColor *)primaryText;
+ (UIColor *)secondaryText;
+ (UIColor *)tertiaryText;
+ (UIColor *)success;
+ (UIColor *)warning;
+ (UIColor *)danger;

+ (UIFont *)heroFont;
+ (UIFont *)valueFont;
+ (UIFont *)bodyFont;
+ (UIFont *)captionFont;
+ (UIFont *)sectionFont;
+ (UIFont *)monoFont;

@end

FOUNDATION_EXPORT UILabel *VLVLabel(NSString *text, UIFont *font, UIColor *color);

/// Rounded card with a hairline border.
FOUNDATION_EXPORT void VLVStyleCard(UIView *view);

NS_ASSUME_NONNULL_END
