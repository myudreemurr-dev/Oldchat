#import "Skin.h"
#import <CoreText/CoreText.h>
#include "third_party/libwebp/src/webp/decode.h"

static UIColor *rgb(int r, int g, int b) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1];
}

/* Glossy vertical gradient: light top half, sharp break in the middle. */
static void gloss(CGContextRef c, CGRect r, UIColor *top, UIColor *mid1, UIColor *mid2, UIColor *bottom) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = @[(id)top.CGColor, (id)mid1.CGColor, (id)mid2.CGColor, (id)bottom.CGColor];
    CGFloat stops[] = {0, 0.5f, 0.5f, 1};
    CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, stops);
    CGContextDrawLinearGradient(c, g, r.origin, CGPointMake(r.origin.x, r.origin.y + r.size.height), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
}

static UIImage *draw(CGSize size, void (^block)(CGContextRef)) {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    block(UIGraphicsGetCurrentContext());
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIImage *stretch(UIImage *image, CGFloat left, CGFloat right) {
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(0, left, 0, right)
                                 resizingMode:UIImageResizingModeStretch];
}

static UIImage *bar(int height, UIColor *a, UIColor *b, UIColor *c, UIColor *d) {
    return draw(CGSizeMake(8, height), ^(CGContextRef x) {
        gloss(x, CGRectMake(0, 0, 8, height), a, b, c, d);
        [[UIColor colorWithWhite:1 alpha:0.35] setFill];
        UIRectFillUsingBlendMode(CGRectMake(0, 0, 8, 1), kCGBlendModeNormal);
        [[UIColor colorWithWhite:0 alpha:0.45] setFill];
        UIRectFillUsingBlendMode(CGRectMake(0, height - 1, 8, 1), kCGBlendModeNormal);
    });
}

/* Rounded button; arrow = back button. */
static UIImage *button(BOOL pressed, BOOL arrow) {
    UIImage *image = draw(CGSizeMake(34, 30), ^(CGContextRef c) {
        UIBezierPath *p;
        if (arrow) {
            p = [UIBezierPath bezierPath];
            [p moveToPoint:CGPointMake(1, 15)];
            [p addLineToPoint:CGPointMake(13, 1)];
            [p addLineToPoint:CGPointMake(29, 1)];
            [p addQuadCurveToPoint:CGPointMake(33, 5) controlPoint:CGPointMake(33, 1)];
            [p addLineToPoint:CGPointMake(33, 25)];
            [p addQuadCurveToPoint:CGPointMake(29, 29) controlPoint:CGPointMake(33, 29)];
            [p addLineToPoint:CGPointMake(13, 29)];
            [p closePath];
        } else {
            p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, 32, 28) cornerRadius:5];
        }
        CGContextSaveGState(c);
        [p addClip];
        if (pressed)
            gloss(c, CGRectMake(0, 0, 34, 30), rgb(90,112,140), rgb(60,86,120), rgb(44,70,104), rgb(52,78,112));
        else
            gloss(c, CGRectMake(0, 0, 34, 30), rgb(160,180,207), rgb(108,135,172), rgb(88,118,159), rgb(74,104,146));
        CGContextRestoreGState(c);
        [rgb(47,66,94) setStroke];
        [p stroke];
    });
    return arrow ? stretch(image, 15, 7) : stretch(image, 8, 8);
}

static NSDictionary *textStyle(UIColor *color, CGFloat size) {
    UIFont *font = size > 0 ? [UIFont boldSystemFontOfSize:size] : nil;
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if ([UIDevice currentDevice].systemVersion.intValue < 7) {
        d[UITextAttributeTextColor] = color;
        d[UITextAttributeTextShadowColor] = [UIColor colorWithWhite:0 alpha:0.5];
        d[UITextAttributeTextShadowOffset] = [NSValue valueWithUIOffset:UIOffsetMake(0, -1)];
        if (font) d[UITextAttributeFont] = font;
    } else {
        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [UIColor colorWithWhite:0 alpha:0.5];
        shadow.shadowOffset = CGSizeMake(0, -1);
        d[NSForegroundColorAttributeName] = color;
        d[NSShadowAttributeName] = shadow;
        if (font) d[NSFontAttributeName] = font;
    }
    return d;
}

static void freePixels(void *info, const void *data, size_t size) { WebPFree((void *)data); }

