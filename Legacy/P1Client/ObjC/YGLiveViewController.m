// 直播源页 / 频道页
// 直播源 = M3U/TXT 文本地址（Tier 0 直连解析）；播放用系统 AVPlayer 硬解。
// UI 与源管理页同风格：纯 UITableView 文字行，1GB 设备内存友好。

#import <UIKit/UIKit.h>
#import <AVKit/AVKit.h>
#import "YGLiveViewController.h"
#import "YGLiveSource.h"
#import "YGStore.h"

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
@property (nonatomic, assign) BOOL loaded;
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
    [self loadChannels];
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (!self.loaded) return 1;
    return self.groups.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!self.loaded) return nil;
    return self.groups[section].name;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.loaded) return 1;
    return self.groups[section].channels.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ch"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ch"];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    }
    if (!self.loaded) {
        cell.textLabel.text = @"加载中…";
    } else {
        YGLiveChannel *ch = self.groups[indexPath.section].channels[indexPath.row];
        cell.textLabel.text = ch.urls.count > 1
            ? [NSString stringWithFormat:@"%@（%ld 源）", ch.name, (long)ch.urls.count]
            : ch.name;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.loaded) return;
    YGLiveChannel *ch = self.groups[indexPath.section].channels[indexPath.row];
    if (ch.urls.count == 0) return;

    // 主源失败时依次尝试候选地址（iOS 10 无 AVPlayer 迁移回调，简化为直接播主源；
    // 多源信息在行标题已提示，长按可换源）
    AVPlayerViewController *player = [[AVPlayerViewController alloc] init];
    player.player = [AVPlayer playerWithURL:[NSURL URLWithString:ch.urls[0]]];
    player.title = ch.name;
    [self.navigationController pushViewController:player animated:YES];
}

// 长按换源：多源频道的候选地址依次切换
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.loaded) return;
    YGLiveChannel *ch = self.groups[indexPath.section].channels[indexPath.row];
    if (ch.urls.count <= 1) return;
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(switchSource:)];
    [cell addGestureRecognizer:lp];
}

- (void)switchSource:(UILongPressGestureRecognizer *)gr {
    UITableViewCell *cell = (UITableViewCell *)gr.view;
    NSIndexPath *indexPath = [self.tableView indexPathForCell:cell];
    if (indexPath == nil || !self.loaded) return;
    YGLiveChannel *ch = self.groups[indexPath.section].channels[indexPath.row];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:ch.name
        message:@"选择播放源" preferredStyle:UIAlertControllerStyleAlert];
    for (NSUInteger i = 0; i < ch.urls.count && i < 6; i++) {
        NSString *u = ch.urls[i];
        NSString *label = [NSString stringWithFormat:@"源%lu: %@", (unsigned long)(i + 1), u];
        [alert addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            AVPlayerViewController *player = [[AVPlayerViewController alloc] init];
            player.player = [AVPlayer playerWithURL:[NSURL URLWithString:u]];
            player.title = ch.name;
            [self.navigationController pushViewController:player animated:YES];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showNotice:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

@end
