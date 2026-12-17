// 倍速播放器实现
#import "YGPlayback.h"
#import "YGSniffer.h"
#import "YGDanmaku.h"
#import <MediaPlayer/MediaPlayer.h> // MPVolumeView：iOS 禁止直接改系统音量，须经其 slider

static const CGFloat kYGSpeedLevels[6] = {1.0, 1.25, 1.5, 2.0, 0.5, 0.75};
static const NSInteger kYGSpeedCount = 6;
static NSString * const kYGSpeedDefaultsKey = @"yg.playback.speed";
static NSString * const kYGGesturesDefaultsKey = @"yg.playback.gestures";
static NSString * const kYGResumeDefaultsKey = @"yg.playback.resume";
static NSString * const kYGControlBarDefaultsKey = @"yg.playback.controlbar";
static NSString * const kYGDanmakuDefaultsKey = @"yg.playback.danmaku";

#pragma mark - 剧集上下文

@implementation YGEpisodeContext
@end

/// 手势模式（13b：Pan 起点分区决定）
typedef NS_ENUM(NSInteger, YGGestureMode) {
    YGGestureModeNone = 0,
    YGGestureModeSeek,
    YGGestureModeBrightness,
    YGGestureModeVolume,
};

@interface YGPlayerViewController () <UIGestureRecognizerDelegate>
@property (nonatomic, assign) CGFloat speed;
@property (nonatomic, assign) BOOL observing;     ///< player KVO（倍速重挂）
@property (nonatomic, assign) BOOL itemObserving; ///< item KVO（状态/失败）
@property (nonatomic, strong, nullable) AVPlayerItem *item;
@property (nonatomic, strong) UIActivityIndicatorView *spinner; ///< 缓冲指示
@property (nonatomic, strong) UILabel *errorLabel;               ///< 失败提示（黑屏可见）
@property (nonatomic, strong, nullable) YGEpisodeContext *context; ///< 剧集上下文（nil = 无切集）
@property (nonatomic, strong) UIView *episodeBar;      ///< 底部浮层（上一集/集数/下一集）
@property (nonatomic, strong) UIButton *prevButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) UILabel *episodeLabel;
@property (nonatomic, strong) UILabel *toastLabel;     ///< 切集失败轻提示（2.5s 自隐）
@property (nonatomic, strong, nullable) NSTimer *progressTimer; ///< 观看进度回写（5s 周期）
@property (nonatomic, assign) BOOL seekDone;           ///< 本 item 是否已执行续播 seek

// 13b 播放器手势
@property (nonatomic, strong) UILabel *gestureHint;    ///< 手势反馈浮层（seek 秒数/亮度/音量）
@property (nonatomic, strong) MPVolumeView *volumeView; ///< 隐藏的音量视图，取其 slider 改系统音量
@property (nonatomic, assign) YGGestureMode gestureMode;
@property (nonatomic, assign) CGPoint gestureStart;
@property (nonatomic, assign) NSTimeInterval seekStart;
@property (nonatomic, assign) CGFloat levelStart;      ///< 手势起始亮度或音量（0~1）

// 13f 自绘控制条（流畅优先：静态浮层 + 1Hz 刷新，无模糊/阴影/常驻动画）
@property (nonatomic, strong) UIView *controlBar;        ///< 底部控制条容器
@property (nonatomic, strong) UIButton *playPauseButton; ///< 播放/暂停
@property (nonatomic, strong) UISlider *timeSlider;      ///< 进度拖动（系统控件，最省）
@property (nonatomic, strong) UILabel *timeLabel;        ///< 当前/总时长
@property (nonatomic, strong, nullable) id timeObserver; ///< AVPlayer 周期观察 token（1Hz）
@property (nonatomic, assign) BOOL sliderDragging;       ///< 拖动中暂停回写
@property (nonatomic, strong, nullable) UITapGestureRecognizer *doubleTapRecognizer; ///< 供单击等待双击失败
@property (nonatomic, strong, nullable) UITapGestureRecognizer *barToggleTap;        ///< 单击显示/隐藏控制条

// 14a 弹幕（实验）与 14b 睡眠定时
@property (nonatomic, strong, nullable) YGDanmakuEngine *engine;    ///< 弹幕引擎（开关开且 mark 非空时创建）
@property (nonatomic, strong, nullable) NSTimer *sleepTimer;        ///< 睡眠定时
@property (nonatomic, assign) NSInteger sleepIndex;                 ///< 0 关 / 1 15m / 2 30m / 3 60m
@end

@implementation YGPlayerViewController

