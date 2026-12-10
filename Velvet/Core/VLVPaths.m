#import "VLVPaths.h"
#include <TargetConditionals.h>

static NSString *VLVApplicationSupportRoot(void)
{
    NSArray<NSString *> *paths =
        NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *base = paths.firstObject;
    if (base.length == 0) {
        base = NSTemporaryDirectory();
    }
    return [base stringByAppendingPathComponent:@"Velvet"];
}

BOOL VLVIsRootless(void)
{
#if TARGET_OS_SIMULATOR
    return NO;
#else
    static BOOL rootless;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        BOOL isDirectory = NO;
        rootless = [[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb" isDirectory:&isDirectory]
                    && isDirectory;
    });
    return rootless;
#endif
}

NSString *VLVJBROOT(void)
{
    return VLVIsRootless() ? @"/var/jb" : @"";
}

NSString *VLVJBPath(NSString *relativePath)
{
    NSString *prefix = VLVJBROOT();
    if (prefix.length == 0) {
        return [@"/" stringByAppendingPathComponent:relativePath];
    }
    return [prefix stringByAppendingPathComponent:relativePath];
}

NSString *VLVDataRoot(void)
{
    static NSString *root;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        root = VLVApplicationSupportRoot();
        VLVEnsureDirectory(root, NULL);
    });
    return root;
}

NSString *VLVImagesDirectory(void)
{
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        path = [VLVDataRoot() stringByAppendingPathComponent:@"Images"];
    });
    VLVEnsureDirectory(path, NULL);
    return path;
}

NSString *VLVRuntimesDirectory(void)
{
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        path = [VLVDataRoot() stringByAppendingPathComponent:@"Runtimes"];
    });
    VLVEnsureDirectory(path, NULL);
    return path;
}

NSString *VLVStateFile(void)
{
    return [VLVDataRoot() stringByAppendingPathComponent:@"state.json"];
}

NSString *VLVLogFile(void)
{
    return [[VLVDataRoot() stringByAppendingPathComponent:@"Logs"] stringByAppendingPathComponent:@"velvet.log"];
}

BOOL VLVEnsureDirectory(NSString *path, NSError *_Nullable *_Nullable error)
{
    if (path.length == 0) {
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if ([fm fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory) {
        return YES;
    }
    return [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:error];
}

unsigned long long VLVSizeOfItem(NSString *path)
{
    if (path.length == 0) {
        return 0;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDirectory]) {
        return 0;
    }
    if (!isDirectory) {
        NSDictionary *attributes = [fm attributesOfItemAtPath:path error:NULL];
        return attributes.fileSize;
    }

    unsigned long long total = 0;
    NSDirectoryEnumerator<NSString *> *enumerator = [fm enumeratorAtPath:path];
    for (NSString *relative in enumerator) {
        NSDictionary *attributes = [fm attributesOfItemAtPath:[path stringByAppendingPathComponent:relative]
                                                       error:NULL];
        if (attributes.fileType == NSFileTypeRegular) {
            total += attributes.fileSize;
        }
    }
    return total;
}

NSString *VLVFormatBytes(unsigned long long bytes)
{
    static NSByteCountFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSByteCountFormatter alloc] init];
        formatter.countStyle = NSByteCountFormatterCountStyleFile;
        formatter.allowedUnits = NSByteCountFormatterUseAll;
    });
    if (bytes == 0) {
        return @"0 bytes";
    }
    return [formatter stringFromByteCount:(long long)bytes];
}

BOOL VLVRemoveItem(NSString *path, NSError *_Nullable *_Nullable error)
{
    if (path.length == 0) {
        return YES;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) {
        return YES;
    }
    return [fm removeItemAtPath:path error:error];
}

NSString *VLVFindBooterTool(void)
{
#if TARGET_OS_SIMULATOR
    return nil;
#else
    NSArray<NSString *> *candidates = @[
        VLVJBPath(@"usr/bin/sim26booter"),
        VLVJBPath(@"usr/local/bin/sim26booter"),
        @"/usr/bin/sim26booter",
    ];
    for (NSString *candidate in candidates) {
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:candidate]) {
            return candidate;
        }
    }
    return nil;
#endif
}
