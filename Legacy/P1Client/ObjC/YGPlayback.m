// 倍速播放器实现
#import "YGPlayback.h"

static const CGFloat kYGSpeedLevels[6] = {1.0, 1.25, 1.5, 2.0, 0.5, 0.75};
static const NSInteger kYGSpeedCount = 6;
static NSString * const kYGSpeedDefaultsKey = @"yg.playback.speed";

@interface YGPlayerViewController ()
@property (nonatomic, assign) CGFloat speed;
@property (nonatomic, assign) BOOL observing;     ///< player KVO（倍速重挂）
@property (nonatomic, assign) BOOL itemObserving; ///< item KVO（状态/失败）
@property (nonatomic, strong, nullable) AVPlayerItem *item;
@property (nonatomic, strong) UIActivityIndicatorView *spinner; ///< 缓冲指示
@property (nonatomic, strong) UILabel *errorLabel;               ///< 失败提示（黑屏可见）
@end

@implementation YGPlayerViewController

- (instancetype)initWithURLString:(NSString *)urlString title:(NSString *)title {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = title ?: @"";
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
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // 播放启动（此前缺失导致必然黑屏）
    [self.player play];
}

- (void)dealloc {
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
