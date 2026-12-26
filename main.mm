#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#include "gestures.h"
#include <cmath>
#include <iterator>

static NSColor* color(unsigned rgb) {
    return [NSColor colorWithSRGBRed:(rgb >> 16) / 255.0
                               green:((rgb >> 8) & 255) / 255.0
                                blue:(rgb & 255) / 255.0 alpha:1];
}

static void label(NSString* text, NSPoint position, CGFloat size, unsigned rgb) {
    [text drawAtPoint:position withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:size weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: color(rgb)
    }];
}

static NSString* nameOf(Gesture gesture) {
    switch (gesture) {
        case Gesture::Line: return @"Линия";
        case Gesture::Circle: return @"Круг";
        case Gesture::Check: return @"Галочка";
        case Gesture::Triangle: return @"Треугольник";
        case Gesture::Square: return @"Квадрат";
        case Gesture::Star: return @"Звезда";
        case Gesture::Heart: return @"Сердце";
        case Gesture::Z: return @"Зигзаг Z";
        default: return @"Жест не распознан";
    }
}

static void drawShape(Gesture shape, NSRect box, unsigned rgb) {
    NSBezierPath* path = [NSBezierPath bezierPath];
    for (auto point : gestureOutline(shape)) {
        NSPoint p = NSMakePoint(box.origin.x + box.size.width * point.x,
                                box.origin.y + box.size.height * point.y);
        if (path.empty) [path moveToPoint:p];
        else [path lineToPoint:p];
    }
    path.lineWidth = box.size.width > 40 ? 5 : 2.5;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [color(rgb) setStroke];
    [path stroke];
}

static void centered(NSString* text, NSRect box, CGFloat size, unsigned rgb) {
    NSDictionary* style = @{
        NSFontAttributeName: [NSFont systemFontOfSize:size weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: color(rgb)
    };
    NSSize bounds = [text sizeWithAttributes:style];
    [text drawAtPoint:NSMakePoint(NSMidX(box) - bounds.width / 2,
                                  NSMidY(box) - bounds.height / 2) withAttributes:style];
}

static double now() { return NSProcessInfo.processInfo.systemUptime; }

@interface Canvas : NSView
@end

@implementation Canvas {
    std::vector<GesturePoint> points;
    Gesture result;
    bool drawing;
    Gesture target;
    NSTimer* timer;
    double deadline;
    int score;
    bool finished;
    NSString* feedback;
    NSURLSessionWebSocketTask* socket;
    NSImage* qrImage;
    bool phoneConnected, remoteDrawing, phoneError;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (NSRect)paper { return NSMakeRect(24, 84, 792, 388); }
- (NSRect)clearButton { return NSMakeRect(690, 24, 126, 36); }

- (NSRect)gameButton { return NSMakeRect(532, 24, 146, 36); }

- (NSRect)phoneButton { return NSMakeRect(24, 558, 792, 38); }

- (void)closePhone {
    [socket cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
    socket = nil;
    phoneConnected = false;
    qrImage = nil;
    if (remoteDrawing) [self clear];
    self.needsDisplay = YES;
}

- (void)receivePhone {
    __weak Canvas* canvas = self;
    NSURLSessionWebSocketTask* active = socket;
    [active receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage* message, NSError* error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            Canvas* view = canvas;
            if (!view || active != view->socket) return;
            if (error) {
                [view closePhone];
                view->phoneError = true;
                return;
            }
            [view phoneMessage:message.string];
            [view receivePhone];
        });
    }];
}

- (void)togglePhone {
    if (socket) {
        [self closePhone];
        return;
    }
    phoneError = false;
    NSURL* url = [NSURL URLWithString:@"wss://sendloveanalyze.site/gestures/ws"];
    socket = [NSURLSession.sharedSession webSocketTaskWithURL:url];
    socket.maximumMessageSize = 1024;
    [socket resume];
    [socket sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithString:@"host"]
       completionHandler:^(NSError* error) {}];
    [self receivePhone];
    self.needsDisplay = YES;
}

