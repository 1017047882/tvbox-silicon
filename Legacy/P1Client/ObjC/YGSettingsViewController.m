// 设置页：播放偏好（默认倍速/手势/续播）+ 辅助服务端地址与连接测试 + 数据管理 + 关于。
// 明确告知：Tier 0 直连不依赖服务端，服务器关闭时全部核心功能可用；
// 服务端仅提供聚合搜索/缓存/TLS 兜底等加速能力（以及 P2 的 JS/JAR/Spider 源执行）。

#import <UIKit/UIKit.h>
#import <math.h>
#import "YGSettingsViewController.h"
#import "YGStore.h"
#import "YGImageStore.h"
#import "YGModels.h"
#import "YGUIHelpers.h"
#import "YGPlayback.h"
#import "YGTheme.h"

/// 分区与行布局（13d 重构为显式枚举，避免魔法数字错位）：
///   0 播放设置：0 默认倍速 / 1 播放手势 / 2 历史续播 / 3 播放控制条 / 4 弹幕（实验）
///   1 辅助服务端（可选）：0 服务端地址 / 1 测试连接
///   2 数据管理：0 清图片缓存 / 1 清观看历史 / 2 清收藏 / 3 重置全部配置
///   3 关于：0 App 版本 / 1 设备
///   4 架构说明：0 固定说明行
typedef NS_ENUM(NSInteger, YGSettingsSection) {
    YGSettingsSectionPlayback = 0,
    YGSettingsSectionServer   = 1,
    YGSettingsSectionData     = 2,
    YGSettingsSectionAbout    = 3,
    YGSettingsSectionNotes    = 4,
};

/// 开关 cell 的 UISwitch tag（cell 复用，靠 tag 区分动作）
typedef NS_ENUM(NSInteger, YGSwitchTag) {
    YGSwitchTagGestures   = 7001,
    YGSwitchTagResume     = 7002,
    YGSwitchTagControlBar = 7003,
    YGSwitchTagDanmaku    = 7004,
};

@implementation YGSettingsViewController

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
    return 5;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case YGSettingsSectionPlayback: return 5;
        case YGSettingsSectionServer:   return 2;
        case YGSettingsSectionData:     return 4;
        case YGSettingsSectionAbout:    return 2;
        default:                        return 1;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case YGSettingsSectionPlayback: return @"播放设置";
        case YGSettingsSectionServer:   return @"辅助服务端（可选）";
        case YGSettingsSectionData:     return @"数据管理";
        case YGSettingsSectionAbout:    return @"关于";
        default:                        return @"架构说明";
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch (section) {
        case YGSettingsSectionPlayback:
            return @"播放控制条：底部进度条/暂停/时间，单击画面显示或隐藏。手势：双击播放/暂停，横滑快进快退，竖滑左侧亮度、右侧音量。关闭历史续播后每次从片头播放。弹幕为实验功能，默认关闭、仅 B 站源生效，卡顿请随时关掉。";
        case YGSettingsSectionServer:
            return @"填写 AssistServer 地址（如 http://192.168.1.10:8787）。留空表示不使用服务端，功能不受影响。";
        case YGSettingsSectionData:
            return nil;
        case YGSettingsSectionAbout:
            return nil;
        default:
            return @"CMS XML/JSON 源、直播源、直链与内置 JS 源由客户端直接解析（Tier 0）；JAR/Python 等运行时需服务端（P2 接入）。";
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"set"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"set"];
        cell.textLabel.font = [UIFont systemFontOfSize:16.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    }
    YGStyleDarkCell(cell);
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil; // 复用保护：上一行若挂了 UISwitch 需摘掉
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    switch (indexPath.section) {
        case YGSettingsSectionPlayback: {
            if (indexPath.row == 0) {
                cell.textLabel.text = @"默认播放倍速";
                cell.detailTextLabel.text = [self speedTitle:[YGPlayerViewController defaultSpeed]];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else {
                UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
                sw.onTintColor = [YGTheme accent];
                [sw addTarget:self action:@selector(prefSwitchChanged:) forControlEvents:UIControlEventValueChanged];
                if (indexPath.row == 1) {
                    cell.textLabel.text = @"播放手势";
                    sw.tag = YGSwitchTagGestures;
                    sw.on = [YGPlayerViewController gesturesEnabled];
                } else if (indexPath.row == 2) {
                    cell.textLabel.text = @"历史续播";
                    sw.tag = YGSwitchTagResume;
                    sw.on = [YGPlayerViewController resumeEnabled];
                } else if (indexPath.row == 3) {
                    cell.textLabel.text = @"播放控制条";
                    sw.tag = YGSwitchTagControlBar;
                    sw.on = [YGPlayerViewController controlBarEnabled];
                } else {
                    cell.textLabel.text = @"弹幕（实验，仅B站）";
                    sw.tag = YGSwitchTagDanmaku;
                    sw.on = [YGPlayerViewController danmakuEnabled];
                }
                cell.detailTextLabel.text = nil;
                cell.accessoryView = sw;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            break;
        }
        case YGSettingsSectionServer: {
            if (indexPath.row == 0) {
                cell.textLabel.text = @"服务端地址";
                NSString *server = [YGStore sharedStore].serverBaseURL;
                cell.detailTextLabel.text = server.length ? server : @"未设置";
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else {
                cell.textLabel.text = @"测试连接";
                cell.detailTextLabel.text = @"GET /health";
            }
            break;
        }
        case YGSettingsSectionData: {
            static NSArray<NSString *> *titles;
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                titles = @[@"清图片缓存", @"清观看历史", @"清收藏", @"重置全部配置"];
            });
            cell.textLabel.text = titles[indexPath.row];
            if (indexPath.row == 3) cell.textLabel.textColor = [UIColor redColor]; // 危险项标红
            cell.detailTextLabel.text = nil;
            break;
        }
        case YGSettingsSectionAbout: {
            if (indexPath.row == 0) {
                NSDictionary *info = [NSBundle mainBundle].infoDictionary;
                cell.textLabel.text = @"App 版本";
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ (build %@)",
                                             info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"]];
            } else {
                cell.textLabel.text = @"设备";
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · iOS %@",
                                             [UIDevice currentDevice].model, [UIDevice currentDevice].systemVersion];
            }
            break;
        }
        default: {
            cell.textLabel.numberOfLines = 0;
            cell.textLabel.text = @"直连优先：关闭服务端不影响源解析与播放。";
            cell.detailTextLabel.text = nil;
            break;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == YGSettingsSectionPlayback) {
        if (indexPath.row == 0) [self speedTappedAtIndexPath:indexPath];
    } else if (indexPath.section == YGSettingsSectionServer) {
        if (indexPath.row == 0) {
            [self editServerTapped];
        } else {
            [self testConnectionTapped];
        }
    } else if (indexPath.section == YGSettingsSectionData) {
        // case 体统一加花括号：ARC 下块捕获变量的作用域隔离，避免跨 case 跳转报错
        switch (indexPath.row) {
            case 0: {
                [self confirmTitle:@"清图片缓存" message:@"清空已下载的海报/缩略图内存缓存，浏览时重新下载。" handler:^{
                    [[YGImageStore shared] clearCache];
                    [self showNotice:@"图片缓存已清空"];
                }];
                break;
            }
            case 1: {
                NSString *msg = [NSString stringWithFormat:@"删除全部 %lu 条观看历史，不可恢复。",
                                 (unsigned long)[YGStore sharedStore].history.count];
                [self confirmTitle:@"清观看历史" message:msg handler:^{
                    [[YGStore sharedStore].history removeAllObjects];
                    [[YGStore sharedStore] save];
                    [self showNotice:@"观看历史已清空"];
                }];
                break;
            }
            case 2: {
                NSString *msg = [NSString stringWithFormat:@"删除全部 %lu 条收藏，不可恢复。",
                                 (unsigned long)[YGStore sharedStore].favorites.count];
                [self confirmTitle:@"清收藏" message:msg handler:^{
                    [[YGStore sharedStore].favorites removeAllObjects];
                    [[YGStore sharedStore] save];
                    [self showNotice:@"收藏已清空"];
                }];
                break;
            }
            default: {
                [self confirmTitle:@"重置全部配置" message:@"⚠️ 将删除全部源、直播源、收藏、历史与服务端地址，并恢复播放偏好默认值。请确认已备份订阅地址。" handler:^{
                    [self resetAll];
                }];
                break;
            }
        }
    }
    // 关于与架构说明无交互
}