#pragma mark - 播放偏好

+ (NSArray<NSNumber *> *)speedLevels {
    NSMutableArray<NSNumber *> *levels = [NSMutableArray arrayWithCapacity:kYGSpeedCount];
    for (NSInteger i = 0; i < kYGSpeedCount; i++) {
        [levels addObject:@(kYGSpeedLevels[i])];
    }
    return levels;
}

+ (CGFloat)defaultSpeed {
    NSNumber *saved = [[NSUserDefaults standardUserDefaults] objectForKey:kYGSpeedDefaultsKey];
    return saved.doubleValue > 0 ? saved.doubleValue : 1.0;
}

+ (void)setDefaultSpeed:(CGFloat)speed {
    [[NSUserDefaults standardUserDefaults] setObject:@(speed) forKey:kYGSpeedDefaultsKey];
}

+ (BOOL)gesturesEnabled {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:kYGGesturesDefaultsKey];
    return value == nil ? YES : [value boolValue];
}

+ (void)setGesturesEnabled:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kYGGesturesDefaultsKey];
}

+ (BOOL)resumeEnabled {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:kYGResumeDefaultsKey];
    return value == nil ? YES : [value boolValue];
}

+ (void)setResumeEnabled:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kYGResumeDefaultsKey];
}

+ (BOOL)controlBarEnabled {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:kYGControlBarDefaultsKey];
    return value == nil ? YES : [value boolValue];
}

+ (void)setControlBarEnabled:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kYGControlBarDefaultsKey];
}

+ (BOOL)danmakuEnabled {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:kYGDanmakuDefaultsKey];
    return value == nil ? NO : [value boolValue]; // 实验功能默认关
}

+ (void)setDanmakuEnabled:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kYGDanmakuDefaultsKey];
}

- (instancetype)initWithURLString:(NSString *)urlString title:(NSString *)title {
    return [self initWithURLString:urlString title:title context:nil];
}

- (instancetype)initWithURLString:(NSString *)urlString
                            title:(NSString *)title
                          context:(YGEpisodeContext *)context {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        // 真正开始播放前撤销嗅探期的全局协议拦截，防止取消自身拉流
        [YGSniffer cancelActiveSniff];
        self.title = title ?: @"";
        _context = context;
        _speed = [[self class] defaultSpeed];

        NSURL *url = [NSURL URLWithString:urlString ?: @""];
        if (url != nil && url.host.length > 0) {
            AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
            // 变速不变调（iOS 10+）；默认 varispeed 会音调失真
            item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmTimeDomain;
            self.item = item;
            self.player = [AVPlayer playerWithPlayerItem:item];
        }
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:[self speedLabel]
        style:UIBarButtonItemStylePlain
        target:self action:@selector(cycleSpeedTapped)];

    // 缓冲圈（居中，播放中隐藏）
    self.spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    self.spinner.center = CGPointMake(self.view.bounds.size.width / 2.0,
                                      self.view.bounds.size.height / 2.0);
    self.spinner.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin |
                                    UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:self.spinner];
    [self.spinner startAnimating];

    // 失败提示（初始隐藏）
    self.errorLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, self.view.bounds.size.width - 32, 80)];
    self.errorLabel.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin |
                                       UIViewAutoresizingFlexibleWidth;
    self.errorLabel.center = CGPointMake(self.view.bounds.size.width / 2.0,
                                         self.view.bounds.size.height / 2.0);
    self.errorLabel.font = [UIFont systemFontOfSize:15.0];
    self.errorLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    self.errorLabel.textAlignment = NSTextAlignmentCenter;
    self.errorLabel.numberOfLines = 3;
    self.errorLabel.hidden = YES;
    [self.view addSubview:self.errorLabel];

    if (self.player == nil) {
        [self showFailure:@"播放地址无效"];
        return;
    }
    // KVO：系统控制恢复播放时速率被重置为 1.0，自动重挂倍速
    [self.player addObserver:self forKeyPath:@"timeControlStatus"
                     options:NSKeyValueObservingOptionNew context:NULL];
    self.observing = YES;
    // KVO：资源加载失败要可见（此前黑屏无反馈）
    [self.item addObserver:self forKeyPath:@"status"
                   options:NSKeyValueObservingOptionNew context:NULL];
    self.itemObserving = YES;

    [self buildEpisodeBarIfNeeded];
    [self setupGestures];
    [self setupControlBar];
    [self setupDanmakuIfNeeded];
    [self setupSleepButton];
    [self attachTimeObserver];
}

#pragma mark - 弹幕（14a 实验）与睡眠定时（14b）

