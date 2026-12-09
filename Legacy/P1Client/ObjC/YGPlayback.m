// 倍速播放器实现
#import "YGPlayback.h"

static const CGFloat kYGSpeedLevels[6] = {1.0, 1.25, 1.5, 2.0, 0.5, 0.75};
static const NSInteger kYGSpeedCount = 6;
static NSString * const kYGSpeedDefaultsKey = @"yg.playback.speed";

@interface YGPlayerViewController ()
@property (nonatomic, assign) CGFloat speed;
@property (nonatomic, assign) BOOL observing; ///< 是否已挂 KVO（dealloc 时按标志摘除）
@end

@implementation YGPlayerViewController

- (instancetype)initWithURLString:(NSString *)urlString title:(NSString *)title {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = title ?: @"";
        NSNumber *saved = [[NSUserDefaults standardUserDefaults] objectForKey:kYGSpeedDefaultsKey];
        _speed = saved.doubleValue > 0 ? saved.doubleValue : 1.0;

        NSURL *url = [NSURL URLWithString:urlString ?: @""];
        if (url != nil) {
            AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
            // 变速不变调（iOS 10+）；默认 varispeed 会音调失真
            item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmTimeDomain;
            self.player = [AVPlayer playerWithPlayerItem:item];
        }
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:[self speedLabel]
        style:UIBarButtonItemStylePlain
        target:self action:@selector(cycleSpeedTapped)];
    // KVO：系统控制恢复播放时速率被重置为 1.0，自动重挂倍速
    if (self.player != nil) {
        [self.player addObserver:self forKeyPath:@"timeControlStatus"
                         options:NSKeyValueObservingOptionNew context:NULL];
        self.observing = YES;
    }
}

- (void)dealloc {
    if (self.observing && self.player != nil) {
        [self.player removeObserver:self forKeyPath:@"timeControlStatus" context:NULL];
        _observing = NO;
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if ([keyPath isEqualToString:@"timeControlStatus"] &&
        self.player.timeControlStatus == AVPlayerTimeControlStatusPlaying &&
        self.speed > 1.001) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.player.rate = self.speed;
        });
    }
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
