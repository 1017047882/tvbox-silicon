// 直播源页 / 频道页
// 直播源 = M3U/TXT 文本地址（Tier 0 直连解析）；播放用系统 AVPlayer 硬解。
// UI 与源管理页同风格：纯 UITableView 文字行，1GB 设备内存友好。

#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>
#import "YGLiveViewController.h"
#import "YGLiveSource.h"
#import "YGStore.h"
#import "YGPlayback.h"
#import "YGModels.h"
#import "YGUIHelpers.h"
#import "YGEPG.h"
#import "YGProgramGuideViewController.h"

#pragma mark - 直播源页

@implementation YGLiveViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"直播";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
        target:self action:@selector(addLiveTapped)];
    [[YGStore sharedStore] loadIfNeeded];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [YGStore sharedStore].lives.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"live"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"live"];
        cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    YGLiveSource *live = [YGStore sharedStore].lives[indexPath.row];
    YGStyleDarkCell(cell);
    cell.textLabel.text = live.name;
    cell.detailTextLabel.text = live.url;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    YGLiveSource *live = [YGStore sharedStore].lives[indexPath.row];
    [self.navigationController pushViewController:[[YGLiveChannelsController alloc] initWithLiveSource:live] animated:YES];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    [[YGStore sharedStore].lives removeObjectAtIndex:indexPath.row];
    [[YGStore sharedStore] save];
    [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
}

/// 手动添加直播源（M3U/TXT 地址）
- (void)addLiveTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"添加直播源"
        message:@"填 M3U / TXT 地址（客户端直连解析，无需服务端）"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"名称"; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"地址，如 http://host/live.txt";
        tf.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = alert.textFields[0].text ?: @"";
        NSString *url = [alert.textFields[1].text stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0 || url.length == 0) return;
        YGLiveSource *live = [[YGLiveSource alloc] init];
        live.name = name;
        live.url = url;
        [[YGStore sharedStore].lives addObject:live];
        [[YGStore sharedStore] save];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - 频道页

@interface YGLiveChannelsController ()
@property (nonatomic, strong) YGLiveSource *live;
@property (nonatomic, strong) NSArray<YGLiveGroup *> *groups;
@property (nonatomic, copy) NSString *searchText;   ///< 非空时仅显示搜索结果
@property (nonatomic, assign) BOOL loaded;
@property (nonatomic, copy, nullable) NSString *epgText; ///< EPG 地址（13c）：x-tvg-url / epg 字段
@end

@implementation YGLiveChannelsController

- (instancetype)initWithLiveSource:(YGLiveSource *)source {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _live = source;
        self.title = source.name ?: @"频道";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"搜索" style:UIBarButtonItemStylePlain
        target:self action:@selector(searchTapped)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"节目单" style:UIBarButtonItemStylePlain
        target:self action:@selector(guideTapped)];
    [self loadChannels];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData]; // 常用频道集合可能已在子页变化
}

