// 源管理页 / 分类浏览页 / 视频列表页
// UI 策略（1GB 设备约束）：
//   - 全部 UITableView 文字行，不加载图片，不做复杂布局，内存占用极低
//   - 视频列表分页加载（加载更多行），避免一次拉全量列表

#import <UIKit/UIKit.h>
#import "YGSourceViewController.h"
#import "YGDetailViewController.h"
#import "YGStore.h"
#import "YGImageStore.h"
#import "YGCmsClient.h"
#import "YGSpiderClient.h"
#import "YGBilibili.h"

#pragma mark - 视频列表 cell（含缩略图）

/// 列表 cell：左侧 60x80 缩略图 + 名称/备注（1GB 设备：缩略图限尺寸解码）
@interface YGVideoCell : UITableViewCell
@property (nonatomic, strong) UIImageView *thumbView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *remarkLabel;
@property (nonatomic, copy) NSString *imageURL; ///< 复用防串图：仅当仍匹配才贴图
@end

@implementation YGVideoCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _thumbView = [[UIImageView alloc] initWithFrame:CGRectMake(6, 4, 60, 80)];
        _thumbView.contentMode = UIViewContentModeScaleAspectFill;
        _thumbView.clipsToBounds = YES;
        _thumbView.backgroundColor = [UIColor colorWithWhite:0.92 alpha:1.0];
        [self.contentView addSubview:_thumbView];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(74, 8, 200, 20)];
        _nameLabel.font = [UIFont systemFontOfSize:17.0];
        _nameLabel.numberOfLines = 1;
        [self.contentView addSubview:_nameLabel];

        _remarkLabel = [[UILabel alloc] initWithFrame:CGRectMake(74, 34, 200, 16)];
        _remarkLabel.font = [UIFont systemFontOfSize:12.0];
        _remarkLabel.textColor = [UIColor grayColor];
        [self.contentView addSubview:_remarkLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    self.nameLabel.frame = CGRectMake(74, 8, w - 84, 20);
    self.remarkLabel.frame = CGRectMake(74, 34, w - 84, 16);
}

@end

#pragma mark - 源管理页

@implementation YGSourceViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"源管理";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
        target:self action:@selector(addSourceTapped)];

    // 工具栏按钮：订阅导入 / 搜索（放在底部工具栏，避免顶栏拥挤）
    UIToolbar *toolbar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *sub = [[UIBarButtonItem alloc] initWithTitle:@"订阅导入" style:UIBarButtonItemStylePlain target:self action:@selector(importSubscriptionTapped)];
    toolbar.items = @[flex, sub, flex];
    self.tableView.tableFooterView = toolbar;
    [[self store] loadIfNeeded];
}

- (YGStore *)store { return [YGStore sharedStore]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

#pragma mark 数据源

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self store].sources.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"src"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"src"];
        cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    YGSource *source = [self store].sources[indexPath.row];
    cell.textLabel.text = source.name;
    NSString *typeDesc = @"其他（需服务端，P2）";
    if (source.type == 0) typeDesc = @"CMS XML · 直连";
    if (source.type == 1) typeDesc = @"CMS JSON · 直连";
    if (source.type == 3) {
        // 有内置端口的 csp_ 类走 QuickJS（批次 11b）；ext 为脚本的 drpy 加载器不适用
        typeDesc = [YGSpiderClient supportsSource:source] ? @"Spider · 内置端口" : @"Spider · 无端口（P2）";
    }
    if (source.type == 4) typeDesc = @"Bilibili · 内置";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ — %@", typeDesc, source.api];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    YGSource *source = [self store].sources[indexPath.row];
    if (source.type != 0 && source.type != 1 &&
        ![YGSpiderClient supportsSource:source] && ![YGBilibiliClient supportsSource:source]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"暂不支持直连"
            message:@"该源类型（JS/JAR/Spider）需辅助服务端执行，将在 P2 接入。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self.navigationController pushViewController:[[YGBrowseViewController alloc] initWithSource:source] animated:YES];
}

// 左滑删除
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    [[self store].sources removeObjectAtIndex:indexPath.row];
    [[self store] save];
    [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
}

#pragma mark 添加源

- (void)addSourceTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"添加源"
        message:@"填写 CMS 站点信息（type 0=XML / 1=JSON，其余登记待 P2）"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"名称"; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"类型：0 或 1"; tf.keyboardType = UIKeyboardTypeNumberPad; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"API 地址，如 http://host/api.php/provide/vod/"; }];

    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = alert.textFields[0].text ?: @"";
        NSInteger type = [alert.textFields[1].text integerValue];
        NSString *api  = [alert.textFields[2].text stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0 || api.length == 0) return;

        YGSource *source = [[YGSource alloc] init];
        source.name = name;
        source.type = type;
        source.api = api;
        source.key = [NSString stringWithFormat:@"local-%@", api];
        [self store].sources = [[self store].sources arrayByAddingObject:source].mutableCopy;
        [[self store] save];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark 订阅导入

