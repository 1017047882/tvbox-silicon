// 全局搜索（批次 13）：跨所有可用源并发搜索关键词，聚合结果按来源分组展示。
// 复用 YGMediaClient.search: 统一接口（CMS/脚本/B 站均已实现），不新增解析逻辑。
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YGGlobalSearchViewController : UIViewController
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
