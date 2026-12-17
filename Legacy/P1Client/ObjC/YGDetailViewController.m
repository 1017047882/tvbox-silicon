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
#import "YGSniffer.h"
#import "YGMediaProxy.h"
#import "YGTheme.h"

@interface YGDetailViewController ()
@property (nonatomic, strong) id<YGMediaClient> client;
@property (nonatomic, copy) NSString *itemId;
@property (nonatomic, strong, nullable) YGVideoDetail *detail;
@property (nonatomic, strong, nullable) YGRefItem *resumeItem; ///< 上次播放记录（续播行）
// 暗色版式（批次 12b：上游 DiscoverDetailView 风格）
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIImageView *posterView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UIButton *resumeButton;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) NSMutableArray<UIView *> *epGrids;    ///< 每播放分组一个 wrap 容器
@property (nonatomic, strong) NSMutableArray<NSMutableArray<UIButton *> *> *epButtons; ///< 按组按钮
@property (nonatomic, strong) NSMutableArray<UILabel *> *groupLabels;
@end

@implementation YGDetailViewController

- (instancetype)initWithClient:(id<YGMediaClient>)client itemId:(NSString *)itemId title:(NSString *)title {
    self = [super init];
    if (self) {
        _client = client;
        _itemId = [itemId copy];
        self.title = title ?: @"详情";
        _epGrids = [NSMutableArray array];
        _epButtons = [NSMutableArray array];
        _groupLabels = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self buildDarkUI];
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
        sourceName:src.name api:src.api type:src.type itemId:self.itemId name:name
        pic:self.detail.pic];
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
        [sself fillContent];
        [sself loadPosterIfNeeded];
    }];
}

#pragma mark - 暗色版式（上游 DiscoverDetailView 风格）

- (void)buildDarkUI {
    self.view.backgroundColor = [YGTheme background];
    self.scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];

    self.posterView = [[UIImageView alloc] init];
    self.posterView.contentMode = UIViewContentModeScaleAspectFill;
    self.posterView.clipsToBounds = YES;
    self.posterView.layer.cornerRadius = 12.0;
    self.posterView.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
    self.posterView.hidden = YES;
    [self.scrollView addSubview:self.posterView];

    self.nameLabel = [[UILabel alloc] init];
    self.nameLabel.font = [UIFont systemFontOfSize:28.0 weight:UIFontWeightSemibold];
    self.nameLabel.textColor = [UIColor whiteColor];
    self.nameLabel.textAlignment = NSTextAlignmentCenter;
    self.nameLabel.numberOfLines = 0;
    [self.scrollView addSubview:self.nameLabel];

    self.metaLabel = [[UILabel alloc] init];
    self.metaLabel.font = [UIFont systemFontOfSize:12.0];
    self.metaLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    self.metaLabel.textAlignment = NSTextAlignmentCenter;
    self.metaLabel.numberOfLines = 2;
    [self.scrollView addSubview:self.metaLabel];

    self.resumeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.resumeButton.layer.cornerRadius = 16.0;
    self.resumeButton.layer.borderWidth = 1.0;
    self.resumeButton.layer.borderColor = [UIColor colorWithRed:0.25 green:0.75 blue:0.45 alpha:1.0].CGColor;
    self.resumeButton.titleLabel.font = [UIFont systemFontOfSize:13.0];
    [self.resumeButton setTitleColor:[UIColor colorWithRed:0.4 green:0.9 blue:0.6 alpha:1.0] forState:UIControlStateNormal];
    self.resumeButton.contentEdgeInsets = UIEdgeInsetsMake(6, 14, 6, 14);
    [self.resumeButton addTarget:self action:@selector(playResumeItem) forControlEvents:UIControlEventTouchUpInside];
    self.resumeButton.hidden = YES;
    [self.scrollView addSubview:self.resumeButton];

    self.playButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.playButton.layer.cornerRadius = 20.0;
    self.playButton.backgroundColor = [YGTheme accent];
    self.playButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    [self.playButton setTitle:@"播放" forState:UIControlStateNormal];
    [self.playButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.playButton.contentEdgeInsets = UIEdgeInsetsMake(10, 28, 10, 28);
    [self.playButton addTarget:self action:@selector(playFirstEpisode) forControlEvents:UIControlEventTouchUpInside];
    self.playButton.hidden = YES;
    [self.scrollView addSubview:self.playButton];

    self.summaryLabel = [[UILabel alloc] init];
    self.summaryLabel.font = [UIFont systemFontOfSize:12.0];
    self.summaryLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.6];
    self.summaryLabel.numberOfLines = 0;
    [self.scrollView addSubview:self.summaryLabel];
}

