// 直播节目单实现（13c）
#import "YGProgramGuideViewController.h"
#import "YGEPG.h"
#import "YGUIHelpers.h"

@interface YGProgramGuideViewController ()
@property (nonatomic, strong) YGLiveChannel *channel;
@property (nonatomic, copy, nullable) NSString *epgText;
@property (nonatomic, copy, nullable) NSString *origin;
@property (nonatomic, strong) NSArray<YGProgramme *> *programmes;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, assign) BOOL loading;
@end

@implementation YGProgramGuideViewController

- (instancetype)initWithChannel:(YGLiveChannel *)channel
                        epgText:(NSString *)epgText
                     relativeTo:(NSString *)origin {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _channel = channel;
        _epgText = epgText;
        _origin = origin;
        self.title = channel.name ?: @"节目单";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [UIColor colorWithWhite:0.055 alpha:1.0];
    self.tableView.separatorColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    [self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"prog"];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, self.view.bounds.size.width - 32, 80)];
    self.statusLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    self.statusLabel.font = [UIFont systemFontOfSize:14.0];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    [self.view addSubview:self.statusLabel];

    [self load];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.statusLabel.center = CGPointMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height / 2.0);
}

- (void)load {
    self.loading = YES;
    self.statusLabel.text = @"加载节目单…";
    self.statusLabel.hidden = NO;
    [self.tableView reloadData];

    __weak typeof(self) wself = self;
    NSArray *addresses = self.epgText.length ? [YGEPG addressPieces:self.epgText] : @[];
    // 优先找 DIYP 模板 → 单频道请求（最省流量、命中率高）
    NSString *diypTemplate = nil;
    for (NSString *addr in addresses) {
        NSString *t = [YGEPG diypTemplateForAddress:addr relativeTo:self.origin];
        if (t.length) { diypTemplate = t; break; }
    }
    if (diypTemplate.length) {
        [YGEPG loadGuideForChannel:self.channel diypTemplate:diypTemplate
            completion:^(YGEPGGuide *guide, NSError *error) {
            __strong typeof(wself) sself = wself;
            [sself applyGuide:guide error:error];
        }];
        return;
    }
    // 否则按 XMLTV 全量（YGEPG 内部会尝试各地址、含 diyp 模板兜底）
    [YGEPG loadGuideForChannels:@[self.channel] addressText:self.epgText relativeTo:self.origin
        completion:^(YGEPGGuide *guide, NSError *error) {
        __strong typeof(wself) sself = wself;
        [sself applyGuide:guide error:error];
    }];
}

- (void)applyGuide:(YGEPGGuide *)guide error:(NSError *)error {
    self.loading = NO;
    NSArray *list = [guide scheduleForChannel:self.channel];
    if (list.count == 0) {
        self.programmes = @[];
        self.statusLabel.text = error.localizedDescription ?: @"该频道暂无今日节目单";
        self.statusLabel.hidden = NO;
    } else {
        self.programmes = list;
        self.statusLabel.hidden = YES;
    }
    [self.tableView reloadData];
}

#pragma mark 表格

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.programmes.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 56.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"prog" forIndexPath:indexPath];
    YGStyleDarkCell(cell);
    if (indexPath.row >= (NSInteger)self.programmes.count) return cell;
    YGProgramme *p = self.programmes[indexPath.row];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"HH:mm";
    NSString *time = [NSString stringWithFormat:@"%@-%@", [fmt stringFromDate:p.start], [fmt stringFromDate:p.end]];
    BOOL on = [p isOnAt:[NSDate date]];
    cell.textLabel.text = [NSString stringWithFormat:@"%@  %@", time, p.title];
    cell.textLabel.font = [UIFont systemFontOfSize:14.0];
    cell.textLabel.textColor = on ? [UIColor colorWithRed:0.40 green:0.72 blue:1.0 alpha:1.0] : [UIColor whiteColor];
    cell.detailTextLabel.text = on ? @"正在播出" : nil;
    return cell;
}

@end
