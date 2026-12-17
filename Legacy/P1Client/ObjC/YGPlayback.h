// 带倍速控制与剧集切换的播放器
// iOS 10 的 AVPlayerViewController 没有原生倍速 UI：子类化后在导航栏加倍速按钮，
// 倍速通过 AVPlayer.rate 实现；音频变调算法设为 timeDomain（变速不变调，iOS 10+）。
// 注意：系统控制栏暂停后恢复播放会把速率重置为 1.0，这里用 KVO 自动重挂倍速。
// 倍速档位：1.0 / 1.25 / 1.5 / 2.0 / 0.5 / 0.75，选择持久化到 NSUserDefaults。
// 剧集切换（批次 12i）：contentOverlayView 挂浮层（上一集/集数/下一集），
// 切集经 resolver 按源类型解析直链（CMS 直链 / spider resolvePlay / B 站 playurl）。

#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 剧集上下文：播放器内上一集/下一集切换所需的列表与解析闭包（由详情页构建）
@interface YGEpisodeContext : NSObject
@property (nonatomic, copy) NSArray<NSString *> *episodeNames;  ///< 集名（与 marks 一一对应）
@property (nonatomic, copy) NSArray<NSString *> *episodeMarks;  ///< 原始地址/标记（resolver 输入）
@property (nonatomic, assign) NSInteger currentIndex;           ///< 当前集索引（-1 = 未知）
/// 按标记解析可播直链；url 为 nil 且 error 非 nil 时为解析失败
@property (nonatomic, copy) void (^resolver)(NSString *mark, void (^)(NSString *playURL, NSError *error));
@end

@interface YGPlayerViewController : AVPlayerViewController

/// 创建已配置的播放器实例（含变调算法与倍速按钮），由调用方 push 到导航栈
- (instancetype)initWithURLString:(nullable NSString *)urlString title:(nullable NSString *)title;

/// 带剧集上下文：浮层支持上一集/下一集切集；onEpisodeChanged 供详情页记历史/刷新续播
- (instancetype)initWithURLString:(nullable NSString *)urlString
                            title:(nullable NSString *)title
                          context:(nullable YGEpisodeContext *)context;

/// 切集回调：episodeName 集名 / episodeMark 原始标记 / resolvedURL 解析后直链（仅切集时触发）
@property (nonatomic, copy, nullable) void (^onEpisodeChanged)(NSString *episodeName, NSString *episodeMark, NSString *resolvedURL);

/// 起播位置（秒）：>5 时 ReadyToPlay 后自动 seek（历史续播）
@property (nonatomic, assign) NSTimeInterval startPosition;
/// 观看进度回写（每 5 秒；详情页落历史；直播/切集新集自动从零计）
@property (nonatomic, copy, nullable) void (^onProgressChanged)(NSString *episodeName, double seconds);

/// 弹幕来源标记（B 站 "<aid>_<cid>"）；弹幕开关开启且本属性非空时自动拉取
@property (nonatomic, copy, nullable) NSString *danmakuMark;

#pragma mark - 播放偏好（设置页与播放器共用，NSUserDefaults 持久化）

/// 倍速档位（1.0 / 1.25 / 1.5 / 2.0 / 0.5 / 0.75）
+ (NSArray<NSNumber *> *)speedLevels;
/// 默认倍速；播放器内切换档位也会写回（下次进入播放器沿用）
+ (CGFloat)defaultSpeed;
+ (void)setDefaultSpeed:(CGFloat)speed;
/// 播放器手势开关（双击播放/暂停，滑动 seek/亮度/音量）；默认开
+ (BOOL)gesturesEnabled;
+ (void)setGesturesEnabled:(BOOL)enabled;
/// 历史续播开关（起播自动跳到上次进度）；默认开
+ (BOOL)resumeEnabled;
+ (void)setResumeEnabled:(BOOL)enabled;
/// 自绘播放控制条（播放/暂停 + 进度拖动 + 时间），默认开；关闭则仅用系统控制
+ (BOOL)controlBarEnabled;
+ (void)setControlBarEnabled:(BOOL)enabled;
/// 弹幕开关（实验功能，默认关；仅 B 站源生效，自绘渲染无上游弹幕库）
+ (BOOL)danmakuEnabled;
+ (void)setDanmakuEnabled:(BOOL)enabled;

@end

NS_ASSUME_NONNULL_END
