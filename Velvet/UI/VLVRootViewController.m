#import "VLVRootViewController.h"
#import "VLVBooter.h"
#import "VLVCatalog.h"
#import "VLVDownloadManager.h"
#import "VLVEngine.h"
#import "VLVLog.h"
#import "VLVLogViewController.h"
#import "VLVOptionRow.h"
#import "VLVPaths.h"
#import "VLVSettingsViewController.h"
#import "VLVSourceHelpViewController.h"
#import "VLVState.h"
#import "VLVTheme.h"
#import <TargetConditionals.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

typedef NS_ENUM(NSInteger, VLVStage) {
    VLVStageNeedsPayload = 0,
    VLVStageDownloading,
    VLVStageReadyToSetup,
    VLVStageSettingUp,
    VLVStageReadyToBoot,
    VLVStageBooting,
    VLVStageBooted,
    VLVStageFailed,
};

@interface VLVRootViewController () <UIDocumentPickerDelegate>

@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *contentStack;

@property (nonatomic, strong) VLVOptionRow *targetRow;
@property (nonatomic, strong) VLVOptionRow *engineRow;
@property (nonatomic, strong) VLVOptionRow *profileRow;

@property (nonatomic, strong) UIView *statusCard;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *stepLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIProgressView *progressView;

@property (nonatomic, strong) UIButton *primaryButton;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UILabel *footerLabel;

@property (nonatomic) BOOL preparing;
@property (nonatomic) BOOL booted;
@property (nonatomic) double downloadFraction;
@property (nonatomic, strong, nullable) NSError *failure;

@end

@implementation VLVRootViewController

#pragma mark - Lifecycle

- (void)viewDidLoad
{
    [super viewDidLoad];

    self.view.backgroundColor = [VLVTheme background];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    [self buildLayout];
    [self buildNavigation];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(stateChanged:)
                                                 name:VLVStateDidChangeNotification
                                               object:nil];

    [self refresh];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIStatusBarStyle)preferredStatusBarStyle
{
    return UIStatusBarStyleLightContent;
}

#pragma mark - Layout

- (void)buildLayout
{
    self.scrollView = [[UIScrollView alloc] init];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.showsVerticalScrollIndicator = NO;
    [self.view addSubview:self.scrollView];

    self.contentStack = [[UIStackView alloc] init];
    self.contentStack.axis = UILayoutConstraintAxisVertical;
    self.contentStack.spacing = 18;
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scrollView addSubview:self.contentStack];

    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.contentStack.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor
                                                    constant:12],
        [self.contentStack.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor
                                                       constant:-28],
        [self.contentStack.leadingAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.leadingAnchor
                                                        constant:20],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.trailingAnchor
                                                         constant:-20],
    ]];

    [self.contentStack addArrangedSubview:[self heroView]];
    [self.contentStack addArrangedSubview:[self selectionCard]];
    [self.contentStack addArrangedSubview:[self statusCardView]];
    [self.contentStack addArrangedSubview:[self actionButton]];
    [self.contentStack addArrangedSubview:self.hintLabel];
    [self.contentStack addArrangedSubview:self.footerLabel];

    [self.contentStack setCustomSpacing:26 afterView:self.hintLabel];
}

- (UIView *)heroView
{
    UILabel *title = VLVLabel(@"Velvet", [VLVTheme heroFont], [VLVTheme primaryText]);
    UILabel *subtitle = VLVLabel(@"Boot iOS 26 and more on your iPhone!",
                                 [VLVTheme bodyFont], [VLVTheme secondaryText]);

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ title, subtitle ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 6;
    return stack;
}

