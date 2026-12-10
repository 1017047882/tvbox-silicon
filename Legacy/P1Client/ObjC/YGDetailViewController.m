// 详情页：信息 + 播放分组（每个来源一组剧集），点剧集进 AVPlayer 播放。
// 收藏按钮（按源快照存储）；播放自动记观看历史（可从历史 Tab 续播）。
// 播放地址为直链（m3u8/mp4 等，Tier 0 由客户端解析拿到），AVFoundation 系统硬解。

#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>
#import "YGDetailViewController.h"
#import "YGModels.h"
#import "YGStore.h"
#import "YGPlayback.h"
#import "YGImageStore.h"
#import "YGSpiderClient.h"
#import "YGBilibili.h"

@interface YGDetailViewController ()
@property (nonatomic, strong) id<YGMediaClient> client;
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, strong, nullable) YGVideoDetail *detail;
@property (nonatomic, strong, nullable) YGRefItem *resumeItem; ///< 上次播放记录（续播行）
@end

@implementation YGDetailViewController

- (instancetype)initWithClient:(id<YGMediaClient>)client itemId:(NSString *)itemId title:(NSString *)title {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        _client = client;
        _itemId = [itemId copy];
        self.title = title ?: @"详情";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self updateFavoriteButton];
    [self loadDetail];
}

/// 收藏按钮状态随当前收藏集变化
- (void)updateFavoriteButton {
    NSString *sourceKey = self.client.source.key ?: self.client.source.api;
    BOOL fav = [[YGStore sharedStore] isFavoritedSourceKey:sourceKey itemId:self.itemId];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:fav ? @"已收藏" : @"收藏"
        style:UIBarButtonItemStylePlain
        target:self action:@selector(favoriteTapped)];
}

- (void)favoriteTapped {
    YGSource *src = self.client.source;
    NSString *sourceKey = src.key ?: src.api;
    NSString *name = self.detail.name ?: self.title ?: @"";
    BOOL nowFav = [[YGStore sharedStore] toggleFavoriteForSourceKey:sourceKey
        sourceName:src.name api:src.api type:src.type itemId:self.itemId name:name];
    self.navigationItem.rightBarButtonItem.title = nowFav ? @"已收藏" : @"收藏";
}

- (void)loadDetail {
    __weak typeof(self) wself = self;
    [self.client fetchDetail:self.itemId handler:^(YGVideoDetail *detail, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        if (error != nil || detail == nil) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"详情加载失败"
                message:error.localizedDescription ?: @"无数据" preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [sself presentViewController:alert animated:YES completion:nil];
            return;
        }
        sself.detail = detail;
        sself.title = detail.name;
        // 续播：查观看历史中本视频最近一次记录
        YGSource *src = sself.client.source;
        sself.resumeItem = [[YGStore sharedStore] historyForSourceKey:src.key ?: src.api
                                                               itemId:sself.itemId];
        [sself.tableView reloadData];
        [sself loadPosterIfNeeded];
    }];
}

#pragma mark - 海报

/// 表头海报：120x180 展示，解码限 300px 最长边（内存敏感）
- (void)loadPosterIfNeeded {
    if (self.detail.pic.length == 0 || self.tableView.tableHeaderView != nil) return;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 196)];
    UIImageView *poster = [[UIImageView alloc] initWithFrame:CGRectMake((header.bounds.size.width - 120) / 2.0, 8, 120, 180)];
    poster.contentMode = UIViewContentModeScaleAspectFill;
    poster.clipsToBounds = YES;
    poster.backgroundColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    [header addSubview:poster];
    self.tableView.tableHeaderView = header;

    __weak UIImageView *wposter = poster;
    NSString *picURL = self.detail.pic;
    [[YGImageStore shared] fetchImageForURLString:picURL maxPixel:300 completion:^(UIImage *image) {
        if (image != nil && wposter != nil) wposter.image = image;
    }];
}

