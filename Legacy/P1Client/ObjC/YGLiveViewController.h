// 直播源页公共接口：M3U/TXT 直连解析与播放
#import <UIKit/UIKit.h>

@class YGLiveSource;

NS_ASSUME_NONNULL_BEGIN

/// 直播源页：列出/添加/删除直播源
@interface YGLiveViewController : UITableViewController
@end

/// 频道页：分组 section + 频道行，点频道播放，长按换源
@interface YGLiveChannelsController : UITableViewController
- (instancetype)initWithLiveSource:(YGLiveSource *)source NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