- (void)importSubscriptionTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"订阅导入"
        message:@"粘贴 TVBox 点播配置 JSON 地址（客户端直连抓取并解析，无需服务端）"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"订阅 URL（http/https）";
        tf.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"导入" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *urlStr = [alert.textFields[0].text stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (urlStr.length == 0) return;
        [self fetchSubscription:urlStr];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

/// 直连抓取订阅：15s 超时，成功后写库并刷新列表
- (void)fetchSubscription:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) { [self showNotice:@"订阅地址无效"]; return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 15.0;
    // 订阅站按 UA 分流：非 okhttp UA 会返回 HTML 网页而非配置 JSON
    // （实测 iyouhun 等站：okhttp/* → JSON，其他 → <!doctype html>）
    [request setValue:@"okhttp/3.15" forHTTPHeaderField:@"User-Agent"];
    NSURLSession *session = [NSURLSession sharedSession];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *message;
        if (error != nil) {
            message = [NSString stringWithFormat:@"订阅抓取失败: %@", error.localizedDescription];
        } else {
            NSError *perr = nil;
            NSInteger directCount = 0;
            NSInteger count = [[YGStore sharedStore] importConfigData:data directCount:&directCount error:&perr];
            if (perr != nil) {
                // 解析失败时附响应开头片段，便于判断（如拿到 HTML 说明 UA 分流）
                NSString *snippet = @"";
                if (data.length > 0) {
                    NSData *head = [data subdataWithRange:NSMakeRange(0, MIN(100, data.length))];
                    NSString *raw = [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding];
                    raw = raw ?: @"(非 UTF-8 内容)";
                    snippet = [NSString stringWithFormat:@"\n响应开头: %@", raw];
                }
                message = [NSString stringWithFormat:@"订阅解析失败: %@%@", perr.localizedDescription, snippet];
            } else {
                NSString *livesPart = [YGStore sharedStore].lastImportedLives > 0
                    ? [NSString stringWithFormat:@"，直播源 %ld 个", (long)[YGStore sharedStore].lastImportedLives]
                    : @"";
                message = [NSString stringWithFormat:@"导入完成：%ld 个源（可直连 %ld，待服务端 P2 %ld）%@",
                           (long)count, (long)directCount, (long)(count - directCount), livesPart];
                dispatch_async(dispatch_get_main_queue(), ^{ [self.tableView reloadData]; });
            }
        }
        [self showNotice:message];
    }];
    [task resume];
}

- (void)showNotice:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

@end

#pragma mark - 分类浏览页

@interface YGBrowseViewController ()
@property (nonatomic, strong) YGSource *source;
@property (nonatomic, strong) id<YGMediaClient> client;
@property (nonatomic, strong) NSArray<YGCategory *> *classes;
@property (nonatomic, assign) BOOL loaded;
@end

@implementation YGBrowseViewController

- (instancetype)initWithSource:(YGSource *)source {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _source = source;
        _client = YGClientForSource(source);
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.source.name;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"搜索" style:UIBarButtonItemStylePlain
        target:self action:@selector(searchTapped)];
    [self loadHome];
}