- (UIView *)selectionCard
{
    UIView *card = [[UIView alloc] init];
    VLVStyleCard(card);

    self.targetRow = [[VLVOptionRow alloc] init];
    self.targetRow.accessibilityIdentifier = @"target-row";
    [self.targetRow addTarget:self action:@selector(selectTarget) forControlEvents:UIControlEventTouchUpInside];

    self.engineRow = [[VLVOptionRow alloc] init];
    self.engineRow.accessibilityIdentifier = @"engine-row";
    [self.engineRow addTarget:self action:@selector(selectEngine) forControlEvents:UIControlEventTouchUpInside];

    self.profileRow = [[VLVOptionRow alloc] init];
    self.profileRow.accessibilityIdentifier = @"profile-row";
    [self.profileRow addTarget:self action:@selector(selectProfile) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:
        @[ self.targetRow, [self separator], self.engineRow, [self separator], self.profileRow ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];
    return card;
}

- (UIView *)separator{
    UIView *line = [[UIView alloc] init];
    line.backgroundColor = [VLVTheme border];
    [line.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale].active = YES;
    return line;
}

- (UIView *)statusCardView
{
    self.statusCard = [[UIView alloc] init];
    VLVStyleCard(self.statusCard);

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.color = [VLVTheme accent];
    self.spinner.hidesWhenStopped = YES;
    [self.spinner setContentHuggingPriority:UILayoutPriorityRequired
                                    forAxis:UILayoutConstraintAxisHorizontal];

    self.stepLabel = VLVLabel(@"", [VLVTheme valueFont], [VLVTheme primaryText]);
    self.detailLabel = VLVLabel(@"", [VLVTheme captionFont], [VLVTheme secondaryText]);

    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[ self.stepLabel, self.detailLabel ]];
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.spacing = 3;

    UIStackView *topRow = [[UIStackView alloc] initWithArrangedSubviews:@[ self.spinner, textStack ]];
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.spacing = 12;
    topRow.alignment = UIStackViewAlignmentCenter;

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    self.progressView.progressTintColor = [VLVTheme accent];
    self.progressView.trackTintColor = [VLVTheme border];
    self.progressView.hidden = YES;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ topRow, self.progressView ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.statusCard addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.statusCard.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:self.statusCard.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:self.statusCard.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:self.statusCard.bottomAnchor constant:-16],
    ]];
    return self.statusCard;
}

- (UIButton *)actionButton
{
    if (_primaryButton != nil) {
        return _primaryButton;
    }

    _primaryButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _primaryButton.translatesAutoresizingMaskIntoConstraints = NO;
    _primaryButton.accessibilityIdentifier = @"primary-button";
    _primaryButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _primaryButton.layer.cornerRadius = 15;
    _primaryButton.layer.cornerCurve = kCACornerCurveContinuous;
    [_primaryButton.heightAnchor constraintEqualToConstant:54].active = YES;
    [_primaryButton addTarget:self action:@selector(primaryAction) forControlEvents:UIControlEventTouchUpInside];
    return _primaryButton;
}

- (UILabel *)hintLabel
{
    if (_hintLabel != nil) {
        return _hintLabel;
    }
    _hintLabel = VLVLabel(@"", [VLVTheme captionFont], [VLVTheme tertiaryText]);
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    return _hintLabel;
}

- (UILabel *)footerLabel
{
    if (_footerLabel != nil) {
        return _footerLabel;
    }
    _footerLabel = VLVLabel(@"", [UIFont systemFontOfSize:11 weight:UIFontWeightRegular],
                            [VLVTheme tertiaryText]);
    _footerLabel.textAlignment = NSTextAlignmentCenter;
    _footerLabel.accessibilityIdentifier = @"footer-label";
    return _footerLabel;
}

- (void)buildNavigation
{
    UIImage *gear = [UIImage systemImageNamed:@"gearshape"];
    UIBarButtonItem *settings = [[UIBarButtonItem alloc] initWithImage:gear
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(openSettings)];
    settings.accessibilityIdentifier = @"settings-button";
    settings.accessibilityLabel = @"Settings";
    self.navigationItem.rightBarButtonItem = settings;
    self.navigationItem.title = @"";
}

#pragma mark - Data

- (VLVSimulatorTarget *)target
{
    VLVState *state = [VLVState shared];
    return [VLVCatalog targetWithIdentifier:state.activeTargetID] ?: VLVCatalog.targets.firstObject;
}

- (VLVEngine *)engine
{
    VLVState *state = [VLVState shared];
    return [VLVEngine engineWithIdentifier:state.activeEngineID] ?: VLVEngine.allEngines.firstObject;
}

- (VLVDeviceProfile *)profile
{
    VLVState *state = [VLVState shared];
    return [VLVCatalog profileWithIdentifier:state.activeProfileID] ?: VLVCatalog.profiles.firstObject;
}

- (nullable VLVImageRecord *)imageRecord
{
    return [[VLVState shared] imageForTarget:self.target.identifier];
}

