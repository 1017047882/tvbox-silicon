// 收藏页 / 观看历史页
// 收藏：按源快照重建直连客户端 → 详情页；历史：点行直接续播该集。
// 均支持左滑删除。

#import <UIKit/UIKit.h>
#import "YGUserTab.h"
#import "YGModels.h"
#import "YGUIHelpers.h"
#import "YGMediaClient.h"
#import "YGStore.h"
#import "YGDetailViewController.h"
#import "YGPlayback.h"
#import "YGBilibili.h"

#pragma mark - 收藏页

@implementation YGFavoritesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"收藏";
    [[YGStore sharedStore] loadIfNeeded];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [YGStore sharedStore].favorites.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"fav"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"fav"];
        cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    YGStyleDarkCell(cell);
    YGRefItem *r = [YGStore sharedStore].favorites[indexPath.row];
    cell.textLabel.text = r.name;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@", r.sourceName ?: @"未知源", r.api];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    YGRefItem *r = [YGStore sharedStore].favorites[indexPath.row];
    YGSource *src = [[YGSource alloc] init];
    src.key = r.sourceKey; src.name = r.sourceName; src.api = r.api; src.type = r.type;
    src.ext = [[YGStore sharedStore] extForSourceKey:src.key];
    id<YGMediaClient> client = YGClientForSource(src);
    if (client == nil) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
            message:@"该源暂不支持直连" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    YGDetailViewController *detail = [[YGDetailViewController alloc] initWithClient:client
        itemId:r.itemId title:r.name];
    [self.navigationController pushViewController:detail animated:YES];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    [[YGStore sharedStore].favorites removeObjectAtIndex:indexPath.row];
    [[YGStore sharedStore] save];
    [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
}

@end

#pragma mark - 观看历史页

@implementation YGHistoryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"历史";
    [[YGStore sharedStore] loadIfNeeded];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [YGStore sharedStore].history.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"hist"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"hist"];
        cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    YGRefItem *r = [YGStore sharedStore].history[indexPath.row];
    YGStyleDarkCell(cell);
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"MM-dd HH:mm";
    cell.textLabel.text = r.detail.length
        ? [NSString stringWithFormat:@"%@ - %@", r.name, r.detail]
        : r.name;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · 播放于 %@",
                                 r.sourceName ?: @"未知源", r.api ?: @"", [fmt stringFromDate:r.updatedAt]];
    return cell;
}

/// 续播：直接播放记录的集地址（倍速播放器）
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    YGRefItem *r = [YGStore sharedStore].history[indexPath.row];
    if (r.url.length == 0) { [self showNotice:@"记录的播放地址无效（可能来自旧配置）"]; return; }
    // type 4：记录的是分 P 地址（CDN 直链已过期），按源快照重解析后播放
    if (r.type == 4) {
        YGSource *src = [[YGSource alloc] init];
        src.key = r.sourceKey ?: @"";
        src.name = r.sourceName ?: @"";
        src.api = r.api ?: @"";
        src.type = r.type;
        src.ext = [[YGStore sharedStore] extForSourceKey:r.sourceKey ?: @""] ?: @"";
        [YGBilibiliClient resolvePlayForSource:src address:r.url
            handler:^(NSString *url, NSDictionary *headers, NSError *error) {
            // handler 已在主队列
            if (error != nil || url.length == 0) {
                [self showNotice:error.localizedDescription ?: @"播放解析失败"];
                return;
            }
            YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:url
                title:r.detail.length ? [NSString stringWithFormat:@"%@ - %@", r.name, r.detail] : r.name];
            [self.navigationController pushViewController:player animated:YES];
        }];
        return;
    }
    YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:r.url
        title:r.detail.length ? [NSString stringWithFormat:@"%@ - %@", r.name, r.detail] : r.name];
    [self.navigationController pushViewController:player animated:YES];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    [[YGStore sharedStore].history removeObjectAtIndex:indexPath.row];
    [[YGStore sharedStore] save];
    [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
}

- (void)showNotice:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