- (void)setupDanmakuIfNeeded {
    if (![[self class] danmakuEnabled] || self.danmakuMark.length == 0) return;
    UIView *host = self.contentOverlayView ?: self.view;
    YGDanmakuEngine *engine = [[YGDanmakuEngine alloc] initWithHostView:host];
    engine.paused = NO;
    self.engine = engine;
    self.engine.danmakuMark = self.danmakuMark; // 赋值即触发后台拉取
}

static const NSInteger kYGSleepMinutes[4] = {0, 15, 30, 60};

- (void)setupSleepButton {
    UIBarButtonItem *sleep = [[UIBarButtonItem alloc] initWithTitle:[self sleepTitle]
        style:UIBarButtonItemStylePlain target:self action:@selector(sleepTapped)];
    UIBarButtonItem *speed = self.navigationItem.rightBarButtonItem;
    if (speed != nil) {
        self.navigationItem.rightBarButtonItems = @[ speed, sleep ];
    } else {
        self.navigationItem.rightBarButtonItem = sleep;
    }
}

- (NSString *)sleepTitle {
    NSInteger minutes = kYGSleepMinutes[self.sleepIndex];
    return minutes > 0 ? [NSString stringWithFormat:@"⏱%ldm", (long)minutes] : @"⏱定时";
}

- (void)sleepTapped {
    if (self.sleepTimer != nil) {
        [self.sleepTimer invalidate];
        self.sleepTimer = nil;
    }
    self.sleepIndex = (self.sleepIndex + 1) % 4;
    NSInteger minutes = kYGSleepMinutes[self.sleepIndex];
    if (minutes > 0) {
        __weak typeof(self) wself = self;
        self.sleepTimer = [NSTimer scheduledTimerWithTimeInterval:(minutes * 60.0)
            repeats:NO block:^(NSTimer *t) {
            __strong typeof(wself) sself = wself;
            if (sself == nil) return;
            [sself.player pause];
            [sself showToastOrNotice:@"睡眠定时到，已暂停"];
        }];
    }
    [self setupSleepButton]; // 刷新标题
}

- (void)showToastOrNotice:(NSString *)message {
    if (self.toastLabel != nil) {
        [self showToast:message];
    } else {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
            message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

#pragma mark - 播放器手势（13b）

/// 挂到 self.view：双击播放/暂停；Pan 起点分区 → 水平 seek / 左侧亮度 / 右侧音量
- (void)setupGestures {
    if (![[self class] gesturesEnabled]) return; // 设置页关闭手势：不挂识别器与提示浮层
    UIView *surface = self.contentOverlayView ?: self.view;
    surface.userInteractionEnabled = YES;

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    doubleTap.delegate = self; // 与 AVPlayerViewController 自带单击手势共存
    [surface addGestureRecognizer:doubleTap];
    self.doubleTapRecognizer = doubleTap;

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = self;
    [surface addGestureRecognizer:pan];

    // 手势提示（居中偏上，默认隐藏）
    self.gestureHint = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 200, 44)];
    self.gestureHint.center = CGPointMake(self.view.bounds.size.width / 2.0,
                                          self.view.bounds.size.height / 2.0 - 60.0);
    self.gestureHint.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin |
                                        UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    self.gestureHint.font = [UIFont systemFontOfSize:15.0];
    self.gestureHint.textColor = [UIColor whiteColor];
    self.gestureHint.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.6];
    self.gestureHint.layer.cornerRadius = 8.0;
    self.gestureHint.clipsToBounds = YES;
    self.gestureHint.textAlignment = NSTextAlignmentCenter;
    self.gestureHint.hidden = YES;
    [surface addSubview:self.gestureHint];

    // 系统音量：iOS 不允许直接设 outputVolume，经 MPVolumeView 的 slider 间接设置
    self.volumeView = [[MPVolumeView alloc] initWithFrame:CGRectMake(-1000, -1000, 1, 1)];
    self.volumeView.hidden = YES;
    [self.view addSubview:self.volumeView];
}

/// 允许播放器系统手势（显示 controls）与本页手势同时识别，互不吞掉
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

