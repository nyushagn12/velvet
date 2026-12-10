#import "VLVTheme.h"

static UIColor *VLVColor(unsigned int rgb)
{
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}

@implementation VLVTheme

+ (UIColor *)background { return VLVColor(0x0A0A0F); }
+ (UIColor *)card { return VLVColor(0x15151D); }
+ (UIColor *)cardPressed { return VLVColor(0x1F1F2A); }
+ (UIColor *)border { return VLVColor(0x262633); }
+ (UIColor *)accent { return VLVColor(0xA78BFA); }
+ (UIColor *)accentDim { return VLVColor(0x2A2144); }
+ (UIColor *)primaryText { return VLVColor(0xF4F4F8); }
+ (UIColor *)secondaryText { return VLVColor(0x9C9CAB); }
+ (UIColor *)tertiaryText { return VLVColor(0x6B6B7B); }
+ (UIColor *)success { return VLVColor(0x4ADE80); }
+ (UIColor *)warning { return VLVColor(0xFBBF24); }
+ (UIColor *)danger { return VLVColor(0xF87171); }

+ (UIFont *)heroFont { return [UIFont systemFontOfSize:34 weight:UIFontWeightBold]; }
+ (UIFont *)valueFont { return [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]; }
+ (UIFont *)bodyFont { return [UIFont systemFontOfSize:15 weight:UIFontWeightRegular]; }
+ (UIFont *)captionFont { return [UIFont systemFontOfSize:13 weight:UIFontWeightRegular]; }
+ (UIFont *)sectionFont { return [UIFont systemFontOfSize:11 weight:UIFontWeightBold]; }
+ (UIFont *)monoFont { return [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular]; }

@end

UILabel *VLVLabel(NSString *text, UIFont *font, UIColor *color)
{
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

void VLVStyleCard(UIView *view)
{
    view.backgroundColor = [VLVTheme card];
    view.layer.cornerRadius = 16;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.layer.borderWidth = 1.0 / UIScreen.mainScreen.scale;
    view.layer.borderColor = [VLVTheme border].CGColor;
    view.layer.masksToBounds = YES;
}
