#import "VLVAppDelegate.h"
#import "VLVLog.h"
#import "VLVPaths.h"
#import "VLVRootViewController.h"
#import "VLVState.h"
#import "VLVTheme.h"
#include <TargetConditionals.h>

@implementation VLVAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [VLVTheme background];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    VLVRootViewController *root = [[VLVRootViewController alloc] init];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
    navigation.navigationBar.tintColor = [VLVTheme accent];
    navigation.navigationBar.prefersLargeTitles = NO;

    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithTransparentBackground];
    appearance.backgroundColor = [VLVTheme background];
    appearance.shadowColor = [UIColor clearColor];
    appearance.titleTextAttributes = @{NSForegroundColorAttributeName : [VLVTheme primaryText]};
    navigation.navigationBar.standardAppearance = appearance;
    navigation.navigationBar.scrollEdgeAppearance = appearance;
    navigation.navigationBar.compactAppearance = appearance;

    self.window.rootViewController = navigation;
    [self.window makeKeyAndVisible];

    VLVLog(@"Velvet %@ launched (%@).",
           [[NSBundle mainBundle] infoDictionary][@"CFBundleShortVersionString"],
#if TARGET_OS_SIMULATOR
           @"simulator"
#else
           VLVIsRootless() ? @"rootless" : @"rootful"
#endif
    );

    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application
{
    [[VLVState shared] save];
}

- (void)applicationWillTerminate:(UIApplication *)application
{
    [[VLVState shared] save];
}

@end