- (nullable VLVSetupRecord *)setupRecord
{
    return [[VLVState shared] setupForTarget:self.target.identifier engine:self.engine.identifier];
}

- (BOOL)canDownload
{
#if TARGET_OS_SIMULATOR
    // The simulator build fabricates a placeholder payload so the flow is
    // testable end to end; no real source is required.
    return YES;
#else
    return self.downloadSource.length > 0;
#endif
}

/// The URL a download would use: a link the user pasted wins over the catalog.
- (nullable NSString *)downloadSource
{
    NSString *custom = [[VLVState shared] sourceURLForTarget:self.target.identifier];
    return custom.length > 0 ? custom : self.target.sourceURL;
}

- (BOOL)engineSupportsTarget
{
    VLVSimulatorTarget *target = self.target;
    if (target.requiredEngine.length > 0 &&
        ![target.requiredEngine isEqualToString:self.engine.identifier]) {
        return NO;
    }
    return [self.engine supportsTarget:target];
}

#pragma mark - Refresh

- (void)stateChanged:(NSNotification *)notification
{
    [self refresh];
}

- (void)refresh
{
    VLVSimulatorTarget *target = self.target;
    VLVEngine *engine = self.engine;
    VLVDeviceProfile *profile = self.profile;

    self.targetRow.title = @"Target";
    self.targetRow.value = target.name;
    self.targetRow.subtitle = target.detailText;
    self.targetRow.badge = target.isExperimental ? @"Experimental" : nil;

    self.engineRow.title = @"Engine";
    self.engineRow.value = engine.displayName;
    self.engineRow.subtitle = engine.summary;
    self.engineRow.badge = engine.isExperimental ? @"Experimental" : nil;

    self.profileRow.title = @"Device profile";
    self.profileRow.value = profile.name;
    self.profileRow.subtitle = [NSString stringWithFormat:@"%@ · %@", profile.identifier,
                                                          profile.notes.length ? profile.notes : @"Hardware profile"];

    BOOL downloading = [VLVDownloadManager shared].downloading;
    BOOL booting = [VLVBooter isBooting];
    BOOL settingUp = self.preparing;

    VLVStage stage;
    if (settingUp) {
        stage = VLVStageSettingUp;
    } else if (downloading) {
        stage = VLVStageDownloading;
    } else if (booting) {
        stage = VLVStageBooting;
    } else if (!self.engineSupportsTarget) {
        stage = VLVStageFailed;
    } else if (self.failure != nil) {
        stage = VLVStageFailed;
    } else if (self.setupRecord != nil) {
        stage = self.booted ? VLVStageBooted : VLVStageReadyToBoot;
    } else if (self.imageRecord != nil) {
        stage = VLVStageReadyToSetup;
    } else {
        stage = VLVStageNeedsPayload;
    }

    [self updateStatusForStage:stage];
    [self updateButtonForStage:stage];

    self.targetRow.enabled = stage != VLVStageDownloading && !settingUp && !booting;
    self.engineRow.enabled = self.targetRow.enabled;
    self.profileRow.enabled = self.targetRow.enabled;

    [self updateFooter];

    if (stage == VLVStageFailed && self.failure != nil) {
        self.stepLabel.text = @"Stopped";
        self.stepLabel.textColor = [VLVTheme danger];
        self.detailLabel.text = self.failure.localizedDescription;
        self.detailLabel.textColor = [VLVTheme secondaryText];
    }
}