- (void)phoneMessage:(NSString*)message {
    self.needsDisplay = YES;
    if ([message hasPrefix:@"room "]) {
        NSString* link = [@"https://sendloveanalyze.site/gestures/#"
            stringByAppendingString:[message substringFromIndex:5]];
        CIFilter* filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
        [filter setValue:[link dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
        CIImage* code = filter.outputImage;
        CGImageRef image = [[CIContext contextWithOptions:nil] createCGImage:code fromRect:code.extent];
        qrImage = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
        CGImageRelease(image);
        return;
    }
    if ([message isEqualToString:@"connected"] || [message isEqualToString:@"disconnected"]) {
        phoneConnected = [message isEqualToString:@"connected"];
        if (remoteDrawing) [self clear];
        return;
    }
    if (!phoneConnected) return;
    NSArray* event = [NSJSONSerialization JSONObjectWithData:
        [message dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if (![event isKindOfClass:NSArray.class] || event.count != 3) return;
    NSString* kind = event[0];
    if ([kind isEqualToString:@"clear"] || [kind isEqualToString:@"cancel"]) {
        [self clear];
        return;
    }
    if ([kind isEqualToString:@"start"]) {
        [self clear];
        drawing = remoteDrawing = true;
    }
    if (!remoteDrawing) return;
    NSRect paper = self.paper;
    CGFloat side = NSHeight(paper) - 16;
    [self appendPoint:NSMakePoint(NSMidX(paper) + ([event[1] doubleValue] - .5) * side,
                                  NSMidY(paper) + ([event[2] doubleValue] - .5) * side)];
    if ([kind isEqualToString:@"end"]) [self finishStroke];
}

- (void)clear {
    remoteDrawing = false;
    finished = false;
    feedback = nil;
    points.clear();
    drawing = false;
    result = Gesture::Unknown;
    self.needsDisplay = YES;
}

- (void)nextTarget {
    Gesture previous = target;
    do {
        target = shapes[arc4random_uniform(std::size(shapes))];
    } while (target == previous);
}

- (void)stopGame {
    [timer invalidate];
    timer = nil;
    target = Gesture::Unknown;
    feedback = nil;
    [self clear];
}

- (void)tick {
    if (now() >= deadline) {
        [self stopGame];
        finished = true;
        NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
        if (score > [defaults integerForKey:@"MouseGesturesBestScore"])
            [defaults setInteger:score forKey:@"MouseGesturesBestScore"];
    }
    self.needsDisplay = YES;
}

- (void)toggleGame {
    if (timer) {
        [self stopGame];
        return;
    }
    [self clear];
    finished = false;
    score = 0;
    deadline = now() + 30;
    [self nextTarget];
    __weak Canvas* canvas = self;
    timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer* t) {
        [canvas tick];
    }];
}

- (void)cancelOperation:(id)sender { [self clear]; }
- (void)rightMouseDown:(NSEvent*)event { [self clear]; }

- (void)addPoint:(NSEvent*)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    [self appendPoint:p];
}

- (void)appendPoint:(NSPoint)p {
    if (!points.empty() && std::hypot(p.x - points.back().x, p.y - points.back().y) < 2)
        return;
    points.push_back({p.x, p.y});
    self.needsDisplay = YES;
}

- (void)mouseDown:(NSEvent*)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(p, self.phoneButton)) {
        if (!timer || socket) [self togglePhone];
    } else if (NSPointInRect(p, self.gameButton)) {
        if (!timer && socket && !phoneConnected) [self closePhone];
        [self toggleGame];
    } else if (NSPointInRect(p, self.clearButton)) {
        [self clear];
    } else if (NSPointInRect(p, self.paper)) {
        [self clear];
        drawing = true;
        [self addPoint:event];
    }
}

- (void)mouseDragged:(NSEvent*)event {
    if (!drawing || remoteDrawing) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(p, self.paper)) [self addPoint:event];
    else [self mouseUp:event];
}

- (void)mouseUp:(NSEvent*)event {
    if (!drawing || remoteDrawing) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(p, self.paper)) [self addPoint:event];
    [self finishStroke];
}

