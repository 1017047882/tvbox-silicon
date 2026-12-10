// 详情页公共接口：暗色海报头 + 信息 + 选集网格（上游 DiscoverDetailView 风格），点剧集进 AVPlayer 播放
#import <UIKit/UIKit.h>
#import "YGMediaClient.h"

NS_ASSUME_NONNULL_BEGIN

@interface YGDetailViewController : UIViewController
- (instancetype)initWithClient:(id<YGMediaClient>)client
                        itemId:(NSString *)itemId
                         title:(nullable NSString *)title NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
