// 全局搜索（批次 13）：跨所有可用源并发 search:，聚合结果按来源展示。
// iOS 10 兼容：纯 UITableView + UITextField，不用 Diffable DataSource / Combine。
// 并发聚合用简单计数（每个源回调一次，减到 0 刷新），结果按发起顺序稳定排列。
#import "YGGlobalSearchViewController.h"
#import "YGMediaClient.h"
#import "YGModels.h"
#import "YGStore.h"
#import "YGDetailViewController.h"
#import "YGImageStore.h"
#import "YGUIHelpers.h"

#pragma mark - 搜索命中（结果条目 + 其所属客户端/源名）

@interface YGSearchHit : NSObject
@property (nonatomic, strong) id<YGMediaClient> client;
@property (nonatomic, copy) NSString *sourceName;
@property (nonatomic, strong) YGVideoItem *item;
@end
@implementation YGSearchHit
@end

#pragma mark - 结果行

@interface YGSearchResultCell : UITableViewCell
@property (nonatomic, strong) UIImageView *thumbView;
@property (nonatomic, copy) NSString *imageURL;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *sourceLabel;
@property (nonatomic, strong) UILabel *remarkLabel;
@end

@implementation YGSearchResultCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.thumbView = [[UIImageView alloc] initWithFrame:CGRectMake(12, 8, 60, 84)];
        self.thumbView.contentMode = UIViewContentModeScaleAspectFill;
        self.thumbView.clipsToBounds = YES;
        self.thumbView.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1.0];
        [self.contentView addSubview:self.thumbView];

        CGFloat tx = 84;
        self.nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(tx, 10, 240, 22)];
        self.nameLabel.font = [UIFont systemFontOfSize:15.0];
        self.nameLabel.textColor = [UIColor whiteColor];
        self.nameLabel.numberOfLines = 1;
        [self.contentView addSubview:self.nameLabel];

        self.sourceLabel = [[UILabel alloc] initWithFrame:CGRectMake(tx, 36, 240, 18)];
        self.sourceLabel.font = [UIFont systemFontOfSize:11.0];
        self.sourceLabel.textColor = [UIColor colorWithRed:0.40 green:0.72 blue:1.0 alpha:1.0];
        self.sourceLabel.numberOfLines = 1;
        [self.contentView addSubview:self.sourceLabel];

        self.remarkLabel = [[UILabel alloc] initWithFrame:CGRectMake(tx, 58, 240, 34)];
        self.remarkLabel.font = [UIFont systemFontOfSize:12.0];
        self.remarkLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        self.remarkLabel.numberOfLines = 2;
        [self.contentView addSubview:self.remarkLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    self.nameLabel.frame = CGRectMake(84, 10, w - 96, 22);
    self.sourceLabel.frame = CGRectMake(84, 36, w - 96, 18);
    self.remarkLabel.frame = CGRectMake(84, 58, w - 96, 34);
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.thumbView.image = nil;
    self.imageURL = nil;
}

@end

#pragma mark - 全局搜索页

@interface YGGlobalSearchViewController () <UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UIView *searchBarContainer;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UIButton *searchButton;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSMutableArray<YGSearchHit *> *hits;
@property (nonatomic, assign) BOOL searching;
@property (nonatomic, copy) NSString *lastKeyword;
/// 本轮搜索递增序号：丢弃旧轮次迟到的回调，避免结果串台
@property (nonatomic, assign) NSInteger searchGeneration;
@end

@implementation YGGlobalSearchViewController

- (instancetype)init {
    self = [super init];
    if (self) {
        self.hits = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"全局搜索";
    self.view.backgroundColor = [UIColor colorWithWhite:0.055 alpha:1.0];

    // 搜索栏：输入框 + 按钮（iOS 10 用系统 UITextField，无搜索 token 等新 API）
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 60)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bar.backgroundColor = [UIColor colorWithWhite:0.09 alpha:1.0];
    [self.view addSubview:bar];
    self.searchBarContainer = bar;

    self.searchField = [[UITextField alloc] initWithFrame:CGRectMake(12, 12, self.view.bounds.size.width - 100, 36)];
    self.searchField.borderStyle = UITextBorderStyleRoundedRect;
    self.searchField.placeholder = @"搜索全部已配置源";
    self.searchField.returnKeyType = UIReturnKeySearch;
    self.searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.searchField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchField.delegate = self;
    self.searchField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:self.searchField];

    self.searchButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.searchButton.frame = CGRectMake(self.view.bounds.size.width - 80, 12, 68, 36);
    [self.searchButton setTitle:@"搜索" forState:UIControlStateNormal];
    [self.searchButton addTarget:self action:@selector(searchTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:self.searchButton];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 60, self.view.bounds.size.width, self.view.bounds.size.height - 60)
        style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.backgroundColor = [UIColor clearColor];
    self.tableView.separatorColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.tableView registerClass:[YGSearchResultCell class] forCellReuseIdentifier:@"hit"];
    [self.view addSubview:self.tableView];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
    self.statusLabel.font = [UIFont systemFontOfSize:14.0];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    [self.view addSubview:self.statusLabel];
    [self updateStatus];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect tb = self.tableView.frame;
    self.statusLabel.frame = CGRectMake(tb.origin.x, tb.origin.y, tb.size.width, 120);
    self.statusLabel.center = CGPointMake(tb.origin.x + tb.size.width / 2.0,
                                          tb.origin.y + tb.size.height / 2.0);
}

