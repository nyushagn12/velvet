#import "VLVLogViewController.h"
#import "VLVLog.h"
#import "VLVTheme.h"

@interface VLVLogViewController ()
@property (nonatomic, strong) UITextView *textView;
@end

@implementation VLVLogViewController

- (void)viewDidLoad
{
    [super viewDidLoad];

    self.title = @"Log";
    self.view.backgroundColor = [VLVTheme background];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    self.textView = [[UITextView alloc] init];
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView.backgroundColor = [VLVTheme background];
    self.textView.textColor = [VLVTheme secondaryText];
    self.textView.font = [VLVTheme monoFont];
    self.textView.editable = NO;
    self.textView.alwaysBounceVertical = YES;
    self.textView.textContainerInset = UIEdgeInsetsMake(16, 16, 32, 16);
    self.textView.accessibilityIdentifier = @"log-text";
    [self.view addSubview:self.textView];

    [NSLayoutConstraint activateConstraints:@[
        [self.textView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.textView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.textView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.textView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Clear"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(clearLog)];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(logChanged:)
                                                 name:VLVLogDidChangeNotification
                                               object:nil];

    [self reloadLog];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)logChanged:(NSNotification *)notification
{
    [self reloadLog];
}

- (void)reloadLog
{
    self.textView.text = VLVLogFileContents();
    if (self.textView.text.length > 0) {
        NSRange end = NSMakeRange(self.textView.text.length - 1, 1);
        [self.textView scrollRangeToVisible:end];
    }
}

- (void)clearLog
{
    VLVLogClear();
    [self reloadLog];
}

@end
