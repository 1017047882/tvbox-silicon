// 详情页：信息 + 播放分组（每个来源一组剧集），点剧集进 AVPlayer 播放。
// 收藏按钮（按源快照存储）；播放自动记观看历史（可从历史 Tab 续播）。
// 播放地址为直链（m3u8/mp4 等，Tier 0 由客户端解析拿到），AVFoundation 系统硬解。

#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>
#import "YGDetailViewController.h"
#import "YGModels.h"
#import "YGStore.h"

NS_ASSUME_NONNULL_BEGIN

@interface YGDetailViewController ()
@property (nonatomic, strong) YGCmsClient *client;
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, strong, nullable) YGVideoDetail *detail;
@end

@implementation YGDetailViewController

- (instancetype)initWithClient:(YGCmsClient *)client itemId:(NSString *)itemId title:(NSString *)title {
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
        [sself.tableView reloadData];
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
    if (section == 0) return 4; // 简介 / 演员 / 导演 / 年份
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
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"info"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"info"];
            cell.textLabel.font = [UIFont systemFontOfSize:14.0];
            cell.textLabel.numberOfLines = 0;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        switch (indexPath.row) {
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
    if (self.detail != nil && indexPath.section == 0 && indexPath.row == 0) {
        // 简介行自适应：给一个较大的估算高度，SystemLayout 自动裁剪
        return 90.0;
    }
    return UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.detail == nil || indexPath.section == 0) return;
    NSArray<NSString *> *ep = self.detail.playGroups[indexPath.section - 1].episodes[indexPath.row];
    if (ep.count < 2 || ep[1].length == 0) return;

    NSURL *url = [NSURL URLWithString:ep[1]];
    if (url == nil) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法播放"
            message:@"播放地址无效" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    // 记录观看历史（供历史 Tab 续播）
    YGSource *src = self.client.source;
    [[YGStore sharedStore] addHistoryForSourceKey:src.key ?: src.api
        sourceName:src.name api:src.api type:src.type
        itemId:self.itemId name:self.detail.name ?: self.title ?: @""
        episode:ep[0] url:ep[1]];

    AVPlayerViewController *player = [[AVPlayerViewController alloc] init];
    player.player = [AVPlayer playerWithURL:url];
    player.title = ep[0].length ? ep[0] : self.detail.name;
    [self.navigationController pushViewController:player animated:YES];
}

@end