/* iOS 6-10 cannot read WebP, so libwebp does it. Other formats go to UIKit. */
static UIImage *decode(NSData *data) {
    if (!data.length) return nil;
    int w = 0, h = 0;
    if (!WebPGetInfo(data.bytes, data.length, &w, &h)) return [UIImage imageWithData:data];
    if (w <= 0 || h <= 0 || w > 2048 || h > 2048) return nil;
    uint8_t *pixels = WebPDecodeRGBA(data.bytes, data.length, &w, &h);
    if (!pixels) return nil;
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, (size_t)w * h * 4, freePixels);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGImageRef cg = CGImageCreate(w, h, 8, 32, (size_t)w * 4, space,
        (CGBitmapInfo)kCGImageAlphaLast, provider, NULL, NO, kCGRenderingIntentDefault);
    UIImage *image = cg ? [UIImage imageWithCGImage:cg] : nil;
    CGImageRelease(cg);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}

/* Emoji that the old system shows in colour: leave those alone */
static BOOL isEmoji(uint32_t c) {
    static const uint32_t ranges[][2] = {{0x231A,0x231B},{0x23E9,0x23F3},{0x25FD,0x25FE},{0x2614,0x2615},
        {0x2648,0x2653},{0x267F,0x267F},{0x2693,0x2693},{0x26A1,0x26A1},{0x26AA,0x26AB},{0x26BD,0x26BE},
        {0x26C4,0x26C5},{0x26CE,0x26CE},{0x26D4,0x26D4},{0x26EA,0x26EA},{0x26F2,0x26F5},{0x26FA,0x26FD},
        {0x2705,0x2705},{0x270A,0x270B},{0x2728,0x2728},{0x274C,0x274E},{0x2753,0x2757},{0x2795,0x2797},
        {0x27B0,0x27BF},{0x2B1B,0x2B1C},{0x2B50,0x2B55},{0x1F000,0x1FAFF}};
    for (size_t i = 0; i < sizeof(ranges) / sizeof(ranges[0]); i++)
        if (c >= ranges[i][0] && c <= ranges[i][1]) return YES;
    return NO;
}

static BOOL hasGlyph(CTFontRef font, const unichar *chars, CFIndex n) {
    CGGlyph glyphs[2] = {0, 0};
    return CTFontGetGlyphsForCharacters(font, chars, glyphs, n);
}

static UIImage *bubbles[2];   /* drawn once: cells ask for them while scrolling */
static UIColor *pinstripes;

@implementation Skin

+ (BOOL)dark { return [[NSUserDefaults standardUserDefaults] boolForKey:@"dark"]; }
+ (void)setDark:(BOOL)dark {
    [[NSUserDefaults standardUserDefaults] setBool:dark forKey:@"dark"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    bubbles[0] = bubbles[1] = nil;
    pinstripes = nil;
}
+ (UIColor *)ground { return [self dark] ? rgb(18,19,22) : [UIColor whiteColor]; }
+ (UIColor *)card { return [self dark] ? rgb(34,36,41) : [UIColor whiteColor]; }
+ (UIColor *)ink { return [self dark] ? rgb(232,233,236) : [UIColor blackColor]; }
+ (UIColor *)faded { return [self dark] ? rgb(150,153,162) : [UIColor grayColor]; }

+ (BOOL)addSymbols:(NSMutableAttributedString *)a size:(CGFloat)size {
    static NSArray *names;
    static CTFontRef base, symbols[3];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @[@"NotoSansSymbols2-Regular", @"NotoSansSymbols-Regular", @"NotoSansMath-Regular"];
        base = CTFontCreateWithName(CFSTR("Helvetica"), 15, NULL);
        for (int i = 0; i < 3; i++) symbols[i] = CTFontCreateWithName((__bridge CFStringRef)names[i], 15, NULL);
    });
    NSString *s = a.string;
    BOOL found = NO;
    for (NSUInteger i = 0; i < s.length; ) {
        unichar pair[2] = {[s characterAtIndex:i], 0};
        NSUInteger n = 1;
        uint32_t c = pair[0];
        if (c < 0x1D00) { i++; continue; } /* plain text, the common case */
        if (CFStringIsSurrogateHighCharacter(pair[0]) && i + 1 < s.length) {
            pair[1] = [s characterAtIndex:i + 1];
            c = CFStringGetLongCharacterForSurrogatePair(pair[0], pair[1]);
            n = 2;
        }
        BOOL colour = isEmoji(c) || (i + n < s.length && [s characterAtIndex:i + n] == 0xFE0F);
        if (!colour && !hasGlyph(base, pair, n))
            for (int f = 0; f < 3; f++) {
                if (!hasGlyph(symbols[f], pair, n)) continue;
                UIFont *font = [UIFont fontWithName:names[f] size:size];
                if (font) { [a addAttribute:NSFontAttributeName value:font range:NSMakeRange(i, n)]; found = YES; }
                break;
            }
        i += n;
    }
    return found;
}