/// 详情到达：填充文字 + 按播放分组构建选集 wrap 网格 + 重排
- (void)fillContent {
    YGVideoDetail *d = self.detail;
    self.nameLabel.text = d.name ?: @"";
    NSMutableArray<NSString *> *meta = [NSMutableArray array];
    if (d.year.length) [meta addObject:d.year];
    if (d.director.length) [meta addObject:[NSString stringWithFormat:@"导演：%@", d.director]];
    if (d.actor.length) [meta addObject:[NSString stringWithFormat:@"演员：%@", d.actor]];
    self.metaLabel.text = [meta componentsJoinedByString:@" · "];
    self.summaryLabel.text = d.summary.length ? d.summary : @"暂无简介";
    self.playButton.hidden = NO;
    self.resumeButton.hidden = self.resumeItem == nil;
    if (self.resumeItem != nil) {
        [self.resumeButton setTitle:[NSString stringWithFormat:@"续播：%@", self.resumeItem.detail ?: @"上集"]
                           forState:UIControlStateNormal];
    }
    // 清旧分组
    for (UIView *v in self.epGrids) [v removeFromSuperview];
    for (UILabel *l in self.groupLabels) [l removeFromSuperview];
    [self.epGrids removeAllObjects];
    [self.epButtons removeAllObjects];
    [self.groupLabels removeAllObjects];
    for (YGPlayGroup *group in d.playGroups) {
        UILabel *title = [[UILabel alloc] init];
        title.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        title.textColor = [UIColor whiteColor];
        title.text = group.name ?: @"播放";
        [self.scrollView addSubview:title];
        [self.groupLabels addObject:title];

        UIView *grid = [[UIView alloc] init];
        NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
        for (NSUInteger i = 0; i < group.episodes.count; i++) {
            NSArray<NSString *> *ep = group.episodes[i];
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
            btn.layer.cornerRadius = 8.0;
            btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
            btn.titleLabel.font = [UIFont systemFontOfSize:12.0];
            [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            btn.contentEdgeInsets = UIEdgeInsetsMake(6, 10, 6, 10);
            [btn setTitle:(ep[0].length ? ep[0] : ep[1]) forState:UIControlStateNormal];
            btn.tag = i;
            [btn addTarget:self action:@selector(episodeTapped:) forControlEvents:UIControlEventTouchUpInside];
            [grid addSubview:btn];
            [buttons addObject:btn];
        }
        [self.scrollView addSubview:grid];
        [self.epGrids addObject:grid];
        [self.epButtons addObject:buttons];
    }
    [self relayoutContent];
}

/// wrap 网格重排（旋转/首建共用）：海报头 → 信息 → 按钮 → 分组网格
- (void)relayoutContent {
    CGFloat width = self.view.bounds.size.width;
    if (width <= 0) return;
    CGFloat inset = 16.0;
    CGFloat contentW = width - inset * 2;
    CGFloat y = 16.0;
    CGFloat posterW = MIN(160.0, contentW / 2.0);
    if (!self.posterView.hidden) {
        self.posterView.frame = CGRectMake((width - posterW) / 2.0, y, posterW, posterW * 1.5);
        y = CGRectGetMaxY(self.posterView.frame) + 14.0;
    }
    self.nameLabel.frame = CGRectMake(inset, y, contentW, 1000);
    [self.nameLabel sizeToFit];
    {
        CGRect f = self.nameLabel.frame;
        self.nameLabel.frame = CGRectMake(inset, y, contentW, MAX(f.size.height, 34.0)); // 恢复全宽保证居中
    }
    y = CGRectGetMaxY(self.nameLabel.frame) + 6.0;
    CGFloat metaH = [self.metaLabel.text boundingRectWithSize:CGSizeMake(contentW, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin
        attributes:@{ NSFontAttributeName: self.metaLabel.font } context:nil].size.height + 2.0;
    self.metaLabel.frame = CGRectMake(inset, y, contentW, MAX(metaH, 16.0));
    y = CGRectGetMaxY(self.metaLabel.frame) + 12.0;
    if (!self.resumeButton.hidden) {
        [self.resumeButton sizeToFit];
        self.resumeButton.frame = CGRectMake((width - CGRectGetWidth(self.resumeButton.frame)) / 2.0, y,
                                             CGRectGetWidth(self.resumeButton.frame), CGRectGetHeight(self.resumeButton.frame) + 12.0);
        y = CGRectGetMaxY(self.resumeButton.frame) + 10.0;
    }
    if (!self.playButton.hidden) {
        [self.playButton sizeToFit];
        self.playButton.frame = CGRectMake((width - CGRectGetWidth(self.playButton.frame)) / 2.0, y,
                                           CGRectGetWidth(self.playButton.frame) + 20.0, CGRectGetHeight(self.playButton.frame) + 14.0);
        y = CGRectGetMaxY(self.playButton.frame) + 14.0;
    }
    CGFloat summaryH = [self.summaryLabel.text boundingRectWithSize:CGSizeMake(contentW, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin
        attributes:@{ NSFontAttributeName: self.summaryLabel.font } context:nil].size.height + 2.0;
    self.summaryLabel.frame = CGRectMake(inset, y, contentW, MAX(summaryH, 16.0));
    y = CGRectGetMaxY(self.summaryLabel.frame) + 18.0;
    for (NSUInteger g = 0; g < self.epGrids.count; g++) {
        UILabel *title = self.groupLabels[g];
        title.frame = CGRectMake(inset, y, contentW, 20.0);
        y = CGRectGetMaxY(title.frame) + 10.0;
        UIView *grid = self.epGrids[g];
        NSArray<UIButton *> *buttons = self.epButtons[g];
        // wrap 排布：按钮 y 必须随换行推进（此前写死 y=0，折行后第二行整体叠在第一行上）
        CGFloat bx = 0.0, by = 0.0, rowH = 0.0;
        for (UIButton *btn in buttons) {
            [btn sizeToFit];
            CGSize size = btn.bounds.size;
            size.width = MAX(size.width + 4.0, 64.0);
            size.height = 30.0;
            if (bx > 0 && bx + size.width > contentW) { bx = 0.0; by += rowH + 8.0; rowH = 0.0; }
            btn.frame = CGRectMake(bx, by, size.width, size.height);
            bx += size.width + 8.0;
            rowH = MAX(rowH, size.height);
        }
        CGFloat gridH = by + rowH;
        grid.frame = CGRectMake(inset, CGRectGetMaxY(title.frame) + 10.0, contentW, MAX(gridH, 0.0));
        y = CGRectGetMaxY(grid.frame) + 18.0;
    }
    y += 40.0;
    self.scrollView.contentSize = CGSizeMake(width, MAX(y, self.scrollView.bounds.size.height));
}

/// 海报贴图（解码限 300px 最长边，内存敏感）；取消隐藏后必须重排（否则 frame 仍为零不可见）
- (void)loadPosterIfNeeded {
    if (self.detail.pic.length == 0 || self.posterView.image != nil) return;
    BOOL wasHidden = self.posterView.hidden;
    self.posterView.hidden = NO;
    __weak UIImageView *wposter = self.posterView;
    NSString *picURL = self.detail.pic;
    [[YGImageStore shared] fetchImageForURLString:picURL maxPixel:300 completion:^(UIImage *image) {
        if (image != nil && wposter != nil) wposter.image = image;
    }];
    if (wasHidden) [self relayoutContent];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    self.scrollView.frame = self.view.bounds;
    [self relayoutContent];
}

#pragma mark - 播放入口

/// 「播放」大按钮：第 1 分组第 1 集
- (void)playFirstEpisode {
    if (self.detail.playGroups.count == 0 || self.detail.playGroups[0].episodes.count == 0) return;
    [self playEpisodeAtGroup:0 episode:0];
}

/// 选集按钮
- (void)episodeTapped:(UIButton *)sender {
    UIView *grid = sender.superview;
    NSUInteger groupIndex = [self.epGrids indexOfObject:grid];
    if (groupIndex == NSNotFound || groupIndex >= self.detail.playGroups.count) return;
    [self playEpisodeAtGroup:groupIndex episode:sender.tag];
}

/// 统一分发：type 3 走 spider 解析、type 4 走 playurl、其余直链
- (void)playEpisodeAtGroup:(NSUInteger)groupIndex episode:(NSUInteger)epIndex {
    if (self.detail == nil || groupIndex >= self.detail.playGroups.count) return;
    YGPlayGroup *group = self.detail.playGroups[groupIndex];
    if (epIndex >= group.episodes.count) return;
    NSArray<NSString *> *ep = group.episodes[epIndex];
    if (ep.count < 2 || ep[1].length == 0) return;
    NSString *flag = group.name ?: @"";
    YGSource *src = self.client.source;
    // 剧集上下文：播放器内上一集/下一集切集（resolver 按源类型解析）
    YGEpisodeContext *ctx = [self contextForGroupIndex:groupIndex currentIndex:(NSInteger)epIndex];
    if (src.type == 3) {
        [self playSpiderEpisode:src flag:flag mark:ep[0] mark2:ep[1] context:ctx];
        return;
    }
    if (src.type == 4) {
        [self playBilibiliEpisode:src mark:ep[0] mark2:ep[1] context:ctx];
        return;
    }
    [self recordHistoryForFlag:flag episode:ep[0] url:ep[1]];
    YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:ep[1]
        title:ep[0].length ? ep[0] : self.detail.name context:ctx];
    [self attachEpisodeHistoryCallback:player flag:flag];
    [self.navigationController pushViewController:player animated:YES];
}

/// 记录观看历史 + 刷新续播条目（播放入口与播放器内切集共用）
- (void)recordHistoryForFlag:(NSString *)flag episode:(NSString *)episode url:(NSString *)url {
    YGSource *src = self.client.source;
    [[YGStore sharedStore] addHistoryForSourceKey:src.key ?: src.api
        sourceName:src.name api:src.api type:src.type
        itemId:self.itemId name:self.detail.name ?: self.title ?: @""
        flag:flag episode:episode url:url
        pic:self.detail.pic];
    self.resumeItem = [[YGStore sharedStore] historyForSourceKey:src.key ?: src.api itemId:self.itemId];
}

/// 播放器内切集后记历史（type 4 记分 P 标记而非会过期的 CDN 直链）+ 观看进度回写
- (void)attachEpisodeHistoryCallback:(YGPlayerViewController *)player flag:(NSString *)flag {
    YGSource *src = self.client.source;
    __weak typeof(self) wself = self;
    player.onEpisodeChanged = ^(NSString *episodeName, NSString *episodeMark, NSString *resolvedURL) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        [sself recordHistoryForFlag:flag episode:episodeName url:(src.type == 4 ? episodeMark : resolvedURL)];
    };
    player.onProgressChanged = ^(NSString *episodeName, double seconds) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        [[YGStore sharedStore] updateHistoryPositionForSourceKey:src.key ?: src.api
            itemId:sself.itemId episode:episodeName position:seconds];
    };
}