#pragma mark - 播放偏好

- (NSString *)speedTitle:(CGFloat)speed {
    return [NSString stringWithFormat:@"%.2gx", speed];
}

- (void)prefSwitchChanged:(UISwitch *)sender {
    if (sender.tag == YGSwitchTagGestures) {
        [YGPlayerViewController setGesturesEnabled:sender.on];
    } else if (sender.tag == YGSwitchTagResume) {
        [YGPlayerViewController setResumeEnabled:sender.on];
    } else if (sender.tag == YGSwitchTagControlBar) {
        [YGPlayerViewController setControlBarEnabled:sender.on];
    } else if (sender.tag == YGSwitchTagDanmaku) {
        [YGPlayerViewController setDanmakuEnabled:sender.on];
    }
}

/// 默认倍速选择：actionSheet 列出全部档位并标出当前档（iPad 需 popover 锚点）
- (void)speedTappedAtIndexPath:(NSIndexPath *)indexPath {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"默认播放倍速"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    CGFloat current = [YGPlayerViewController defaultSpeed];
    for (NSNumber *level in [YGPlayerViewController speedLevels]) {
        CGFloat v = level.doubleValue;
        NSString *title = [NSString stringWithFormat:@"%@%@", [self speedTitle:v],
                           fabs(v - current) < 0.001 ? @"  ✓" : @""];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [YGPlayerViewController setDefaultSpeed:v];
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop != nil) {
        pop.sourceView = cell ?: self.tableView;
        pop.sourceRect = cell != nil ? cell.bounds
                                     : CGRectMake(self.tableView.bounds.size.width / 2.0,
                                                  self.tableView.bounds.size.height / 2.0, 1.0, 1.0);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - 数据管理动作

- (void)confirmTitle:(NSString *)title message:(NSString *)message handler:(void (^)(void))handler {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确认" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        handler();
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

/// 恢复出厂：清空内存态 + 删除配置文件（下次启动重建空配置）+ 播放偏好恢复默认
- (void)resetAll {
    YGStore *store = [YGStore sharedStore];
    [store.sources removeAllObjects];
    [store.lives removeAllObjects];
    [store.favorites removeAllObjects];
    [store.history removeAllObjects];
    [store.liveFavs removeAllObjects];
    store.serverBaseURL = nil;
    [store save];
    [[YGImageStore shared] clearCache];
    [YGPlayerViewController setDefaultSpeed:1.0];
    [YGPlayerViewController setGesturesEnabled:YES];
    [YGPlayerViewController setResumeEnabled:YES];
    [YGPlayerViewController setControlBarEnabled:YES];
    [YGPlayerViewController setDanmakuEnabled:NO]; // 实验功能恢复默认关闭
    [self showNotice:@"已重置全部配置"];
    [self.tableView reloadData];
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
