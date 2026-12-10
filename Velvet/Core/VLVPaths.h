#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// YES when running from the Dopamine/Palera1n rootless layout (/var/jb present).
FOUNDATION_EXPORT BOOL VLVIsRootless(void);

/// Jailbreak prefix used for binaries and tweak files. "/var/jb" rootless, "" rootful.
FOUNDATION_EXPORT NSString *VLVJBROOT(void);

/// Joins a path relative to the jailbreak prefix (e.g. @"usr/bin" -> /var/jb/usr/bin).
FOUNDATION_EXPORT NSString *VLVJBPath(NSString *relativePath);

/// Velvet's private data root. Created on demand, always inside the app container
/// so a 10 GB runtime never needs special permissions to write.
FOUNDATION_EXPORT NSString *VLVDataRoot(void);

/// Downloaded payloads, one file/directory per target.
FOUNDATION_EXPORT NSString *VLVImagesDirectory(void);

/// Runtimes produced by engines, one directory per target+engine pair.
FOUNDATION_EXPORT NSString *VLVRuntimesDirectory(void);

FOUNDATION_EXPORT NSString *VLVStateFile(void);
FOUNDATION_EXPORT NSString *VLVLogFile(void);

/// Creates a directory (including intermediates). Safe when it already exists.
FOUNDATION_EXPORT BOOL VLVEnsureDirectory(NSString *path, NSError *_Nullable *_Nullable error);

/// Recursive size of a file or directory in bytes, 0 when missing.
FOUNDATION_EXPORT unsigned long long VLVSizeOfItem(NSString *path);

/// Human readable byte count, e.g. "4.2 GB".
FOUNDATION_EXPORT NSString *VLVFormatBytes(unsigned long long bytes);

/// Removes a file or directory if present. Missing paths are not an error.
FOUNDATION_EXPORT BOOL VLVRemoveItem(NSString *path, NSError *_Nullable *_Nullable error);

/// Locates the Sim26Booter helper. nil when the companion package is not installed.
FOUNDATION_EXPORT NSString *_Nullable VLVFindBooterTool(void);

NS_ASSUME_NONNULL_END