#pragma mark - 搜索流程

- (void)searchTapped {
    [self.view endEditing:YES];
    NSString *kw = [self.searchField.text stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (kw.length == 0) {
        [self showNotice:@"请输入关键词"];
        return;
    }
    self.lastKeyword = kw;
    self.searchGeneration++;
    NSInteger generation = self.searchGeneration;
    [self.hits removeAllObjects];
    self.searching = YES;
    [self.tableView reloadData];
    [self updateStatus];

    // 为每个可用源构造客户端（YGClientForSource 只返回直连可达的实现）
    NSArray<YGSource *> *sources = [[YGStore sharedStore].sources copy];
    NSMutableArray<id<YGMediaClient>> *clients = [NSMutableArray array];
    for (YGSource *src in sources) {
        id<YGMediaClient> client = YGClientForSource(src);
        if (client != nil) [clients addObject:client];
    }
    if (clients.count == 0) {
        self.searching = NO;
        [self updateStatus];
        [self showNotice:@"没有可用的搜索源"];
        return;
    }

    // 计数聚合：所有源回调后收尾；generation 校验丢弃旧轮次迟到结果
    __block NSInteger remaining = clients.count;
    __weak typeof(self) wself = self;
    for (id<YGMediaClient> client in clients) {
        [client search:kw handler:^(YGListResult *result, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(wself) sself = wself;
                if (sself == nil || sself.searchGeneration != generation) return;
                if (result.videos.count > 0) {
                    for (YGVideoItem *item in result.videos) {
                        YGSearchHit *hit = [[YGSearchHit alloc] init];
                        hit.client = client;
                        hit.sourceName = client.source.name ?: @"未知源";
                        hit.item = item;
                        [sself.hits addObject:hit];
                    }
                }
                remaining--;
                if (remaining <= 0) {
                    sself.searching = NO;
                    [sself.tableView reloadData];
                    [sself updateStatus];
                }
            });
        }];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self searchTapped];
    return YES;
}

#pragma mark - 表格

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.hits.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 100.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    YGSearchResultCell *cell = [tableView dequeueReusableCellWithIdentifier:@"hit" forIndexPath:indexPath];
    YGStyleDarkCell(cell);
    if (indexPath.row >= (NSInteger)self.hits.count) return cell;
    YGSearchHit *hit = self.hits[indexPath.row];
    cell.nameLabel.text = hit.item.name;
    cell.sourceLabel.text = hit.sourceName;
    cell.remarkLabel.text = hit.item.remark.length ? hit.item.remark : nil;
    cell.imageURL = hit.item.pic;
    cell.thumbView.image = nil;
    if (hit.item.pic.length) {
        NSString *url = hit.item.pic;
        __weak YGSearchResultCell *wcell = cell;
        [[YGImageStore shared] fetchImageForURLString:url maxPixel:200 completion:^(UIImage *image) {
            if (image != nil && wcell != nil && [wcell.imageURL isEqualToString:url]) {
                wcell.thumbView.image = image;
            }
        }];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.hits.count) return;
    YGSearchHit *hit = self.hits[indexPath.row];
    YGDetailViewController *detail = [[YGDetailViewController alloc] initWithClient:hit.client
        itemId:hit.item.itemId title:hit.item.name];
    [self.navigationController pushViewController:detail animated:YES];
}

#pragma mark - 状态 / 提示

- (void)updateStatus {
    if (self.searching) {
        self.statusLabel.text = [NSString stringWithFormat:@"正在搜索「%@」…", self.lastKeyword ?: @""];
        self.statusLabel.hidden = NO;
    } else if (self.lastKeyword.length == 0) {
        self.statusLabel.text = @"输入关键词，跨所有已配置源搜索";
        self.statusLabel.hidden = NO;
    } else if (self.hits.count == 0) {
        self.statusLabel.text = [NSString stringWithFormat:@"「%@」没有结果", self.lastKeyword];
        self.statusLabel.hidden = NO;
    } else {
        self.statusLabel.hidden = YES;
    }
}

- (void)showNotice:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