/// 构建播放器剧集上下文：resolver 按源类型解析直链（CMS 直链 / spider resolvePlay / B 站 playurl）
- (YGEpisodeContext *)contextForGroupIndex:(NSUInteger)groupIndex currentIndex:(NSInteger)currentIndex {
    if (self.detail == nil || groupIndex >= self.detail.playGroups.count) return nil;
    YGPlayGroup *group = self.detail.playGroups[groupIndex];
    if (group.episodes.count == 0) return nil;
    YGSource *src = self.client.source;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableArray<NSString *> *marks = [NSMutableArray array];
    for (NSArray<NSString *> *ep in group.episodes) {
        [names addObject:ep.count > 0 ? ep[0] : @""];
        [marks addObject:ep.count > 1 ? ep[1] : @""];
    }
    YGEpisodeContext *ctx = [[YGEpisodeContext alloc] init];
    ctx.episodeNames = names;
    ctx.episodeMarks = marks;
    ctx.currentIndex = currentIndex;
    NSString *flag = group.name ?: @"";
    __weak typeof(self) wself = self;
    ctx.resolver = ^(NSString *mark, void (^done)(NSString *playURL, NSError *error)) {
        __strong typeof(wself) sself = wself;
        if (sself == nil || done == nil) return;
        if (src.type == 3) {
            [YGSpiderClient resolvePlayForSource:src flag:flag play:mark
                handler:^(NSString *url, BOOL needsParse, NSDictionary *headers, NSError *error) {
                if (needsParse && url.length > 0) {
                    // 嗅探线路：播放器内切集同样走网页捕获
                    [sself sniffPlayURL:url completion:^(NSString *playURL, NSError *serr) {
                        done(playURL, serr);
                    }];
                } else if (needsParse) {
                    done(nil, YGError(YGErrorCodeUpstream, @"该线路返回待嗅探地址但无网页链接"));
                } else {
                    done(url, error);
                }
            }];
            return;
        }
        if (src.type == 4) {
            [YGBilibiliClient resolvePlayForSource:src address:mark
                handler:^(NSString *url, NSDictionary *headers, NSError *error) {
                done(url, error);
            }];
            return;
        }
        done(mark, nil); // CMS 直链：标记即可播地址
    };
    return ctx;
}

