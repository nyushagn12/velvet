#import <Foundation/Foundation.h>

@class VLVSimulatorTarget;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const VLVDownloadErrorDomain;

typedef void (^VLVDownloadProgressHandler)(double fraction, long long received, long long expected);
typedef void (^VLVDownloadCompletionHandler)(NSString *_Nullable payloadPath, NSError *_Nullable error);

/// One-at-a-time downloader. Streams straight to disk (URLSession download
/// tasks), keeps resume data between attempts and verifies the SHA-256 when
/// the catalog provides one.
@interface VLVDownloadManager : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly, getter=isDownloading) BOOL downloading;
@property (nonatomic, copy, readonly, nullable) NSString *activeTargetID;

/// Returns NO when there is no source URL, another download is running, or the
/// task could not be created. Handlers are always called on the main queue.
- (BOOL)startDownloadForTarget:(VLVSimulatorTarget *)target
                      progress:(nullable VLVDownloadProgressHandler)progress
                    completion:(VLVDownloadCompletionHandler)completion;

/// Same, but `sourceURL` overrides the catalog URL (a link the user pasted).
- (BOOL)startDownloadForTarget:(VLVSimulatorTarget *)target
                     sourceURL:(nullable NSString *)sourceURL
                      progress:(nullable VLVDownloadProgressHandler)progress
                    completion:(VLVDownloadCompletionHandler)completion;

/// Cancels the active download, preserving resume data.
- (void)cancel;

/// Copies an imported file into the payload directory and returns its path.
- (nullable NSString *)storeImportedFileAtURL:(NSURL *)url
                                    forTarget:(VLVSimulatorTarget *)target
                                        error:(NSError *_Nullable *_Nullable)error;

/// Existing payload file/directory for a target, regardless of state records.
- (nullable NSString *)existingPayloadPathForTarget:(VLVSimulatorTarget *)target;

@end

NS_ASSUME_NONNULL_END