- (void)updateStatusForStage:(VLVStage)stage
{
    self.stepLabel.textColor = [VLVTheme primaryText];
    self.detailLabel.textColor = [VLVTheme secondaryText];
    self.progressView.hidden = YES;
    [self.spinner stopAnimating];

    switch (stage) {
        case VLVStageNeedsPayload:
            self.stepLabel.text = @"Runtime not downloaded";
            self.detailLabel.text = [self canDownload]
                ? [NSString stringWithFormat:@"%@ is ready to download.", self.target.name]
                : @"Get a .simruntime: import one, or paste a direct download link.";
            break;
        case VLVStageDownloading: {
            self.stepLabel.text = [NSString stringWithFormat:@"Downloading %@", self.target.name];
            long long expected = (long long)(self.target.expectedSize > 0 ? self.target.expectedSize : 0);
            long long received = (long long)(self.downloadFraction * (double)expected);
            self.detailLabel.text = expected > 0
                ? [NSString stringWithFormat:@"%@ of %@", VLVFormatBytes((unsigned long long)received),
                                             VLVFormatBytes((unsigned long long)expected)]
                : @"Receiving payload…";
            self.progressView.hidden = NO;
            self.progressView.progress = (float)self.downloadFraction;
            break;
        }
        case VLVStageReadyToSetup:
            self.stepLabel.text = @"Payload ready";
            self.detailLabel.text = [NSString stringWithFormat:@"Downloaded. Set it up with %@ for %@.",
                                                               self.engine.displayName, self.profile.name];
            break;
        case VLVStageSettingUp:
            self.stepLabel.text = @"Preparing runtime";
            self.detailLabel.text = [NSString stringWithFormat:@"%@ · %@. This can take a few minutes.",
                                                               self.engine.displayName, self.profile.name];
            [self.spinner startAnimating];
            break;
        case VLVStageReadyToBoot:
            self.stepLabel.text = @"Ready to boot";
            self.detailLabel.text = [NSString stringWithFormat:@"%@ is prepared with %@.",
                                                               self.target.name, self.engine.displayName];
            break;
        case VLVStageBooting:
            self.stepLabel.text = [NSString stringWithFormat:@"Booting %@", self.target.name];
            self.detailLabel.text = [NSString stringWithFormat:@"Engine %@ · %@.",
                                                               self.engine.displayName, self.profile.name];
            [self.spinner startAnimating];
            break;
        case VLVStageBooted:
            self.stepLabel.text = @"Running";
            self.stepLabel.textColor = [VLVTheme success];
            self.detailLabel.text = [NSString stringWithFormat:@"%@ booted with %@ on %@.",
                                                               self.target.name, self.engine.displayName,
                                                               self.profile.name];
            break;
        case VLVStageFailed:
        default:
            self.stepLabel.text = self.failure ? @"Stopped" : @"Engine not compatible";
            self.stepLabel.textColor = [VLVTheme danger];
            if (self.failure == nil) {
                self.detailLabel.text = [NSString stringWithFormat:@"%@ cannot boot %@. Pick another engine.",
                                                                   self.engine.displayName, self.target.name];
            }
            break;
    }
}

- (void)updateButtonForStage:(VLVStage)stage
{
    NSString *title = @"Download";
    BOOL enabled = YES;
    BOOL filled = YES;

    switch (stage) {
        case VLVStageNeedsPayload:
            title = [self canDownload] ? @"Download" : @"Get Runtime";
            break;
        case VLVStageDownloading:
            title = @"Cancel Download";
            filled = NO;
            break;
        case VLVStageReadyToSetup:
            title = @"Set Up";
            break;
        case VLVStageSettingUp:
            title = @"Preparing…";
            enabled = NO;
            break;
        case VLVStageReadyToBoot:
            title = @"Boot";
            break;
        case VLVStageBooting:
            title = @"Stop Boot";
            filled = NO;
            break;
        case VLVStageBooted:
            title = @"Boot Again";
            break;
        case VLVStageFailed:
            title = self.setupRecord ? @"Boot" : (self.imageRecord ? @"Set Up" : @"Try Again");
            enabled = self.engineSupportsTarget;
            break;
    }

    [self.primaryButton setTitle:title forState:UIControlStateNormal];
    self.primaryButton.enabled = enabled;

    if (enabled && filled) {
        self.primaryButton.backgroundColor = [VLVTheme accent];
        [self.primaryButton setTitleColor:[VLVTheme background] forState:UIControlStateNormal];
        self.primaryButton.layer.borderWidth = 0;
    } else if (enabled) {
        self.primaryButton.backgroundColor = [UIColor clearColor];
        [self.primaryButton setTitleColor:[VLVTheme accent] forState:UIControlStateNormal];
        self.primaryButton.layer.borderWidth = 1;
        self.primaryButton.layer.borderColor = [VLVTheme accent].CGColor;
    } else {
        self.primaryButton.backgroundColor = [VLVTheme card];
        [self.primaryButton setTitleColor:[VLVTheme tertiaryText] forState:UIControlStateNormal];
        self.primaryButton.layer.borderWidth = 0;
    }

    self.primaryButton.alpha = (enabled || stage == VLVStageSettingUp) ? 1.0 : 0.6;

    if (stage == VLVStageNeedsPayload) {
        self.hintLabel.text = [self canDownload]
            ? @"The payload stays on disk until you delete it in Settings."
            : @"A runtime comes from Xcode or Apple's downloads; Velvet imports it.";
    } else if (stage == VLVStageDownloading) {
        self.hintLabel.text = @"You can cancel; progress resumes from where it stopped.";
    } else if (stage == VLVStageReadyToBoot || stage == VLVStageBooted) {
        self.hintLabel.text = @"Boot uses the installed Sim26Booter helper.";
    } else if (stage == VLVStageFailed) {
        self.hintLabel.text = @"Details are available in the log.";
    } else {
        self.hintLabel.text = @"";
    }
}

