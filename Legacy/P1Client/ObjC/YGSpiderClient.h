// Spider 源客户端（批次 11b-2）：type 3 站点经 LiteSites 内置端口 → 归一化模型适配层。
// 接口与 YGCmsClient 同形，UI 层按源 type 选择客户端即可。
//   home     = __tvbox.call({})               → {class:[{type_id,type_name}], ...}
//   category = __tvbox.call({t, pg})          → {list:[{vod_id,vod_name,vod_pic,vod_remarks}]}
//   search   = __tvbox.call({wd, pg})         → 同 category
//   detail   = __tvbox.call({ids})            → {list:[{vod_play_from, vod_play_url, ...}]}
//   play     = __tvbox.call({flag, play})     → {url, parse, header?}（parse=1 的嗅探播放属 P2）
// 会话经 YGScriptSpiderManager 复用；请求在后台队列执行，回调统一派发主线程。
#import <Foundation/Foundation.h>
#import "YGModels.h"
#import "YGMediaClient.h"

NS_ASSUME_NONNULL_BEGIN

/// 播放解析结果：url = 可直接交给播放器的地址；needsParse = parse=1（本版不支持，提示回退）
typedef void (^YGPlayHandler)(NSString * _Nullable url, BOOL needsParse, NSDictionary * _Nullable headers, NSError * _Nullable error);

@interface YGSpiderClient : NSObject <YGMediaClient>

/// 当前源（只读，供收藏/历史记录源快照）
@property (nonatomic, strong, readonly) YGSource *source;

/// 指定源初始化（type 3 且有内置端口才可用）
- (instancetype)initWithSource:(YGSource *)source NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// 首页：返回分类列表（videos 为空）
- (void)fetchHome:(YGListHandler)handler;

/// 分类列表：{t: typeId, pg: page}
- (void)fetchCategory:(NSString *)typeId page:(NSInteger)page handler:(YGListHandler)handler;

/// 搜索：{wd: keyword, pg: 1}
- (void)search:(NSString *)keyword handler:(YGListHandler)handler;

/// 详情：{ids: itemId} → vod_play_from/vod_play_url 拆播放分组
- (void)fetchDetail:(NSString *)itemId handler:(YGDetailHandler)handler;

/// 播放解析：{flag, play} → url（parse=1 返回 needsParse=YES 且 url 为空）
+ (void)resolvePlayForSource:(YGSource *)source
                        flag:(NSString *)flag
                        play:(NSString *)play
                     handler:(YGPlayHandler)handler;

/// 端口是否可用（csp_ 类名 + index.json 启用 + ext 非脚本）
+ (BOOL)supportsSource:(YGSource *)source;

@end

NS_ASSUME_NONNULL_END