/// 控制条/剧集条上的触点交给控件本身，单击手势不抢（否则按钮收不到点击）
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *v = touch.view;
    while (v != nil) {
        if (v == self.controlBar || v == self.episodeBar) return NO;
        if (v == self.view || v == self.contentOverlayView) break;
        v = v.superview;
    }
    return YES;
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)tap {
    if (self.player == nil || ![[self class] gesturesEnabled]) return;
    if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        [self.player pause];
        [self showGestureHint:@"暂停"];
    } else {
        [self.player play];
        [self showGestureHint:@"播放"];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (self.player == nil || ![[self class] gesturesEnabled]) return;
    UIView *surface = self.contentOverlayView ?: self.view;
    CGPoint p = [pan locationInView:surface];
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.gestureStart = p;
        CGFloat w = surface.bounds.size.width;
        CGPoint delta = [pan translationInView:surface];
        // 水平位移为主 → seek；垂直为主 → 左侧亮度、右侧音量
        if (fabs(delta.x) >= fabs(delta.y)) {
            self.gestureMode = YGGestureModeSeek;
            self.seekStart = CMTimeGetSeconds(self.player.currentTime);
        } else {
            self.gestureMode = (p.x < w / 2.0) ? YGGestureModeBrightness : YGGestureModeVolume;
            self.levelStart = (self.gestureMode == YGGestureModeBrightness)
                ? [UIScreen mainScreen].brightness
                : [self systemVolume];
        }
        return;
    }
    if (pan.state == UIGestureRecognizerStateChanged || pan.state == UIGestureRecognizerStateEnded) {
        CGPoint delta = [pan translationInView:surface];
        CGFloat h = surface.bounds.size.height;
        if (self.gestureMode == YGGestureModeSeek) {
            // 全屏宽度对应 120 秒；向右为前进
            NSTimeInterval target = self.seekStart + (delta.x / MAX(surface.bounds.size.width, 1.0)) * 120.0;
            CMTime duration = self.item != nil ? self.item.duration : kCMTimeInvalid;
            if (CMTIME_IS_NUMERIC(duration) && CMTimeGetSeconds(duration) > 0) {
                target = MAX(0, MIN(target, CMTimeGetSeconds(duration)));
            } else {
                target = MAX(0, target); // 直播：只允许向前，不设上界
            }
            [self.player seekToTime:CMTimeMakeWithSeconds(target, 600)
                    toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
            [self showGestureHint:[NSString stringWithFormat:@"%ld:%02ld / %ld:%02ld",
                (long)target / 60, (long)target % 60,
                (long)(CMTIME_IS_NUMERIC(duration) ? CMTimeGetSeconds(duration) : 0) / 60,
                (long)(CMTIME_IS_NUMERIC(duration) ? CMTimeGetSeconds(duration) : 0) % 60]];
        } else if (self.gestureMode == YGGestureModeBrightness) {
            CGFloat level = MAX(0.0, MIN(1.0, self.levelStart - delta.y / MAX(h, 1.0)));
            [UIScreen mainScreen].brightness = level;
            [self showGestureHint:[NSString stringWithFormat:@"亮度 %ld%%", (long)(level * 100)]];
        } else if (self.gestureMode == YGGestureModeVolume) {
            CGFloat level = MAX(0.0, MIN(1.0, self.levelStart - delta.y / MAX(h, 1.0)));
            [self setSystemVolume:level];
            [self showGestureHint:[NSString stringWithFormat:@"音量 %ld%%", (long)(level * 100)]];
        }
        if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
            self.gestureMode = YGGestureModeNone;
            [self performSelector:@selector(hideGestureHint) withObject:nil afterDelay:0.8];
        }
    }
}

- (CGFloat)systemVolume {
    return (CGFloat)[AVAudioSession sharedInstance].outputVolume;
}

- (void)setSystemVolume:(CGFloat)level {
    // MPVolumeView 的 volumeSlider 必须在视图层级里才生效；子视图里找一次并缓存
    UISlider *slider = nil;
    for (UIView *v in self.volumeView.subviews) {
        if ([v isKindOfClass:[UISlider class]]) { slider = (UISlider *)v; break; }
    }
    if (slider != nil) [slider setValue:level animated:NO];
}

- (void)showGestureHint:(NSString *)text {
    self.gestureHint.text = text;
    self.gestureHint.hidden = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideGestureHint) object:nil];
}

- (void)hideGestureHint {
    self.gestureHint.hidden = YES;
}

#pragma mark - 自绘控制条（13f，流畅优先）

