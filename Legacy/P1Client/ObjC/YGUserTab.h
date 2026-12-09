// 收藏页 / 观看历史页公共接口
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 收藏页：列出收藏的视频（按源快照重建详情）
@interface YGFavoritesViewController : UITableViewController
@end

/// 观看历史页：点行续播该集，左滑删除
@interface YGHistoryViewController : UITableViewController
@end

NS_ASSUME_NONNULL_END
