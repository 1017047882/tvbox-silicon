// Yingxia P1 归一化媒体模型与 CMS 解析器
// 与 AssistServer 服务端共用同一套归一化数据形状：
//   classes / list(videos) / detail.play_groups
// 支持两种客户端直连（Tier 0）源类型：
//   type 0 = CMS XML（maccms 标准接口）
//   type 1 = CMS JSON（maccms 标准 JSON 接口）
// 其余类型（JS/JAR/Python/Node）属 Tier 1，需辅助服务端，本版不做直连。

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - 归一化模型

/// 源定义：一个站点/仓库
@interface YGSource : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSInteger type;   ///< 0=XML / 1=JSON（Tier 0 直连）；3=spider（有内置端口时走 QuickJS）
@property (nonatomic, copy) NSString *api;      ///< CMS 基础 API 地址 / spider 类名（如 csp_AppRJ）
@property (nonatomic, copy) NSString *ext;      ///< 站点扩展参数（字符串原样；对象经 JSON 序列化）
@property (nonatomic, copy) NSString *icon;     ///< 站点图标 URL（订阅 sites[].icon；空则显示名称首字符占位）
@end

/// 分类
@interface YGCategory : NSObject
@property (nonatomic, copy) NSString *typeId;
@property (nonatomic, copy) NSString *name;
@end

/// 视频条目（列表行）
@interface YGVideoItem : NSObject
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *pic;
@property (nonatomic, copy) NSString *remark;
@end

/// 播放分组：一个播放来源（如 ffm3u8）下的一组剧集
@interface YGPlayGroup : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSArray<NSArray<NSString *> *> *episodes; ///< 每集 @[名称, 播放地址]
@end

/// 视频详情：含播放分组
@interface YGVideoDetail : NSObject
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *pic;
@property (nonatomic, copy) NSString *remark;
@property (nonatomic, copy) NSString *summary;
@property (nonatomic, copy) NSString *actor;
@property (nonatomic, copy) NSString *director;
@property (nonatomic, copy) NSString *year;
@property (nonatomic, strong) NSArray<YGPlayGroup *> *playGroups;
@end

/// 列表结果（首页 / 分类 / 搜索共用）
@interface YGListResult : NSObject
@property (nonatomic, strong) NSArray<YGCategory *> *classes;
@property (nonatomic, strong) NSArray<YGVideoItem *> *videos;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) NSInteger pageCount;
@end

/// 轻量引用条目（收藏 / 观看历史共用）
/// 持有源快照（api/type），源列表刷新或删除后仍可重建直连客户端
@interface YGRefItem : NSObject
@property (nonatomic, copy) NSString *sourceKey;
@property (nonatomic, copy) NSString *sourceName;
@property (nonatomic, copy) NSString *api;
@property (nonatomic, assign) NSInteger type;
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, copy) NSString *name;     ///< 视频名
@property (nonatomic, copy) NSString *detail;   ///< 集名（历史用）
@property (nonatomic, copy) NSString *url;      ///< 播放地址（历史用；type 3 记解析后真实地址，type 4 记分 P 地址供续播重解析）
@property (nonatomic, copy) NSString *pic;      ///< 海报 URL（收藏/历史卡片显示）
@property (nonatomic, copy) NSString *flag;     ///< 播放线路名（type 3 备用，地址失效时可重 resolve）
@property (nonatomic, assign) NSTimeInterval position; ///< 观看进度秒数（仅历史；续播 seek 用）
@property (nonatomic, strong) NSDate *updatedAt;
@end

#pragma mark - 解析器

/// CMS 解析器：JSON(type 1) 与 XML(type 0) → 归一化模型
@interface YGCmsParser : NSObject
+ (nullable YGListResult *)parseListFromJSONData:(NSData *)data error:(NSError **)error;
+ (nullable YGListResult *)parseListFromXMLData:(NSData *)data error:(NSError **)error;
+ (nullable YGVideoDetail *)parseDetailFromJSONData:(NSData *)data error:(NSError **)error;
+ (nullable YGVideoDetail *)parseDetailFromXMLData:(NSData *)data error:(NSError **)error;
@end

#pragma mark - 错误约定

FOUNDATION_EXPORT NSString * const YGErrorDomain;

typedef NS_ENUM(NSInteger, YGErrorCode) {
    YGErrorCodeParse       = 1,  ///< 上游返回内容无法解析
    YGErrorCodeNetwork     = 2,  ///< 网络请求失败（超时/断连）
    YGErrorCodeUpstream    = 3,  ///< 上游 HTTP 状态非 2xx
    YGErrorCodeUnsupported = 4,  ///< 源类型不支持直连（Tier 1）
};

/// 构造带可读信息的 NSError（domain 固定为 YGErrorDomain）
NSError *YGError(YGErrorCode code, NSString *message);

NS_ASSUME_NONNULL_END