/// 静态浮层：播放/暂停 + 进度 slider + 时间；仅 1Hz 回写，无模糊/阴影/常驻动画
- (void)setupControlBar {
    if (self.player == nil || ![[self class] controlBarEnabled]) return;
    UIView *host = self.contentOverlayView ?: self.view;
    CGFloat barW = 300.0, barH = 34.0;

    _controlBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, barW, barH)];
    _controlBar.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    _controlBar.layer.cornerRadius = barH / 2.0;
    _controlBar.clipsToBounds = YES;
    [host addSubview:_controlBar];

    _playPauseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _playPauseButton.frame = CGRectMake(2, 0, 42, barH);
    _playPauseButton.titleLabel.font = [UIFont systemFontOfSize:15.0];
    [_playPauseButton setTitle:@"⏸" forState:UIControlStateNormal];
    [_playPauseButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_playPauseButton addTarget:self action:@selector(playPauseTapped) forControlEvents:UIControlEventTouchUpInside];
    [_controlBar addSubview:_playPauseButton];

    _timeSlider = [[UISlider alloc] initWithFrame:CGRectMake(46, barH / 2.0 - 9.0, barW - 46 - 66, 18.0)];
    _timeSlider.minimumTrackTintColor = [UIColor colorWithRed:0.30 green:0.52 blue:1.0 alpha:1.0];
    _timeSlider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.3];
    _timeSlider.thumbTintColor = [UIColor whiteColor];
    [_timeSlider addTarget:self action:@selector(sliderBegan:) forControlEvents:UIControlEventTouchDown];
    [_timeSlider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [_timeSlider addTarget:self action:@selector(sliderEnded:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [_controlBar addSubview:_timeSlider];

    _timeLabel = [[UILabel alloc] initWithFrame:CGRectMake(barW - 64, 0, 62, barH)];
    _timeLabel.font = [UIFont systemFontOfSize:11.0];
    _timeLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    _timeLabel.textAlignment = NSTextAlignmentRight;
    [_controlBar addSubview:_timeLabel];

    // 单击显示/隐藏控制条（与剧集条同隐同显；有双击手势时单击需等双击失败）
    _barToggleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleBarToggle:)];
    _barToggleTap.delegate = self;
    _barToggleTap.numberOfTapsRequired = 1;
    [host addGestureRecognizer:_barToggleTap];
    if (self.doubleTapRecognizer != nil) {
        [_barToggleTap requireGestureRecognizerToFail:self.doubleTapRecognizer]; // 方法非属性，必须方括号
    }
}

/// 周期回写（1Hz）：控制条刷新 + 弹幕到点 spawn；隐藏时跳过计算省 CPU
- (void)attachTimeObserver {
    if (self.player == nil) return;
    BOOL needBar = [[self class] controlBarEnabled];
    BOOL needDanmaku = [[self class] danmakuEnabled];
    if (!needBar && !needDanmaku) return;
    __weak typeof(self) wself = self;
    self.timeObserver = [self.player addPeriodicTimeObserverForInterval:CMTimeMake(1, 1)
                                                                  queue:dispatch_get_main_queue()
                                                             usingBlock:^(CMTime time) {
        __strong typeof(wself) sself = wself;
        if (needBar) [sself refreshControlBar];
        if (sself.engine != nil) {
            double cur = CMTIME_IS_NUMERIC(time) && CMTimeGetSeconds(time) > 0 ? CMTimeGetSeconds(time) : 0;
            [sself.engine tickAtTime:cur];
        }
    }];
}

- (void)refreshControlBar {
    if (self.controlBar == nil || self.controlBar.hidden) return; // 隐藏时不做任何计算
    BOOL live = self.item == nil || !CMTIME_IS_NUMERIC(self.item.duration)
                || CMTimeGetSeconds(self.item.duration) <= 0;
    CMTime t = self.player.currentTime;
    double cur = CMTIME_IS_NUMERIC(t) && CMTimeGetSeconds(t) > 0 ? CMTimeGetSeconds(t) : 0;
    self.timeSlider.hidden = live;
    if (!self.sliderDragging && !live) {
        double dur = CMTimeGetSeconds(self.item.duration);
        if (dur > 0) self.timeSlider.value = (float)(cur / dur);
    }
    self.timeLabel.text = live ? [self formatTime:cur]
                               : [NSString stringWithFormat:@"%@ / %@", [self formatTime:cur],
                                  [self formatTime:CMTimeGetSeconds(self.item.duration)]];
    [self refreshPlayPauseIcon];
}

- (void)refreshPlayPauseIcon {
    BOOL playing = self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
    NSString *icon = playing ? @"⏸" : @"▶";
    if (![self.playPauseButton.currentTitle isEqualToString:icon]) {
        [self.playPauseButton setTitle:icon forState:UIControlStateNormal];
    }
}

- (NSString *)formatTime:(double)seconds {
    if (!(seconds > 0)) seconds = 0; // 负数/NaN 归零
    return [NSString stringWithFormat:@"%ld:%02ld", (long)seconds / 60, (long)seconds % 60];
}