- (void)finishStroke {
    remoteDrawing = false;
    drawing = false;
    if (timer && now() >= deadline) {
        [self tick];
        return;
    }
    result = recognize(points);
    if (timer) {
        if (result == target) {
            ++score;
            feedback = [NSString stringWithFormat:@"+1   %@", nameOf(result)];
            [self nextTarget];
        } else {
            feedback = @"Попробуй ещё раз";
        }
    }
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
    [color(0x121722) setFill];
    NSRectFill(self.bounds);
    NSString* title = points.empty() ? @"Нарисуй жест" : nameOf(result);
    if (drawing) title = @"Рисуем…";
    if (timer) {
        title = [NSString stringWithFormat:@"Нарисуй  ·  %@", nameOf(target)];
        label([NSString stringWithFormat:@"%d с    Счёт: %d", (int)std::ceil(deadline - now()), score],
              NSMakePoint(367, 31), 17, 0x68E5BD);
    } else if (finished) {
        title = @"Время вышло";
    }
    label(title, NSMakePoint(26, 22), 25, 0xF5F7FF);
    [color(0x82F2CD) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.gameButton xRadius:10 yRadius:10] fill];
    centered(timer ? @"Закончить" : @"Игра на 30 с", self.gameButton, 14, 0x102620);
    [color(0x2B3445) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.clearButton xRadius:10 yRadius:10] fill];
    label(@"Очистить  Esc", NSMakePoint(705, 33), 14, 0xEDF2FF);

    [NSGraphicsContext saveGraphicsState];
    NSBezierPath* paper = [NSBezierPath bezierPathWithRoundedRect:self.paper xRadius:18 yRadius:18];
    [paper addClip];
    [color(0xF8FAFF) setFill];
    [paper fill];
    [color(0xD6DEED) setFill];
    for (int x = 36; x < 816; x += 24)
        for (int y = 98; y < 472; y += 24)
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, y, 2, 2)] fill];

    if (socket && !phoneConnected && !drawing && !timer) {
        if (qrImage) {
            NSRect white = NSMakeRect(286, 108, 268, 268);
            [NSColor.whiteColor setFill];
            NSRectFill(white);
            [NSGraphicsContext currentContext].imageInterpolation = NSImageInterpolationNone;
            [qrImage drawInRect:NSInsetRect(white, 17, 17) fromRect:NSZeroRect
                      operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
            centered(@"Отсканируй QR-код камерой iPhone", NSMakeRect(24, 392, 792, 34), 19, 0x34425F);
        } else {
            centered(@"Подключение к серверу…", self.paper, 18, 0x34425F);
        }
    } else if (finished) {
        NSInteger best = [NSUserDefaults.standardUserDefaults integerForKey:@"MouseGesturesBestScore"];
        centered([NSString stringWithFormat:@"Счёт: %d     Рекорд: %ld", score, (long)best],
                 NSMakeRect(24, 225, 792, 60), 30, 0x253450);
        centered(@"Запусти ещё раунд или рисуй в свободном режиме",
                 NSMakeRect(24, 290, 792, 30), 16, 0x65738A);
    } else if (timer && !drawing) {
        drawShape(target, NSMakeRect(350, 181, 140, 140), 0x435AE1);
        centered(feedback ?: @"Повтори фигуру одним движением",
                 NSMakeRect(24, 352, 792, 36), 18, 0x34425F);
    } else if (points.empty()) {
        centered(phoneConnected ? @"Рисуй на телефоне или мышью" : @"Зажми левую кнопку мыши и рисуй", NSMakeRect(24, 235, 792, 50), 21, 0x34425F);
        centered(phoneConnected ? @"Выбери тачпад или гироскоп на iPhone" : @"Отпусти кнопку, чтобы узнать результат", NSMakeRect(24, 280, 792, 30), 15, 0x64718C);
    } else {
        NSBezierPath* stroke = [NSBezierPath bezierPath];
        [stroke moveToPoint:NSMakePoint(points.front().x, points.front().y)];
        for (GesturePoint p : points) [stroke lineToPoint:NSMakePoint(p.x, p.y)];
        stroke.lineWidth = 6;
        stroke.lineCapStyle = NSLineCapStyleRound;
        stroke.lineJoinStyle = NSLineJoinStyleRound;
        [color(0x435AE1) setStroke];
        [stroke stroke];
        [color(0x435AE1) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:
            NSMakeRect(points.front().x - 3, points.front().y - 3, 6, 6)] fill];
    }
    [NSGraphicsContext restoreGraphicsState];

    for (size_t i = 0; i < std::size(shapes); ++i) {
        Gesture shape = shapes[i];
        bool selected = shape == (timer ? target : result);
        unsigned tint = selected ? 0x68E5BD : 0xBAC5DC;
        CGFloat x = 24 + i * 99;
        drawShape(shape, NSMakeRect(x + 38, 490, 23, 23), tint);
        centered(nameOf(shape), NSMakeRect(x, 521, 99, 20), 13, tint);
    }
    NSString* phoneTitle = @"Подключить телефон";
    if (phoneError) phoneTitle = @"Нет связи с сервером  ·  Повторить";
    if (socket) phoneTitle = phoneConnected ? @"Телефон подключён  ·  Отключить" : @"Отменить подключение";
    if (timer && !socket) phoneTitle = @"Подключение доступно после раунда";
    [color(0x293447) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.phoneButton xRadius:10 yRadius:10] fill];
    centered(phoneTitle, self.phoneButton, 15, phoneConnected ? 0x82F2CD : 0xEDF2FF);
    if (!timer && !points.empty()) {
        label([NSString stringWithFormat:@"Точек: %zu", points.size()],
              NSMakePoint(369, 33), 14, 0xB6C1D8);
    }
}
@end

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property(strong) NSWindow* window;
@end

@implementation AppDelegate
- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    NSRect frame = NSMakeRect(0, 0, 840, 612);
    self.window = [[NSWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.releasedWhenClosed = NO;
    self.window.title = @"Жесты мышью";
    self.window.contentView = [[Canvas alloc] initWithFrame:frame];
    [self.window center];
    [self.window makeFirstResponder:self.window.contentView];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {
    return YES;
}
@end

int main() {
    @autoreleasepool {
        NSApplication* app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        AppDelegate* delegate = [AppDelegate new];
        app.delegate = delegate;
        [app run];
    }
}
