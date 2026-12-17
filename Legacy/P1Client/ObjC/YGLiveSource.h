// 直播源（Tier 0）：客户端直接解析 M3U / TXT 两种格式并播放。
//   M3U: #EXTM3U 开头；#EXTINF:-1 tvg-logo="" group-title="分类",频道名 换行 URL；
//        #EXTGRP:分组 名可出现在 URL 前（无 group-title 时使用）
//   TXT: 「分类,#genre#」行声明分组；其后「频道名,URL」为该组频道，
//        URL 可多源以 # 分隔（如 url1#url2，依次容错）
// 设计：1GB 设备内存约束 → 全文按行流式解析，不建 DOM；播放用系统 AVPlayer 硬解。

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 直播频道
@interface YGLiveChannel : NSObject
@property (nonatomic, copy) NSString *name;
/// 同一频道的多个候选地址（主源在前，播放失败可换源）
@property (nonatomic, strong) NSArray<NSString *> *urls;
/// EPG 匹配用（13c）：M3U 的 tvg-id / tvg-name，缺省时用频道名匹配
@property (nonatomic, copy, nullable) NSString *tvgId;
@property (nonatomic, copy, nullable) NSString *tvgName;
@end

/// 直播分组（如「央视频道」「卫视频道」）
@interface YGLiveGroup : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableArray<YGLiveChannel *> *channels;
@end

/// 直播源定义
@interface YGLiveSource : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *url;
/// EPG 地址（13c）：M3U 的 x-tvg-url 或 TVBox 订阅的 epg 字段；多个用逗号分隔
@property (nonatomic, copy, nullable) NSString *epg;
@end

/// 直播源文本解析器（M3U / TXT 自动识别）
@interface YGLiveParser : NSObject
/// 返回解析出的全部分组；格式无法识别或无频道时返回空数组
+ (NSArray<YGLiveGroup *> *)parseGroupsFromText:(NSString *)text;
/// 粗判文本格式（用于错误提示）：yes = M3U，no = TXT，nil = 无法识别
+ (NSNumber * _Nullable)looksLikeM3U:(NSString *)text;
/// 从 M3U 文本抓 x-tvg-url 地址（13c）；无则返回 nil。多个逗号分隔原样返回
+ (NSString * _Nullable)parseEPGURLFromText:(NSString *)text;
@end

NS_ASSUME_NONNULL_END