- (void)playPauseTapped {
    if (self.player == nil) return;
    if (self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        [self.player pause];
    } else {
        [self.player play];
    }
    [self refreshPlayPauseIcon];
}

- (void)sliderBegan:(UISlider *)slider {
    self.sliderDragging = YES;
}

- (void)sliderChanged:(UISlider *)slider {
    if (self.item == nil || !CMTIME_IS_NUMERIC(self.item.duration)) return;
    double dur = CMTimeGetSeconds(self.item.duration);
    if (dur > 0) self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                                        [self formatTime:slider.value * dur], [self formatTime:dur]];
}

/// 拖动结束才 seek（拖动中只改文字，避免连续 seek 造成卡顿）
- (void)sliderEnded:(UISlider *)slider {
    self.sliderDragging = NO;
    if (self.player == nil || self.item == nil || !CMTIME_IS_NUMERIC(self.item.duration)) return;
    double dur = CMTimeGetSeconds(self.item.duration);
    if (dur <= 0) return;
    [self.player seekToTime:CMTimeMakeWithSeconds(slider.value * dur, 600)
            toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}

- (void)handleBarToggle:(UITapGestureRecognizer *)tap {
    if (self.controlBar == nil) return;
    BOOL hide = !self.controlBar.hidden;
    self.controlBar.hidden = hide;
    if (self.episodeBar != nil) self.episodeBar.hidden = hide;
    if (!hide) [self refreshControlBar];
}

/// 屏幕常亮（观看时不要自动锁屏）；离开时恢复系统默认并停进度回写
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    // 播放启动（此前缺失导致必然黑屏）
    [self.player play];
    if (self.progressTimer == nil) {
        __weak typeof(self) wself = self;
        self.progressTimer = [NSTimer timerWithTimeInterval:5.0 repeats:YES block:^(NSTimer *t) {
            __strong typeof(wself) sself = wself;
            [sself progressTick];
        }];
        [[NSRunLoop mainRunLoop] addTimer:self.progressTimer forMode:NSRunLoopCommonModes];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    if (self.progressTimer != nil) {
        [self.progressTimer invalidate];
        self.progressTimer = nil;
    }
    if (self.sleepTimer != nil) {
        [self.sleepTimer invalidate]; // 离开播放器取消睡眠定时
        self.sleepTimer = nil;
    }
}

/// 5s 周期回写：ReadyToPlay 且播放超 5s、非片尾才记（直播 indefinite duration 自动跳过）
- (void)progressTick {
    if (self.player == nil || self.item == nil || self.item.status != AVPlayerItemStatusReadyToPlay) return;
    if (self.onProgressChanged == nil) return;
    CMTime t = self.player.currentTime;
    if (!CMTIME_IS_NUMERIC(t) || CMTimeGetSeconds(t) < 5.0) return;
    double seconds = CMTimeGetSeconds(t);
    CMTime d = self.item.duration;
    if (CMTIME_IS_NUMERIC(d) && CMTimeGetSeconds(d) > 0 && seconds > CMTimeGetSeconds(d) - 10.0) return;
    NSString *name = nil;
    if (self.context != nil && self.context.currentIndex >= 0 &&
        self.context.currentIndex < (NSInteger)self.context.episodeNames.count) {
        name = self.context.episodeNames[self.context.currentIndex];
    }
    self.onProgressChanged(name ?: (self.title ?: @""), seconds);
}

#pragma mark - 剧集浮层

/// 底部浮层：[上一集] 第x/共n集 [下一集]；挂 contentOverlayView 与系统手势共存
- (void)buildEpisodeBarIfNeeded {
    if (self.context == nil) return;
    UIView *host = self.contentOverlayView ?: self.view;
    CGFloat barW = 300.0, barH = 34.0;

    _episodeBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, barW, barH)];
    _episodeBar.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    _episodeBar.layer.cornerRadius = barH / 2.0;
    _episodeBar.clipsToBounds = YES;
    [host addSubview:_episodeBar];

    _prevButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _prevButton.frame = CGRectMake(0, 0, 72.0, barH);
    [_prevButton setTitle:@"⏮ 上一集" forState:UIControlStateNormal];
    _prevButton.titleLabel.font = [UIFont systemFontOfSize:12.0];
    [_prevButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_prevButton addTarget:self action:@selector(prevEpisodeTapped) forControlEvents:UIControlEventTouchUpInside];
    [_episodeBar addSubview:_prevButton];

    _nextButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _nextButton.frame = CGRectMake(barW - 72.0, 0, 72.0, barH);
    [_nextButton setTitle:@"下一集 ⏭" forState:UIControlStateNormal];
    _nextButton.titleLabel.font = [UIFont systemFontOfSize:12.0];
    [_nextButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_nextButton addTarget:self action:@selector(nextEpisodeTapped) forControlEvents:UIControlEventTouchUpInside];
    [_episodeBar addSubview:_nextButton];

    _episodeLabel = [[UILabel alloc] initWithFrame:CGRectMake(72.0, 0, barW - 144.0, barH)];
    _episodeLabel.font = [UIFont systemFontOfSize:11.0];
    _episodeLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    _episodeLabel.textAlignment = NSTextAlignmentCenter;
    [_episodeBar addSubview:_episodeLabel];

    // 切集失败轻提示
    _toastLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, barW + 40.0, 30.0)];
    _toastLabel.font = [UIFont systemFontOfSize:12.0];
    _toastLabel.textColor = [UIColor whiteColor];
    _toastLabel.backgroundColor = [UIColor colorWithWhite:0.2 alpha:0.85];
    _toastLabel.layer.cornerRadius = 6.0;
    _toastLabel.clipsToBounds = YES;
    _toastLabel.textAlignment = NSTextAlignmentCenter;
    _toastLabel.numberOfLines = 2;
    _toastLabel.hidden = YES;
    [host addSubview:_toastLabel];

    [self refreshEpisodeBar];
    [self layoutEpisodeBar];
}

