// 本地回环媒体代理（批次 11c-2）：AVPlayer 无法携带自定义 HTTP 头，B 站等 CDN 校验
// Referer/UA → 403。本代理在 127.0.0.1 起 HTTP 服务，把「带鉴权头的拉流」翻译为
// AVPlayer 可直接消费的本地明文 URL（上游同思路）。
// 设计（见 Docs 决策记录）：
//   - 无状态自包含 URL：目标地址与所需头经 base64url 编码 + HMAC-SHA256 签名放 query，
//     AVPlayer 重试/seek 重复请求同一 URL 不依赖会话表；密钥进程内随机，外部不可伪造
//   - Range 透传：AVPlayer 的 seek 全靠 Range，回写 206 + Content-Range/Content-Length/
//     Content-Type/Accept-Ranges 逐字节保真
//   - 64KB 固定缓冲纯直通不落盘（1GB 设备内存红线）；并发上限 8 连接
//   - 只绑 127.0.0.1 随机端口，进程级单例常驻（播放中关闭会断流）
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface YGMediaProxy : NSObject

+ (instancetype)shared;

/// 代理服务基址（http://127.0.0.1:<port>）；首次调用启动监听（幂等）
- (NSString *)baseURL;

/// 为目标 URL 生成代理地址；headers 为转发该目标所需的自定义头（Referer/UA/Cookie 等）。
/// 生成失败（无法启动服务/URL 非法）返回 nil 并带 error。
- (nullable NSString *)proxyURLFor:(NSString *)targetURL
                           headers:(nullable NSDictionary<NSString *, NSString *> *)headers
                             error:(NSError **)error;

/// 供冒烟测试注入端口外的固定端口（仅测试用；生产路径用随机端口）
- (BOOL)startOnPort:(NSUInteger)port error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
