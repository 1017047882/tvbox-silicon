// 源管理页 / 分类浏览页 / 视频列表页 公共接口
#import <UIKit/UIKit.h>
#import "YGModels.h"
#import "YGMediaClient.h"

NS_ASSUME_NONNULL_BEGIN

/// 源管理页：列出/添加/删除源，支持 TVBox 订阅 JSON 直连导入
@interface YGSourceViewController : UITableViewController
@end

/// 分类浏览页：展示某源的全部分类
@interface YGBrowseViewController : UITableViewController
- (instancetype)initWithSource:(YGSource *)source NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

/// 视频列表页：分类列表或搜索结果（分页；上游 DiscoverBrowse 网格版式：深色 2:3 海报卡）
@interface YGVideoListViewController : UICollectionViewController
- (instancetype)initWithClient:(id<YGMediaClient>)client
                         title:(nullable NSString *)title
                      category:(nullable NSString *)typeId
                        search:(nullable NSString *)keyword NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