- (void)updateFooter
{
    unsigned long long bytes = [[VLVState shared] totalBytesOnDisk];
    NSString *helper = [VLVBooter isAvailable] ? @"helper ready" : @"helper missing";
#if TARGET_OS_SIMULATOR
    helper = @"simulator build (boot stubbed)";
#endif
    self.footerLabel.text = [NSString stringWithFormat:@"Storage %@ · %@",
                                                       VLVFormatBytes(bytes), helper];
}

#pragma mark - Actions

- (void)primaryAction
{
    if ([VLVDownloadManager shared].downloading) {
        [[VLVDownloadManager shared] cancel];
        return;
    }
    if ([VLVBooter isBooting]) {
        [VLVBooter stop];
        [self refresh];
        return;
    }
    if (self.preparing) {
        return;
    }

    self.failure = nil;

    if (self.setupRecord != nil) {
        [self beginBoot];
    } else if (self.imageRecord != nil) {
        [self beginSetup];
    } else if ([self canDownload]) {
        [self beginDownload];
    } else {
        [self presentSourceHelp];
    }
}

- (void)presentSourceHelp
{
    VLVSourceHelpViewController *help = [[VLVSourceHelpViewController alloc] init];
    help.suggestedURL = [[VLVState shared] sourceURLForTarget:self.target.identifier];
    help.onImport = ^{
        [self presentImporter];
    };
    __weak typeof(self) weakSelf = self;
    help.onDownloadURL = ^(NSString *url) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil) {
            return;
        }
        [[VLVState shared] setSourceURL:url forTarget:self.target.identifier];
        [self beginDownload];
    };

    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:help];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)beginDownload
{
    VLVSimulatorTarget *target = self.target;
    self.downloadFraction = 0.0;
    [self refresh];

    __weak typeof(self) weakSelf = self;
    BOOL started = [[VLVDownloadManager shared] startDownloadForTarget:target
                                                             sourceURL:[self downloadSource]
                                                              progress:^(double fraction, long long received, long long expected) {
                                                                  __strong typeof(weakSelf) self = weakSelf;
                                                                  self.downloadFraction = fraction;
                                                                  if (fraction < 1.0) {
                                                                      [self updateStatusForStage:VLVStageDownloading];
                                                                  }
                                                              }
                                                            completion:^(NSString *_Nullable path, NSError *_Nullable error) {
                                                                __strong typeof(weakSelf) self = weakSelf;
                                                                if (error != nil) {
                                                                    if (![error.domain isEqualToString:NSURLErrorDomain] ||
                                                                        error.code != NSURLErrorCancelled) {
                                                                        self.failure = error;
                                                                    }
                                                                    [self refresh];
                                                                    return;
                                                                }

                                                                VLVImageRecord *record = [[VLVImageRecord alloc] init];
                                                                record.targetID = target.identifier;
                                                                record.payloadPath = path ?: @"";
                                                                record.size = (long long)VLVSizeOfItem(path);
                                                                record.sha256 = target.sha256;
                                                                record.downloadedAt = [NSDate date].timeIntervalSince1970;
                                                                [[VLVState shared] setImageRecord:record];

                                                                VLVLog(@"Download: stored %@ for %@.",
                                                                       VLVFormatBytes((unsigned long long)record.size),
                                                                       target.name);
                                                                [self refresh];
                                                            }];

    if (!started) {
        [self refresh];
    } else {
        VLVStage stage = [self canDownload] ? VLVStageDownloading : VLVStageNeedsPayload;
        [self updateStatusForStage:stage];
        [self updateButtonForStage:stage];
    }
}