/// 节目单入口（13c）：选频道 → 拉当天节目
- (void)guideTapped {
    if (!self.loaded) { [self showNotice:@"频道列表尚未加载完成"]; return; }
    if (self.epgText.length == 0) {
        [self showNotice:@"该直播源未提供 EPG 地址（x-tvg-url / epg）"];
        return;
    }
    // 汇总全部频道去重，action sheet 最多列 12 个，其余走频道名输入
    NSMutableArray<YGLiveChannel *> *all = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (YGLiveGroup *g in self.groups) {
        for (YGLiveChannel *ch in g.channels) {
            if (ch.name.length && ![seen containsObject:ch.name]) {
                [seen addObject:ch.name];
                [all addObject:ch];
            }
        }
    }
    if (all.count == 0) { [self showNotice:@"没有可选频道"]; return; }

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择频道查看节目单"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSUInteger limit = MIN(all.count, 12);
    for (NSUInteger i = 0; i < limit; i++) {
        YGLiveChannel *ch = all[i];
        [sheet addAction:[UIAlertAction actionWithTitle:ch.name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self openGuideForChannel:ch];
        }]];
    }
    if (all.count > limit) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"输入频道名…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self promptChannelNameFrom:all];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)promptChannelNameFrom:(NSArray<YGLiveChannel *> *)all {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"节目单"
        message:@"输入频道名（可部分匹配）" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"如 CCTV5";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"查看" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *kw = [alert.textFields[0].text stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
        if (kw.length == 0) return;
        for (YGLiveChannel *ch in all) {
            if ([ch.name.lowercaseString containsString:kw]) { [self openGuideForChannel:ch]; return; }
        }
        [self showNotice:@"未找到匹配频道"];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openGuideForChannel:(YGLiveChannel *)channel {
    YGProgramGuideViewController *guide = [[YGProgramGuideViewController alloc]
        initWithChannel:channel epgText:self.epgText relativeTo:self.live.url];
    [self.navigationController pushViewController:guide animated:YES];
}

/// 站内频道搜索：过滤所有分组的频道名
- (void)searchTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"频道搜索"
        message:@"按频道名过滤（置空恢复全部）" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"关键词，如 CCTV";
        tf.text = self.searchText ?: @"";
        tf.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *kw = [alert.textFields[0].text stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        self.searchText = kw.length ? kw : nil;
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

/// 直连抓取直播文本（UA 分流对策与订阅一致）并解析
- (void)loadChannels {
    NSURL *url = [NSURL URLWithString:self.live.url];
    if (url == nil) { [self showNotice:@"直播源地址无效"]; return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 15.0;
    [request setValue:@"okhttp/3.15" forHTTPHeaderField:@"User-Agent"];

    __weak typeof(self) wself = self;
    NSURLSession *session = [NSURLSession sharedSession];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        NSString *message = nil;
        if (error != nil) {
            message = [NSString stringWithFormat:@"直播源抓取失败: %@", error.localizedDescription];
        } else if ([(NSHTTPURLResponse *)response statusCode] / 100 != 2) {
            message = [NSString stringWithFormat:@"上游返回 HTTP %ld", (long)[(NSHTTPURLResponse *)response statusCode]];
        } else {
            NSString *text = [[NSString alloc] initWithData:data
                encoding:NSUTF8StringEncoding]
                ?: [[NSString alloc] initWithData:data encoding:CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingGB_18030_2000)];
            if (text.length == 0) {
                message = @"响应内容无法解码（UTF-8/GBK 均失败）";
            } else {
                sself.groups = [YGLiveParser parseGroupsFromText:text];
                // 13c：从 M3U 的 x-tvg-url 抓 EPG 地址（源定义自带 epg 优先）
                NSString *epg = sself.live.epg.length ? sself.live.epg : [YGLiveParser parseEPGURLFromText:text];
                sself.epgText = epg;
                sself.loaded = YES;
                dispatch_async(dispatch_get_main_queue(), ^{ [sself.tableView reloadData]; });
                if (sself.groups.count == 0) {
                    message = @"解析出 0 个频道（非 M3U/TXT 格式？检查地址是否返回了网页）";
                }
            }
        }
        if (message != nil) [sself showNotice:message];
    }];
    [task resume];
}

#pragma mark 数据源
// 布局：搜索态 = 单一「搜索结果」section；
// 普通态 = [常用(如有)] + 各分组；分组多时右侧索引条按序号快速跳转。

/// 是否处于搜索态
- (BOOL)isSearching {
    return self.searchText.length > 0 && self.loaded;
}

/// 常用 section 的行集合（引用 store.liveFavs，取收藏动作即时生效）
- (NSArray<YGLiveChannel *> *)favChannels {
    return [YGStore sharedStore].liveFavs;
}

/// 搜索结果集合（扁平化所有分组，按名称过滤）
- (NSArray<YGLiveChannel *> *)searchResults {
    if (!self.isSearching) return @[];
    NSMutableArray<YGLiveChannel *> *result = [NSMutableArray array];
    for (YGLiveGroup *g in self.groups) {
        for (YGLiveChannel *ch in g.channels) {
            if ([ch.name localizedCaseInsensitiveContainsString:self.searchText]) [result addObject:ch];
        }
    }
    return result;
}

/// section → 频道集合（搜索态 / 常用态 / 分组态统一取数）
- (NSArray<YGLiveChannel *> *)channelsInSection:(NSInteger)section {
    if (self.isSearching) return self.searchResults;
    if (self.favChannels.count > 0) {
        return section == 0 ? self.favChannels : self.groups[section - 1].channels;
    }
    return self.groups[section].channels;
}

/// 频道当前是否已被收藏（用于星标显示）
- (BOOL)channelIsFav:(YGLiveChannel *)ch {
    return [[YGStore sharedStore] isLiveFavoritedChannel:ch];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (!self.loaded) return 1;
    if (self.isSearching) return 1;
    return self.groups.count + (self.favChannels.count > 0 ? 1 : 0);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!self.loaded) return nil;
    if (self.isSearching) return [NSString stringWithFormat:@"搜索结果（%lu）", (unsigned long)self.searchResults.count];
    if (self.favChannels.count > 0) {
        return section == 0 ? @"★ 常用" : self.groups[section - 1].name;
    }
    return self.groups[section].name;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.loaded) return 1;
    return [self channelsInSection:section].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ch"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ch"];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    }
    YGStyleDarkCell(cell);
    if (!self.loaded) {
        cell.textLabel.text = @"加载中…";
        cell.accessoryType = UITableViewCellAccessoryNone;
        return cell;
    }
    YGLiveChannel *ch = [self channelsInSection:indexPath.section][indexPath.row];
    NSString *multi = ch.urls.count > 1 ? [NSString stringWithFormat:@"（%ld 源）", (unsigned long)ch.urls.count] : @"";
    NSString *star = [self channelIsFav:ch] ? @"★ " : @"";
    cell.textLabel.text = [NSString stringWithFormat:@"%@%@%@", star, ch.name, multi];
    cell.accessoryType = UITableViewCellAccessoryDetailDisclosureButton; // ⓘ 按钮 = 收藏切换
    return cell;
}