#pragma mark - 数据源
// 布局：section 0 = 信息（简介/演员/导演/年份），每个播放分组一个 section

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (self.detail == nil) return 1;
    return 1 + self.detail.playGroups.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.detail == nil) return nil;
    if (section == 0) return @"信息";
    return self.detail.playGroups[section - 1].name ?: @"播放";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.detail == nil) return 1;
    if (section == 0) return (self.resumeItem != nil ? 5 : 4); // [上次播放] 简介 / 演员 / 导演 / 年份
    return self.detail.playGroups[section - 1].episodes.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.detail == nil) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"loading"];
        if (cell == nil) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"loading"];
        cell.textLabel.text = @"加载中…";
        return cell;
    }
    if (indexPath.section == 0) {
        // 续播行：有历史记录时占位第 0 行
        if (self.resumeItem != nil && indexPath.row == 0) {
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"resume"];
            if (cell == nil) {
                cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"resume"];
                cell.textLabel.font = [UIFont systemFontOfSize:15.0];
                cell.textLabel.textColor = [UIColor colorWithRed:0.1 green:0.5 blue:0.3 alpha:1.0];
            }
            cell.textLabel.text = [NSString stringWithFormat:@"续播：%@（%@）",
                                   self.resumeItem.detail ?: @"上集", self.resumeItem.sourceName ?: @""];
            cell.textLabel.numberOfLines = 1;
            return cell;
        }
        NSInteger row = indexPath.row - (self.resumeItem != nil ? 1 : 0);
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"info"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"info"];
            cell.textLabel.font = [UIFont systemFontOfSize:14.0];
            cell.textLabel.numberOfLines = 0;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        switch (row) {
            case 0:  cell.textLabel.text = [NSString stringWithFormat:@"简介：%@", self.detail.summary ?: @"-"]; break;
            case 1:  cell.textLabel.text = [NSString stringWithFormat:@"演员：%@", self.detail.actor ?: @"-"]; break;
            case 2:  cell.textLabel.text = [NSString stringWithFormat:@"导演：%@", self.detail.director ?: @"-"]; break;
            default: cell.textLabel.text = [NSString stringWithFormat:@"年份：%@", self.detail.year ?: @"-"]; break;
        }
        return cell;
    }
    // 剧集行
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ep"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ep"];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    }
    NSArray<NSString *> *ep = self.detail.playGroups[indexPath.section - 1].episodes[indexPath.row];
    cell.textLabel.text = ep[0].length ? ep[0] : ep[1];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.detail != nil && indexPath.section == 0) {
        if (self.resumeItem != nil && indexPath.row == 0) return 40.0; // 续播行
        if (indexPath.row == (self.resumeItem != nil ? 1 : 0)) {
            return 90.0; // 简介行自适应：给一个较大的估算高度，SystemLayout 自动裁剪
        }
    }
    return UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.detail == nil || indexPath.section == 0) {
        // 续播行
        if (self.detail != nil && indexPath.section == 0 && self.resumeItem != nil && indexPath.row == 0) {
            [self playResumeItem];
        }
        return;
    }
    NSArray<NSString *> *ep = self.detail.playGroups[indexPath.section - 1].episodes[indexPath.row];
    if (ep.count < 2 || ep[1].length == 0) return;
    NSString *flag = self.detail.playGroups[indexPath.section - 1].name ?: @"";

    // type 3（脚本端口）：ep[1] 是剧集标识，先经 spider 解析真实播放地址
    // type 4（Bilibili 原生源）：ep[1] 是 "<aid>_<cid>"，经 playurl 解析直链
    YGSource *src = self.client.source;
    if (src.type == 3) {
        [self playSpiderEpisode:src flag:flag mark:ep[0] mark2:ep[1]];
        return;
    }
    if (src.type == 4) {
        [self playBilibiliEpisode:src mark:ep[0] mark2:ep[1]];
        return;
    }

    // 记录观看历史（供历史 Tab 续播）
    [[YGStore sharedStore] addHistoryForSourceKey:src.key ?: src.api
        sourceName:src.name api:src.api type:src.type
        itemId:self.itemId name:self.detail.name ?: self.title ?: @""
        flag:flag episode:ep[0] url:ep[1]];
    self.resumeItem = [[YGStore sharedStore] historyForSourceKey:src.key ?: src.api itemId:self.itemId];

    YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:ep[1]
        title:ep[0].length ? ep[0] : self.detail.name];
    [self.navigationController pushViewController:player animated:YES];
}

