// CMS 直连客户端（Tier 0）
// 设计要点：
//   - 不依赖辅助服务端：客户端直接访问源 API，服务器关闭时全部功能可用
//   - type 0 (XML) / type 1 (JSON) 各走同一套参数约定 ac=videolist/class + t/pg/ids/wd
//   - 回调统一派发主线程，供 UI 直接使用
//   - 15s 请求超时；错误映射到 YGErrorDomain（network / upstream / parse）

#import <Foundation/Foundation.h>
#import "YGModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^YGListHandler)(YGListResult * _Nullable result, NSError * _Nullable error);
typedef void (^YGDetailHandler)(YGVideoDetail * _Nullable detail, NSError * _Nullable error);

@interface YGCmsClient : NSObject

/// 当前源（只读，供收藏/历史记录源快照）
@property (nonatomic, strong, readonly) YGSource *source;

/// 指定源初始化（type 0/1 才支持直连）
- (instancetype)initWithSource:(YGSource *)source NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// 首页：ac=videolist 取分类 + 列表；分类缺失时自动补一次 ac=class
- (void)fetchHome:(YGListHandler)handler;

/// 分类列表：ac=videolist&t=<typeId>&pg=<page>
- (void)fetchCategory:(NSString *)typeId page:(NSInteger)page handler:(YGListHandler)handler;

/// 搜索：ac=videolist&wd=<keyword>
- (void)search:(NSString *)keyword handler:(YGListHandler)handler;

/// 详情：ac=videolist&ids=<itemId>（取 vod_play_from / vod_play_url 拆播放分组）
- (void)fetchDetail:(NSString *)itemId handler:(YGDetailHandler)handler;

@end

NS_ASSUME_NONNULL_END