- (void)refreshEpisodeBar {
    if (self.context == nil || self.episodeLabel == nil) return;
    NSInteger n = (NSInteger)self.context.episodeNames.count;
    NSInteger i = self.context.currentIndex;
    NSString *name = (i >= 0 && i < n) ? self.context.episodeNames[i] : @"";
    self.episodeLabel.text = [NSString stringWithFormat:@"第%ld集/共%ld集%@",
        (long)(i + 1), (long)n, name.length ? [NSString stringWithFormat:@" · %@", name] : @""];
    self.prevButton.enabled = i > 0;
    self.nextButton.enabled = i >= 0 && i < n - 1;
    self.prevButton.alpha = self.prevButton.enabled ? 1.0 : 0.35;
    self.nextButton.alpha = self.nextButton.enabled ? 1.0 : 0.35;
}

- (void)layoutEpisodeBar {
    UIView *host = self.contentOverlayView ?: self.view;
    CGFloat w = host.bounds.size.width;
    CGFloat h = host.bounds.size.height;
    if (w <= 0 || h <= 0) return;
    BOOL stacked = self.controlBar != nil && self.context != nil; // 双条并存：控制条上移
    if (self.episodeBar != nil) self.episodeBar.center = CGPointMake(w / 2.0, h - 28.0);
    if (self.controlBar != nil) self.controlBar.center = CGPointMake(w / 2.0, stacked ? h - 72.0 : h - 28.0);
    self.toastLabel.center = CGPointMake(w / 2.0, stacked ? h - 112.0 : h - 70.0);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self layoutEpisodeBar];
}

- (void)prevEpisodeTapped {
    if (self.context == nil) return;
    [self switchToEpisode:self.context.currentIndex - 1];
}

- (void)nextEpisodeTapped {
    if (self.context == nil) return;
    [self switchToEpisode:self.context.currentIndex + 1];
}

/// 切集：resolver 解析直链 → 换 item（保倍速/保 KVO）→ 回调详情页记历史
- (void)switchToEpisode:(NSInteger)index {
    if (self.context == nil || self.player == nil) return;
    if (index < 0 || index >= (NSInteger)self.context.episodeMarks.count) return;
    NSString *mark = self.context.episodeMarks[index];
    NSString *name = (index < (NSInteger)self.context.episodeNames.count)
        ? self.context.episodeNames[index] : @"";
    self.spinner.hidden = NO;
    [self.spinner startAnimating];
    __weak typeof(self) wself = self;
    self.context.resolver(mark, ^(NSString *url, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        sself.spinner.hidden = YES;
        [sself.spinner stopAnimating];
        if (error != nil || url.length == 0) {
            [sself showToast:error.localizedDescription ?: @"解析失败"];
            return;
        }
        sself.context.currentIndex = index;
        [sself replaceItemWithURLString:url title:name.length ? name : sself.title];
        [sself refreshEpisodeBar];
        if (sself.engine != nil) sself.engine.danmakuMark = mark; // 切集换弹幕（仅 B 站有引擎）
        if (sself.onEpisodeChanged) sself.onEpisodeChanged(name, mark, url);
    });
}