/// type 3 播放：resolvePlay → 记历史（真实地址）→ 播放；parse=1 的嗅探播放本版不支持
- (void)playSpiderEpisode:(YGSource *)src flag:(NSString *)flag mark:(NSString *)epName mark2:(NSString *)epMark {
    [self showBusy:YES];
    __weak typeof(self) wself = self;
    [YGSpiderClient resolvePlayForSource:src flag:flag play:epMark
        handler:^(NSString *url, BOOL needsParse, NSDictionary *headers, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        [sself showBusy:NO];
        if (error != nil || (url.length == 0 && !needsParse)) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"播放解析失败"
                message:error.localizedDescription ?: @"未取得播放地址" preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [sself presentViewController:alert animated:YES completion:nil];
            return;
        }
        if (needsParse) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"暂不支持"
                message:@"该线路返回的是待嗅探地址（parse=1），后续版本支持" preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [sself presentViewController:alert animated:YES completion:nil];
            return;
        }
        // 记录观看历史（真实地址，历史 Tab 直接续播）
        [[YGStore sharedStore] addHistoryForSourceKey:src.key ?: src.api
            sourceName:src.name api:src.api type:src.type
            itemId:sself.itemId name:sself.detail.name ?: sself.title ?: @""
            flag:flag episode:epName url:url];
        sself.resumeItem = [[YGStore sharedStore] historyForSourceKey:src.key ?: src.api itemId:sself.itemId];

        YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:url
            title:epName.length ? epName : sself.detail.name];
        [sself.navigationController pushViewController:player animated:YES];
    }];
}

/// type 4 播放：playurl 解析直链 → 记历史 → 播放
- (void)playBilibiliEpisode:(YGSource *)src mark:(NSString *)epName mark2:(NSString *)epMark {
    [self showBusy:YES];
    __weak typeof(self) wself = self;
    [YGBilibiliClient resolvePlayForSource:src address:epMark
        handler:^(NSString *url, NSDictionary *headers, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        [sself showBusy:NO];
        if (error != nil || url.length == 0) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"播放解析失败"
                message:error.localizedDescription ?: @"未取得播放地址" preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [sself presentViewController:alert animated:YES completion:nil];
            return;
        }
        // 记录观看历史：B 站记分 P 地址（"<aid>_<cid>"），CDN 直链几分钟即过期，
        // 续播时按地址重 resolve（播放链路走回环代理，此处只落库标记地址）
        [[YGStore sharedStore] addHistoryForSourceKey:src.key ?: src.api
            sourceName:src.name api:src.api type:src.type
            itemId:sself.itemId name:sself.detail.name ?: sself.title ?: @""
            flag:@"B站" episode:epName url:epMark];
        sself.resumeItem = [[YGStore sharedStore] historyForSourceKey:src.key ?: src.api itemId:sself.itemId];

        YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:url
            title:epName.length ? epName : sself.detail.name];
        [sself.navigationController pushViewController:player animated:YES];
    }];
}

/// 菊花提示（resolve 期间）
- (void)showBusy:(BOOL)busy {
    if (busy) {
        [self.view endEditing:YES];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:@"解析播放地址…"
            preferredStyle:UIAlertControllerStyleAlert];
        // 1GB 设备：仅文字提示，不加转轮动画
        alert.view.tag = 0x5947; // 'YG'
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        [self.presentedViewController dismissViewControllerAnimated:YES completion:nil];
    }
}

/// 续播上次记录的集（重记历史刷新时间戳）
- (void)playResumeItem {
    if (self.resumeItem.url.length == 0) return;
    YGSource *src = self.client.source;
    // type 4：历史记的是分 P 地址而非 CDN 直链（会过期），续播前按地址重解析
    if (src.type == 4) {
        [self playBilibiliEpisode:src
                             mark:self.resumeItem.detail ?: @""
                            mark2:self.resumeItem.url];
        return;
    }
    [[YGStore sharedStore] addHistoryForSourceKey:src.key ?: src.api
        sourceName:src.name api:src.api type:src.type
        itemId:self.itemId name:self.resumeItem.name ?: (self.detail.name ?: @"")
        flag:self.resumeItem.flag ?: @""
        episode:self.resumeItem.detail ?: @"" url:self.resumeItem.url];
    YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:self.resumeItem.url
        title:[NSString stringWithFormat:@"%@ - %@", self.resumeItem.name ?: @"", self.resumeItem.detail ?: @"续播"]];
    [self.navigationController pushViewController:player animated:YES];
}

@end
