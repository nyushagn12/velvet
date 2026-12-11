#import "VLVSettingsViewController.h"
#import "VLVSourceHelpViewController.h"
#import "VLVCatalog.h"
#import "VLVEngine.h"
#import "VLVLog.h"
#import "VLVLogViewController.h"
#import "VLVPaths.h"
#import "VLVState.h"
#import "VLVTheme.h"
#import "STResultsViewController.h"
#import "STRunner.h"

typedef NS_ENUM(NSInteger, VLVSettingsSection) {
    VLVSettingsSectionDownloads = 0,
    VLVSettingsSectionRuntimes,
    VLVSettingsSectionLogs,
    VLVSettingsSectionAbout,
    VLVSettingsSectionCount,
};

@interface VLVSettingsViewController ()
@property (nonatomic, strong) NSArray<VLVImageRecord *> *images;
@property (nonatomic, strong) NSArray<VLVSetupRecord *> *setups;
@end

@implementation VLVSettingsViewController

- (instancetype)init
{
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
    [super viewDidLoad];

    self.title = @"Settings";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [VLVTheme background];
    self.tableView.backgroundColor = [VLVTheme background];
    self.tableView.separatorColor = [VLVTheme border];
    self.tableView.rowHeight = 56;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(dismissSelf)];
    self.navigationController.navigationBar.tintColor = [VLVTheme accent];

    [self reloadRecords];
}

- (void)reloadRecords
{
    VLVState *state = [VLVState shared];
    [state reconcileWithDisk];

    NSMutableArray<VLVImageRecord *> *images = [NSMutableArray array];
    for (VLVSimulatorTarget *target in VLVCatalog.targets) {
        VLVImageRecord *record = [state imageForTarget:target.identifier];
        if (record != nil) {
            [images addObject:record];
        }
    }

    self.images = images;
    self.setups = [state allSetups];
    [self.tableView reloadData];
}

