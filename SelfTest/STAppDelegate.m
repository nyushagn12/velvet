#import "STAppDelegate.h"
#import "STResultsViewController.h"

@implementation STAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    STResultsViewController *results = [[STResultsViewController alloc] init];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:results];

    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithTransparentBackground];
    appearance.backgroundColor = [UIColor colorWithRed:0.04 green:0.04 blue:0.06 alpha:1.0];
    appearance.shadowColor = [UIColor clearColor];
    appearance.titleTextAttributes = @{NSForegroundColorAttributeName : [UIColor whiteColor]};
    navigation.navigationBar.standardAppearance = appearance;
    navigation.navigationBar.scrollEdgeAppearance = appearance;
    navigation.navigationBar.tintColor = [UIColor colorWithRed:0.65 green:0.55 blue:0.98 alpha:1.0];

    self.window.rootViewController = navigation;
    [self.window makeKeyAndVisible];
    return YES;
}

@end
