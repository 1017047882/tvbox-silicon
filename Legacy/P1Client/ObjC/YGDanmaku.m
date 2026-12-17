// 弹幕引擎实现（批次 14a 最小可用版）
#import "YGDanmaku.h"
#import <zlib.h>

#pragma mark - 常量

static const NSInteger kYGDanmakuMaxOnScreen = 24;   // 同屏上限（1GB 设备）
static const NSInteger kYGDanmakuLaneCount   = 8;    // 车道数
static const CGFloat kYGDanmakuLaneHeight    = 24.0;
static const CGFloat kYGDanmakuLaneTop       = 56.0; // 顶部留出系统控制区
static const CGFloat kYGDanmakuDuration      = 9.0;  // 单条横穿时长（秒）
static const NSInteger kYGDanmakuMaxBytes    = 8 * 1024 * 1024; // 响应上限

#pragma mark - XML 解析（NSXMLParser SAX，仅取 <d p="...">text</d>）

@interface YGDanmakuItem : NSObject
@property (nonatomic, assign) double time;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) UIColor *color;
@end
@implementation YGDanmakuItem
@end

@interface YGDanmakuParser : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NSMutableArray<YGDanmakuItem *> *items;
@property (nonatomic, strong) NSMutableString *textBuffer;
@property (nonatomic, strong) NSString *pendingAttribute;
@property (nonatomic, assign) NSInteger depth;
@end

@implementation YGDanmakuParser

