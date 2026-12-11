// 倍速播放器实现
#import "YGPlayback.h"

static const CGFloat kYGSpeedLevels[6] = {1.0, 1.25, 1.5, 2.0, 0.5, 0.75};
static const NSInteger kYGSpeedCount = 6;
static NSString * const kYGSpeedDefaultsKey = @"yg.playback.speed";

#pragma mark - 剧集上下文

@implementation YGEpisodeContext
@end

@interface YGPlayerViewController ()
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
@end

@implementation YGPlayerViewController

- (instancetype)initWithURLString:(NSString *)urlString title:(NSString *)title {
    return [self initWithURLString:urlString title:title context:nil];
}

- (instancetype)initWithURLString:(NSString *)urlString
                            title:(NSString *)title
                          context:(YGEpisodeContext *)context {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = title ?: @"";
        _context = context;
        NSNumber *saved = [[NSUserDefaults standardUserDefaults] objectForKey:kYGSpeedDefaultsKey];
        _speed = saved.doubleValue > 0 ? saved.doubleValue : 1.0;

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

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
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
    self.episodeBar.center = CGPointMake(w / 2.0, h - 28.0);
    self.toastLabel.center = CGPointMake(w / 2.0, h - 70.0);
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
        });
        return;
    }
    if ([keyPath isEqualToString:@"status"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.item.status == AVPlayerItemStatusReadyToPlay) {
                // 历史续播：起播位置 seek（>5s 才有意义；切集新集 startPosition 已归零跳过）
                if (!self.seekDone && self.startPosition > 5.0) {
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
    [[NSUserDefaults standardUserDefaults] setObject:@(self.speed) forKey:kYGSpeedDefaultsKey];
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