- (void)presentImporter
{
    NSMutableArray<UTType *> *types = [NSMutableArray arrayWithObject:UTTypeZIP];
    UTType *folder = [UTType typeWithIdentifier:@"public.folder"];
    if (folder != nil) {
        [types addObject:folder];
    }
    UTType *runtime = [UTType typeWithFilenameExtension:@"simruntime"];
    if (runtime != nil) {
        [types addObject:runtime];
    }
    [types addObject:UTTypeItem];

    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types
                                                                   asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    NSURL *url = urls.firstObject;
    if (url == nil) {
        return;
    }

    // Imported picker URLs are security-scoped copies, but a jailbroken build
    // has no sandbox; the calls are harmless and keep the stock build working.
    BOOL scoped = [url startAccessingSecurityScopedResource];

    VLVSimulatorTarget *target = self.target;
    NSError *error = nil;
    NSString *path = [[VLVDownloadManager shared] storeImportedFileAtURL:url forTarget:target error:&error];
    if (scoped) {
        [url stopAccessingSecurityScopedResource];
    }
    if (path == nil) {
        self.failure = error;
        [self refresh];
        return;
    }

    VLVImageRecord *record = [[VLVImageRecord alloc] init];
    record.targetID = target.identifier;
    record.payloadPath = path;
    record.size = (long long)VLVSizeOfItem(path);
    record.sha256 = nil;
    record.downloadedAt = [NSDate date].timeIntervalSince1970;
    [[VLVState shared] setImageRecord:record];
    [self refresh];
}

- (void)beginSetup
{
    VLVSimulatorTarget *target = self.target;
    VLVEngine *engine = self.engine;
    VLVDeviceProfile *profile = self.profile;
    NSString *payload = self.imageRecord.payloadPath;
    if (payload.length == 0) {
        [self refresh];
        return;
    }

    self.preparing = YES;
    self.booted = NO;
    self.failure = nil;
    [self refresh];

    NSString *destination = [VLVRuntimesDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%@-%@", target.identifier, engine.identifier]];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        VLVRemoveItem(destination, NULL);

        NSError *error = nil;
        NSString *runtimePath = nil;
        BOOL ok = [engine preparePayloadAtPath:payload
                                        target:target
                                       profile:profile
                                   destination:destination
                                   runtimePath:&runtimePath
                                         error:&error];

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            self.preparing = NO;

            if (ok) {
                VLVSetupRecord *record = [[VLVSetupRecord alloc] init];
                record.targetID = target.identifier;
                record.engineID = engine.identifier;
                record.profileID = profile.identifier;
                record.runtimePath = runtimePath;
                record.completedAt = [NSDate date].timeIntervalSince1970;
                [[VLVState shared] setSetupRecord:record];
                self.failure = nil;
            } else {
                self.failure = error ?: [NSError errorWithDomain:VLVEngineErrorDomain
                                                            code:0
                                                        userInfo:@{NSLocalizedDescriptionKey :
                                                                       @"Setup failed for an unknown reason."}];
                VLVLog(@"Setup: failed — %@", self.failure.localizedDescription);
            }
            [self refresh];
        });
    });
}

- (void)beginBoot
{
    VLVSetupRecord *setup = self.setupRecord;
    VLVEngine *engine = self.engine;
    VLVDeviceProfile *profile = self.profile;
    VLVSimulatorTarget *target = self.target;

    if (setup == nil) {
        [self refresh];
        return;
    }

    self.booted = NO;
    self.failure = nil;
    [self refresh];

    __weak typeof(self) weakSelf = self;
    [engine bootSetup:setup
              profile:profile
               target:target
           completion:^(BOOL success, NSError *_Nullable error) {
               __strong typeof(weakSelf) self = weakSelf;
               if (success) {
                   self.booted = YES;
                   self.failure = nil;
                   VLVLog(@"Boot: %@ is running.", target.name);
               } else {
                   self.failure = error;
                   VLVLog(@"Boot: failed — %@", error.localizedDescription);
               }
               [self refresh];
           }];
    [self refresh];
}

#pragma mark - Selection

