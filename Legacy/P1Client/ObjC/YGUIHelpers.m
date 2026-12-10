// UI 辅助函数实现
#import "YGUIHelpers.h"

void YGStyleDarkCell(UITableViewCell *cell) {
    cell.backgroundColor = [UIColor colorWithWhite:0.055 alpha:1.0];
    cell.tintColor = [UIColor whiteColor];
    cell.textLabel.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
}