- (instancetype)init {
    if (self = [super init]) {
        _items = [NSMutableArray array];
        _textBuffer = [NSMutableString string];
    }
    return self;
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)elementName
    namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qualifiedName
    attributes:(NSDictionary<NSString *, NSString *> *)attributeDict {
    self.depth++;
    if ([elementName isEqualToString:@"d"]) {
        [self.textBuffer setString:@""];
        self.pendingAttribute = attributeDict[@"p"];
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    [self.textBuffer appendString:string];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)elementName
    namespaceURI:(NSString *)namespaceURI qualifiedName:(NSString *)qualifiedName {
    self.depth--;
    if (![elementName isEqualToString:@"d"]) return;
    NSString *text = [self.textBuffer stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length == 0 || self.pendingAttribute.length == 0) return;
    NSArray<NSString *> *fields = [self.pendingAttribute componentsSeparatedByString:@","];
    if (fields.count < 4) return;
    double time = [fields[0] doubleValue];
    long colorValue = [fields[3] longLongValue]; // p 第 4 段（下标 3）是颜色（十进制 RGB）
    YGDanmakuItem *item = [[YGDanmakuItem alloc] init];
    item.time = time;
    item.text = text;
    item.color = [UIColor colorWithRed:((colorValue >> 16) & 0xFF) / 255.0
                                 green:((colorValue >> 8) & 0xFF) / 255.0
                                  blue:(colorValue & 0xFF) / 255.0
                                 alpha:1.0];
    [self.items addObject:item];
    self.pendingAttribute = nil;
}

@end

#pragma mark - 解压（raw deflate 优先，其次 gzip/zlib 自动，最后原样）

static NSData *YGDanmakuInflate(NSData *data) {
    if (data.length < 2) return data;
    const int orders[2] = {-15, 15 + 32}; // -15 = raw deflate（list.so 实际格式）
    for (int orderIndex = 0; orderIndex < 2; orderIndex++) {
        z_stream strm;
        memset(&strm, 0, sizeof(strm));
        if (inflateInit2(&strm, orders[orderIndex]) != Z_OK) return nil;
        NSMutableData *out = [NSMutableData dataWithCapacity:data.length * 4];
        Bytef buffer[16384];
        strm.next_in = (Bytef *)data.bytes;
        strm.avail_in = (uInt)data.length;
        BOOL failed = NO;
        for (;;) {
            strm.next_out = buffer;
            strm.avail_out = sizeof(buffer);
            int status = inflate(&strm, Z_NO_FLUSH);
            if (status != Z_OK && status != Z_STREAM_END) { failed = YES; break; }
            if (strm.total_out > (uLong)kYGDanmakuMaxBytes) { failed = YES; break; }
            [out appendBytes:buffer length:sizeof(buffer) - strm.avail_out];
            if (status == Z_STREAM_END) break;
            if (strm.avail_in == 0 && status == Z_OK) { failed = YES; break; }
        }
        inflateEnd(&strm);
        if (!failed && out.length > 0) return out;
    }
    return data; // 兜底：按未压缩处理
}

#pragma mark - 引擎

@interface YGDanmakuEngine ()
@property (nonatomic, weak) UIView *hostView;
@property (nonatomic, strong) NSMutableArray<YGDanmakuItem *> *items; // 已按 time 升序
@property (nonatomic, assign) NSInteger nextIndex;                    // 下一条待 spawn 的下标
@property (nonatomic, assign) double lastSpawnTime;                   // 上次 tick 时间
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *active; // {label, speed}
@property (nonatomic, strong) NSMutableArray<NSNumber *> *laneRight;  // 各车道最右占位 x
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
@property (nonatomic, assign) CFTimeInterval lastFrameTime;
@property (nonatomic, assign) BOOL fetching;
@end

@implementation YGDanmakuEngine

- (instancetype)initWithHostView:(UIView *)hostView {
    if (self = [super init]) {
        _hostView = hostView;
        _items = [NSMutableArray array];
        _active = [NSMutableArray array];
        _laneRight = [NSMutableArray array];
        for (NSInteger i = 0; i < kYGDanmakuLaneCount; i++) [_laneRight addObject:@(0.0)];
    }
    return self;
}

- (void)setDanmakuMark:(NSString *)danmakuMark {
    _danmakuMark = [danmakuMark copy];
    [self reset];
    if (_danmakuMark.length == 0) return;
    [self fetchDanmaku];
}

- (void)reset {
    for (NSDictionary *entry in self.active) {
        UILabel *label = entry[@"label"];
        [label removeFromSuperview];
    }
    [self.active removeAllObjects];
    for (NSInteger i = 0; i < kYGDanmakuLaneCount; i++) self.laneRight[i] = @(0.0);
    self.nextIndex = 0;
    self.lastSpawnTime = -1;
}

- (void)invalidate {
    [self.displayLink removeFromRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.displayLink = nil;
    [self reset];
}

#pragma mark - 拉取

- (void)fetchDanmaku {
    if (self.fetching) return;
    NSArray<NSString *> *parts = [self.danmakuMark componentsSeparatedByString:@"_"];
    if (parts.count < 2) return;
    long long cid = [parts[1] longLongValue];
    if (cid <= 0) return;
    NSURL *url = [NSURL URLWithString:
        [NSString stringWithFormat:@"https://api.bilibili.com/x/v1/dm/list.so?oid=%lld", cid]];
    if (url == nil) return;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 10.0;
    [request setValue:@"okhttp/3.15" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://www.bilibili.com/" forHTTPHeaderField:@"Referer"];
    NSString *requestedMark = self.danmakuMark; // 回包时核对，防切集后串弹幕
    self.fetching = YES;
    __weak typeof(self) wself = self;
    NSURLSession *session = [NSURLSession sharedSession]; // 显式三步，规避 clang 嵌套接收者怪癖
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(wself) sself = wself;
        if (sself == nil) return;
        sself.fetching = NO;
        if (error != nil || data == nil || data.length == 0 || data.length > kYGDanmakuMaxBytes) return;
        if (![sself.danmakuMark isEqualToString:requestedMark]) return; // 已切集，丢弃
        NSData *xml = YGDanmakuInflate(data);
        YGDanmakuParser *parserDelegate = [[YGDanmakuParser alloc] init];
        NSXMLParser *parser = [[NSXMLParser alloc] initWithData:xml];
        parser.delegate = parserDelegate;
        [parser parse]; // 失败静默：弹幕不可用不影响播放
        [parserDelegate.items sortUsingComparator:^NSComparisonResult(YGDanmakuItem *a, YGDanmakuItem *b) {
            if (a.time < b.time) return NSOrderedAscending;
            if (a.time > b.time) return NSOrderedDescending;
            return NSOrderedSame;
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(wself) s2 = wself;
            if (s2 == nil) return;
            if (![s2.danmakuMark isEqualToString:requestedMark]) return;
            s2.items = parserDelegate.items;
            s2.nextIndex = 0;
            s2.lastSpawnTime = -1;
            [s2 startDisplayLinkIfNeeded];
        });
    }];
    [task resume];
}

#pragma mark - 渲染

- (void)startDisplayLinkIfNeeded {
    if (self.displayLink != nil || self.hostView == nil) return;
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    link.preferredFramesPerSecond = 30; // 30fps：A7 上足够顺滑且省电省 CPU（iOS 10+）
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.displayLink = link;
    self.lastFrameTime = CACurrentMediaTime();
}

- (void)setPaused:(BOOL)paused {
    _paused = paused;
    self.displayLink.paused = paused;
}

/// 每帧：平移活跃弹幕；出屏移除。dt 备用（当前用 label 自持速度按帧步进）
- (void)step:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    CGFloat dt = (CGFloat)(now - self.lastFrameTime);
    self.lastFrameTime = now;
    if (dt <= 0 || dt > 0.5) return; // 挂起后恢复的大步长丢弃
    CGFloat hostW = self.hostView.bounds.size.width;
    NSMutableArray *finished = nil;
    for (NSDictionary *entry in self.active) {
        UILabel *label = entry[@"label"];
        CGFloat speed = [entry[@"speed"] floatValue];
        CGPoint center = label.center;
        center.x -= speed * dt;
        label.center = center;
        if (center.x + label.bounds.size.width / 2.0 < 0) {
            if (finished == nil) finished = [NSMutableArray array];
            [finished addObject:entry];
        }
    }
    if (finished.count > 0) {
        for (NSDictionary *entry in finished) {
            UILabel *label = entry[@"label"];
            [label removeFromSuperview];
            [self.active removeObject:entry];
        }
    }
    if (hostW <= 0) return;
    // 车道占用右边界随时间左移
    for (NSInteger i = 0; i < kYGDanmakuLaneCount; i++) {
        CGFloat x = [self.laneRight[i] floatValue];
        CGFloat laneSpeed = (hostW + 100.0) / kYGDanmakuDuration;
        if (x > 0) x -= laneSpeed * dt;
        if (x < 0) x = 0;
        self.laneRight[i] = @(x);
    }
}

