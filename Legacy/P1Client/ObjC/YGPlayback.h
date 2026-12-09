// 带倍速控制的播放器
// iOS 10 的 AVPlayerViewController 没有原生倍速 UI：子类化后在导航栏加倍速按钮，
// 倍速通过 AVPlayer.rate 实现；音频变调算法设为 timeDomain（变速不变调，iOS 10+）。
// 注意：系统控制栏暂停后恢复播放会把速率重置为 1.0，这里用 KVO 自动重挂倍速。
// 倍速档位：1.0 / 1.25 / 1.5 / 2.0 / 0.5 / 0.75，选择持久化到 NSUserDefaults。

#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YGPlayerViewController : AVPlayerViewController

/// 创建已配置的播放器实例（含变调算法与倍速按钮），由调用方 push 到导航栈
- (instancetype)initWithURLString:(nullable NSString *)urlString title:(nullable NSString *)title;

@end

NS_ASSUME_NONNULL_END