- (void)selectTarget
{
    NSMutableArray<UIAlertAction *> *actions = [NSMutableArray array];
    NSString *current = self.target.identifier;

    for (VLVSimulatorTarget *target in VLVCatalog.targets) {
        NSString *title = target.isExperimental
            ? [NSString stringWithFormat:@"%@  ·  experimental", target.name]
            : target.name;
        if ([target.identifier isEqualToString:current]) {
            title = [@"✓  " stringByAppendingString:title];
        }

        UIAlertAction *action = [UIAlertAction actionWithTitle:title
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction *selected) {
                                                           [self chooseTarget:target];
                                                       }];
        [actions addObject:action];
    }

    [self presentSheetWithTitle:@"Simulator target"
                        message:@"Pick the runtime you want to boot."
                        actions:actions
                         source:self.targetRow];
}

- (void)chooseTarget:(VLVSimulatorTarget *)target
{
    VLVState *state = [VLVState shared];
    state.activeTargetID = target.identifier;

    VLVEngine *engine = self.engine;
    BOOL compatible = [engine supportsTarget:target];
    if (target.requiredEngine.length > 0) {
        compatible = [engine.identifier isEqualToString:target.requiredEngine];
    }

    if (!compatible) {
        VLVEngine *replacement = target.requiredEngine.length > 0
            ? [VLVEngine engineWithIdentifier:target.requiredEngine]
            : nil;
        if (replacement == nil) {
            for (VLVEngine *candidate in VLVEngine.allEngines) {
                if ([candidate supportsTarget:target]) {
                    replacement = candidate;
                    break;
                }
            }
        }
        if (replacement != nil) {
            state.activeEngineID = replacement.identifier;
            VLVLog(@"Selection: switched to %@ to support %@.", replacement.displayName, target.name);
        }
    }

    self.booted = NO;
    self.failure = nil;
    [self refresh];
}

- (void)selectEngine
{
    NSMutableArray<UIAlertAction *> *actions = [NSMutableArray array];
    NSString *current = self.engine.identifier;

    for (VLVEngine *engine in VLVEngine.allEngines) {
        if (![engine supportsTarget:self.target]) {
            continue;
        }
        if (self.target.requiredEngine.length > 0 &&
            ![self.target.requiredEngine isEqualToString:engine.identifier]) {
            continue;
        }

        NSString *title = engine.isExperimental
            ? [NSString stringWithFormat:@"%@  ·  experimental", engine.displayName]
            : engine.displayName;
        if ([engine.identifier isEqualToString:current]) {
            title = [@"✓  " stringByAppendingString:title];
        }

        UIAlertAction *action = [UIAlertAction actionWithTitle:title
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction *selected) {
                                                           [VLVState shared].activeEngineID = engine.identifier;
                                                           self.booted = NO;
                                                           self.failure = nil;
                                                           [self refresh];
                                                       }];
        [actions addObject:action];
    }

    [self presentSheetWithTitle:@"Boot engine"
                        message:self.engine.summary
                        actions:actions
                         source:self.engineRow];
}

- (void)selectProfile
{
    NSMutableArray<UIAlertAction *> *actions = [NSMutableArray array];
    NSString *current = self.profile.identifier;

    for (VLVDeviceProfile *profile in VLVCatalog.profiles) {
        NSString *title = profile.name;
        if ([profile.identifier isEqualToString:current]) {
            title = [@"✓  " stringByAppendingString:title];
        }

        UIAlertAction *action = [UIAlertAction actionWithTitle:title
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction *selected) {
                                                           [VLVState shared].activeProfileID = profile.identifier;
                                                           self.booted = NO;
                                                           self.failure = nil;
                                                           [self refresh];
                                                       }];
        [actions addObject:action];
    }

    [self presentSheetWithTitle:@"Device profile"
                        message:@"Hardware profile reported to the simulator."
                        actions:actions
                         source:self.profileRow];
}

- (void)presentSheetWithTitle:(NSString *)title
                      message:(nullable NSString *)message
                      actions:(NSArray<UIAlertAction *> *)actions
                       source:(UIView *)source
{
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (UIAlertAction *action in actions) {
        [sheet addAction:action];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];

    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;

    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Navigation

- (void)openSettings
{
    VLVSettingsViewController *settings = [[VLVSettingsViewController alloc] init];
    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:settings];
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:navigation animated:YES completion:nil];
}

@end
