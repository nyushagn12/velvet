#import <UIKit/UIKit.h>
#import <signal.h>
#import "VLVAppDelegate.h"
#import "VLVLog.h"

int main(int argc, char *argv[])
{
    @autoreleasepool {
        // Writing to a socket whose peer has gone away must never kill the app.
        signal(SIGPIPE, SIG_IGN);
        VLVLogInstallCrashLogger();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([VLVAppDelegate class]));
    }
}