/// parse=1 线路：嗅探网页捕获真实直链 → 回环代理带 Referer/UA（防盗链站点直连会 403）
- (void)sniffPlayURL:(NSString *)page completion:(void (^)(NSString *playURL, NSError *error))done {
    [YGSniffer sniffPageURL:page timeout:15.0 completion:^(NSString *play, NSError *error) {
        if (error != nil || play.length == 0) {
            done(nil, error ?: YGError(YGErrorCodeUpstream, @"嗅探失败"));
            return;
        }
        NSDictionary *headers = @{
            @"Referer": page ?: @"",
            @"User-Agent": @"Mozilla/5.0 (iPhone; CPU iPhone OS 14_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/14.0 Mobile/15E148 Safari/604.1",
        };
        NSString *wrapped = [[YGMediaProxy shared] proxyURLFor:play headers:headers error:NULL];
        done(wrapped ?: play, nil); // 代理包装失败回退原始地址（保留可诊断性）
    }];
}

/// type 3 播放：resolvePlay → 记历史（真实地址）→ 播放；parse=1 走嗅探
- (void)playSpiderEpisode:(YGSource *)src flag:(NSString *)flag mark:(NSString *)epName mark2:(NSString *)epMark context:(YGEpisodeContext *)context {
    [self showBusy:YES];
    __weak typeof(self) wself = self;
    [YGSpiderClient resolvePlayForSource:src flag:flag play:epMark
        handler:^(NSString *url, BOOL needsParse, NSDictionary *headers, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        if (error != nil || (url.length == 0 && !needsParse)) {
            NSString *message = error.localizedDescription ?: @"未取得播放地址";
            [sself closeBusyThen:^{
                [sself showAlertTitle:@"播放解析失败" message:message];
            }];
            return;
        }
        if (needsParse) {
            // 嗅探线路：保持「解析播放地址…」提示直至捕获或超时（批次 12l）
            NSString *page = url;
            [sself sniffPlayURL:page completion:^(NSString *playURL, NSError *serr) {
                if (serr != nil || playURL.length == 0) {
                    NSString *message = serr.localizedDescription ?: @"未捕获视频地址";
                    [sself closeBusyThen:^{
                        [sself showAlertTitle:@"嗅探失败" message:message];
                    }];
                    return;
                }
                // 记录观看历史（嗅探到的真实地址）
                [sself recordHistoryForFlag:flag episode:epName url:playURL];
                [sself closeBusyThen:^{
                    YGPlayerViewController *player = [[YGPlayerViewController alloc]
                        initWithURLString:playURL
                        title:epName.length ? epName : sself.detail.name context:context];
                    [sself attachEpisodeHistoryCallback:player flag:flag];
                    [sself.navigationController pushViewController:player animated:YES];
                }];
            }];
            return;
        }
        // 记录观看历史（真实地址，历史 Tab 直接续播）
        NSString *resolvedURL = url;
        [sself closeBusyThen:^{
            [sself recordHistoryForFlag:flag episode:epName url:resolvedURL];
            YGPlayerViewController *player = [[YGPlayerViewController alloc]
                initWithURLString:resolvedURL
                title:epName.length ? epName : sself.detail.name context:context];
            [sself attachEpisodeHistoryCallback:player flag:flag];
            [sself.navigationController pushViewController:player animated:YES];
        }];
    }];
}

