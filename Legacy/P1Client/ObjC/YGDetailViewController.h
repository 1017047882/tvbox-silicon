// 详情页公共接口：信息 + 播放分组（每个来源一组剧集），点剧集进 AVPlayer 播放
#import <UIKit/UIKit.h>
#import "YGMediaClient.h"

NS_ASSUME_NONNULL_BEGIN

@interface YGDetailViewController : UITableViewController
- (instancetype)initWithClient:(id<YGMediaClient>)client
                        itemId:(NSString *)itemId
                         title:(nullable NSString *)title NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