/// 换播放资源：旧 item KVO 解挂 → 新 item 挂 KVO → replaceCurrentItem（倍速由 timeControlStatus KVO 重挂）
- (void)replaceItemWithURLString:(NSString *)urlString title:(NSString *)title {
    NSURL *url = [NSURL URLWithString:urlString ?: @""];
    if (url == nil || url.host.length == 0) { [self showToast:@"播放地址无效"]; return; }
    if (self.itemObserving && self.item != nil) {
        [self.item removeObserver:self forKeyPath:@"status" context:NULL];
        self.itemObserving = NO;
    }
    self.errorLabel.hidden = YES;
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
    item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmTimeDomain;
    self.item = item;
    [self.item addObserver:self forKeyPath:@"status"
                   options:NSKeyValueObservingOptionNew context:NULL];
    self.itemObserving = YES;
    // 切集后的新集从零计进度（不 seek 旧集位置）
    self.startPosition = 0;
    self.seekDone = YES;
    [self.player replaceCurrentItemWithPlayerItem:item];
    self.title = title ?: self.title;
    [self.player play];
}

- (void)showToast:(NSString *)message {
    self.toastLabel.text = message ?: @"";
    self.toastLabel.hidden = NO;
    [self.toastLabel.layer removeAllAnimations];
    [UIView animateWithDuration:0.3 delay:2.2 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.toastLabel.alpha = 0.0;
    } completion:^(BOOL finished) {
        if (finished) { self.toastLabel.hidden = YES; self.toastLabel.alpha = 1.0; }
    }];
}

- (void)dealloc {
    if (self.progressTimer != nil) [self.progressTimer invalidate];
    if (self.sleepTimer != nil) [self.sleepTimer invalidate];
    if (self.engine != nil) [self.engine invalidate];
    if (self.timeObserver != nil && self.player != nil) {
        [self.player removeTimeObserver:self.timeObserver]; // 必须先于 player 释放
        _timeObserver = nil;
    }
    if (self.observing && self.player != nil) {
        [self.player removeObserver:self forKeyPath:@"timeControlStatus" context:NULL];
        _observing = NO;
    }
    if (self.itemObserving && self.item != nil) {
        [self.item removeObserver:self forKeyPath:@"status" context:NULL];
        _itemObserving = NO;
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if ([keyPath isEqualToString:@"timeControlStatus"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL playing = self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying;
            self.spinner.hidden = playing || !self.errorLabel.hidden;
            if (playing) [self.spinner stopAnimating];
            if (playing && self.speed > 1.001) self.player.rate = self.speed;
            [self refreshPlayPauseIcon];
            if (self.engine != nil) self.engine.paused = !playing; // 弹幕随播放暂停
        });
        return;
    }
    if ([keyPath isEqualToString:@"status"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.item.status == AVPlayerItemStatusReadyToPlay) {
                // 历史续播：起播位置 seek（>5s 才有意义；切集新集 startPosition 已归零跳过）
                if (!self.seekDone && self.startPosition > 5.0 && [[self class] resumeEnabled]) {
                    self.seekDone = YES;
                    [self.player seekToTime:CMTimeMakeWithSeconds(self.startPosition, 600)
                            toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
                }
                [self.player play];
            } else if (self.item.status == AVPlayerItemStatusFailed) {
                [self showFailure:self.item.error.localizedDescription ?: @"资源不可用"];
            }
        });
    }
}

- (void)showFailure:(NSString *)message {
    [self.spinner stopAnimating];
    self.spinner.hidden = YES;
    self.errorLabel.text = [NSString stringWithFormat:@"播放失败：%@", message ?: @"资源不可用"];
    self.errorLabel.hidden = NO;
}

- (void)cycleSpeedTapped {
    NSInteger idx = -1;
    for (NSInteger i = 0; i < kYGSpeedCount; i++) {
        if (kYGSpeedLevels[i] == self.speed) { idx = i; break; }
    }
    self.speed = kYGSpeedLevels[(idx + 1) % kYGSpeedCount];
    [[self class] setDefaultSpeed:self.speed];
    self.navigationItem.rightBarButtonItem.title = [self speedLabel];
    // 播放中直接生效；暂停/未播放时仅记住档位，恢复播放由 KVO 重挂
    if (self.player != nil && self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        self.player.rate = self.speed;
    }
}

- (NSString *)speedLabel {
    return [NSString stringWithFormat:@"%.2gx", self.speed];
}

@end