- (void)tickAtTime:(double)seconds {
    if (self.items.count == 0 || self.hostView == nil) return;
    // 首次 tick 或 seek 跳变：把指针二分定位到新时间
    BOOL jump = self.lastSpawnTime < 0 ||
                seconds < self.lastSpawnTime - 1.0 || seconds > self.lastSpawnTime + 3.0;
    if (jump) {
        if (self.lastSpawnTime >= 0) [self reset];
        NSInteger lo = 0, hi = (NSInteger)self.items.count;
        while (lo < hi) {
            NSInteger mid = (lo + hi) / 2;
            if (self.items[mid].time < seconds) lo = mid + 1; else hi = mid;
        }
        self.nextIndex = lo;
    }
    if (self.lastSpawnTime >= 0 && seconds <= self.lastSpawnTime) return;
    self.lastSpawnTime = seconds;

    CGFloat hostW = self.hostView.bounds.size.width;
    CGFloat hostH = self.hostView.bounds.size.height;
    if (hostW <= 0 || hostH <= 0) return;
    while (self.nextIndex < (NSInteger)self.items.count) {
        YGDanmakuItem *item = self.items[self.nextIndex];
        if (item.time > seconds + 1.0) break; // 后续都不属于本秒
        self.nextIndex++;
        if (self.active.count >= kYGDanmakuMaxOnScreen) continue; // 超限直接丢
        [self spawnItem:item atHostWidth:hostW height:hostH];
    }
}

- (void)spawnItem:(YGDanmakuItem *)item atHostWidth:(CGFloat)hostW height:(CGFloat)hostH {
    // 选车道：优先挑「尾部已离开屏幕右侧」的车道
    NSInteger lane = 0;
    CGFloat bestRight = CGFLOAT_MAX;
    for (NSInteger i = 0; i < kYGDanmakuLaneCount; i++) {
        CGFloat x = [self.laneRight[i] floatValue];
        if (x < hostW - 20.0) { lane = i; bestRight = x; break; } // 有空车道直接用
    }
    if (bestRight == CGFLOAT_MAX) {
        for (NSInteger i = 0; i < kYGDanmakuLaneCount; i++) {
            CGFloat x = [self.laneRight[i] floatValue];
            if (x < bestRight) { bestRight = x; lane = i; }
        }
    }
    CGFloat laneY = kYGDanmakuLaneTop + lane * kYGDanmakuLaneHeight;
    if (laneY > hostH - kYGDanmakuLaneHeight) laneY = kYGDanmakuLaneTop; // 超高屏回落顶部

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = item.text;
    label.font = [UIFont boldSystemFontOfSize:15.0];
    label.textColor = item.color ?: [UIColor whiteColor];
    label.backgroundColor = [UIColor clearColor];
    label.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.6];
    label.shadowOffset = CGSizeMake(1.0, 1.0);
    label.lineBreakMode = NSLineBreakByClipping;
    [label sizeToFit];
    CGFloat startX = hostW + label.bounds.size.width / 2.0;
    label.frame = CGRectMake(startX - label.bounds.size.width / 2.0, laneY,
                             label.bounds.size.width, kYGDanmakuLaneHeight - 2.0);
    [self.hostView addSubview:label];
    CGFloat speed = (hostW + label.bounds.size.width) / kYGDanmakuDuration;
    [self.active addObject:@{ @"label": label, @"speed": @(speed) }];
    self.laneRight[lane] = @(startX + label.bounds.size.width / 2.0);
}

@end