/// type 4 播放：playurl 解析直链 → 记历史 → 播放
- (void)playBilibiliEpisode:(YGSource *)src mark:(NSString *)epName mark2:(NSString *)epMark context:(YGEpisodeContext *)context {
    [self showBusy:YES];
    __weak typeof(self) wself = self;
    [YGBilibiliClient resolvePlayForSource:src address:epMark
        handler:^(NSString *url, NSDictionary *headers, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        if (error != nil || url.length == 0) {
            NSString *message = error.localizedDescription ?: @"未取得播放地址";
            [sself closeBusyThen:^{
                [sself showAlertTitle:@"播放解析失败" message:message];
            }];
            return;
        }
        // 记录观看历史：B 站记分 P 地址（"<aid>_<cid>"），CDN 直链几分钟即过期，
        // 续播时按地址重 resolve（播放链路走回环代理，此处只落库标记地址）
        [sself recordHistoryForFlag:@"B站" episode:epName url:epMark];

        [sself closeBusyThen:^{
            YGPlayerViewController *player = [[YGPlayerViewController alloc]
                initWithURLString:url
                title:epName.length ? epName : sself.detail.name context:context];
            player.danmakuMark = epMark; // "<aid>_<cid>"：弹幕开关开启时自动拉取
            [sself attachEpisodeHistoryCallback:player flag:@"B站"];
            [sself.navigationController pushViewController:player animated:YES];
        }];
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
    }
}

/// 关闭解析弹窗后在 completion 里执行后续动作。
/// 关键（批次 15a）：iOS 10 上 dismiss 动画进行中调用 presentViewController / pushViewController
/// 会被静默丢弃——错误弹窗根本弹不出来，表现为「解析弹窗一闪就没、停在详情页」。
/// 所有 showBusy 之后的弹窗/跳转必须经本方法排队。
- (void)closeBusyThen:(void (^)(void))action {
    UIViewController *presented = self.presentedViewController;
    BOOL isBusy = presented != nil && presented.view.tag == 0x5947;
    if (!isBusy) {
        if (action != nil) action(); // 弹窗已不在（超时/被其他流程收尾）：直接执行
        return;
    }
    [presented dismissViewControllerAnimated:YES completion:action];
}

/// 统一错误弹窗（resolve 失败原因必须可见，禁止静默吞错）
- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:message ?: @"未知错误" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

/// 续播上次记录的集（重记历史刷新时间戳）
- (void)playResumeItem {
    if (self.resumeItem.url.length == 0) return;
    YGSource *src = self.client.source;
    // type 4：历史记的是分 P 地址而非 CDN 直链（会过期），续播前按地址重解析
    if (src.type == 4) {
        [self playBilibiliEpisode:src
                             mark:self.resumeItem.detail ?: @""
                            mark2:self.resumeItem.url
                          context:[self resumeContext]];
        return;
    }
    [[YGStore sharedStore] addHistoryForSourceKey:src.key ?: src.api
        sourceName:src.name api:src.api type:src.type
        itemId:self.itemId name:self.resumeItem.name ?: (self.detail.name ?: @"")
        flag:self.resumeItem.flag ?: @""
        episode:self.resumeItem.detail ?: @"" url:self.resumeItem.url
        pic:self.detail.pic];
    YGPlayerViewController *player = [[YGPlayerViewController alloc] initWithURLString:self.resumeItem.url
        title:[NSString stringWithFormat:@"%@ - %@", self.resumeItem.name ?: @"", self.resumeItem.detail ?: @"续播"]
        context:[self resumeContext]];
    player.startPosition = self.resumeItem.position; // 观看进度：ReadyToPlay 后自动 seek
    [self attachEpisodeHistoryCallback:player flag:self.resumeItem.flag ?: @""];
    [self.navigationController pushViewController:player animated:YES];
}

/// 续播的剧集上下文：按线路名找分组、按集名定位当前索引（找不到则返回 nil，播放器不提供切集）
- (YGEpisodeContext *)resumeContext {
    if (self.detail == nil) return nil;
    for (NSUInteger g = 0; g < self.detail.playGroups.count; g++) {
        YGPlayGroup *group = self.detail.playGroups[g];
        if (![group.name isEqualToString:self.resumeItem.flag ?: @""]) continue;
        NSInteger idx = -1;
        for (NSUInteger i = 0; i < group.episodes.count; i++) {
            if ([group.episodes[i][0] isEqualToString:self.resumeItem.detail ?: @""]) { idx = (NSInteger)i; break; }
        }
        return [self contextForGroupIndex:g currentIndex:idx];
    }
    return nil;
}

@end
