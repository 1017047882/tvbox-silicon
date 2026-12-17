#import "YGSniffer.h"

#pragma mark - 网络层捕获协议

// 嗅探状态（全局静态：协议类无法挂对象参数）
static BOOL kSniffActive = NO;
static NSString *kSniffPage = nil;
static void (^kSniffDone)(NSString *playURL, NSError *error) = nil;
static NSTimer *kSniffTimer = nil;
static UIWebView *kSniffWebView = nil;

@interface YGSniffURLProtocol : NSURLProtocol
@end

// 前置声明：协议 startLoading 需要（ObjC 方法须先声明后调用）
@interface YGSniffer (Capture)
+ (void)capturedURL:(NSString *)url;
@end

@implementation YGSniffURLProtocol

/// 仅嗅探激活期间拦截视频特征请求；其余请求全部放行（不影响 app 其余网络）
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if (!kSniffActive) return NO;
    // 关键豁免：协议是全局注册的，默认会话的所有请求都会过这里。
    // 本地回环代理的上游转发（B 站/嗅探直链的 CDN 拉流）必须放行，
    // 否则嗅探窗口内会把正在播放的流当成候选地址取消掉（"操作停止"/加载失败）。
    if ([NSURLProtocol propertyForKey:@"YGMediaProxyRequest" inRequest:request]) return NO;
    NSString *host = request.URL.host.lowercaseString;
    if ([host isEqualToString:@"127.0.0.1"] || [host isEqualToString:@"localhost"]) return NO;
    // AVPlayer 直连（CMS 直链不经代理）：UA 带 AVFoundation/CoreMedia，同样放行
    NSString *ua = [[request valueForHTTPHeaderField:@"User-Agent"] lowercaseString];
    if ([ua containsString:@"avfoundation"] || [ua containsString:@"coremedia"]) return NO;
    NSString *s = request.URL.absoluteString;
    if (s.length == 0) return NO;
    s = s.lowercaseString;
    // 页面自身不报（导航请求）
    if (kSniffPage != nil && [s isEqualToString:kSniffPage.lowercaseString]) return NO;
    // 只认 AVPlayer 可播容器：m3u8 / mp4（flv/mkv/ts 排除——AVPlayer 不支持或只是分片）
    if ([s containsString:@".m3u8"] || [s containsString:@"/m3u8"] || [s containsString:@"type=m3u8"] ||
        [s containsString:@".mp4"] || [s containsString:@"/mp4"]) {
        return YES;
    }
    return NO;
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    NSString *url = self.request.URL.absoluteString;
    dispatch_async(dispatch_get_main_queue(), ^{
        [YGSniffer capturedURL:url];
    });
    // 捕获即中止：不需要真把视频流喂给网页
    [self.client URLProtocol:self
        didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil]];
}

- (void)stopLoading { }

@end

#pragma mark - 嗅探器

@implementation YGSniffer

/// 首次使用时注册协议（幂等）；全局池影响 UIWebView 与 sharedSession，靠 kSniffActive 门禁
+ (void)initialize {
    if (self == [YGSniffer class]) {
        [NSURLProtocol registerClass:[YGSniffURLProtocol class]];
    }
}

/// 捕获到候选直链 → 收尾
+ (void)capturedURL:(NSString *)url {
    if (!kSniffActive || url.length == 0) return;
    [YGSniffer finishWithURL:url error:nil];
}

+ (void)finishWithURL:(NSString *)url error:(NSError *)error {
    if (!kSniffActive) return;
    kSniffActive = NO;
    void (^done)(NSString *, NSError *) = kSniffDone;
    kSniffDone = nil;
    [kSniffTimer invalidate];
    kSniffTimer = nil;
    kSniffPage = nil;
    if (kSniffWebView != nil) {
        [kSniffWebView stopLoading];
        [kSniffWebView removeFromSuperview];
        kSniffWebView = nil;
    }
    if (done != nil) done(url, error);
}

+ (void)sniffPageURL:(NSString *)pageURL
              timeout:(NSTimeInterval)timeout
           completion:(void (^)(NSString *playURL, NSError *error))done {
    if (done == nil) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        // 重复嗅探：先按取消收尾上一次
        if (kSniffActive) {
            [YGSniffer finishWithURL:nil
                error:[NSError errorWithDomain:@"YGSniffer" code:-1 userInfo:@{ NSLocalizedDescriptionKey: @"嗅探被新的请求取消" }]];
        }
        NSURL *u = [NSURL URLWithString:pageURL ?: @""];
        if (u == nil || u.host.length == 0) {
            done(nil, [NSError errorWithDomain:@"YGSniffer" code:-2
                userInfo:@{ NSLocalizedDescriptionKey: @"网页地址无效" }]);
            return;
        }
        kSniffActive = YES;
        kSniffPage = pageURL;
        kSniffDone = done;

        // 隐藏 1×1 webview：真实加载页面，视频请求经协议捕获
        kSniffWebView = [[UIWebView alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
        kSniffWebView.mediaPlaybackRequiresUserAction = NO; // 允许自动播放触发视频请求
        UIView *host = [UIApplication sharedApplication].keyWindow;
        if (host == nil) host = [UIApplication sharedApplication].windows.firstObject;
        [host addSubview:kSniffWebView];
        [kSniffWebView loadRequest:[NSURLRequest requestWithURL:u]];

        kSniffTimer = [NSTimer scheduledTimerWithTimeInterval:timeout > 1.0 ? timeout : 15.0
            target:[YGSniffer class]
            selector:@selector(sniffTimedOut)
            userInfo:nil repeats:NO];
    });
}

/// 播放器创建/切集时主动收尾：哪怕嗅探尚未捕获/未超时，也要先撤销全局拦截
+ (void)cancelActiveSniff {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!kSniffActive) return;
        [YGSniffer finishWithURL:nil
            error:[NSError errorWithDomain:@"YGSniffer" code:-4
                userInfo:@{ NSLocalizedDescriptionKey: @"嗅探已被播放操作取消" }]];
    });
}

/// 超时：页面未触发任何视频请求（JS 动态加载过深 / 反爬）
+ (void)sniffTimedOut {
    [YGSniffer finishWithURL:nil
        error:[NSError errorWithDomain:@"YGSniffer" code:-3
            userInfo:@{ NSLocalizedDescriptionKey: @"嗅探超时：页面未触发视频请求（可能需要浏览器手动播放）" }]];
}

@end
