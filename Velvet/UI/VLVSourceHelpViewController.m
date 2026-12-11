#import "VLVSourceHelpViewController.h"
#import "VLVTheme.h"

static NSString *const VLVAppleDownloadsURL =
    @"https://developer.apple.com/download/all/?q=simulator%20runtime";
static NSString *const VLVSpeedwagonURL = @"https://github.com/timsutton/speedwagon";

@implementation VLVSourceHelpViewController

- (void)viewDidLoad
{
    [super viewDidLoad];

    self.title = @"Get a Runtime";
    self.view.backgroundColor = [VLVTheme background];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:scrollView];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [stack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor
                                          constant:-24],
        [stack.leadingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.leadingAnchor
                                            constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.trailingAnchor
                                             constant:-20],
    ]];

    UILabel *intro = VLVLabel(@"Velvet boots an iOS simulator runtime, but it cannot ship one: a "
                              @"runtime is 8–10 GB and Apple distributes it separately. Get a "
                              @".simruntime once, import it, and it stays on disk until you "
                              @"delete it.",
                              [VLVTheme bodyFont], [VLVTheme secondaryText]);
    intro.numberOfLines = 0;
    [stack addArrangedSubview:intro];

    [stack addArrangedSubview:[self cardWithTitle:@"From a Mac (recommended)"
                                            body:
        @"1. In Xcode 26: Settings → Platforms → iOS 26 → Get.\n"
         "2. Run `xcrun simctl runtime list` and copy the Mount Path shown for the runtime.\n"
         "3. Copy that folder somewhere writable:\n"
         "   sudo ditto \"<Mount Path>\" ~/Desktop/\"iOS 26.simruntime\"\n"
         "4. Zip it, keeping the bundle:\n"
         "   ditto -c -k --sequesterRsrc --keepParent ~/Desktop/\"iOS 26.simruntime\" ~/Desktop/iOS26.zip\n"
         "5. AirDrop the zip to this iPhone (or save it to Files), then tap Import File."]];

    [stack addArrangedSubview:[self cardWithTitle:@"Without a Mac"
                                            body:
        @"1. Sign in to developer.apple.com (a free Apple ID works) and download "
         "iOS 26 Simulator Runtime from the downloads page.\n"
         "2. On a Windows or Linux PC, open the .dmg with 7-Zip 22.00 or newer "
         "(it reads APFS disk images) and extract "
         "Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 26.x.simruntime.\n"
         "3. Zip that bundle and move it to this iPhone.\n\n"
         "Velvet cannot mount DMGs on the phone: iOS has no hdiutil, so the "
         "bundle has to be extracted on a computer first."]];

    [stack addArrangedSubview:[self cardWithTitle:@"Older runtimes, no Apple ID"
                                            body:
        @"Apple publishes pre-iOS 18 simulator DMGs on a public CDN. speedwagon "
         "downloads them on Linux or Windows. iOS 18 and later moved to Apple's "
         "MobileAsset service, which needs a macOS host (or the Xcode download "
         "above)."]];

    UIButton *import = [self actionButtonWithTitle:@"Import File…" filled:YES];
    [import addTarget:self action:@selector(importTapped) forControlEvents:UIControlEventTouchUpInside];
    if (self.onImport != nil) {
        [stack addArrangedSubview:import];
    }

    UIButton *download = [self actionButtonWithTitle:@"Download from URL…" filled:NO];
    [download addTarget:self action:@selector(downloadTapped) forControlEvents:UIControlEventTouchUpInside];
    if (self.onDownloadURL != nil) {
        [stack addArrangedSubview:download];
    }

    UIButton *apple = [self actionButtonWithTitle:@"Open Apple Downloads" filled:NO];
    [apple addTarget:self action:@selector(openAppleDownloads) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:apple];

    UIButton *speedwagon = [self actionButtonWithTitle:@"Open speedwagon" filled:NO];
    [speedwagon addTarget:self action:@selector(openSpeedwagon) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:speedwagon];

    UILabel *note = VLVLabel(@"A direct link must point at a .zip (or a plain .simruntime "
                             @"archive). Velvet verifies nothing it did not configure, so only "
                             @"use links you trust.",
                             [VLVTheme captionFont], [VLVTheme tertiaryText]);
    note.numberOfLines = 0;
    [stack addArrangedSubview:note];
}

- (UIView *)cardWithTitle:(NSString *)title body:(NSString *)body
{
    UIView *card = [[UIView alloc] init];
    VLVStyleCard(card);

    UILabel *heading = VLVLabel(title, [VLVTheme sectionFont], [VLVTheme primaryText]);

    UITextView *text = [[UITextView alloc] init];
    text.translatesAutoresizingMaskIntoConstraints = NO;
    text.backgroundColor = [UIColor clearColor];
    text.editable = NO;
    text.selectable = YES;
    text.scrollEnabled = NO;
    text.textContainerInset = UIEdgeInsetsZero;
    text.textContainer.lineFragmentPadding = 0;
    text.textColor = [VLVTheme secondaryText];
    text.font = [UIFont fontWithName:@"Menlo" size:12] ?: [VLVTheme captionFont];
    text.text = body;
    text.dataDetectorTypes = UIDataDetectorTypeLink;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ heading, text ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
    ]];
    return card;
}

- (UIButton *)actionButtonWithTitle:(NSString *)title filled:(BOOL)filled
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    button.layer.cornerRadius = 13;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    [button.heightAnchor constraintEqualToConstant:48].active = YES;

    if (filled) {
        button.backgroundColor = [VLVTheme accent];
        [button setTitleColor:[VLVTheme background] forState:UIControlStateNormal];
    } else {
        button.backgroundColor = [UIColor clearColor];
        button.layer.borderWidth = 1;
        button.layer.borderColor = [VLVTheme accent].CGColor;
        [button setTitleColor:[VLVTheme accent] forState:UIControlStateNormal];
    }
    [button setTitle:title forState:UIControlStateNormal];
    return button;
}

#pragma mark - Actions

- (void)importTapped
{
    void (^import)(void) = self.onImport;
    [self dismissViewControllerAnimated:YES completion:^{
        if (import) {
            import();
        }
    }];
}

- (void)downloadTapped
{
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"Download from URL"
                                            message:@"Paste a direct link to a .zip runtime image."
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"https://…/iOS26.zip";
        field.text = self.suggestedURL;
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        NSString *url = alert.textFields.firstObject.text;
        url = [url stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        void (^download)(NSString *) = self.onDownloadURL;
        [self dismissViewControllerAnimated:YES completion:^{
            if (download && url.length > 0) {
                download(url);
            }
        }];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openAppleDownloads
{
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:VLVAppleDownloadsURL]
                                       options:@{} completionHandler:nil];
}

- (void)openSpeedwagon
{
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:VLVSpeedwagonURL]
                                       options:@{} completionHandler:nil];
}

@end
