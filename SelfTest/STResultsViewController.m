#import "STResultsViewController.h"
#import "STRunner.h"

static UIColor *STBackground(void)
{
    return [UIColor colorWithRed:0.04 green:0.04 blue:0.06 alpha:1.0];
}

static UIColor *STCard(void)
{
    return [UIColor colorWithRed:0.09 green:0.09 blue:0.12 alpha:1.0];
}

static UIColor *STPrimaryText(void)
{
    return [UIColor whiteColor];
}

static UIColor *STSecondaryText(void)
{
    return [UIColor colorWithWhite:0.62 alpha:1.0];
}

static UIColor *STPass(void)
{
    return [UIColor colorWithRed:0.35 green:0.86 blue:0.55 alpha:1.0];
}

static UIColor *STFail(void)
{
    return [UIColor colorWithRed:1.0 green:0.35 blue:0.38 alpha:1.0];
}

static UIColor *STAccent(void)
{
    return [UIColor colorWithRed:0.65 green:0.55 blue:0.98 alpha:1.0];
}

@interface STResultsViewController ()
@property (nonatomic, strong) NSArray<STTestResult *> *results;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) UILabel *verdictLabel;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic) BOOL running;
@end

@implementation STResultsViewController

- (void)viewDidLoad
{
    [super viewDidLoad];

    self.title = @"Velvet Self-Test";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = STBackground();
    self.tableView.backgroundColor = STBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 84;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Run Again"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(runTests)];

    [self buildHeader];
}

- (void)buildHeader
{
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 132)];
    header.backgroundColor = STBackground();

    UILabel *verdict = [[UILabel alloc] init];
    verdict.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    verdict.textColor = STPrimaryText();
    verdict.text = @"Running…";
    verdict.accessibilityIdentifier = @"selftest-verdict";
    verdict.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:verdict];

    UILabel *summary = [[UILabel alloc] init];
    summary.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
    summary.textColor = STSecondaryText();
    summary.numberOfLines = 0;
    summary.text = @"Download, extract, state and engine checks against the real Velvet sources.";
    summary.accessibilityIdentifier = @"selftest-summary";
    summary.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:summary];

    [NSLayoutConstraint activateConstraints:@[
        [verdict.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [verdict.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [verdict.topAnchor constraintEqualToAnchor:header.topAnchor constant:16],

        [summary.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [summary.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [summary.topAnchor constraintEqualToAnchor:verdict.bottomAnchor constant:6],
        [summary.bottomAnchor constraintLessThanOrEqualToAnchor:header.bottomAnchor constant:-12],
    ]];

    self.verdictLabel = verdict;
    self.summaryLabel = summary;
    self.headerView = header;
    self.tableView.tableHeaderView = header;
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    UIView *header = self.headerView;
    if (header == nil) {
        return;
    }
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(self.tableView.bounds.size.width, 0)
                            withHorizontalFittingPriority:UILayoutPriorityRequired
                                  verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fabs(size.height - header.frame.size.height) > 0.5) {
        header.frame = CGRectMake(0, 0, self.tableView.bounds.size.width, size.height);
        self.tableView.tableHeaderView = header;
    }
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (self.results == nil && !self.running) {
        [self runTests];
    }
}

- (void)runTests
{
    if (self.running) {
        return;
    }
    self.running = YES;
    self.results = nil;
    self.verdictLabel.text = @"Running…";
    self.verdictLabel.textColor = STPrimaryText();
    self.summaryLabel.text = @"Download, extract, state and engine checks against the real Velvet sources.";
    [self.tableView reloadData];

    __weak typeof(self) weakSelf = self;
    [STRunner runAllWithCompletion:^(NSArray<STTestResult *> *results) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil) {
            return;
        }
        self.running = NO;
        self.results = results;
        [self updateSummary];
        [self.tableView reloadData];
    }];
}

- (void)updateSummary
{
    NSUInteger passed = 0;
    NSUInteger failed = 0;
    NSUInteger skipped = 0;
    for (STTestResult *result in self.results) {
        switch (result.status) {
            case STStatusPass: passed++; break;
            case STStatusFail: failed++; break;
            case STStatusSkip: skipped++; break;
        }
    }

    if (failed == 0) {
        self.verdictLabel.text = [NSString stringWithFormat:@"%lu/%lu passed",
                                  (unsigned long)passed, (unsigned long)self.results.count];
        self.verdictLabel.textColor = STPass();
    } else {
        self.verdictLabel.text = [NSString stringWithFormat:@"%lu failed", (unsigned long)failed];
        self.verdictLabel.textColor = STFail();
    }

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:@"%lu passed", (unsigned long)passed]];
    if (failed > 0) {
        [parts addObject:[NSString stringWithFormat:@"%lu failed", (unsigned long)failed]];
    }
    if (skipped > 0) {
        [parts addObject:[NSString stringWithFormat:@"%lu skipped", (unsigned long)skipped]];
    }
    self.summaryLabel.text = [parts componentsJoinedByString:@" · "];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return (NSInteger)self.results.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *const identifier = @"result";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:identifier];
    }

    STTestResult *result = self.results[(NSUInteger)indexPath.row];
    cell.backgroundColor = STCard();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    cell.detailTextLabel.font = [UIFont fontWithName:@"Menlo" size:11] ?:
                                [UIFont systemFontOfSize:11];
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = STSecondaryText();

    NSString *mark = result.status == STStatusPass ? @"PASS" :
                     (result.status == STStatusFail ? @"FAIL" : @"SKIP");
    cell.textLabel.text = [NSString stringWithFormat:@"%@  %@", mark, result.name];
    cell.textLabel.textColor = result.status == STStatusPass ? STPass() :
                               (result.status == STStatusFail ? STFail() : STAccent());

    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  (%.2fs)",
                                 result.detail ?: @"", result.duration];
    return cell;
}

@end