+ (UIColor *)paper {
    BOOL dark = [self dark];
    if (!pinstripes) pinstripes = [UIColor colorWithPatternImage:draw(CGSizeMake(8, 8), ^(CGContextRef c) {
        [(dark ? rgb(20,21,25) : rgb(197,204,212)) setFill];
        UIRectFill(CGRectMake(0, 0, 8, 8));
        [(dark ? rgb(25,27,31) : rgb(203,210,216)) setFill];
        UIRectFill(CGRectMake(0, 0, 3, 8));
    })];
    return pinstripes;
}

+ (UIImage *)barImage {
    if ([self dark]) return bar(44, rgb(58,61,69), rgb(46,48,55), rgb(38,40,46), rgb(28,30,35));
    return bar(44, rgb(244,245,247), rgb(211,214,220), rgb(196,200,208), rgb(171,176,186));
}

+ (UIImage *)buttonImage:(BOOL)pressed { return button(pressed, NO); }

+ (UIImage *)bubble:(BOOL)mine {
    if (!bubbles[mine]) bubbles[mine] = [self drawBubble:mine];
    return bubbles[mine];
}
+ (UIImage *)drawBubble:(BOOL)mine {
    BOOL dark = [self dark];
    UIImage *image = draw(CGSizeMake(44, 32), ^(CGContextRef c) {
        CGRect body = CGRectMake(mine ? 1 : 7, 1, 36, 29);
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:14];
        UIBezierPath *tail = [UIBezierPath bezierPath];
        CGFloat edge = mine ? 37 : 7, tip = mine ? 43 : 1;
        [tail moveToPoint:CGPointMake(edge, 17)];
        [tail addQuadCurveToPoint:CGPointMake(tip, 30) controlPoint:CGPointMake(edge, 27)];
        [tail addQuadCurveToPoint:CGPointMake(mine ? 30 : 14, 28) controlPoint:CGPointMake(edge, 31)];
        [tail closePath];
        UIColor *fill = dark ? (mine ? rgb(52,100,40) : rgb(52,55,64))
                             : (mine ? rgb(150,220,70) : rgb(214,216,222));
        CGContextSaveGState(c);
        CGContextSetShadowWithColor(c, CGSizeMake(0, 1), 1.5f, [UIColor colorWithWhite:0 alpha:0.35].CGColor);
        [fill setFill];
        [tail fill];
        [p fill];
        CGContextRestoreGState(c);
        CGContextSaveGState(c);
        [p addClip];
        gloss(c, body, dark ? (mine ? rgb(78,132,62) : rgb(76,80,92))
                            : (mine ? rgb(196,240,138) : rgb(244,245,248)), fill, fill,
              dark ? (mine ? rgb(60,114,46) : rgb(60,64,74))
                   : (mine ? rgb(178,238,92) : rgb(236,238,242)));
        CGContextRestoreGState(c);
    });
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(15, mine ? 16 : 22, 15, mine ? 22 : 16)
                                 resizingMode:UIImageResizingModeStretch];
}

+ (UIImage *)avatarPlaceholder {
    static UIImage *made;
    if (!made) made = draw(CGSizeMake(44, 44), ^(CGContextRef c) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:7] addClip];
        gloss(c, CGRectMake(0, 0, 44, 44), rgb(190,198,210), rgb(160,170,186), rgb(146,157,175), rgb(130,142,162));
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(14, 8, 16, 18)] fill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6, 28, 32, 30)] fill];
    });
    return made;
}

+ (UIImage *)picture:(NSString *)file {
    if (!file.length || [file rangeOfString:@".."].location != NSNotFound) return nil;
    NSString *path = [file stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    for (NSNumber *width in @[@400, @200, @80]) {
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
            @"https://characterai.io/i/%@/static/avatars/%@?anim=0", width, path]];
        UIImage *image = decode([NSData dataWithContentsOfURL:url]);
        if (image) return image;
    }
    return nil;
}

