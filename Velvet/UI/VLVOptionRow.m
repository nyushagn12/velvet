#import "VLVOptionRow.h"
#import "VLVLog.h"
#import "VLVTheme.h"

@interface VLVOptionRow ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, strong) UIImageView *chevronView;
@end

@implementation VLVOptionRow

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        [self buildViews];
    }
    return self;
}

- (void)buildViews
{
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _titleLabel = VLVLabel(@"", [VLVTheme sectionFont], [VLVTheme tertiaryText]);
    _valueLabel = VLVLabel(@"", [VLVTheme valueFont], [VLVTheme primaryText]);

    _badgeLabel = VLVLabel(@"", [UIFont systemFontOfSize:9 weight:UIFontWeightBold],
                           [VLVTheme accent]);
    _badgeLabel.textAlignment = NSTextAlignmentCenter;
    _badgeLabel.layer.cornerRadius = 5;
    _badgeLabel.layer.masksToBounds = YES;
    _badgeLabel.backgroundColor = [VLVTheme accentDim];
    _badgeLabel.hidden = YES;

    _subtitleLabel = VLVLabel(@"", [VLVTheme captionFont], [VLVTheme secondaryText]);

    _chevronView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    _chevronView.tintColor = [VLVTheme tertiaryText];
    _chevronView.contentMode = UIViewContentModeCenter;
    [_chevronView setContentHuggingPriority:UILayoutPriorityRequired
                                    forAxis:UILayoutConstraintAxisHorizontal];

    // The value and its badge are laid out with plain constraints instead of a
    // nested horizontal stack: a stack showed the value label with a zero width
    // for some texts on iOS 26.
    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:
        @[ _titleLabel, _valueLabel, _subtitleLabel ]];
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.spacing = 3;
    textStack.alignment = UIStackViewAlignmentLeading;
    textStack.translatesAutoresizingMaskIntoConstraints = NO;

    [self addSubview:textStack];
    [self addSubview:_badgeLabel];
    [self addSubview:_chevronView];
    _badgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _chevronView.translatesAutoresizingMaskIntoConstraints = NO;

    [_valueLabel setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                 forAxis:UILayoutConstraintAxisHorizontal];
    [_valueLabel setContentHuggingPriority:UILayoutPriorityRequired
                                   forAxis:UILayoutConstraintAxisHorizontal];

    [NSLayoutConstraint activateConstraints:@[
        [textStack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
        [textStack.topAnchor constraintEqualToAnchor:self.topAnchor constant:14],
        [textStack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14],
        [textStack.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-12],

        [_badgeLabel.leadingAnchor constraintEqualToAnchor:_valueLabel.trailingAnchor constant:8],
        [_badgeLabel.centerYAnchor constraintEqualToAnchor:_valueLabel.centerYAnchor],
        [_badgeLabel.heightAnchor constraintEqualToConstant:18],
        [_badgeLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-12],

        [_chevronView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        [_chevronView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
}

- (void)setTitle:(NSString *)title
{
    _title = [title copy];
    self.titleLabel.text = [title uppercaseString];
}

- (void)setValue:(NSString *)value
{
    _value = [value copy];
    self.valueLabel.text = value;
    self.valueLabel.hidden = value.length == 0;
}

- (void)setSubtitle:(NSString *)subtitle
{
    _subtitle = [subtitle copy];
    self.subtitleLabel.text = subtitle;
    self.subtitleLabel.hidden = subtitle.length == 0;
}

- (void)setBadge:(NSString *)badge
{
    _badge = [badge copy];
    self.badgeLabel.text = badge.length > 0
        ? [NSString stringWithFormat:@" %@ ", [badge uppercaseString]]
        : nil;
    self.badgeLabel.hidden = badge.length == 0;
}

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? [VLVTheme cardPressed] : [UIColor clearColor];
}

- (void)setEnabled:(BOOL)enabled
{
    [super setEnabled:enabled];
    self.alpha = enabled ? 1.0 : 0.45;
    self.userInteractionEnabled = enabled;
}

- (NSString *)vlv_state
{
    return [NSString stringWithFormat:
            @"'%@' row=%@ title='%@' %@ value='%@' %@ sub='%@' %@ badge='%@' %@",
            self.title, NSStringFromCGRect(self.bounds),
            self.titleLabel.text, NSStringFromCGRect(self.titleLabel.frame),
            self.valueLabel.text, NSStringFromCGRect(self.valueLabel.frame),
            self.subtitleLabel.text, NSStringFromCGRect(self.subtitleLabel.frame),
            self.badgeLabel.hidden ? @"(hidden)" : self.badgeLabel.text,
            NSStringFromCGRect(self.badgeLabel.frame)];
}

@end
