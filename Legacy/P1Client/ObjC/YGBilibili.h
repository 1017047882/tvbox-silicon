// Bilibili 原生适配（批次 11c）：上游 Bilibili.swift / BilibiliAPI.swift(BilibiliSigner) 的 ObjC 转写。
// 请求约定（与上游 ef0c2bc 对齐）：
//   - 媒体/图片请求必须带 Referer + 桌面 Safari UA（B 站 CDN 对 AVPlayer 默认 UA 与无 Referer 请求回 403）
//   - 匿名请求常被拒：先经 finger/spi 取 buvid 设备 cookie，与账号 cookie 拼接
//   - WBI 签名：nav 取 img_url/sub_url 拼 raw，按固定 mixinOrder 重排取前 32 字符作 mixinKey，
//     参数排序后 encodeURIComponent（去 !'()*）拼接，MD5(query + mixinKey) 为 w_rid
// 原生源（key=builtin.bilibili，type 4）：热门/搜索/详情分 P/播放直链（qn=32 platform=html5 的 durl mp4，
//   无需登录）。账号功能（登录/点赞/评论/字幕/心跳）属 P2，本版不做。
#import <Foundation/Foundation.h>
#import "YGMediaClient.h"

NS_ASSUME_NONNULL_BEGIN

/// B 站源在源列表中的固定 key（YGStore 自动补内置源）
FOUNDATION_EXPORT NSString * const YGBiliSiteKey;

/// 播放解析结果：url 为可直接交给播放器的地址（直链仍需 Referer/UA，由回环代理转写，批次 11c-2）
typedef void (^YGBiliPlayHandler)(NSString * _Nullable url, NSDictionary * _Nullable headers, NSError * _Nullable error);

#pragma mark - WBI 签名器（上游 BilibiliSigner 转写）

@interface YGBilibiliSigner : NSObject

+ (instancetype)shared;

/// 启动预热：后台提前获取 buvid + mixinKey（均已持久化，进 B 站源时免串行等待）
- (void)prewarm;

/// 账号 cookie + 设备 buvid（匿名请求无 buvid 常被拒）；内部串行队列保护，可重入
- (NSString *)cookieWithAccount:(NSString *)account;

/// 查询串加 wts 与 w_rid 签名。同步网络（拉 mixinKey 每小时一次）；须在后台线程调用。
- (nullable NSString *)signParameters:(NSDictionary<NSString *, NSString *> *)parameters
                               cookie:(NSString *)cookie
                                error:(NSError **)error;

/// 统一 JSON GET：mediaHeaders + Referer 收尾斜杠 + 可选 Cookie。同步；须在后台线程调用。
- (nullable NSDictionary *)jsonWithURLString:(NSString *)urlString
                                      cookie:(NSString *)cookie
                                       error:(NSError **)error;

@end

#pragma mark - Bilibili 原生源客户端（type 4）

/// B 站源客户端：热门/搜索/详情/播放直链。接口与 CMS/Spider 客户端同形。
/// itemId = bvid；episode 地址 = "<aid>_<cid>"（分 P）。
@interface YGBilibiliClient : NSObject <YGMediaClient>

- (instancetype)initWithSource:(YGSource *)source NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// 是否为 B 站内置源（api == YGBiliSiteKey）
+ (BOOL)supportsSource:(YGSource *)source;

/// 播放解析：分 P 地址 "<aid>_<cid>" → playurl 直链（qn=32 platform=html5 的 durl mp4）
+ (void)resolvePlayForSource:(YGSource *)source
                     address:(NSString *)address
                     handler:(YGBiliPlayHandler)handler;

@end

NS_ASSUME_NONNULL_END
