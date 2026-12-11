#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Explains where a `.simruntime` comes from and offers the two ways to get one
/// into Velvet: import a file, or download a direct link.
@interface VLVSourceHelpViewController : UIViewController

@property (nonatomic, copy, nullable) void (^onImport)(void);
@property (nonatomic, copy, nullable) void (^onDownloadURL)(NSString *url);

/// Prefills the "Download from URL" field.
@property (nonatomic, copy, nullable) NSString *suggestedURL;

@end

NS_ASSUME_NONNULL_END
