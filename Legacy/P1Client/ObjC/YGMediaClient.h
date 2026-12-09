// 媒体客户端统一接口（批次 11b-2）：CMS 直连（type 0/1）与脚本端口（type 3）共用同形接口，
// UI 层经工厂按源类型取实现，无需感知差异。
#import <Foundation/Foundation.h>
#import "YGModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^YGListHandler)(YGListResult * _Nullable result, NSError * _Nullable error);
typedef void (^YGDetailHandler)(YGVideoDetail * _Nullable detail, NSError * _Nullable error);

@protocol YGMediaClient <NSObject>

/// 当前源（只读快照）
@property (nonatomic, strong, readonly) YGSource *source;

- (void)fetchHome:(YGListHandler)handler;
- (void)fetchCategory:(NSString *)typeId page:(NSInteger)page handler:(YGListHandler)handler;
- (void)search:(NSString *)keyword handler:(YGListHandler)handler;
- (void)fetchDetail:(NSString *)itemId handler:(YGDetailHandler)handler;

@end

/// 按源类型构造客户端：type 0/1 → CMS 直连；type 3 且有内置端口 → 脚本端口；
/// 其余返回 nil（Tier 1 源待辅助服务端）。
id<YGMediaClient> _Nullable YGClientForSource(YGSource *source);

NS_ASSUME_NONNULL_END
