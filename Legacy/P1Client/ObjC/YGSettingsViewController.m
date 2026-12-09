// 设置页：辅助服务端地址（可选）与连接测试。
// 明确告知：Tier 0 直连不依赖服务端，服务器关闭时全部核心功能可用；
// 服务端仅提供聚合搜索/缓存/TLS 兜底等加速能力（以及 P2 的 JS/JAR/Spider 源执行）。

#import <UIKit/UIKit.h>
#import "YGSettingsViewController.h"
#import "YGStore.h"

@implementation YGSettingsViewController

// 行布局：
//   section 0（辅助服务端，可选）：0 服务端地址 / 1 测试连接
//   section 1（说明）：一行固定说明

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"设置";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

#pragma mark - 数据源

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"辅助服务端（可选）" : @"架构说明";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0
        ? @"填写 AssistServer 地址（如 http://192.168.1.10:8787）。留空表示不使用服务端，功能不受影响。"
        : @"CMS XML/JSON 源、直播源、直链由客户端直接解析（Tier 0）；JS/JAR 等复杂源需服务端（P2 接入）。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"set"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"set"];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    }
    if (indexPath.section == 0 && indexPath.row == 0) {
        cell.textLabel.text = @"服务端地址";
        NSString *server = [YGStore sharedStore].serverBaseURL;
        cell.detailTextLabel.text = server.length ? server : @"未设置";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        cell.textLabel.text = @"测试连接";
        cell.detailTextLabel.text = @"GET /health";
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        cell.textLabel.numberOfLines = 0;
        cell.textLabel.text = @"直连优先：关闭服务端不影响源解析与播放。";
        cell.detailTextLabel.text = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 0) {
        [self editServerTapped];
    } else if (indexPath.section == 0 && indexPath.row == 1) {
        [self testConnectionTapped];
    }
}

#pragma mark - 编辑服务端地址

- (void)editServerTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"服务端地址"
        message:@"如 http://192.168.1.10:8787（留空清除）"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"http://host:port";
        tf.keyboardType = UIKeyboardTypeURL;
        tf.text = [YGStore sharedStore].serverBaseURL ?: @"";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *addr = [alert.textFields[0].text stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [YGStore sharedStore].serverBaseURL = addr.length ? addr : nil;
        [[YGStore sharedStore] save];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 连接测试

- (void)testConnectionTapped {
    NSString *base = [YGStore sharedStore].serverBaseURL;
    if (base.length == 0) {
        [self showNotice:@"未设置服务端地址（不影响直连功能）"];
        return;
    }
    if (![base hasSuffix:@"/"]) base = [base stringByAppendingString:@"/"];
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:@"health"]];
    if (url == nil) { [self showNotice:@"服务端地址无效"]; return; }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 5.0;
    __weak typeof(self) wself = self;
    NSURLSession *session = [NSURLSession sharedSession];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        NSString *message;
        if (error != nil) {
            message = [NSString stringWithFormat:@"连接失败: %@", error.localizedDescription];
        } else {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            BOOL ok = status == 200 && [json isKindOfClass:[NSDictionary class]]
                      && [json[@"ok"] isKindOfClass:[NSNumber class]] && [json[@"ok"] boolValue];
            if (ok) {
                NSString *ver = [json isKindOfClass:[NSDictionary class]] && [json[@"version"] isKindOfClass:[NSString class]] ? json[@"version"] : @"";
                message = [NSString stringWithFormat:@"连接成功%@", ver.length ? [NSString stringWithFormat:@" (v%@)", ver] : @""];
            } else {
                message = [NSString stringWithFormat:@"服务端响应异常 (HTTP %ld)", (long)status];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [sself showNotice:message];
        });
    }];
    [task resume];
}

- (void)showNotice:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