/// 站内搜索：输入关键词 → 复用视频列表页的搜索模式
- (void)searchTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"站内搜索"
        message:[NSString stringWithFormat:@"在「%@」内搜索", self.source.name]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"关键词";
        tf.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"搜索" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *kw = [alert.textFields[0].text stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (kw.length == 0) return;
        YGVideoListViewController *list = [[YGVideoListViewController alloc] initWithClient:self.client
            title:[NSString stringWithFormat:@"搜索: %@", kw] category:nil search:kw];
        [self.navigationController pushViewController:list animated:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)loadHome {
    if (self.client == nil) {
        self.loaded = YES;
        [self.tableView reloadData];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"暂不支持直连"
            message:@"该源暂无可用的直连方式（未内置脚本端口，CMS 直连也不适用）" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    __weak typeof(self) wself = self;
    [self.client fetchHome:^(YGListResult *result, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        sself.loaded = YES;
        sself.classes = result.classes ?: @[];
        [sself.tableView reloadData];
        if (error != nil) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"加载失败"
                message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [sself presentViewController:alert animated:YES completion:nil];
        }
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.loaded) return 1;
    if (self.classes.count == 0) return 1;
    return self.classes.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cat"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"cat"];
        cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    if (!self.loaded) {
        cell.textLabel.text = @"加载中…";
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else if (self.classes.count == 0) {
        cell.textLabel.text = @"无分类数据（源不可用或结构异常）";
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        cell.textLabel.text = self.classes[indexPath.row].name;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.loaded || self.classes.count == 0) return;
    YGCategory *cat = self.classes[indexPath.row];
    YGVideoListViewController *list = [[YGVideoListViewController alloc] initWithClient:self.client
        title:cat.name category:cat.typeId search:nil];
    [self.navigationController pushViewController:list animated:YES];
}

@end

#pragma mark - 视频列表页

@interface YGVideoListViewController ()
@property (nonatomic, strong) id<YGMediaClient> client;
@property (nonatomic, copy, nullable) NSString *typeId;
@property (nonatomic, copy, nullable) NSString *keyword;
@property (nonatomic, strong) NSMutableArray<YGVideoItem *> *videos;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) NSInteger pageCount;
@property (nonatomic, assign) BOOL loading;
@end

@implementation YGVideoListViewController

- (instancetype)initWithClient:(id<YGMediaClient>)client title:(NSString *)title category:(NSString *)typeId search:(NSString *)keyword {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _client = client;
        _typeId = [typeId copy];
        _keyword = [keyword copy];
        _videos = [NSMutableArray array];
        self.title = title ?: @"列表";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadPage:1];
}

/// 分页加载；page>1 追加到现有列表
- (void)loadPage:(NSInteger)page {
    if (self.loading) return;
    self.loading = YES;
    __weak typeof(self) wself = self;
    void (^handle)(YGListResult *, NSError *) = ^(YGListResult *result, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        sself.loading = NO;
        if (error == nil && result != nil) {
            sself.page = result.page > 0 ? result.page : page;
            sself.pageCount = result.pageCount;
            if (page == 1) [sself.videos removeAllObjects];
            [sself.videos addObjectsFromArray:result.videos];
            [sself.tableView reloadData];
        } else if (error != nil) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"加载失败"
                message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [sself presentViewController:alert animated:YES completion:nil];
        }
    };
    if (self.keyword.length) {
        [self.client search:self.keyword handler:handle];
    } else {
        [self.client fetchCategory:self.typeId page:page handler:handle];
    }
}

/// 是否还有下一页（页脚「加载更多」行）
- (BOOL)hasMore {
    return self.pageCount > 0 && self.page < self.pageCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    // 空态行：从未加载完成时显示「加载中…」，加载完成但无数据显示「暂无内容」
    if (self.videos.count == 0 && !self.hasMore) return 1;
    return self.videos.count + (self.hasMore ? 1 : 0);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    // 空态行
    if (self.videos.count == 0 && !self.hasMore) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"empty"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"empty"];
            cell.textLabel.font = [UIFont systemFontOfSize:15.0];
            cell.textLabel.textColor = [UIColor grayColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.textLabel.text = self.loading ? @"加载中…" : @"暂无内容";
        return cell;
    }
    BOOL isMore = self.hasMore && indexPath.row == self.videos.count;
    if (isMore) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"more"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"more"];
            cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        }
        cell.textLabel.text = self.loading ? @"加载中…" : @"加载更多";
        cell.accessoryType = UITableViewCellAccessoryNone;
        return cell;
    }

    YGVideoCell *cell = [tableView dequeueReusableCellWithIdentifier:@"vid"];
    if (cell == nil) cell = [[YGVideoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"vid"];
    YGVideoItem *item = self.videos[indexPath.row];
    cell.nameLabel.text = item.name;
    cell.remarkLabel.text = item.remark.length ? item.remark : nil;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

    // 缩略图：占位 → 异步取图；复用后 URL 已变则丢弃结果
    cell.imageURL = item.pic;
    cell.thumbView.image = nil;
    if (item.pic.length) {
        __weak YGVideoCell *wcell = cell;
        [[YGImageStore shared] fetchImageForURLString:item.pic maxPixel:160 completion:^(UIImage *image) {
            if (image != nil && wcell != nil && [wcell.imageURL isEqualToString:item.pic]) {
                wcell.thumbView.image = image;
            }
        }];
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.videos.count == 0 && !self.hasMore) return 60.0; // 空态行矮一点
    return 88.0;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    // 空态行不可点
    if (self.videos.count == 0 && !self.hasMore) return;
    BOOL isMore = self.hasMore && indexPath.row == self.videos.count;
    if (isMore) {
        [self loadPage:self.page + 1];
        return;
    }
    YGVideoItem *item = self.videos[indexPath.row];
    YGDetailViewController *detail = [[YGDetailViewController alloc] initWithClient:self.client
        itemId:item.itemId title:item.name];
    [self.navigationController pushViewController:detail animated:YES];
}

@end