+ (void)avatar:(NSString *)file done:(void (^)(UIImage *))done {
    [self avatar:file points:44 done:done];
}
+ (void)bigAvatar:(NSString *)file done:(void (^)(UIImage *))done {
    [self avatar:file points:80 done:done];
}
+ (void)avatar:(NSString *)file points:(CGFloat)points done:(void (^)(UIImage *))done {
    if (!file.length || [file rangeOfString:@".."].location != NSNotFound) return;
    static NSCache *cache;
    static NSOperationQueue *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 3; /* go easy on the 4s */
    });
    BOOL big = points > 44;
    NSString *key = big ? [@"big-" stringByAppendingString:file] : file;
    UIImage *known = [cache objectForKey:key];
    if (known) { done(known); return; }
    static NSMutableDictionary *waiting; /* key -> blocks; main thread only */
    if (!waiting) waiting = [NSMutableDictionary dictionary];
    if (waiting[key]) { [waiting[key] addObject:[done copy]]; return; }
    waiting[key] = [NSMutableArray arrayWithObject:[done copy]];
    NSString *path = [file stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    [queue addOperationWithBlock:^{
        /* kept on the phone after the first download */
        NSString *folder = [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)
            firstObject] stringByAppendingPathComponent:@"OldChat-avatars"];
        UIImage *raw = nil;
        /* the larger size first for profiles, the small one if that fails */
        for (NSNumber *width in big ? @[@200, @80] : @[@80]) {
            NSString *name = [file stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
            if (width.intValue > 80) name = [@"big-" stringByAppendingString:name];
            NSString *saved = [folder stringByAppendingPathComponent:name];
            raw = decode([NSData dataWithContentsOfFile:saved]);
            if (!raw) {
                /* public picture: the token is not sent */
                NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
                    @"https://characterai.io/i/%@/static/avatars/%@?anim=0", width, path ?: @""]];
                NSData *data = [NSURLConnection sendSynchronousRequest:[NSURLRequest requestWithURL:url]
                                                     returningResponse:NULL error:NULL];
                raw = decode(data);
                if (raw) {
                    [[NSFileManager defaultManager] createDirectoryAtPath:folder
                        withIntermediateDirectories:YES attributes:nil error:NULL];
                    [data writeToFile:saved atomically:YES];
                }
            }
            if (raw) break;
        }
        if (!raw) {
            dispatch_async(dispatch_get_main_queue(), ^{ [waiting removeObjectForKey:key]; });
            return;
        }
        UIImage *round = draw(CGSizeMake(points, points), ^(CGContextRef c) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, points, points)
                                        cornerRadius:7 * points / 44] addClip];
            CGFloat s = MAX(points / raw.size.width, points / raw.size.height);
            [raw drawInRect:CGRectMake((points - raw.size.width * s) / 2, (points - raw.size.height * s) / 2,
                                       raw.size.width * s, raw.size.height * s)];
        });
        [cache setObject:round forKey:key];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSArray *blocks = waiting[key];
            [waiting removeObjectForKey:key];
            for (void (^block)(UIImage *) in blocks) block(round);
        });
    }];
}

+ (void)apply {
    UINavigationBar *nav = [UINavigationBar appearance];
    /* stretchable: iOS 7+ extends it under the status bar */
    UIImage *top = [self dark]
        ? bar(44, rgb(82,88,102), rgb(54,59,71), rgb(40,44,55), rgb(28,31,40))
        : bar(44, rgb(180,193,212), rgb(132,154,184), rgb(116,140,173), rgb(100,125,160));
    [nav setBackgroundImage:stretch(top, 0, 0)
              forBarMetrics:UIBarMetricsDefault];
    [nav setTitleTextAttributes:textStyle([UIColor whiteColor], 20)];
    [nav setTintColor:[UIDevice currentDevice].systemVersion.intValue >= 7 ? [UIColor whiteColor] : rgb(108,135,172)];

    UIBarButtonItem *item = [UIBarButtonItem appearance];
    [item setBackgroundImage:button(NO, NO) forState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
    [item setBackgroundImage:button(YES, NO) forState:UIControlStateHighlighted barMetrics:UIBarMetricsDefault];
    [item setBackButtonBackgroundImage:button(NO, YES) forState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
    [item setBackButtonBackgroundImage:button(YES, YES) forState:UIControlStateHighlighted barMetrics:UIBarMetricsDefault];
    [item setTitleTextAttributes:textStyle([UIColor whiteColor], 12) forState:UIControlStateNormal];

    UITabBar *tabs = [UITabBar appearance];
    [tabs setBackgroundImage:bar(49, rgb(72,72,74), rgb(38,38,40), rgb(6,6,8), rgb(0,0,0))];
    [tabs setSelectionIndicatorImage:draw(CGSizeMake(70, 45), ^(CGContextRef c) {
        [[UIColor colorWithWhite:1 alpha:0.16] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, 68, 43) cornerRadius:4] fill];
    })];
    [[UITabBarItem appearance] setTitleTextAttributes:textStyle([UIColor lightGrayColor], 0)
                                             forState:UIControlStateNormal];
    [[UITabBarItem appearance] setTitleTextAttributes:textStyle([UIColor whiteColor], 0)
                                             forState:UIControlStateSelected];
}
@end
