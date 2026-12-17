// 嗅探播放（批次 12l）：parse=1 线路返回的是网页地址而非直链，
// 加载网页并在网络层捕获真实视频地址。
// 实现：iOS 10 的 UIWebView 请求走 NSURLProtocol 管线（WKWebView 在 iOS 11 前没有
// 公开拦截 API），注册自定义协议监听 .m3u8/.mp4 请求，捕获即收尾。
// 只认 AVPlayer 可播容器（m3u8/mp4）；flv/mkv/ts 排除。捕获后中止该请求（页面烂掉无所谓）。

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YGSniffer : NSObject

/// 加载网页并捕获真实视频直链；主线程回调（playURL nil 且 error 非 nil = 失败）
+ (void)sniffPageURL:(NSString *)pageURL
              timeout:(NSTimeInterval)timeout
           completion:(void (^)(NSString *playURL, NSError *error))done;

/// 立即关闭协议拦截（播放器创建/切集时调用）。
/// 全局 NSURLProtocol 在嗅探窗口内会影响所有 .mp4/.m3u8 请求，
/// 必须在真正开始播放前收尾，避免取消掉播放器自己的拉流。
+ (void)cancelActiveSniff;

@end

NS_ASSUME_NONNULL_END
