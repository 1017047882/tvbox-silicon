// 收藏页 / 观看历史页
// 收藏：按源快照重建直连客户端 → 详情页；历史：点行直接续播该集。
// 均支持左滑删除。

#import <UIKit/UIKit.h>
#import "YGUserTab.h"
#import "YGModels.h"
#import "YGMediaClient.h"
#import "YGStore.h"
#import "YGDetailViewController.h"
#import "YGPlayback.h"
#import "YGBilibili.h"
#import "YGImageStore.h"

#pragma mark - 海报卡片 cell（批次 12k：收藏/历史统一）

/// 海报 48×64 圆角 6 + 名称 15pt + 副题 11pt 灰；卡片底圆角 12（复用防串图）
@interface YGRefCardCell : UITableViewCell
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIImageView *posterView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *subLabel;
@property (nonatomic, copy) NSString *picURL; ///< 复用防串图
@end

@implementation YGRefCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (self = [super initWithStyle:style reuseIdentifier:reuseIdentifier]) {
        self.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleGray;

        _cardView = [[UIView alloc] init];
        _cardView.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1.0];
        _cardView.layer.cornerRadius = 12.0;
        _cardView.clipsToBounds = YES;
        [self.contentView addSubview:_cardView];

        _posterView = [[UIImageView alloc] init];
        _posterView.contentMode = UIViewContentModeScaleAspectFill;
        _posterView.clipsToBounds = YES;
        _posterView.layer.cornerRadius = 6.0;
        _posterView.backgroundColor = [UIColor colorWithWhite:0.18 alpha:1.0];
        [_cardView addSubview:_posterView];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        _nameLabel.textColor = [UIColor whiteColor];
        [_cardView addSubview:_nameLabel];

        _subLabel = [[UILabel alloc] init];
        _subLabel.font = [UIFont systemFontOfSize:11.0];
        _subLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.5];
        [_cardView addSubview:_subLabel];

        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    self.cardView.frame = CGRectMake(12.0, 4.0, w - 24.0, h - 8.0);
    CGFloat cardW = w - 24.0;
    self.posterView.frame = CGRectMake(10.0, 6.0, 48.0, 64.0);
    CGFloat textX = 10.0 + 48.0 + 10.0;
    CGFloat textW = cardW - textX - 12.0;
    self.nameLabel.frame = CGRectMake(textX, 14.0, textW, 20.0);
    self.subLabel.frame = CGRectMake(textX, 38.0, textW, 15.0);
}

/// 秒数 → mm:ss（进度显示用）
+ (NSString *)clockString:(NSTimeInterval)seconds {
    NSInteger s = (NSInteger)seconds;
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(s / 60), (long)(s % 60)];
}

- (void)configureWithItem:(YGRefItem *)r displayName:(NSString *)displayName subText:(NSString *)subText {
    self.nameLabel.text = displayName ?: r.name ?: @"";
    self.subLabel.text = subText ?: @"";
    // 海报：异步取图，复用后 URL 已变则丢弃（maxPixel 96 = 48pt @2x）
    self.picURL = r.pic ?: @"";
    self.posterView.image = nil;
    NSString *url = self.picURL;
    if (url.length) {
        __weak YGRefCardCell *wself = self;
        [[YGImageStore shared] fetchImageForURLString:url maxPixel:96 completion:^(UIImage *image) {
            if (wself != nil && [wself.picURL isEqualToString:url] && image != nil) {
                wself.posterView.image = image;
            }
        }];
    }
}

@end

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

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 76.0; // 卡片行高：64 海报 + 上下 4pt 卡片边距
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YGRefCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"favCard"];
    if (cell == nil) {
        cell = [[YGRefCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"favCard"];
    }
    YGRefItem *r = [YGStore sharedStore].favorites[indexPath.row];
    [cell configureWithItem:r displayName:r.name subText:[NSString stringWithFormat:@"%@ · %@", r.sourceName ?: @"未知源", r.api ?: @""]];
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

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 76.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YGRefCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"histCard"];
    if (cell == nil) {
        cell = [[YGRefCardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"histCard"];
    }
    YGRefItem *r = [YGStore sharedStore].history[indexPath.row];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"MM-dd HH:mm";
    NSString *sub = [NSString stringWithFormat:@"%@ · 播放于 %@",
                     r.sourceName ?: @"未知源", [fmt stringFromDate:r.updatedAt]];
    if (r.position > 5.0) {
        sub = [NSString stringWithFormat:@"%@ · 看到 %@", sub, [YGRefCardCell clockString:r.position]];
    }
    NSString *displayName = r.detail.length ? [NSString stringWithFormat:@"%@ - %@", r.name ?: @"", r.detail] : r.name;
    [cell configureWithItem:r displayName:displayName subText:sub];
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
            player.startPosition = r.position; // 观看进度续播
            [self.navigationController pushViewController:player animated:YES];
        }];
        return;
    }
    YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:r.url
        title:r.detail.length ? [NSString stringWithFormat:@"%@ - %@", r.name, r.detail] : r.name];
    player.startPosition = r.position;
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
