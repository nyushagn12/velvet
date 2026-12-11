#import <UIKit/UIKit.h>
#import "VLVAppDelegate.h"
#import "VLVLog.h"

int main(int argc, char *argv[])
{
    @autoreleasepool {
        VLVLogInstallCrashLogger();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([VLVAppDelegate class]));
    }
}
