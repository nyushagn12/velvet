#import "VLVOptionRow.h"
#import "VLVLog.h"
#import "VLVTheme.h"

@interface VLVOptionRow ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, strong) UIImageView *chevronView;
@property (nonatomic, strong) UIStackView *valueRow;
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
    [_badgeLabel setContentHuggingPriority:UILayoutPriorityRequired
                                  forAxis:UILayoutConstraintAxisHorizontal];

    _subtitleLabel = VLVLabel(@"", [VLVTheme captionFont], [VLVTheme secondaryText]);

    _valueRow = [[UIStackView alloc] initWithArrangedSubviews:@[ _valueLabel, _badgeLabel ]];
    _valueRow.axis = UILayoutConstraintAxisHorizontal;
    _valueRow.spacing = 8;
    _valueRow.alignment = UIStackViewAlignmentCenter;

    _chevronView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    _chevronView.tintColor = [VLVTheme tertiaryText];
    _chevronView.contentMode = UIViewContentModeCenter;
    [_chevronView setContentHuggingPriority:UILayoutPriorityRequired
                                    forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:
        @[ _titleLabel, _valueRow, _subtitleLabel ]];
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.spacing = 3;
    textStack.alignment = UIStackViewAlignmentLeading;
    textStack.translatesAutoresizingMaskIntoConstraints = NO;

    [self addSubview:textStack];
    [self addSubview:_chevronView];
    _chevronView.translatesAutoresizingMaskIntoConstraints = NO;

    [NSLayoutConstraint activateConstraints:@[
        [textStack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
        [textStack.topAnchor constraintEqualToAnchor:self.topAnchor constant:14],
        [textStack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14],
        [textStack.trailingAnchor constraintLessThanOrEqualToAnchor:_chevronView.leadingAnchor constant:-12],

        [_chevronView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        [_chevronView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_badgeLabel.heightAnchor constraintEqualToConstant:18],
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
    self.badgeLabel.text = [NSString stringWithFormat:@" %@ ", [badge uppercaseString]];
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

- (void)layoutSubviews
{
    [super layoutSubviews];
}

- (NSString *)vlv_state
{
    return [NSString stringWithFormat:
            @"'%@' row=%@ title='%@' %@ value='%@' %@ sub='%@' %@ hiddenT=%d hiddenV=%d hiddenS=%d hiddenB=%d",
            self.title, NSStringFromCGRect(self.bounds),
            self.titleLabel.text, NSStringFromCGRect(self.titleLabel.frame),
            self.valueLabel.text, NSStringFromCGRect(self.valueLabel.frame),
            self.subtitleLabel.text, NSStringFromCGRect(self.subtitleLabel.frame),
            self.titleLabel.hidden, self.valueLabel.hidden,
            self.subtitleLabel.hidden, self.badgeLabel.hidden];
}

@end