- (void)dismissSelf
{
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return VLVSettingsSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    switch (section) {
        case VLVSettingsSectionDownloads:
            return MAX((NSInteger)self.images.count, 1);
        case VLVSettingsSectionRuntimes:
            return MAX((NSInteger)self.setups.count, 1);
        case VLVSettingsSectionLogs:
            return 4;
        case VLVSettingsSectionAbout:
            return 4;
        default:
            return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    switch (section) {
        case VLVSettingsSectionDownloads: return @"Downloads";
        case VLVSettingsSectionRuntimes: return @"Prepared runtimes";
        case VLVSettingsSectionLogs: return @"Diagnostics";
        case VLVSettingsSectionAbout: return @"About";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == VLVSettingsSectionDownloads) {
        return [NSString stringWithFormat:@"%@ used on disk. Payloads stay until you delete them.",
                                          VLVFormatBytes([[VLVState shared] totalBytesOnDisk])];
    }
    if (section == VLVSettingsSectionRuntimes) {
        return @"Deleting a runtime keeps its downloaded payload.";
    }
    if (section == VLVSettingsSectionAbout) {
        return @"Velvet by Hxrizxn · com.hxrizxn.velvet";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                   reuseIdentifier:nil];
    cell.backgroundColor = [VLVTheme card];
    cell.textLabel.textColor = [VLVTheme primaryText];
    cell.detailTextLabel.textColor = [VLVTheme secondaryText];
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    cell.detailTextLabel.font = [VLVTheme captionFont];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.tintColor = [VLVTheme accent];

    switch (indexPath.section) {
        case VLVSettingsSectionDownloads: {
            if (self.images.count == 0) {
                cell.textLabel.text = @"Nothing downloaded";
                cell.detailTextLabel.text = @"Download or import an image from the main screen.";
                cell.textLabel.textColor = [VLVTheme tertiaryText];
                return cell;
            }
            VLVImageRecord *record = self.images[indexPath.row];
            VLVSimulatorTarget *target = [VLVCatalog targetWithIdentifier:record.targetID];
            cell.textLabel.text = target.name ?: record.targetID;
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@",
                                                                   VLVFormatBytes((unsigned long long)record.size),
                                                                   record.payloadPath.lastPathComponent];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        case VLVSettingsSectionRuntimes: {
            if (self.setups.count == 0) {
                cell.textLabel.text = @"No runtimes prepared";
                cell.detailTextLabel.text = @"Set up a download to create one.";
                cell.textLabel.textColor = [VLVTheme tertiaryText];
                return cell;
            }
            VLVSetupRecord *record = self.setups[indexPath.row];
            VLVSimulatorTarget *target = [VLVCatalog targetWithIdentifier:record.targetID];
            VLVEngine *engine = [VLVEngine engineWithIdentifier:record.engineID];
            cell.textLabel.text = [NSString stringWithFormat:@"%@ · %@",
                                                             target.name ?: record.targetID,
                                                             engine.displayName ?: record.engineID];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@",
                                                                   record.profileID,
                                                                   VLVFormatBytes(VLVSizeOfItem(record.runtimePath))];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        case VLVSettingsSectionLogs: {
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryNone;
            if (indexPath.row == 0) {
                cell.textLabel.text = @"View Log";
                cell.detailTextLabel.text = @"Engine output and setup steps.";
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else if (indexPath.row == 1) {
                cell.textLabel.text = @"Run Self-Test";
                cell.detailTextLabel.text = @"Download, extract, prepare and boot checks.";
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else if (indexPath.row == 2) {
                cell.textLabel.text = @"Export Diagnostics";
                cell.detailTextLabel.text = @"Shares the log and the last self-test step.";
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else {
                cell.textLabel.text = @"Clear Log";
                cell.detailTextLabel.text = @"Removes the on-device log file.";
                cell.textLabel.textColor = [VLVTheme danger];
            }
            return cell;
        }
        case VLVSettingsSectionAbout: {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            if (indexPath.row == 0) {
                cell.textLabel.text = @"Version";
                cell.detailTextLabel.text = [[NSBundle mainBundle] infoDictionary][@"CFBundleShortVersionString"];
            } else if (indexPath.row == 1) {
                cell.textLabel.text = @"Author";
                cell.detailTextLabel.text = @"Hxrizxn";
            } else if (indexPath.row == 2) {
                cell.textLabel.text = @"Source";
                cell.detailTextLabel.text = @"github.com/nyushagn12/velvet";
                cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            } else {
                cell.textLabel.text = @"Get a Runtime";
                cell.detailTextLabel.text = @"Where a .simruntime comes from.";
                cell.selectionStyle = UITableViewCellSelectionStyleDefault;
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            cell.detailTextLabel.textColor = [VLVTheme secondaryText];
            return cell;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == VLVSettingsSectionDownloads && self.images.count > 0) {
        VLVImageRecord *record = self.images[indexPath.row];
        [self confirmDeleteImage:record];
        return;
    }

    if (indexPath.section == VLVSettingsSectionRuntimes && self.setups.count > 0) {
        VLVSetupRecord *record = self.setups[indexPath.row];
        [self confirmDeleteSetup:record];
        return;
    }

    if (indexPath.section == VLVSettingsSectionLogs) {
        if (indexPath.row == 0) {
            VLVLogViewController *log = [[VLVLogViewController alloc] init];
            [self.navigationController pushViewController:log animated:YES];
        } else if (indexPath.row == 1) {
            STResultsViewController *tests = [[STResultsViewController alloc] init];
            [self.navigationController pushViewController:tests animated:YES];
        } else if (indexPath.row == 2) {
            [self exportDiagnostics];
        } else {
            [self confirmClearLog];
        }
        return;
    }

    if (indexPath.section == VLVSettingsSectionAbout && indexPath.row == 2) {
        NSURL *url = [NSURL URLWithString:@"https://github.com/nyushagn12/velvet"];
        if (url != nil) {
            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        }
    }

    if (indexPath.section == VLVSettingsSectionAbout && indexPath.row == 3) {
        VLVSourceHelpViewController *help = [[VLVSourceHelpViewController alloc] init];
        [self.navigationController pushViewController:help animated:YES];
    }
}

#pragma mark - Diagnostics

- (void)exportDiagnostics
{
    NSMutableString *report = [NSMutableString string];
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    [report appendFormat:@"Velvet %@ (%@)\n",
                         info[@"CFBundleShortVersionString"] ?: @"?",
                         info[@"CFBundleVersion"] ?: @"?"];
    [report appendFormat:@"Device: %@ · %@\n",
                         [[UIDevice currentDevice] model],
                         [[UIDevice currentDevice] systemVersion]];
    [report appendFormat:@"Date: %@\n\n", [NSDate date]];

    NSDictionary<NSString *, id> *journal = [STRunner lastJournalEntry];
    if (journal != nil) {
        [report appendFormat:@"Last self-test step: %@ %@ (#%@)\n\n",
                             journal[@"state"] ?: @"?",
                             journal[@"name"] ?: @"",
                             journal[@"index"] ?: @"?"];
    } else {
        [report appendString:@"Last self-test step: unknown\n\n"];
    }

    [report appendString:VLVLogFileContents()];

    NSString *path = [NSTemporaryDirectory()
        stringByAppendingPathComponent:@"velvet-diagnostics.txt"];
    NSError *writeError = nil;
    if (![report writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        [self presentMessage:@"Could not write the report"
                     detail:writeError.localizedDescription ?: @"Unknown error."];
        return;
    }

    UIActivityViewController *share =
        [[UIActivityViewController alloc] initWithActivityItems:@[ [NSURL fileURLWithPath:path] ]
                                         applicationActivities:nil];
    if (share.popoverPresentationController != nil) {
        share.popoverPresentationController.sourceView = self.view;
        share.popoverPresentationController.sourceRect =
            CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    }
    [self presentViewController:share animated:YES completion:nil];
}

- (void)presentMessage:(NSString *)title detail:(NSString *)detail
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                  message:detail
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Deletion

- (void)confirmDeleteImage:(VLVImageRecord *)record
{
    VLVSimulatorTarget *target = [VLVCatalog targetWithIdentifier:record.targetID];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:
            [NSString stringWithFormat:@"Delete %@?", target.name ?: record.targetID]
                                             message:@"The download and every runtime prepared from it are removed."
                                      preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
                                                [[VLVState shared] removeSetupsForTarget:record.targetID];
                                                [[VLVState shared] removeImageForTarget:record.targetID];
                                                VLVLog(@"Settings: deleted payload for %@.", record.targetID);
                                                [self reloadRecords];
                                            }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDeleteSetup:(VLVSetupRecord *)record
{
    VLVSimulatorTarget *target = [VLVCatalog targetWithIdentifier:record.targetID];
    VLVEngine *engine = [VLVEngine engineWithIdentifier:record.engineID];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:
            [NSString stringWithFormat:@"Delete %@ runtime?", target.name ?: record.targetID]
                                             message:[NSString stringWithFormat:
                                                          @"The %@ runtime is removed. The payload is kept.",
                                                          engine.displayName ?: record.engineID]
                                      preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
                                                [[VLVState shared] removeSetupForTarget:record.targetID
                                                                                 engine:record.engineID];
                                                [self reloadRecords];
                                            }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmClearLog
{
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"Clear log?"
                                             message:@"The on-device log file is deleted."
                                      preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Clear"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
                                                VLVLogClear();
                                                [self reloadRecords];
                                            }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