/// ⓘ 按钮：加入/移出常用
- (void)tableView:(UITableView *)tableView accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)indexPath {
    if (!self.loaded) return;
    YGLiveChannel *ch = [self channelsInSection:indexPath.section][indexPath.row];
    BOOL added = [[YGStore sharedStore] toggleLiveFavorite:ch];
    [self showNotice:added ? [NSString stringWithFormat:@"已加入常用：%@", ch.name]
                           : [NSString stringWithFormat:@"已移出常用：%@", ch.name]];
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.loaded) return;
    YGLiveChannel *ch = [self channelsInSection:indexPath.section][indexPath.row];
    if (ch.urls.count == 0) return;

    // 切台上下文：可见频道扁平化为列表（resolver 直通——直播地址本身就是直链），
    // 播放器底部浮层 ⏮/⏭ 即上一台/下一台
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableArray<NSString *> *marks = [NSMutableArray array];
    NSInteger currentIndex = -1;
    NSUInteger totalSections = [self numberOfSectionsForFlatten];
    for (NSInteger s = 0; s < (NSInteger)totalSections; s++) {
        for (YGLiveChannel *c in [self channelsInSection:s]) {
            if (c.urls.count == 0) continue;
            if (c == ch && currentIndex < 0) currentIndex = (NSInteger)names.count;
            [names addObject:c.name ?: @""];
            [marks addObject:c.urls[0] ?: @""];
        }
    }
    YGEpisodeContext *ctx = nil;
    if (names.count > 1 && currentIndex >= 0) {
        ctx = [[YGEpisodeContext alloc] init];
        ctx.episodeNames = names;
        ctx.episodeMarks = marks;
        ctx.currentIndex = currentIndex;
        ctx.resolver = ^(NSString *mark, void (^done)(NSString *playURL, NSError *error)) {
            if (done) done(mark, nil); // 直播地址直通，无需解析
        };
    }

    // 主源失败可长按换源；倍速播放器带导航栏倍速按钮
    YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:ch.urls[0]
        title:ch.name context:ctx];
    [self.navigationController pushViewController:player animated:YES];
}

/// 当前可见 section 总数（与 numberOfSectionsInTableView 保持一致）
- (NSUInteger)numberOfSectionsForFlatten {
    if (!self.loaded) return 0;
    if (self.isSearching) return 1;
    return self.groups.count + (self.favChannels.count > 0 ? 1 : 0);
}

// 长按换源：多源频道的候选地址依次切换
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.loaded) return;
    YGLiveChannel *ch = [self channelsInSection:indexPath.section][indexPath.row];
    if (ch.urls.count <= 1) return;
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(switchSource:)];
    [cell addGestureRecognizer:lp];
}

- (void)switchSource:(UILongPressGestureRecognizer *)gr {
    UITableViewCell *cell = (UITableViewCell *)gr.view;
    NSIndexPath *indexPath = [self.tableView indexPathForCell:cell];
    if (indexPath == nil || !self.loaded) return;
    YGLiveChannel *ch = [self channelsInSection:indexPath.section][indexPath.row];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:ch.name
        message:@"选择播放源" preferredStyle:UIAlertControllerStyleAlert];
    for (NSUInteger i = 0; i < ch.urls.count && i < 6; i++) {
        NSString *u = ch.urls[i];
        NSString *label = [NSString stringWithFormat:@"源%lu: %@", (unsigned long)(i + 1), u];
        [alert addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:u title:ch.name];
            [self.navigationController pushViewController:player animated:YES];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark 索引条（分组多时右侧数字快速跳转）

- (NSArray<NSString *> *)sectionIndexTitlesForTableView:(UITableView *)tableView {
    if (!self.loaded || self.isSearching) return nil;
    NSInteger n = self.tableView.numberOfSections;
    if (n < 8) return nil; // 分组少时索引条无意义
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSInteger i = 0; i < n; i++) [titles addObject:[NSString stringWithFormat:@"%ld", (long)(i + 1)]];
    return titles;
}

- (NSInteger)tableView:(UITableView *)tableView sectionForSectionIndexTitle:(NSString *)title atIndex:(NSInteger)index {
    return index; // 索引与 section 一一对应
}

- (void)showNotice:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

@end
