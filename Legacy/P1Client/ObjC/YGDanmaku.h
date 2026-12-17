// 弹幕引擎（批次 14a 最小可用版，默认关闭）
// 数据：B 站 list.so XML（oid=cid，raw deflate）；渲染：CADisplayLink 30fps 平移 UILabel，
// 同屏上限 24 条、8 车道，超限丢弃；暂停时 displayLink 挂起，seek 跳变清屏重定位。
// 1GB 设备红线：不用图层阴影/模糊，label 用完即移除，解析上限 8MB。

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YGDanmakuEngine : NSObject

/// 初始化：hostView 为弹幕宿主（播放器 contentOverlayView 或 view）
- (instancetype)initWithHostView:(UIView *)hostView;

/// 弹幕来源标记 "<aid>_<cid>"；赋值即触发重置 + 后台拉取（失败静默，弹幕不可用不影响播放）
@property (nonatomic, copy, nullable) NSString *danmakuMark;

/// 暂停态：挂起 displayLink（跟随播放器播放/暂停）
@property (nonatomic, assign) BOOL paused;

/// 每秒由播放器周期观察调用：按当前秒 spawn 到点弹幕
- (void)tickAtTime:(double)seconds;

/// 停止渲染并清屏（离开播放器时调用）
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
