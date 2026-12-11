// 本地存储：源列表与设置持久化 + TVBox 订阅 JSON 直连导入（Tier 0）。
// 持久化到 Documents/yingxia-config.json（JSON 文件，便于用户检查与备份）。
// 服务端地址为可选配置：Tier 0 直连不依赖它，仅在需要辅助服务端功能时使用。

#import <Foundation/Foundation.h>
#import "YGModels.h"

@class YGLiveSource;
@class YGLiveChannel;

NS_ASSUME_NONNULL_BEGIN

/// 收藏/历史条目
@class YGRefItem;

@interface YGStore : NSObject

/// 进程级单例
+ (instancetype)sharedStore;

/// 已保存的源（含 Tier 1 类型，仅登记不可直连）
@property (nonatomic, strong) NSMutableArray<YGSource *> *sources;

/// 直播源列表（M3U/TXT 文本地址，客户端直连解析）
@property (nonatomic, strong) NSMutableArray<YGLiveSource *> *lives;

/// 常用直播频道（频道页置顶展示）
@property (nonatomic, strong) NSMutableArray<YGLiveChannel *> *liveFavs;

/// 收藏（视频引用，含源快照）
@property (nonatomic, strong) NSMutableArray<YGRefItem *> *favorites;

/// 观看历史（最新在前，上限 kHistoryLimit 条）
@property (nonatomic, strong) NSMutableArray<YGRefItem *> *history;

FOUNDATION_EXPORT const NSUInteger kYGHistoryLimit;

/// 是否已收藏（按源 key + itemId 判定）
- (BOOL)isFavoritedSourceKey:(NSString *)sourceKey itemId:(NSString *)itemId;

/// 收藏/取消收藏（返回收藏后的状态）；pic 供卡片显示海报
- (BOOL)toggleFavoriteForSourceKey:(NSString *)sourceKey
                        sourceName:(NSString *)sourceName
                               api:(NSString *)api
                              type:(NSInteger)type
                            itemId:(NSString *)itemId
                              name:(NSString *)name
                               pic:(nullable NSString *)pic;

/// 追加观看历史（按 itemId 去重，最新在前，超限裁剪）；flag = 播放线路名（type 3 备用）
- (void)addHistoryForSourceKey:(NSString *)sourceKey
                    sourceName:(NSString *)sourceName
                           api:(NSString *)api
                          type:(NSInteger)type
                        itemId:(NSString *)itemId
                          name:(NSString *)name
                          flag:(NSString *)flag
                       episode:(NSString *)episode
                           url:(NSString *)url
                           pic:(nullable NSString *)pic;

/// 查找观看历史（详情页「上次播放」续播用）；无则返回 nil
- (nullable YGRefItem *)historyForSourceKey:(NSString *)sourceKey itemId:(NSString *)itemId;

/// 播放器周期性回写观看进度（秒）；仅同集写入（换集后进度从零计）
- (void)updateHistoryPositionForSourceKey:(NSString *)sourceKey
                                   itemId:(NSString *)itemId
                                  episode:(NSString *)episode
                                 position:(NSTimeInterval)position;

/// 按源 key 取 ext 参数（收藏/历史重建 type 3 客户端用）；找不到返回空串
- (NSString *)extForSourceKey:(NSString *)sourceKey;

/// 频道是否已加入常用（按频道名 + 主地址判定）
- (BOOL)isLiveFavoritedChannel:(YGLiveChannel *)channel;

/// 加入/移出常用（返回操作后的状态：YES=已加入）
- (BOOL)toggleLiveFavorite:(YGLiveChannel *)channel;

/// 辅助服务端地址（可选，如 http://192.168.1.10:8787）
@property (nonatomic, copy, nullable) NSString *serverBaseURL;

/// 首次访问时从磁盘加载
- (void)loadIfNeeded;

/// 写回磁盘
- (void)save;

/// TVBox 订阅 JSON 导入（{"sites":[{"key","name","type","api"}]} 或直接站点数组）。
/// 同时导入 config["lives"] 直播源；directCount 非空时带回 type 0/1（可直连）源数量。
- (NSInteger)importConfigData:(NSData *)data
                  directCount:(nullable NSInteger *)directCount
                        error:(NSError **)error;

/// 订阅导入产生的直播源数量（importConfigData 内更新，供 UI 提示读取）
@property (nonatomic, assign) NSInteger lastImportedLives;

@end

NS_ASSUME_NONNULL_END
