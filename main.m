#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CommonCrypto/CommonDigest.h>
#import "CAI.h"
#import "Skin.h"
#include "md.h"

#define BG(...) dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), __VA_ARGS__)
#define UI(...) dispatch_async(dispatch_get_main_queue(), __VA_ARGS__)

static void alert(NSString *message) {
    [[[UIAlertView alloc] initWithTitle:@"OldChat" message:message delegate:nil
                      cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
}

/* A JSON value, only if it has the expected type */
static id typed(id value, Class c) { return [value isKindOfClass:c] ? value : nil; }
static NSString *str(id v) { return typed(v, [NSString class]) ?: @""; }
static NSString *trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSDictionary *candidate(NSDictionary *turn) {
    NSArray *all = typed(turn[@"candidates"], [NSArray class]);
    for (NSDictionary *c in all)
        if ([str(c[@"candidate_id"]) isEqual:str(turn[@"primary_candidate_id"])]) return c;
    return [all lastObject];
}

/* One message as the chat screen keeps it. "cands" are the versions of a reply. */
static void setText(NSMutableDictionary *m, NSString *text) {
    m[@"text"] = text;
    [m removeObjectForKey:@"rich"]; /* measured again when next shown */
    [m removeObjectForKey:@"size"];
}
static void applyTurn(NSMutableDictionary *m, NSDictionary *turn) {
    NSDictionary *author = typed(turn[@"author"], [NSDictionary class]);
    NSDictionary *key = typed(turn[@"turn_key"], [NSDictionary class]);
    NSMutableArray *cands = m[@"cands"] ?: [NSMutableArray array];
    for (id c in typed(turn[@"candidates"], [NSArray class])) {
        NSString *cid = str(typed(c, [NSDictionary class])[@"candidate_id"]);
        if (!cid.length) continue;
        NSDictionary *version = @{@"id": cid, @"text": str(c[@"raw_content"])};
        NSUInteger i = 0;
        while (i < cands.count && ![cands[i][@"id"] isEqual:cid]) i++;
        if (i < cands.count) cands[i] = version; else [cands addObject:version];
    }
    NSDictionary *shown = candidate(turn);
    m[@"me"] = @([author[@"is_human"] boolValue]);
    m[@"cands"] = cands;
    if (str(key[@"turn_id"]).length) m[@"turn"] = str(key[@"turn_id"]);
    if (str(shown[@"candidate_id"]).length) m[@"cand"] = str(shown[@"candidate_id"]);
    setText(m, str(shown[@"raw_content"]));
}

/* ---------- Numbers for the hidden recap, kept on this phone only ---------- */
static NSString *statsKey(void) { return [@"stats-" stringByAppendingString:[CAI accountID] ?: @""]; }
static NSMutableDictionary *stats(void) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    [d addEntriesFromDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:statsKey()]];
    if (!d[@"since"]) d[@"since"] = [NSDate date];
    return d;
}
static void keepStats(NSDictionary *d) {
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:statsKey()];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
static void count1(NSString *name, double add) {
    NSMutableDictionary *d = stats();
    d[name] = @([d[name] doubleValue] + add);
    keepStats(d);
}
/* text = "" for Continue */
static void countSent(NSString *cid, NSString *name, NSString *avatar, NSString *text) {
    if (!cid.length) return;
    NSMutableDictionary *d = stats();
    if (!text.length) {
        d[@"continued"] = @([d[@"continued"] intValue] + 1);
    } else {
        d[@"sent"] = @([d[@"sent"] intValue] + 1);
        d[@"letters"] = @([d[@"letters"] longLongValue] + (long long)text.length);
        d[@"longest"] = @(MAX([d[@"longest"] intValue], (int)text.length));
        NSInteger hour = [[[NSCalendar currentCalendar] components:NSHourCalendarUnit fromDate:[NSDate date]] hour];
        NSMutableArray *hours = [d[@"hours"] mutableCopy] ?: [NSMutableArray array];
        while (hours.count < 24) [hours addObject:@0];
        hours[hour] = @([hours[hour] intValue] + 1);
        d[@"hours"] = hours;
    }
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    [all addEntriesFromDictionary:d[@"characters"]];
    all[cid] = @{@"name": name ?: @"?", @"avatar": avatar ?: @"", @"n": @([all[cid][@"n"] intValue] + 1)};
    d[@"characters"] = all;
    keepStats(d);
}
/* time with the app on screen */
static NSDate *openedAt;
static void startClock(void) { openedAt = [NSDate date]; }
static void stopClock(void) {
    if (openedAt && [CAI accountID]) count1(@"seconds", -[openedAt timeIntervalSinceNow]);
    openedAt = nil;
}

/* ---------- Saved copies, shown at once while the fresh data loads ---------- */
static NSString *saveFile(NSString *name) {
    NSString *folder = [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)
        firstObject] stringByAppendingPathComponent:@"OldChat-saved"];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES
                                               attributes:nil error:NULL];
    return [folder stringByAppendingPathComponent:[[NSString stringWithFormat:@"%@-%@.json",
        [CAI accountID] ?: @"", name] stringByReplacingOccurrencesOfString:@"/" withString:@"_"]];
}
static void saveJSON(NSString *name, id value) {
    if (![NSJSONSerialization isValidJSONObject:value]) return;
    [[NSJSONSerialization dataWithJSONObject:value options:0 error:NULL] writeToFile:saveFile(name)
        options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:NULL];
}
static id savedJSON(NSString *name) {
    NSData *data = [NSData dataWithContentsOfFile:saveFile(name)];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers
                                                    error:NULL] : nil;
}

/* Markdown-like text to what the labels display */
static NSAttributedString *rich(NSString *raw, CGFloat size, UIColor *color) {
    NSUInteger n = raw.length;
    NSMutableData *in = [NSMutableData dataWithLength:n * 2 + 2], *out = [NSMutableData dataWithLength:n * 2 + 2];
    NSMutableData *style = [NSMutableData dataWithLength:n + 1];
    [raw getCharacters:in.mutableBytes range:NSMakeRange(0, n)];
    size_t m = md_parse(in.bytes, n, out.mutableBytes, style.mutableBytes);
    NSString *text = [NSString stringWithCharacters:out.bytes length:m];
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:text attributes:
        @{NSFontAttributeName: [UIFont systemFontOfSize:size], NSForegroundColorAttributeName: color}];
    const uint8_t *s = style.bytes;
    for (size_t i = 0, j; i < m; i = j) {
        for (j = i + 1; j < m && s[j] == s[i]; j++) {}
        if (!s[i]) continue;
        NSRange r = NSMakeRange(i, j - i);
        UIFont *font = nil;
        if (s[i] & MD_CODE) font = [UIFont fontWithName:@"Courier" size:size];
        else if ((s[i] & MD_BOLD) && (s[i] & MD_ITALIC)) font = [UIFont fontWithName:@"Helvetica-BoldOblique" size:size];
        else if (s[i] & MD_BOLD) font = [UIFont boldSystemFontOfSize:size];
        else if (s[i] & MD_ITALIC) font = [UIFont italicSystemFontOfSize:size];
        if (font) [a addAttribute:NSFontAttributeName value:font range:r];
        if (s[i] & MD_ITALIC) /* actions look softer */
            [a addAttribute:NSForegroundColorAttributeName value:[color colorWithAlphaComponent:0.65] range:r];
        if (s[i] & MD_STRIKE) [a addAttribute:NSStrikethroughStyleAttributeName value:@1 range:r];
    }
    [Skin addSymbols:a size:size];
    return a;
}
static NSString *plain(NSString *raw) { return [rich(raw, 12, [UIColor blackColor]) string]; }

/* Documents/OldChat/<name id>, created if needed */
static NSString *safeName(NSString *title) {
    NSString *safe = trim([[title componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"/\\:?*\"<>|.\n"]] componentsJoinedByString:@" "]);
    if (safe.length > 40) safe = [safe substringToIndex:
        [safe rangeOfComposedCharacterSequenceAtIndex:40].location];
    return safe.length ? safe : @"character";
}
static NSString *exportFolder(NSString *title, NSString *cid) {
    NSString *unique = [safeName(title) stringByAppendingFormat:@" %@",
        [cid ?: @"" substringToIndex:MIN((NSUInteger)6, cid.length)]];
    NSString *folder = [[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)
        firstObject] stringByAppendingPathComponent:@"OldChat"] stringByAppendingPathComponent:unique];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES
                                               attributes:nil error:NULL];
    return folder;
}

/* What to do with a file that was just saved */
@interface Exported : NSObject <UIAlertViewDelegate>
@property (nonatomic, copy) NSString *folder, *file;
@property (nonatomic, strong) UIImage *picture;
@property (nonatomic, strong) UIView *view;
@property (nonatomic, strong) UIDocumentInteractionController *opener;
@end
@implementation Exported
+ (void)show:(NSString *)folder file:(NSString *)file picture:(UIImage *)picture view:(UIView *)view
        note:(NSString *)note {
    static Exported *last; /* alerts and the menu do not keep their delegate */
    last = [[Exported alloc] init];
    last.folder = folder;
    last.file = file;
    last.picture = picture;
    last.view = view;
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Saved"
        message:[(note ?: @"") stringByAppendingString:folder] delegate:last cancelButtonTitle:@"OK"
        otherButtonTitles:@"Open in Filza", @"Send text to\u2026", nil];
    if (picture) [a addButtonWithTitle:@"Picture to Photos"];
    [a show];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)index {
    NSString *choice = [a buttonTitleAtIndex:index];
    if ([choice isEqual:@"Open in Filza"]) {
        NSURL *url = [NSURL URLWithString:[@"filza://view" stringByAppendingString:
            [self.folder stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]]];
        if (![[UIApplication sharedApplication] openURL:url]) alert(@"Filza did not open.");
    } else if ([choice hasPrefix:@"Send text"]) {
        self.opener = [UIDocumentInteractionController interactionControllerWithURL:
            [NSURL fileURLWithPath:self.file]];
        if (![self.opener presentOpenInMenuFromRect:self.view.bounds inView:self.view animated:YES])
            alert(@"No app can take this file.");
    } else if ([choice isEqual:@"Picture to Photos"]) {
        UIImageWriteToSavedPhotosAlbum(self.picture, self,
            @selector(image:didFinishSavingWithError:contextInfo:), NULL);
    }
}
- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
    alert(error ? error.localizedDescription : @"Picture added to your photos.");
}
@end

/* Is this one of the signed-in person's characters? Blocking. */
static BOOL isMine(NSString *cid, NSString *token) {
    NSString *error = nil;
    NSDictionary *j = [CAI get:@"https://neo.character.ai/character/v1/get_characters_created_by_user?get_archived=false"
                         token:token error:&error];
    for (id c in typed(j[@"characters"], [NSArray class]))
        if ([str(typed(c, [NSDictionary class])[@"external_id"]) isEqual:cid]) return YES;
    return NO;
}
/* The full record, the one the website's editor uses. Blocking. */
static NSDictionary *fullCharacter(NSString *cid, BOOL mine, NSString *token, NSString **error) {
    NSDictionary *j = typed([CAI json:@"https://neo.character.ai/character/v1/get_character"
        body:@{@"external_id": cid, @"is_creator_view": @(mine)} token:token error:error], [NSDictionary class]);
    return typed(j[@"character"], [NSDictionary class]);
}

static void flatLayout(UIViewController *vc) {
    if ([vc respondsToSelector:@selector(setEdgesForExtendedLayout:)])
        [vc setValue:@0 forKey:@"edgesForExtendedLayout"];
}

static void showCharacter(UIViewController *from, NSString *cid, NSString *name, NSString *avatar,
                          NSDictionary *info);

/* ---------- Token ---------- */
/* ---------- Theme ---------- */
/* dark text becomes light, grey text a lighter grey */
static UIColor *readable(UIColor *color) {
    if (![Skin dark]) return color;
    if (!color) return [Skin ink];
    const CGFloat *c = CGColorGetComponents(color.CGColor);
    size_t n = CGColorGetNumberOfComponents(color.CGColor);
    CGFloat light = n >= 3 ? 0.3f * c[0] + 0.6f * c[1] + 0.1f * c[2] : c[0];
    return light < 0.4f ? [Skin ink] : light < 0.6f ? [Skin faded] : color;
}
static void paint(UIView *view) {
    for (UIView *v in view.subviews) {
        if ([v isKindOfClass:[UILabel class]]) {
            UILabel *l = (UILabel *)v;
            l.textColor = readable(l.textColor);
            l.backgroundColor = [UIColor clearColor];
        } else if ([v isKindOfClass:[UITextField class]]) {
            ((UITextField *)v).textColor = [Skin ink];
            ((UITextField *)v).keyboardAppearance = UIKeyboardAppearanceAlert;
        } else if ([v isKindOfClass:[UITextView class]]) {
            ((UITextView *)v).textColor = [Skin ink];
            ((UITextView *)v).keyboardAppearance = UIKeyboardAppearanceAlert;
        }
        if (![v isKindOfClass:[UITextField class]] && ![v isKindOfClass:[UIControl class]]) paint(v);
    }
}

@interface TableVC : UITableViewController
@end
@implementation TableVC
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (![Skin dark]) return;
    self.tableView.backgroundView = nil;
    self.tableView.backgroundColor = [Skin ground];
    self.tableView.separatorColor = [UIColor colorWithWhite:0.26f alpha:1];
    self.tableView.indicatorStyle = UIScrollViewIndicatorStyleWhite;
}
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)p {
    if (![Skin dark]) return;
    cell.backgroundColor = [Skin card];
    paint(cell.contentView);
}
- (void)tableView:(UITableView *)t willDisplayHeaderView:(UIView *)view forSection:(NSInteger)s {
    if (![Skin dark] || ![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.textLabel.textColor = [Skin faded];
    header.textLabel.shadowColor = nil;
    if (t.style == UITableViewStylePlain) header.contentView.backgroundColor = [Skin ground];
}
- (void)tableView:(UITableView *)t willDisplayFooterView:(UIView *)view forSection:(NSInteger)s {
    [self tableView:t willDisplayHeaderView:view forSection:s];
}
@end

static UITabBarController *makeTabs(void);

@interface SetupVC : UIViewController <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *field;
@property (nonatomic, copy) void (^done)(void);
@end

@implementation SetupVC
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    flatLayout(self);
    self.title = @"Your token";
    self.view.backgroundColor = [UIColor whiteColor];
    CGFloat w = self.view.bounds.size.width - 30;
    UILabel *info = [[UILabel alloc] initWithFrame:CGRectMake(15, 10, w, 80)];
    info.numberOfLines = 0;
    info.font = [UIFont systemFontOfSize:14];
    info.text = @"Paste your Character.AI token. It stays on this device and is only "
                @"sent to Character.AI. Never share it.";
    self.field = [[UITextField alloc] initWithFrame:CGRectMake(15, 100, w, 36)];
    self.field.borderStyle = UITextBorderStyleRoundedRect;
    self.field.secureTextEntry = YES;
    self.field.placeholder = @"Token";
    self.field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.field.autocorrectionType = UITextAutocorrectionTypeNo;
    self.field.returnKeyType = UIReturnKeyGo;
    self.field.delegate = self;
    [self.view addSubview:info];
    [self.view addSubview:self.field];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    NSString *token = [field.text stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([token hasPrefix:@"Token "]) token = [token substringFromIndex:6];
    NSCharacterSet *bad = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    if (!token.length || [token rangeOfCharacterFromSet:bad].location != NSNotFound) {
        alert(@"This token has the wrong format.");
        return NO;
    }
    field.enabled = NO;
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:@"https://plus.character.ai/chat/user/" token:token error:&error];
        NSDictionary *user = typed(typed(j[@"user"], [NSDictionary class])[@"user"], [NSDictionary class]);
        NSString *account = user[@"id"] ? [user[@"id"] description] : nil;
        UI(^{
            field.enabled = YES;
            if (!account) { alert(error ?: @"Account not found."); return; }
            [CAI saveToken:token accountID:account];
            if (self.done) self.done();
        });
    });
    return YES;
}
@end

/* ---------- Shared by the screens ---------- */

static void askToken(UIViewController *from, void (^then)(void)) {
    SetupVC *setup = [[SetupVC alloc] init];
    __weak UIViewController *weak = from;
    setup.done = ^{ [weak dismissViewControllerAnimated:YES completion:nil]; then(); };
    if ([CAI token])
        setup.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
            initWithTitle:@"Cancel" style:UIBarButtonItemStyleBordered target:setup action:@selector(close)];
    [from presentViewController:[[UINavigationController alloc] initWithRootViewController:setup]
                       animated:YES completion:nil];
}

@class ChatVC;
static UIViewController *newChatVC(NSString *chat, NSString *character, NSString *name, NSString *avatar);
static BOOL isChatVC(UIViewController *vc);

static void openChat(UIViewController *from, NSString *chat, NSString *character, NSString *name,
                     NSString *avatar) {
    /* the new conversation replaces the one already open, with the screens above it */
    NSMutableArray *stack = [NSMutableArray array];
    for (UIViewController *v in from.navigationController.viewControllers) {
        if (isChatVC(v)) break;
        [stack addObject:v];
    }
    [stack addObject:newChatVC(chat, character, name, avatar)];
    [from.navigationController setViewControllers:stack animated:YES];
}

static void startChat(UIViewController *from, NSString *cid, NSString *known, NSString *avatar) {
    NSString *chat = [CAI uuid];
    NSDictionary *command = @{
        @"command": @"create_chat", @"request_id": [CAI uuid],
        @"payload": @{@"with_greeting": @YES, @"chat": @{
            @"chat_id": chat, @"creator_id": [CAI accountID] ?: @"", @"visibility": @"VISIBILITY_PRIVATE",
            @"character_id": cid, @"type": @"TYPE_ONE_ON_ONE"}}};
    from.view.userInteractionEnabled = NO;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = YES;
    BG(^{
        NSString *error = nil;
        __block NSString *name = known.length ? known : @"Chat";
        BOOL ok = [CAI command:command error:&error handler:^BOOL(NSDictionary *reply) {
            if (![reply[@"command"] isEqual:@"add_turn"]) return NO; /* greeting */
            NSDictionary *turn = typed(reply[@"turn"], [NSDictionary class]);
            NSString *who = str(typed(turn[@"author"], [NSDictionary class])[@"name"]);
            if (who.length) name = who;
            return YES;
        }];
        UI(^{
            from.view.userInteractionEnabled = YES;
            [UIApplication sharedApplication].networkActivityIndicatorVisible = NO;
            if (ok) openChat(from, chat, cid, name, avatar); else alert(error);
        });
    });
}

/* Cell with an avatar */
/* nil when the system font can show all of it */
static NSAttributedString *fancy(NSString *text, UIFont *font, UIColor *color) {
    if (!text.length) return nil;
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:text
        attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
    return [Skin addSymbols:a size:font.pointSize] ? a : nil;
}
static void show(UILabel *label, NSString *text) {
    NSTextAlignment align = label.textAlignment;
    NSLineBreakMode cut = label.lineBreakMode;
    NSAttributedString *a = fancy(text, label.font, readable(label.textColor ?: [UIColor blackColor]));
    if (a) label.attributedText = a; else label.text = text;
    label.textAlignment = align;
    label.lineBreakMode = cut;
}

static UITableViewCell *personCell(UITableView *t, NSString *title, NSString *detail, NSString *avatar) {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"c"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:17];
        cell.detailTextLabel.numberOfLines = 2;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    show(cell.textLabel, title);
    show(cell.detailTextLabel, detail);
    cell.imageView.image = [Skin avatarPlaceholder];
    cell.tag++; /* do not apply the picture of a recycled row */
    NSInteger tag = cell.tag;
    __weak UITableViewCell *weak = cell;
    [Skin avatar:avatar done:^(UIImage *image) {
        if (weak.tag == tag) { weak.imageView.image = image; [weak setNeedsLayout]; }
    }];
    return cell;
}

static void showCharacter(UIViewController *from, NSString *cid, NSString *name, NSString *avatar,
                          NSDictionary *info);

static NSString *escape(NSString *s) {
    return CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)s, NULL,
        CFSTR("!*'();:@&=+$,/?%#[]{}\"<>\\^`| "), kCFStringEncodingUTF8));
}

/* ---------- Profiles ---------- */

static NSString *count(id v) { return [v respondsToSelector:@selector(longLongValue)]
    ? [NSString stringWithFormat:@"%lld", [v longLongValue]] : nil; }

/* Grouped cell holding any amount of text */
static UITableViewCell *textCell(UITableView *t, NSString *text) {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"t"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"t"];
        cell.textLabel.numberOfLines = 0;
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    show(cell.textLabel, text);
    return cell;
}
static CGFloat textHeight(UITableView *t, NSString *text) {
    CGSize size = [text sizeWithFont:[UIFont systemFontOfSize:14]
        constrainedToSize:CGSizeMake(t.bounds.size.width - 40, 100000) lineBreakMode:NSLineBreakByWordWrapping];
    NSAttributedString *mixed = fancy(text, [UIFont systemFontOfSize:14], [UIColor blackColor]);
    if (mixed) size = [mixed boundingRectWithSize:CGSizeMake(t.bounds.size.width - 40, 100000)
        options:NSStringDrawingUsesLineFragmentOrigin context:nil].size;
    return MAX(44, ceilf(size.height) + 22);
}
static UITableViewCell *buttonCell(UITableView *t, NSString *title) {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"b"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"b"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
    }
    cell.textLabel.text = title;
    return cell;
}

/* Picture, name and one line, above a profile */
static UIView *profileHeader(CGFloat width, NSString *name, NSString *detail, NSString *avatar) {
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 150)];
    UIImageView *face = [[UIImageView alloc] initWithFrame:CGRectMake((width - 80) / 2, 12, 80, 80)];
    face.image = [Skin avatarPlaceholder];
    face.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [view addSubview:face];
    [Skin bigAvatar:avatar done:^(UIImage *image) { face.image = image; }];
    NSArray *lines = @[name ?: @"", detail ?: @""];
    for (int i = 0; i < 2; i++) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(10, 98 + i * 26, width - 20, i ? 20 : 26)];
        l.textAlignment = NSTextAlignmentCenter;
        l.font = i ? [UIFont systemFontOfSize:13] : [UIFont boldSystemFontOfSize:20];
        l.textColor = i ? [Skin faded] : [Skin ink];
        l.backgroundColor = [UIColor clearColor];
        l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        show(l, lines[i]); /* after font and colour are set */
        [view addSubview:l];
    }
    return view;
}

/* Public profile of a person and the characters they made */
@interface UserVC : TableVC
@property (nonatomic, copy) NSString *username;
@property (nonatomic, strong) NSDictionary *info;
@end

@implementation UserVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Profile";
    NSString *username = self.username;
    BG(^{
        NSString *error = nil;
        NSDictionary *j = typed([CAI json:@"https://plus.character.ai/chat/user/public/"
            body:@{@"username": username} token:[CAI token] error:&error], [NSDictionary class]);
        NSDictionary *info = typed(j[@"public_user"], [NSDictionary class]);
        UI(^{
            if (!info) { alert(error ?: @"Profile not found."); return; }
            self.info = info;
            NSString *followers = count(info[@"num_followers"]), *following = count(info[@"num_following"]);
            NSString *detail = [@"@" stringByAppendingString:username];
            if (followers && following)
                detail = [detail stringByAppendingFormat:@" \u00b7 %@ followers \u00b7 %@ following",
                          followers, following];
            NSString *name = str(info[@"name"]).length ? str(info[@"name"]) : username;
            self.tableView.tableHeaderView = profileHeader(self.tableView.bounds.size.width, name, detail,
                                                           str(info[@"avatar_file_name"]));
            [self.tableView reloadData];
        });
    });
}
- (NSArray *)characters { return typed(self.info[@"characters"], [NSArray class]); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.info ? 2 : 0; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s ? [self characters].count : (str(self.info[@"bio"]).length ? 1 : 0);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (s) return [self characters].count ? @"Characters" : @"No public characters";
    return str(self.info[@"bio"]).length ? @"Bio" : nil;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
    return p.section ? 60 : textHeight(t, str(self.info[@"bio"]));
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    if (!p.section) return textCell(t, str(self.info[@"bio"]));
    NSDictionary *c = typed([self characters][p.row], [NSDictionary class]);
    NSString *name = str(c[@"participant__name"]).length ? str(c[@"participant__name"]) : str(c[@"name"]);
    return personCell(t, name, plain(str(c[@"title"])), str(c[@"avatar_file_name"]));
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    if (!p.section) return;
    NSDictionary *c = typed([self characters][p.row], [NSDictionary class]);
    NSString *name = str(c[@"participant__name"]).length ? str(c[@"participant__name"]) : str(c[@"name"]);
    showCharacter(self, str(c[@"external_id"]), name, str(c[@"avatar_file_name"]), c);
}
@end

static void showUser(UIViewController *from, NSString *username) {
    if (!username.length) return;
    UserVC *vc = [[UserVC alloc] initWithStyle:UITableViewStyleGrouped];
    vc.username = username;
    [from.navigationController pushViewController:vc animated:YES];
}

static void showLorebook(UIViewController *from, NSString *lorebook, NSString *chat, NSDictionary *info);

/* A character: what it says about itself, its creator, and a Chat button */
@interface CharacterVC : TableVC
@property (nonatomic) BOOL saving, mine;
@property (nonatomic, copy) NSString *characterID, *name, *avatar;
@property (nonatomic, strong) NSDictionary *info;
@property (nonatomic, strong) NSArray *texts; /* @[@[title, text]] */
@end
@interface CharacterVC (Editing)
- (void)openEditor:(NSDictionary *)character;
@end


@implementation CharacterVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Character";
    [self fill];
    NSString *cid = self.characterID;
    BG(^{
        BOOL mine = isMine(cid, [CAI token]);
        UI(^{ self.mine = mine; [self.tableView reloadData]; });
    });
    BG(^{
        NSString *error = nil;
        NSDictionary *j = typed([CAI json:@"https://neo.character.ai/character/v1/get_character_info"
            body:@{@"external_id": cid ?: @""} token:[CAI token] error:&error], [NSDictionary class]);
        NSDictionary *info = typed(j[@"character"], [NSDictionary class]);
        UI(^{
            if (!info.count) {
                if (!self.info) alert(error ?: @"Character not found.");
                return;
            }
            self.info = info;
            [self fill];
        });
    });
}

- (void)fill {
    NSDictionary *c = self.info;
    if (str(c[@"participant__name"]).length) self.name = str(c[@"participant__name"]);
    else if (str(c[@"name"]).length) self.name = str(c[@"name"]);
    if (str(c[@"avatar_file_name"]).length) self.avatar = str(c[@"avatar_file_name"]);
    NSString *chats = count(c[@"participant__num_interactions"]);
    self.tableView.tableHeaderView = profileHeader(self.tableView.bounds.size.width, self.name,
        chats ? [chats stringByAppendingString:@" interactions"] : nil, self.avatar);
    NSMutableArray *texts = [NSMutableArray array];
    for (NSArray *pair in @[@[@"Tagline", @"title"], @[@"Description", @"description"], @[@"Greeting", @"greeting"]])
        if (str(c[pair[1]]).length) [texts addObject:@[pair[0], plain(str(c[pair[1]]))]];
    self.texts = texts;
    [self.tableView reloadData];
}

- (void)edit {
    if (self.saving) return;
    self.saving = YES;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = YES;
    NSString *cid = self.characterID ?: @"";
    BG(^{
        NSString *error = nil;
        NSDictionary *full = fullCharacter(cid, YES, [CAI token], &error);
        UI(^{
            self.saving = NO;
            [UIApplication sharedApplication].networkActivityIndicatorVisible = NO;
            /* without the definition, saving would erase it */
            if (![full[@"definition"] isKindOfClass:[NSString class]]) {
                alert(error ?: @"Character.AI did not send the full character, so it cannot be edited safely.");
                return;
            }
            [self openEditor:full];
        });
    });
}

/* Writes the picture and a text file with everything the server shows of this character */
- (void)save {
    if (self.saving) return;
    self.saving = YES;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = YES;
    NSString *cid = self.characterID ?: @"", *name = self.name, *avatar = self.avatar;
    BG(^{
        NSString *error = nil, *token = [CAI token];
        NSDictionary *j = typed([CAI json:@"https://neo.character.ai/character/v1/get_character_info"
            body:@{@"external_id": cid} token:token error:&error], [NSDictionary class]);
        NSMutableDictionary *c = [typed(j[@"character"], [NSDictionary class]) mutableCopy];
        /* the definition is not always in the first answer */
        if (c.count && !str(c[@"definition"]).length) {
            NSString *ignored = nil;
            NSString *definition = str(fullCharacter(cid, isMine(cid, token), token, &ignored)[@"definition"]);
            if (definition.length) c[@"definition"] = definition;
        }
        NSString *folder = nil, *file = nil;
        UIImage *picture = nil;
        if (c.count) {
            NSString *title = str(c[@"participant__name"]).length ? str(c[@"participant__name"])
                : str(c[@"name"]).length ? str(c[@"name"]) : name ?: @"character";
            NSString *safe = safeName(title);
            folder = exportFolder(title, cid);

            NSMutableString *text = [NSMutableString stringWithFormat:@"Name: %@\n", title];
            if (str(c[@"user__username"]).length) [text appendFormat:@"Creator: @%@\n", str(c[@"user__username"])];
            [text appendFormat:@"Link: https://character.ai/chat/%@\n", cid];
            for (NSArray *pair in @[@[@"TAGLINE", @"title"], @[@"DESCRIPTION", @"description"],
                                    @[@"GREETING", @"greeting"], @[@"DEFINITION (personality)", @"definition"]]) {
                NSString *value = str(c[pair[1]]);
                [text appendFormat:@"\n=== %@ ===\n%@\n", pair[0],
                    value.length ? value : @"(not provided: empty, or kept private by the creator)"];
            }
            file = [folder stringByAppendingPathComponent:[safe stringByAppendingString:@".txt"]];
            if (![text writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]) file = nil;
            picture = [Skin picture:str(c[@"avatar_file_name"]).length ? str(c[@"avatar_file_name"]) : avatar];
            if (picture) [UIImageJPEGRepresentation(picture, 0.95)
                writeToFile:[folder stringByAppendingPathComponent:[safe stringByAppendingString:@".jpg"]]
                 atomically:YES];
        }
        UI(^{
            self.saving = NO;
            [UIApplication sharedApplication].networkActivityIndicatorVisible = NO;
            if (!file) { alert(error ?: @"Could not save this character."); return; }
            [Exported show:folder file:file picture:picture view:self.view
                      note:picture ? @"" : @"The picture could not be downloaded. "];
        });
    });
}

/* sections: Chat, lorebook if any and Save; the texts; then the creator */
- (NSArray *)buttons {
    NSMutableArray *list = [NSMutableArray arrayWithObject:@"Chat"];
    if (str(self.info[@"lorebook_id"]).length) [list addObject:@"Lorebook"];
    [list addObject:@"Save character"];
    if (self.mine) [list addObject:@"Edit character"];
    return list;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.texts.count + 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == (NSInteger)self.texts.count + 1) return str(self.info[@"user__username"]).length ? 1 : 0;
    if (s == 0) return [self buttons].count;
    return 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return nil;
    if (s <= (NSInteger)self.texts.count) return self.texts[s - 1][0];
    return str(self.info[@"user__username"]).length ? @"Creator" : nil;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section && p.section <= (NSInteger)self.texts.count) return textHeight(t, self.texts[p.section - 1][1]);
    return 44;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section == 0) return buttonCell(t, [self buttons][p.row]);
    if (p.section <= (NSInteger)self.texts.count) return textCell(t, self.texts[p.section - 1][1]);
    return buttonCell(t, [@"@" stringByAppendingString:str(self.info[@"user__username"])]);
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    NSString *button = p.section ? nil : [self buttons][p.row];
    if ([button isEqual:@"Lorebook"]) showLorebook(self, str(self.info[@"lorebook_id"]), nil, nil);
    else if ([button isEqual:@"Save character"]) [self save];
    else if ([button isEqual:@"Edit character"]) [self edit];
    else if (p.section == 0) startChat(self, self.characterID, self.name, self.avatar);
    else if (p.section > (NSInteger)self.texts.count) showUser(self, str(self.info[@"user__username"]));
}
@end

static void showCharacter(UIViewController *from, NSString *cid, NSString *name, NSString *avatar,
                          NSDictionary *info) {
    if (!cid.length) return;
    CharacterVC *vc = [[CharacterVC alloc] initWithStyle:UITableViewStyleGrouped];
    vc.characterID = cid;
    vc.name = name;
    vc.avatar = avatar;
    vc.info = info;
    vc.hidesBottomBarWhenPushed = [from.navigationController.topViewController hidesBottomBarWhenPushed];
    [from.navigationController pushViewController:vc animated:YES];
}

/* ---------- Personas ---------- */

/* The account settings hold the default persona and the per-character ones.
   change edits a copy of them; blocking, returns an error or nil. */
static NSString *changeSettings(void (^change)(NSMutableDictionary *settings)) {
    NSString *error = nil, *token = [CAI token];
    NSDictionary *now = [CAI get:@"https://plus.character.ai/chat/user/settings/" token:token error:&error];
    if (!now) return error ?: @"Could not read your settings.";
    NSMutableDictionary *settings = [now mutableCopy];
    change(settings);
    NSDictionary *j = typed([CAI json:@"https://plus.character.ai/chat/user/update_settings/" body:settings
                                token:token error:&error], [NSDictionary class]);
    return [j[@"success"] boolValue] ? nil : (error ?: @"The setting was not saved.");
}

static NSString *personaName(NSDictionary *p) {
    return str(p[@"participant__name"]).length ? str(p[@"participant__name"]) : str(p[@"name"]);
}

/* Create or edit one persona */
@interface PersonaVC : TableVC <UITextFieldDelegate, UIActionSheetDelegate>
@property (nonatomic, copy) NSString *personaID; /* nil = new */
@property (nonatomic, strong) NSDictionary *persona;
@property (nonatomic, strong) UITextField *name;
@property (nonatomic, strong) UITextView *definition;
@property (nonatomic) BOOL isDefault;
@end

@implementation PersonaVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.personaID ? @"Persona" : @"New persona";
    CGFloat w = self.view.bounds.size.width;
    self.name = [[UITextField alloc] initWithFrame:CGRectMake(15, 0, w - 45, 44)];
    self.name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.name.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    self.name.placeholder = @"Name (3 to 20 characters)";
    self.name.delegate = self;
    self.definition = [[UITextView alloc] initWithFrame:CGRectMake(6, 4, w - 32, 142)];
    self.definition.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.definition.font = [UIFont systemFontOfSize:15];
    self.definition.backgroundColor = [UIColor clearColor];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Save"
        style:UIBarButtonItemStyleBordered target:self action:@selector(save)];
    if (!self.personaID) return;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    NSString *url = [@"https://neo.character.ai/character/v1/get_persona/" stringByAppendingString:self.personaID];
    BG(^{
        NSString *error = nil;
        NSDictionary *p = typed([CAI get:url token:[CAI token] error:&error][@"persona"], [NSDictionary class]);
        UI(^{
            if (!p) { alert(error ?: @"Persona not found."); return; }
            self.persona = p;
            self.name.text = personaName(p);
            self.definition.text = str(p[@"definition"]);
            self.navigationItem.rightBarButtonItem.enabled = YES;
            [self.tableView reloadData];
        });
    });
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return NO; }
- (void)scrollViewWillBeginDragging:(UIScrollView *)v { [self.view endEditing:YES]; }

/* create or update; changes = fields to set on the existing persona */
- (void)send:(NSDictionary *)changes {
    NSString *url = @"https://neo.character.ai/character/v1/create_persona";
    NSMutableDictionary *body;
    if (self.personaID) {
        url = @"https://neo.character.ai/character/v1/update_persona";
        body = [self.persona mutableCopy];
        [body addEntriesFromDictionary:changes];
        body[@"external_id"] = self.personaID;
    } else {
        body = [@{@"identifier": [@"id:" stringByAppendingString:[CAI uuid]], @"categories": @[],
            @"visibility": @"PRIVATE", @"copyable": @NO, @"description": @"This is my persona.",
            @"greeting": @"Hello! This is my persona", @"avatar_rel_path": @"", @"avatar_file_name": @"",
            @"img_gen_enabled": @NO, @"base_img_prompt": @"", @"voice_id": @"",
            @"strip_img_prompt_from_msg": @NO} mutableCopy];
        [body addEntriesFromDictionary:changes];
    }
    self.view.userInteractionEnabled = NO;
    BG(^{
        NSString *error = nil;
        NSDictionary *j = typed([CAI json:url body:body token:[CAI token] error:&error], [NSDictionary class]);
        UI(^{
            self.view.userInteractionEnabled = YES;
            if (!j || (j[@"status"] && ![str(j[@"status"]) isEqual:@"OK"])) {
                alert(error ?: (str(j[@"error"]).length ? str(j[@"error"]) : @"Not saved."));
                return;
            }
            [self.navigationController popViewControllerAnimated:YES];
        });
    });
}

- (void)save {
    [self.view endEditing:YES];
    NSString *name = trim(self.name.text), *definition = self.definition.text ?: @"";
    if (name.length < 3 || name.length > 20) { alert(@"The name needs 3 to 20 characters."); return; }
    if (definition.length > 750) { alert(@"The description is limited to 750 characters."); return; }
    [self send:@{@"name": name, @"title": name, @"participant__name": name, @"definition": definition}];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.personaID ? 3 : 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 2 ? (self.persona ? 2 : 0) : 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"Name" : (s == 1 ? @"Who you are in chats" : nil);
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p { return p.section == 1 ? 150 : 44; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section == 2)
        return buttonCell(t, p.row ? @"Delete persona"
                                   : (self.isDefault ? @"Stop using as default" : @"Use as default"));
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    [cell.contentView addSubview:p.section ? (UIView *)self.definition : (UIView *)self.name];
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    if (p.section != 2) return;
    [self.view endEditing:YES];
    if (p.row) {
        [[[UIActionSheet alloc] initWithTitle:@"Delete this persona?" delegate:self cancelButtonTitle:@"Cancel"
            destructiveButtonTitle:@"Delete" otherButtonTitles:nil] showInView:self.view.window];
        return;
    }
    NSString *value = self.isDefault ? @"" : self.personaID;
    BG(^{
        NSString *error = changeSettings(^(NSMutableDictionary *s) { s[@"default_persona_id"] = value; });
        UI(^{
            if (error) { alert(error); return; }
            self.isDefault = !self.isDefault;
            [self.tableView reloadData];
        });
    });
}
- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.destructiveButtonIndex) [self send:@{@"archived": @YES}];
}
@end

/* All your personas. With characterID: pick the one used with that character. */
@interface PersonasVC : TableVC
@property (nonatomic, copy) NSString *characterID, *current;
@property (nonatomic, strong) NSArray *personas;
@end

@implementation PersonasVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Personas";
    if (!self.characterID)
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self load]; }
- (void)load {
    NSString *cid = self.characterID;
    BG(^{
        NSString *error = nil, *token = [CAI token];
        NSDictionary *j = [CAI get:@"https://neo.character.ai/character/v1/get_user_personas?force_refresh=1"
                             token:token error:&error];
        NSArray *list = typed(j[@"personas"], [NSArray class]);
        NSDictionary *settings = [CAI get:@"https://plus.character.ai/chat/user/settings/" token:token error:&error];
        NSString *current = cid ? str(typed(settings[@"personaOverrides"], [NSDictionary class])[cid])
                                : str(settings[@"default_persona_id"]);
        UI(^{
            if (!list) { alert(error ?: @"Could not load your personas."); return; }
            self.personas = list;
            self.current = current;
            [self.tableView reloadData];
        });
    });
}
- (void)add {
    [self.navigationController pushViewController:[[PersonaVC alloc] initWithStyle:UITableViewStyleGrouped]
                                         animated:YES];
}
- (NSInteger)extra { return self.characterID ? 1 : 0; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return self.personas ? self.personas.count + [self extra] : 0;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (!self.personas) return nil;
    if (self.characterID) return @"Used in your chats with this character. Create personas in the Me tab.";
    return self.personas.count ? @"The checked persona is the default." : @"No persona yet. Tap + to create one.";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"p"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"p"];
    NSDictionary *persona = p.row >= [self extra] ? self.personas[p.row - [self extra]] : nil;
    show(cell.textLabel, persona ? personaName(persona) : @"Use my default persona");
    BOOL checked = persona ? [str(persona[@"external_id"]) isEqual:self.current] : !self.current.length;
    cell.accessoryType = checked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    NSDictionary *persona = p.row >= [self extra] ? self.personas[p.row - [self extra]] : nil;
    NSString *pid = str(persona[@"external_id"]), *cid = self.characterID;
    if (!cid) {
        PersonaVC *vc = [[PersonaVC alloc] initWithStyle:UITableViewStyleGrouped];
        vc.personaID = pid;
        vc.isDefault = [pid isEqual:self.current];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    BG(^{
        NSString *error = changeSettings(^(NSMutableDictionary *s) {
            NSMutableDictionary *o = [NSMutableDictionary dictionary];
            [o addEntriesFromDictionary:typed(s[@"personaOverrides"], [NSDictionary class])];
            if (pid.length) o[cid] = pid; else [o removeObjectForKey:cid];
            s[@"personaOverrides"] = o;
        });
        UI(^{
            if (error) { alert(error); return; }
            self.current = pid;
            [self.tableView reloadData];
        });
    });
}
@end

/* ---------- Lorebooks ---------- */

/* Sets (or with "" removes) the lorebook of one chat */
static void setChatLorebook(NSString *chat, NSString *lorebook) {
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/chat/%@/lorebook", chat];
    BG(^{
        NSString *error = nil;
        id ok = [CAI send:@"PATCH" url:url body:@{@"lorebook_id": lorebook} token:[CAI token] error:&error];
        UI(^{ alert(ok ? (lorebook.length ? @"Lorebook set for this chat." : @"Lorebook removed from this chat.")
                       : error); });
    });
}

static void showLorebooks(UIViewController *from, NSString *chat);

/* One lorebook and its entries */
@interface LorebookVC : TableVC
@property (nonatomic, copy) NSString *lorebookID, *chatID;
@property (nonatomic, strong) NSDictionary *book;
@end

@implementation LorebookVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lorebook";
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/lorebooks/%@/", self.lorebookID];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:url token:[CAI token] error:&error];
        NSDictionary *book = typed(j[@"lorebook"], [NSDictionary class]) ?: j;
        UI(^{
            if (!book) {
                if (!self.book) alert(error ?: @"This lorebook cannot be read.");
                return;
            }
            self.book = book;
            [self.tableView reloadData];
        });
    });
}
- (NSArray *)entries { return typed(self.book[@"lores"], [NSArray class]); }
- (NSString *)entry:(NSInteger)row {
    NSDictionary *lore = typed([self entries][row], [NSDictionary class]);
    NSMutableArray *words = [NSMutableArray array];
    for (id word in typed(lore[@"keywords"], [NSArray class]))
        if (typed(word, [NSString class])) [words addObject:word];
    NSString *text = str(lore[@"description"]);
    if (words.count) text = [text stringByAppendingFormat:@"\n\nKeywords: %@", [words componentsJoinedByString:@", "]];
    return [NSString stringWithFormat:@"%@\n%@", str(lore[@"name"]), text];
}
- (NSString *)about {
    return [NSString stringWithFormat:@"%@\n%@", str(self.book[@"name"]), str(self.book[@"description"])];
}
/* sections: description, "use" button, entries */
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.book ? 3 : 0; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 1 : (s == 1 ? (self.chatID ? 2 : 0) : [self entries].count);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 2 && [self entries].count ? @"Entries" : nil;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section == 1) return 44;
    return textHeight(t, p.section ? [self entry:p.row] : [self about]);
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section == 1) return buttonCell(t, p.row ? @"Other lorebooks" : @"Use in this chat");
    return textCell(t, p.section ? [self entry:p.row] : [self about]);
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    if (p.section != 1) return;
    if (!p.row) { setChatLorebook(self.chatID, self.lorebookID); return; }
    showLorebooks(self, self.chatID);
}
@end

static void showLorebook(UIViewController *from, NSString *lorebook, NSString *chat, NSDictionary *info) {
    if (!lorebook.length) return;
    LorebookVC *vc = [[LorebookVC alloc] initWithStyle:UITableViewStyleGrouped];
    vc.lorebookID = lorebook;
    vc.chatID = chat;
    vc.book = info;
    [from.navigationController pushViewController:vc animated:YES];
}

/* Your lorebooks and a search of the public ones */
@interface LorebooksVC : TableVC <UISearchBarDelegate>
@property (nonatomic, copy) NSString *chatID;
@property (nonatomic, strong) NSArray *mine, *found;
@property (nonatomic) NSInteger search;
@end

@implementation LorebooksVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lorebooks";
    UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    bar.placeholder = @"Search public lorebooks";
    bar.tintColor = [UIColor colorWithRed:0.55 green:0.62 blue:0.71 alpha:1];
    bar.backgroundImage = [Skin barImage];
    bar.delegate = self;
    self.tableView.tableHeaderView = bar;
    if (self.chatID)
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"None"
            style:UIBarButtonItemStyleBordered target:self action:@selector(none)];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:@"https://neo.character.ai/lorebooks/" token:[CAI token] error:&error];
        UI(^{
            if (!j) { alert(error); return; }
            self.mine = typed(j[@"lorebooks"], [NSArray class]);
            [self.tableView reloadData];
        });
    });
}
- (void)none { setChatLorebook(self.chatID, @""); }
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    NSString *query = trim(bar.text);
    if (!query.length) return;
    [bar resignFirstResponder];
    NSInteger number = ++self.search;
    NSString *url = [NSString stringWithFormat:
        @"https://neo.character.ai/search/v1/lorebook?limit=20&attachable_only=true&query=%@", escape(query)];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:url token:[CAI token] error:&error];
        UI(^{
            if (number != self.search) return;
            if (!j) { alert(error); return; }
            self.found = typed(j[@"lorebooks"], [NSArray class]) ?: @[];
            [self.tableView reloadData];
        });
    });
}
- (NSArray *)list:(NSInteger)section { return section ? self.mine : self.found; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [self list:s].count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (s) return self.mine.count ? @"My lorebooks" : nil;
    return self.found ? (self.found.count ? @"Results" : @"No results") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"l"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"l"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    NSDictionary *book = typed([self list:p.section][p.row], [NSDictionary class]);
    show(cell.textLabel, str(book[@"name"]));
    cell.detailTextLabel.text = str(book[@"description"]);
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    NSDictionary *book = typed([self list:p.section][p.row], [NSDictionary class]);
    showLorebook(self, str(book[@"lorebook_id"]), self.chatID, book);
}
@end

static void showLorebooks(UIViewController *from, NSString *chat) {
    LorebooksVC *vc = [[LorebooksVC alloc] initWithStyle:UITableViewStylePlain];
    vc.chatID = chat;
    [from.navigationController pushViewController:vc animated:YES];
}

/* ---------- Chat options ---------- */

/* Every past conversation with one character */
@interface HistoryVC : TableVC
@property (nonatomic, copy) NSString *characterID, *name, *avatar;
@property (nonatomic, strong) NSArray *chats;
@end

@implementation HistoryVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"History";
    self.tableView.rowHeight = 60;
    NSString *url = [@"https://neo.character.ai/chats/?num_preview_turns=2&character_ids="
                     stringByAppendingString:self.characterID];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:url token:[CAI token] error:&error];
        UI(^{
            if (!j) { alert(error); return; }
            self.chats = typed(j[@"chats"], [NSArray class]);
            [self.tableView reloadData];
        });
    });
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.chats.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    NSDictionary *chat = self.chats[p.row];
    NSString *title = str(chat[@"name"]);
    if (!title.length) {
        title = str(chat[@"create_time"]);
        if (title.length >= 16)
            title = [[title substringToIndex:16] stringByReplacingOccurrencesOfString:@"T" withString:@" "];
    }
    NSDictionary *last = [typed(chat[@"preview_turns"], [NSArray class]) firstObject];
    return personCell(t, title.length ? title : @"Chat", plain(str(candidate(last)[@"raw_content"])), self.avatar);
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    openChat(self, str(self.chats[p.row][@"chat_id"]), self.characterID, self.name, self.avatar);
}
@end

/* Which model answers in this chat */
@interface ModelVC : TableVC
@property (nonatomic, copy) NSString *chatID, *current;
@property (nonatomic, strong) NSArray *models;
@end

@implementation ModelVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chat model";
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/chat/%@/", self.chatID];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:@"https://neo.character.ai/get-available-models" token:[CAI token] error:&error];
        NSString *ignored = nil;
        NSDictionary *chat = typed([CAI get:url token:[CAI token] error:&ignored][@"chat"], [NSDictionary class]);
        NSMutableArray *models = [NSMutableArray array];
        for (id model in typed(j[@"available_models"], [NSArray class]))
            if (typed(model, [NSString class])) [models addObject:model];
        UI(^{
            if (!models.count) { alert(error ?: @"No model to choose from."); return; }
            self.models = models;
            self.current = str(chat[@"preferred_model_type"]);
            [self.tableView reloadData];
        });
    });
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.models.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"m"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"m"];
    NSString *model = self.models[p.row];
    cell.textLabel.text = [[[model stringByReplacingOccurrencesOfString:@"MODEL_TYPE_" withString:@""]
        stringByReplacingOccurrencesOfString:@"_" withString:@" "] capitalizedString];
    cell.accessoryType = [model isEqual:self.current] ? UITableViewCellAccessoryCheckmark
                                                      : UITableViewCellAccessoryNone;
    return cell;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return self.models.count ? @"Some models may require c.ai+." : nil;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    NSString *model = self.models[p.row];
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/chat/%@/preferred-model-type", self.chatID];
    BG(^{
        NSString *error = nil;
        id ok = [CAI send:@"PATCH" url:url body:@{@"preferred_model_type": model} token:[CAI token] error:&error];
        UI(^{
            if (!ok) { alert(error); return; }
            self.current = model;
            [self.tableView reloadData];
        });
    });
}
@end

/* ---------- Conversation ---------- */
/* Full screen editor for one message */
@interface EditVC : UIViewController
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) void (^save)(NSString *text);
@property (nonatomic, strong) UITextView *box;
@end

@implementation EditVC
- (void)viewDidLoad {
    [super viewDidLoad];
    flatLayout(self);
    self.title = @"Edit message";
    self.view.backgroundColor = [Skin ground];
    CGRect b = self.view.bounds;
    /* the top half stays above the keyboard */
    self.box = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - 216)];
    self.box.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.box.font = [UIFont systemFontOfSize:15];
    self.box.text = self.text;
    self.box.backgroundColor = [Skin ground];
    self.box.textColor = [Skin ink];
    if ([Skin dark]) self.box.keyboardAppearance = UIKeyboardAppearanceAlert;
    [self.view addSubview:self.box];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Save"
        style:UIBarButtonItemStyleDone target:self action:@selector(done)];
}
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; [self.box becomeFirstResponder]; }
- (void)done {
    NSString *text = trim(self.box.text);
    if (!text.length) { alert(@"The message cannot be empty."); return; }
    [self.box resignFirstResponder];
    self.save(text);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface ChatVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate,
    UIActionSheetDelegate, UIAlertViewDelegate>
@property (nonatomic, copy) NSString *chatID, *characterID, *avatar;
@property (nonatomic, strong) UIImage *face;
@property (nonatomic, strong) NSMutableArray *messages; /* see applyTurn */
@property (nonatomic, copy) NSString *older; /* token of the previous page */
@property (nonatomic, strong) NSMutableDictionary *target; /* message being acted on */
@property (nonatomic, strong) UILabel *top;
@property (nonatomic) BOOL fetching;
@property (nonatomic) NSInteger generation;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UITextView *field;
@property (nonatomic, strong) UILabel *hint;
@property (nonatomic, copy) NSString *lorebook; /* of the chat or else of the character */
@property (nonatomic) CGFloat keyboardTop; /* 0 = keyboard hidden */
@property (nonatomic, strong) UIButton *button;
@property (nonatomic) BOOL shown;
@end

@implementation ChatVC
- (void)viewDidLoad {
    [super viewDidLoad];
    flatLayout(self);
    self.view.backgroundColor = [Skin ground];
    CGSize s = self.view.bounds.size;
    self.messages = [NSMutableArray array];
    self.table = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, s.width, s.height - 44)];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.table.backgroundView = nil;
    self.table.backgroundColor = [Skin paper];
    self.bar = [[UIView alloc] initWithFrame:CGRectMake(0, s.height - 44, s.width, 44)];
    self.bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    /* stretched, not tiled: a tiled picture repeats when the bar grows */
    UIImageView *back = [[UIImageView alloc] initWithFrame:self.bar.bounds];
    back.image = [[Skin barImage] resizableImageWithCapInsets:UIEdgeInsetsMake(1, 0, 1, 0)
                                                 resizingMode:UIImageResizingModeStretch];
    back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.bar addSubview:back];
    /* Return adds a line; only the button sends */
    self.field = [[UITextView alloc] initWithFrame:CGRectMake(6, 5, s.width - 82, 34)];
    self.field.font = [UIFont systemFontOfSize:15];
    self.field.layer.cornerRadius = 8;
    self.field.layer.borderWidth = 1;
    self.field.layer.borderColor = [UIColor colorWithWhite:0.55 alpha:1].CGColor;
    self.field.delegate = self;
    self.field.backgroundColor = [Skin card];
    self.field.textColor = [Skin ink];
    if ([Skin dark]) self.field.keyboardAppearance = UIKeyboardAppearanceAlert;
    self.hint = [[UILabel alloc] initWithFrame:CGRectMake(15, 5, 150, 34)];
    self.hint.text = @"Message";
    self.hint.font = self.field.font;
    self.hint.textColor = [UIColor lightGrayColor];
    self.hint.backgroundColor = [UIColor clearColor];
    self.button = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.button setBackgroundImage:[Skin buttonImage:NO] forState:UIControlStateNormal];
    [self.button setBackgroundImage:[Skin buttonImage:YES] forState:UIControlStateHighlighted];
    self.button.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    self.button.frame = CGRectMake(s.width - 72, 6, 66, 32);
    self.button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [self.button setTitle:@"Send" forState:UIControlStateNormal];
    [self.button addTarget:self action:@selector(send) forControlEvents:UIControlEventTouchUpInside];
    [self.bar addSubview:self.field];
    [self.bar addSubview:self.button];
    [self.bar addSubview:self.hint];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Options"
        style:UIBarButtonItemStyleBordered target:self action:@selector(menu)];
    [self.table addGestureRecognizer:[[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(hold:)]];
    [self.view addSubview:self.table];
    [self.view addSubview:self.bar];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboard:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
    __weak ChatVC *weakSelf = self;
    [Skin avatar:self.avatar done:^(UIImage *image) {
        weakSelf.face = image;
        [weakSelf.table reloadData];
    }];
    NSArray *saved = typed(savedJSON(self.chatID), [NSArray class]);
    for (id m in saved)
        if (typed(m, [NSDictionary class])) [self.messages addObject:[m mutableCopy]];
    [self.table reloadData];
    [self load];
    BG(^{ [CAI warm]; });
    [self findLorebook];
}

/* the last messages, for an instant display next time */
- (void)keep {
    NSMutableArray *list = [NSMutableArray array];
    for (NSDictionary *m in self.messages) {
        if (!m[@"turn"]) continue;
        NSMutableDictionary *plainOne = [m mutableCopy];
        [plainOne removeObjectsForKeys:@[@"rich", @"size", @"width"]];
        [list addObject:plainOne];
    }
    if (list.count > 30) [list removeObjectsInRange:NSMakeRange(0, list.count - 30)];
    saveJSON(self.chatID, list);
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.shown) [self scrollDown];
    self.shown = YES;
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.button.enabled) [self keep]; /* not in the middle of a reply */
}

- (void)findLorebook {
    NSString *chat = self.chatID, *cid = self.characterID ?: @"";
    BG(^{
        NSString *error = nil, *token = [CAI token];
        NSDictionary *j = [CAI get:[NSString stringWithFormat:@"https://neo.character.ai/chat/%@/", chat]
                             token:token error:&error];
        NSString *found = str(typed(j[@"chat"], [NSDictionary class])[@"lorebook_id"]);
        if (!found.length) {
            j = typed([CAI json:@"https://neo.character.ai/character/v1/get_character_info"
                           body:@{@"external_id": cid} token:token error:&error], [NSDictionary class]);
            found = str(typed(j[@"character"], [NSDictionary class])[@"lorebook_id"]);
        }
        UI(^{ self.lorebook = found; });
    });
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)keyboard:(NSNotification *)n {
    if (!self.view.window) return;
    CGRect k = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    self.keyboardTop = CGRectGetMinY(k) < self.view.bounds.size.height ? CGRectGetMinY(k) : 0;
    [self layoutBar];
    [self scrollDown];
}

/* The input grows with its lines, up to about five */
- (void)layoutBar {
    CGFloat w = self.view.bounds.size.width, bottom = self.view.bounds.size.height;
    if (self.keyboardTop > 0) bottom = MIN(self.keyboardTop, bottom);
    BOOL modern = [[[UIDevice currentDevice] systemVersion] floatValue] >= 7;
    CGFloat lines = modern ? [self.field sizeThatFits:CGSizeMake(w - 82, 10000)].height
                           : self.field.contentSize.height;
    CGFloat h = MAX(34, MIN(ceilf(lines), 108));
    self.bar.frame = CGRectMake(0, bottom - h - 10, w, h + 10);
    self.table.frame = CGRectMake(0, 0, w, bottom - h - 10);
    self.field.frame = CGRectMake(6, 5, w - 82, h);
    self.button.frame = CGRectMake(w - 72, h + 10 - 38, 66, 32);
    self.hint.hidden = self.field.text.length > 0;
    /* when everything fits, do not leave the text scrolled away */
    if (lines <= h) self.field.contentOffset = CGPointZero;
    [self.button setTitle:trim(self.field.text).length ? @"Send" : @"Continue" forState:UIControlStateNormal];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutBar];
}

- (void)textViewDidChange:(UITextView *)v {
    [self layoutBar];
    if (v.contentSize.height > v.bounds.size.height) [v scrollRangeToVisible:v.selectedRange];
    [self scrollDown];
}

/* Dragging the conversation hides the keyboard */
- (void)scrollViewWillBeginDragging:(UIScrollView *)v {
    if (v == self.table) [self.field resignFirstResponder];
}

- (void)scrollDown {
    if (!self.messages.count) return;
    [self.table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:self.messages.count - 1 inSection:0]
                      atScrollPosition:UITableViewScrollPositionBottom animated:NO];
}

- (void)refresh { [self.table reloadData]; [self scrollDown]; }

- (void)busy:(BOOL)busy {
    self.button.enabled = !busy;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = busy;
}

/* One page of turns, oldest first. Blocking. */
static NSMutableArray *page(NSString *chat, NSString *token, NSString **next, NSString **error) {
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/turns/%@/", chat];
    if (token.length) url = [url stringByAppendingFormat:@"?next_token=%@", escape(token)];
    NSDictionary *j = [CAI get:url token:[CAI token] error:error];
    if (!j) return nil;
    NSMutableArray *list = [NSMutableArray array];
    for (id turn in typed(j[@"turns"], [NSArray class])) {
        if (!typed(turn, [NSDictionary class])) continue;
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        applyTurn(m, turn);
        [list insertObject:m atIndex:0]; /* the API returns the newest turns first */
    }
    *next = list.count ? str(typed(j[@"meta"], [NSDictionary class])[@"next_token"]) : @"";
    return list;
}

/* The strip above the oldest message while there is more to fetch */
- (void)updateTop {
    if (!self.older.length) { self.table.tableHeaderView = nil; return; }
    if (!self.top) {
        self.top = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 30)];
        self.top.textAlignment = NSTextAlignmentCenter;
        self.top.font = [UIFont systemFontOfSize:12];
        self.top.textColor = [Skin dark] ? [Skin faded] : [UIColor darkGrayColor];
        self.top.backgroundColor = [UIColor clearColor];
    }
    self.top.text = self.fetching ? @"Loading older messages\u2026" : @"Scroll up for older messages";
    self.table.tableHeaderView = self.top;
}

- (void)load {
    [self busy:YES];
    NSString *chat = self.chatID;
    NSInteger generation = ++self.generation;
    self.fetching = NO;
    BG(^{
        NSString *error = nil, *next = nil;
        NSMutableArray *list = page(chat, nil, &next, &error);
        UI(^{
            [self busy:NO];
            if (generation != self.generation) return;
            if (!list) { alert(error); return; }
            self.messages = list;
            self.older = next;
            [self updateTop];
            [self refresh];
            [self keep];
        });
    });
}

- (void)loadOlder {
    if (self.fetching || !self.older.length) return;
    self.fetching = YES;
    [self updateTop];
    NSString *chat = self.chatID, *token = self.older;
    NSInteger generation = self.generation;
    BG(^{
        NSString *error = nil, *next = nil;
        NSMutableArray *list = page(chat, token, &next, &error);
        UI(^{
            if (generation != self.generation) return;
            self.fetching = NO;
            if (!list) { [self updateTop]; alert(error); return; }
            /* keep the message being read where it is */
            CGFloat before = self.table.contentSize.height, offset = self.table.contentOffset.y;
            [list addObjectsFromArray:self.messages];
            self.messages = list;
            self.older = [next isEqual:token] ? @"" : next;
            [self updateTop];
            [self.table reloadData];
            [self.table layoutIfNeeded];
            self.table.contentOffset = CGPointMake(0, MAX(0, offset + self.table.contentSize.height - before));
        });
    });
}

- (void)scrollViewDidScroll:(UIScrollView *)v {
    /* only when a finger did it, not when the app scrolls */
    if (v == self.table && v.contentOffset.y < 40 && (v.dragging || v.decelerating)) [self loadOlder];
}

/* With nothing typed, the character goes on by itself */
- (void)send {
    NSString *text = trim(self.field.text);
    if (!self.button.enabled) return;
    self.field.text = @"";
    [self layoutBar];
    [self busy:YES];
    NSString *cand = [CAI uuid], *turnID = [CAI uuid];
    if (text.length)
        [self.messages addObject:[@{@"me": @YES, @"text": text, @"turn": turnID, @"cand": cand,
            @"cands": [NSMutableArray arrayWithObject:@{@"id": cand, @"text": text}]} mutableCopy]];
    NSMutableDictionary *answer = [@{@"me": @NO, @"text": @"…"} mutableCopy];
    [self.messages addObject:answer];
    [self refresh];

    NSMutableDictionary *notes = [NSMutableDictionary dictionary];
    for (NSString *k in [@"bad_memory boring ends_chat_early funny helpful inaccurate interesting long "
                         @"not_bad_memory not_boring not_ends_chat_early not_funny not_helpful "
                         @"not_inaccurate not_interesting not_long not_out_of_character not_repetitive "
                         @"not_short out_of_character repetitive short" componentsSeparatedByString:@" "])
        notes[k] = @0;
    NSDictionary *command = !text.length ? @{
        @"command": @"generate_turn", @"origin_id": @"web-next", @"request_id": [CAI uuid],
        @"payload": @{@"chat_type": @"TYPE_ONE_ON_ONE", @"chat_id": self.chatID,
                      @"character_id": self.characterID}} : @{
        @"command": @"create_and_generate_turn", @"origin_id": @"web-next", @"request_id": [CAI uuid],
        @"payload": @{
            @"character_id": self.characterID, @"num_candidates": @1, @"previous_annotations": notes,
            @"selected_language": @"", @"tts_enabled": @NO, @"user_name": @"",
            @"turn": @{
                @"author": @{@"author_id": [CAI accountID], @"is_human": @YES, @"name": @""},
                @"candidates": @[@{@"candidate_id": cand, @"raw_content": text}],
                @"primary_candidate_id": cand,
                @"turn_key": @{@"chat_id": self.chatID, @"turn_id": turnID}}}};
    BG(^{
        NSString *error = nil;
        BOOL ok = [CAI command:command error:&error handler:^BOOL(NSDictionary *reply) {
            NSString *name = reply[@"command"];
            if (![name isEqual:@"add_turn"] && ![name isEqual:@"update_turn"]) return NO;
            NSDictionary *turn = typed(reply[@"turn"], [NSDictionary class]);
            NSDictionary *author = typed(turn[@"author"], [NSDictionary class]);
            if (!turn || [author[@"is_human"] boolValue]) return NO;
            UI(^{ applyTurn(answer, turn); [self refresh]; });
            return [candidate(turn)[@"is_final"] boolValue];
        }];
        UI(^{
            [self busy:NO];
            if (ok) countSent(self.characterID, self.title, self.avatar, text);
            if (!ok) {
                if (!self.field.text.length) self.field.text = text;
                [self layoutBar];
                alert(error);
                [self load];
            }
        });
    });
}

/* Parsing and measuring are slow on a 4s: done once per message */
- (NSAttributedString *)text:(NSInteger)row {
    NSMutableDictionary *m = self.messages[row];
    if (!m[@"rich"]) m[@"rich"] = rich(str(m[@"text"]), 15, [Skin ink]);
    return m[@"rich"];
}
- (CGSize)textSize:(NSInteger)row width:(CGFloat)width {
    NSMutableDictionary *m = self.messages[row];
    if (m[@"size"] && [m[@"width"] floatValue] == width) return [m[@"size"] CGSizeValue];
    CGSize size = [[self text:row] boundingRectWithSize:CGSizeMake(width - 126, 100000)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading context:nil].size;
    size = CGSizeMake(MAX(ceilf(size.width) + 1, 20), MAX(ceilf(size.height) + 1, 18));
    m[@"size"] = [NSValue valueWithCGSize:size];
    m[@"width"] = @(width);
    return size;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.messages.count; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
    return MAX([self textSize:p.row width:t.bounds.size.width].height + 24, 44);
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"m"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"m"];
        cell.backgroundColor = [UIColor clearColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UIImageView *b = [[UIImageView alloc] init], *f = [[UIImageView alloc] init];
        UILabel *l = [[UILabel alloc] init];
        b.tag = 1;
        l.tag = 2;
        f.tag = 3;
        l.numberOfLines = 0;
        l.backgroundColor = [UIColor clearColor];
        [cell.contentView addSubview:b];
        [cell.contentView addSubview:l];
        [cell.contentView addSubview:f];
    }
    UIImageView *bubble = (UIImageView *)[cell.contentView viewWithTag:1];
    UILabel *label = (UILabel *)[cell.contentView viewWithTag:2];
    UIImageView *face = (UIImageView *)[cell.contentView viewWithTag:3];
    BOOL me = [self.messages[p.row][@"me"] boolValue];
    CGFloat width = t.bounds.size.width;
    CGSize size = [self textSize:p.row width:width];
    CGFloat w = size.width + 32, x = me ? width - w - 6 : 44;
    bubble.image = [Skin bubble:me];
    bubble.frame = CGRectMake(x, 5, w, size.height + 16);
    label.frame = CGRectMake(x + (me ? 12 : 18), 12, size.width, size.height);
    label.attributedText = [self text:p.row];
    face.hidden = me;
    face.image = self.face ?: [Skin avatarPlaceholder];
    face.frame = CGRectMake(5, MAX(size.height + 24, 44) - 39, 36, 36);
    return cell;
}
/* ---- Actions on one message ---- */
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [self.field resignFirstResponder];
}

/* Holding a message opens its menu */
- (void)hold:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *p = [self.table indexPathForRowAtPoint:[press locationInView:self.table]];
    if (!p) return;
    [self.field resignFirstResponder];
    NSMutableDictionary *m = self.messages[p.row];
    self.target = m;
    NSArray *cands = m[@"cands"];
    BOOL free = self.button.enabled && m[@"turn"] != nil;
    BOOL reply = free && ![m[@"me"] boolValue] && m == [self.messages lastObject]
        && (p.row > 0 || self.older.length); /* the greeting cannot be redone */
    NSString *title = nil;
    UIActionSheet *sheet = [[UIActionSheet alloc] init];
    sheet.delegate = self;
    sheet.tag = 1;
    [sheet addButtonWithTitle:@"Copy"];
    if (reply) [sheet addButtonWithTitle:@"Regenerate"];
    if (free && m == [self.messages lastObject] && cands.count > 1) {
        NSUInteger i = [self versionOf:m];
        title = [NSString stringWithFormat:@"Version %lu of %lu", (unsigned long)i + 1, (unsigned long)cands.count];
        if (i > 0) [sheet addButtonWithTitle:@"Previous version"];
        if (i + 1 < cands.count) [sheet addButtonWithTitle:@"Next version"];
    }
    if (free && m != [self.messages lastObject]) [sheet addButtonWithTitle:@"Rewind to here"];
    if (free && m[@"cand"]) [sheet addButtonWithTitle:@"Edit"];
    if (free) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:@"Delete"];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Cancel"];
    sheet.title = title;
    [sheet showInView:self.view];
}

- (NSUInteger)versionOf:(NSDictionary *)m {
    NSArray *cands = m[@"cands"];
    for (NSUInteger i = 0; i < cands.count; i++)
        if ([cands[i][@"id"] isEqual:m[@"cand"]]) return i;
    return 0;
}

/* Runs a command; on failure shows why and reloads what the server has */
- (void)run:(NSDictionary *)command handler:(BOOL (^)(NSDictionary *))handler {
    [self busy:YES];
    BG(^{
        NSString *error = nil;
        BOOL ok = [CAI command:command error:&error handler:handler];
        UI(^{
            [self busy:NO];
            if (!ok) { alert(error); [self load]; }
        });
    });
}

- (NSDictionary *)keyOf:(NSDictionary *)m { return @{@"chat_id": self.chatID, @"turn_id": m[@"turn"]}; }

- (void)regenerate:(NSMutableDictionary *)m {
    NSMutableDictionary *notes = [NSMutableDictionary dictionary];
    for (NSString *k in [@"bad_memory boring ends_chat_early funny helpful inaccurate interesting long "
                         @"not_bad_memory not_boring not_ends_chat_early not_funny not_helpful "
                         @"not_inaccurate not_interesting not_long not_out_of_character not_repetitive "
                         @"not_short out_of_character repetitive short" componentsSeparatedByString:@" "])
        notes[k] = @0;
    setText(m, @"\u2026");
    [self refresh];
    count1(@"regenerated", 1);
    [self run:@{@"command": @"generate_turn_candidate", @"origin_id": @"web-next", @"request_id": [CAI uuid],
        @"payload": @{@"character_id": self.characterID, @"previous_annotations": notes,
            @"selected_language": @"", @"tts_enabled": @NO, @"user_name": @"", @"turn_key": [self keyOf:m]}}
      handler:^BOOL(NSDictionary *answer) {
        NSString *name = answer[@"command"];
        if (![name isEqual:@"add_turn"] && ![name isEqual:@"update_turn"]) return NO;
        NSDictionary *turn = typed(answer[@"turn"], [NSDictionary class]);
        if (!turn) return NO;
        /* the new version is the one still being written or just finished */
        NSDictionary *fresh = [typed(turn[@"candidates"], [NSArray class]) lastObject];
        NSMutableDictionary *seen = [turn mutableCopy];
        if (str(fresh[@"candidate_id"]).length) seen[@"primary_candidate_id"] = fresh[@"candidate_id"];
        UI(^{ applyTurn(m, seen); [self refresh]; });
        return [fresh[@"is_final"] boolValue];
    }];
}

- (void)showVersion:(NSInteger)step of:(NSMutableDictionary *)m {
    NSArray *cands = m[@"cands"];
    NSInteger i = (NSInteger)[self versionOf:m] + step;
    if (i < 0 || i >= (NSInteger)cands.count) return;
    m[@"cand"] = cands[i][@"id"];
    setText(m, cands[i][@"text"]);
    [self refresh];
    /* tell the server, so the chat goes on from this one */
    [self run:@{@"command": @"update_primary_candidate", @"origin_id": @"web-next",
                @"payload": @{@"candidate_id": m[@"cand"], @"turn_key": [self keyOf:m]}}
      handler:^BOOL(NSDictionary *answer) { return [answer[@"command"] isEqual:@"ok"]; }];
}

- (void)edit:(NSMutableDictionary *)m {
    EditVC *editor = [[EditVC alloc] init];
    editor.text = m[@"text"];
    __weak ChatVC *me = self;
    editor.save = ^(NSString *text) {
        NSDictionary *command = @{@"command": @"edit_turn_candidate", @"origin_id": @"web-next",
            @"request_id": [CAI uuid], @"payload": @{@"turn_key": [me keyOf:m],
                @"current_candidate_id": m[@"cand"], @"new_candidate_raw_content": text}};
        setText(m, text);
        [me.table reloadData];
        [me run:command handler:^BOOL(NSDictionary *answer) {
            if (![answer[@"command"] isEqual:@"update_turn"]) return NO;
            NSDictionary *turn = typed(answer[@"turn"], [NSDictionary class]);
            if (turn) UI(^{ applyTurn(m, turn); [me.table reloadData]; });
            return YES;
        }];
    };
    [self.navigationController pushViewController:editor animated:YES];
}

/* The messages that come after m */
- (NSArray *)after:(NSDictionary *)m {
    NSUInteger i = [self.messages indexOfObjectIdenticalTo:m];
    if (i == NSNotFound) return @[];
    return [self.messages subarrayWithRange:NSMakeRange(i + 1, self.messages.count - i - 1)];
}

- (void)removeMessages:(NSArray *)list {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *m in list)
        if (m[@"turn"]) [ids addObject:m[@"turn"]];
    if (!ids.count) return;
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/turns/%@/remove", self.chatID];
    [self busy:YES];
    BG(^{
        NSString *error = nil;
        id ok = [CAI json:url body:@{@"turn_ids": ids} token:[CAI token] error:&error];
        UI(^{
            [self busy:NO];
            if (!ok) { alert(error); [self load]; return; }
            for (id m in list) [self.messages removeObjectIdenticalTo:m];
            [self refresh];
        });
    });
}

- (void)messageChoice:(NSString *)choice {
    NSMutableDictionary *m = self.target;
    if (!m) return;
    if ([choice isEqual:@"Copy"]) { [UIPasteboard generalPasteboard].string = m[@"text"]; return; }
    if (!self.button.enabled) return;
    if ([choice isEqual:@"Regenerate"]) [self regenerate:m];
    else if ([choice isEqual:@"Previous version"]) [self showVersion:-1 of:m];
    else if ([choice isEqual:@"Next version"]) [self showVersion:1 of:m];
    else if ([choice isEqual:@"Edit"]) [self edit:m];
    else if ([choice isEqual:@"Rewind to here"]) {
        NSUInteger n = [self after:m].count;
        if (!n) return;
        UIActionSheet *sure = [[UIActionSheet alloc]
            initWithTitle:[NSString stringWithFormat:@"Delete the %lu message%@ after this one? This cannot be undone.",
                           (unsigned long)n, n > 1 ? @"s" : @""]
            delegate:self cancelButtonTitle:@"Cancel" destructiveButtonTitle:@"Rewind" otherButtonTitles:nil];
        sure.tag = 3;
        dispatch_async(dispatch_get_main_queue(), ^{ [sure showInView:self.view]; });
    }
    else if ([choice isEqual:@"Delete"]) {
        UIActionSheet *sure = [[UIActionSheet alloc] initWithTitle:@"Delete this message?" delegate:self
            cancelButtonTitle:@"Cancel" destructiveButtonTitle:@"Delete message" otherButtonTitles:nil];
        sure.tag = 2;
        /* the first sheet must be gone before the next one shows */
        dispatch_async(dispatch_get_main_queue(), ^{ [sure showInView:self.view]; });
    }
}

/* The whole conversation, oldest first, in a text file */
- (void)saveText {
    NSString *chat = self.chatID, *who = self.title ?: @"Character";
    [self busy:YES];
    self.hint.text = @"Saving the chat\u2026";
    BG(^{
        NSString *error = nil, *next = nil, *token = nil;
        NSMutableArray *all = [NSMutableArray array];
        BOOL whole = NO;
        for (int pages = 0; pages < 500; pages++) {
            @autoreleasepool {
                NSMutableArray *list = page(chat, token, &next, &error);
                if (!list) break;
                [list addObjectsFromArray:all];
                all = list;
                if (!next.length || [next isEqual:token]) { whole = YES; break; }
                token = next;
            }
        }
        NSString *folder = nil, *file = nil;
        if (all.count) {
            NSMutableString *text = [NSMutableString stringWithFormat:@"Chat with %@\n%@\n", who,
                whole ? @"" : @"(incomplete: older messages could not be loaded)"];
            for (NSDictionary *m in all)
                [text appendFormat:@"\n%@:\n%@\n", [m[@"me"] boolValue] ? @"You" : who, str(m[@"text"])];
            folder = exportFolder(who, self.characterID);
            file = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"chat %@.txt",
                [chat substringToIndex:MIN((NSUInteger)8, chat.length)]]];
            if (![text writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]) file = nil;
        }
        UI(^{
            [self busy:NO];
            self.hint.text = @"Message";
            if (!file) { alert(error ?: @"Could not save this chat."); return; }
            [Exported show:folder file:file picture:nil view:self.view
                      note:whole ? @"" : @"Some older messages are missing. "];
        });
    });
}

- (void)menu {
    [self.field resignFirstResponder];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil
        destructiveButtonTitle:nil otherButtonTitles:@"New chat", @"Chat history", @"Rename chat",
        @"Chat model", @"Persona", @"Save as text file", nil];
    if (self.lorebook.length) [sheet addButtonWithTitle:@"Lorebook"];
    [sheet addButtonWithTitle:@"Character profile"];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Cancel"];
    [sheet showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index < 0 || index == sheet.cancelButtonIndex) return;
    NSString *choice = [sheet buttonTitleAtIndex:index];
    if (sheet.tag == 1) { [self messageChoice:choice]; return; }
    if (sheet.tag > 1) {
        if (self.button.enabled && self.target)
            [self removeMessages:sheet.tag == 3 ? [self after:self.target] : @[self.target]];
        return;
    }
    if ([choice isEqual:@"New chat"]) {
        if (!self.button.enabled) { alert(@"Wait for the answer to finish."); return; }
        startChat(self, self.characterID, self.title, self.avatar);
    } else if ([choice isEqual:@"Chat history"]) {
        HistoryVC *vc = [[HistoryVC alloc] initWithStyle:UITableViewStylePlain];
        vc.characterID = self.characterID;
        vc.name = self.title;
        vc.avatar = self.avatar;
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([choice isEqual:@"Rename chat"]) {
        UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Rename chat" message:nil delegate:self
            cancelButtonTitle:@"Cancel" otherButtonTitles:@"Save", nil];
        a.alertViewStyle = UIAlertViewStylePlainTextInput;
        [a show];
    } else if ([choice isEqual:@"Chat model"]) {
        ModelVC *vc = [[ModelVC alloc] initWithStyle:UITableViewStyleGrouped];
        vc.chatID = self.chatID;
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([choice isEqual:@"Persona"]) {
        PersonasVC *vc = [[PersonasVC alloc] initWithStyle:UITableViewStyleGrouped];
        vc.characterID = self.characterID;
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([choice isEqual:@"Lorebook"]) {
        showLorebook(self, self.lorebook, self.chatID, nil);
    } else if ([choice isEqual:@"Save as text file"]) {
        if (!self.button.enabled) { alert(@"Wait for the answer to finish."); return; }
        [self saveText];
    } else if ([choice isEqual:@"Character profile"]) {
        showCharacter(self, self.characterID, self.title, self.avatar, nil);
    }
}

- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)index {
    if (index == a.cancelButtonIndex || a.alertViewStyle != UIAlertViewStylePlainTextInput) return;
    NSString *name = trim([a textFieldAtIndex:0].text);
    if (!name.length) return;
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/chat/%@/update_name", self.chatID];
    BG(^{
        NSString *error = nil;
        id ok = [CAI send:@"PATCH" url:url body:@{@"name": name} token:[CAI token] error:&error];
        UI(^{ alert(ok ? @"Chat renamed. The name shows in Chat history." : error); });
    });
}
@end

static UIViewController *newChatVC(NSString *chat, NSString *character, NSString *name, NSString *avatar) {
    ChatVC *vc = [[ChatVC alloc] init];
    vc.chatID = chat;
    vc.characterID = character;
    vc.avatar = avatar;
    vc.title = name;
    vc.hidesBottomBarWhenPushed = YES;
    return vc;
}
static BOOL isChatVC(UIViewController *vc) { return [vc isKindOfClass:[ChatVC class]]; }

/* ---------- Lists ---------- */

@interface ChatsVC : TableVC <UIAlertViewDelegate, UISearchBarDelegate>
@property (nonatomic, strong) NSArray *chats;
@property (nonatomic, copy) NSString *removing; /* character id */
@property (nonatomic, copy) NSString *query;
@property (nonatomic, copy) NSString *next; /* cursor of the following page, empty at the end */
@property (nonatomic) BOOL more;    /* a following page is on its way */
@property (nonatomic) BOOL paged;   /* pages beyond the first were added */
@end

/* a then those of b that a does not have */
static NSArray *joinChats(NSArray *a, NSArray *b) {
    NSMutableArray *all = [NSMutableArray arrayWithArray:a];
    NSMutableSet *ids = [NSMutableSet set];
    for (NSDictionary *chat in a) [ids addObject:str(chat[@"chat_id"])];
    for (NSDictionary *chat in b) {
        if (![typed(chat, [NSDictionary class]) count] || [ids containsObject:str(chat[@"chat_id"])]) continue;
        [ids addObject:str(chat[@"chat_id"])];
        [all addObject:chat];
    }
    return all;
}
static NSString *const recentURL = @"https://neo.character.ai/chats/recent/?include_restricted=true";

@implementation ChatsVC
static NSString *chatsFile(void) {
    return [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject]
        stringByAppendingPathComponent:@"OldChat-chats.json"];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chats";
    self.tableView.rowHeight = 60;
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    UISearchBar *search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    search.placeholder = @"Search your chats";
    search.tintColor = [UIColor colorWithRed:0.55 green:0.62 blue:0.71 alpha:1];
    search.backgroundImage = [Skin barImage];
    if ([Skin dark]) search.keyboardAppearance = UIKeyboardAppearanceAlert;
    search.delegate = self;
    self.tableView.tableHeaderView = search;
    /* show the last list at once, then refresh it */
    NSData *data = [NSData dataWithContentsOfFile:chatsFile()];
    NSDictionary *saved = data ? typed([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL],
                                       [NSDictionary class]) : nil;
    if ([CAI token] && [str(saved[@"account"]) isEqual:str([CAI accountID])])
        self.chats = typed(saved[@"chats"], [NSArray class]);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (![CAI token]) [self askToken]; else [self load];
}

- (void)askToken {
    __weak ChatsVC *me = self;
    askToken(self, ^{ me.chats = nil; me.next = nil; me.paged = NO; [me.tableView reloadData]; });
}

- (void)keep {
    NSData *data = self.chats ? [NSJSONSerialization dataWithJSONObject:
        @{@"account": str([CAI accountID]), @"chats": self.chats} options:0 error:NULL] : nil;
    [data writeToFile:chatsFile() atomically:YES];
}
/* pulled down: start over from the first page */
- (void)reload { self.paged = NO; [self load]; }

- (void)load {
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:recentURL token:[CAI token] error:&error];
        UI(^{
            [self.refreshControl endRefreshing];
            if (!j) { alert(error); return; }
            NSArray *fresh = typed(j[@"chats"], [NSArray class]);
            if (self.paged) {
                self.chats = joinChats(fresh, self.chats); /* keep the older pages and their cursor */
            } else {
                self.chats = fresh;
                self.next = str(typed(j[@"meta"], [NSDictionary class])[@"next_token"]);
            }
            [self keep];
            [self.tableView reloadData];
            [self footer];
            if (self.query.length) [self loadMore];
        });
    });
}

- (void)footer {
    if (!self.more) { self.tableView.tableFooterView = nil; return; }
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 36)];
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont systemFontOfSize:12];
    label.textColor = [Skin dark] ? [Skin faded] : [UIColor darkGrayColor];
    label.backgroundColor = [UIColor clearColor];
    label.text = @"Loading more chats\u2026";
    self.tableView.tableFooterView = label;
}

/* the following page, asked for at the bottom of the list */
- (void)loadMore {
    NSString *cursor = self.next;
    if (self.more || !cursor.length || ![CAI token]) return;
    self.more = YES;
    [self footer];
    BG(^{
        NSString *error = nil;
        NSString *url = [recentURL stringByAppendingFormat:@"&next_token=%@", escape(cursor)];
        NSDictionary *j = [CAI get:url token:[CAI token] error:&error];
        UI(^{
            self.more = NO;
            [self footer];
            if (![cursor isEqual:self.next]) return; /* the list was reloaded meanwhile */
            if (!j) { alert(error); return; }
            NSArray *older = typed(j[@"chats"], [NSArray class]);
            NSString *after = str(typed(j[@"meta"], [NSDictionary class])[@"next_token"]);
            /* the first page again would mean the cursor was ignored: stop there */
            BOOL again = older.count && self.chats.count &&
                [str(typed(older[0], [NSDictionary class])[@"chat_id"]) isEqual:str(self.chats[0][@"chat_id"])];
            self.next = (again || !older.count || [after isEqual:cursor]) ? @"" : after;
            NSUInteger before = self.chats.count;
            self.chats = joinChats(self.chats, older);
            self.paged = YES;
            [self keep];
            [self.tableView reloadData];
            /* searching wants everything; so does a page that added nothing */
            if (self.query.length || self.chats.count == before) [self loadMore];
        });
    });
}
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)p {
    [super tableView:t willDisplayCell:cell forRowAtIndexPath:p];
    if (!self.query.length && p.row + 6 >= (NSInteger)self.chats.count) [self loadMore];
}

/* the chats matching the search: by name or last message */
- (NSArray *)visible {
    if (!self.query.length) return self.chats;
    NSMutableArray *found = [NSMutableArray array];
    for (NSDictionary *chat in self.chats) {
        NSDictionary *last = [typed(chat[@"preview_turns"], [NSArray class]) firstObject];
        NSString *all = [NSString stringWithFormat:@"%@\n%@", str(chat[@"character_name"]),
                         str(candidate(last)[@"raw_content"])];
        if ([all rangeOfString:self.query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location
            != NSNotFound) [found addObject:chat];
    }
    return found;
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    self.query = trim(text);
    [self.tableView reloadData];
    if (self.query.length) [self loadMore]; /* search every chat, not only the loaded ones */
}
- (void)searchBarTextDidBeginEditing:(UISearchBar *)bar { [bar setShowsCancelButton:YES animated:YES]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar { [bar resignFirstResponder]; }
- (void)searchBarCancelButtonClicked:(UISearchBar *)bar {
    bar.text = @"";
    self.query = nil;
    [bar setShowsCancelButton:NO animated:YES];
    [bar resignFirstResponder];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [self visible].count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    NSDictionary *chat = [self visible][p.row];
    NSDictionary *last = [typed(chat[@"preview_turns"], [NSArray class]) firstObject];
    return personCell(t, str(chat[@"character_name"]), plain(str(candidate(last)[@"raw_content"])),
                      str(chat[@"character_avatar_uri"]));
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    NSDictionary *chat = [self visible][p.row];
    [t deselectRowAtIndexPath:p animated:YES];
    openChat(self, str(chat[@"chat_id"]), str(chat[@"character_id"]), str(chat[@"character_name"]),
             str(chat[@"character_avatar_uri"]));
}

/* Swipe a row to take a character out of the recent chats */
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)p { return YES; }
- (NSString *)tableView:(UITableView *)t titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)p {
    return @"Remove";
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style
        forRowAtIndexPath:(NSIndexPath *)p {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSDictionary *chat = [self visible][p.row];
    self.removing = str(chat[@"character_id"]);
    [[[UIAlertView alloc] initWithTitle:str(chat[@"character_name"])
        message:@"Remove this character from your recent chats?" delegate:self
        cancelButtonTitle:@"Cancel" otherButtonTitles:@"Remove", nil] show];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)index {
    [self.tableView setEditing:NO animated:YES];
    NSString *cid = self.removing;
    if (index == a.cancelButtonIndex || !cid.length) return;
    BG(^{
        NSString *error = nil, *second = nil;
        NSString *token = [CAI token];
        /* the website makes both calls; one succeeding is enough */
        id recent = [CAI send:@"PUT" url:[NSString stringWithFormat:@"https://neo.character.ai/chats/recent/%@/hide", cid]
                         body:nil token:token error:&error];
        NSDictionary *history = typed([CAI json:@"https://plus.character.ai/chat/history/hide/"
            body:@{@"character_external_id": cid} token:token error:&second], [NSDictionary class]);
        BOOL ok = recent || [str(history[@"status"]) isEqual:@"OK"];
        UI(^{
            if (!ok) { alert(error ?: second ?: @"Could not remove the chat."); return; }
            NSMutableArray *left = [NSMutableArray array];
            for (NSDictionary *chat in self.chats)
                if (![str(chat[@"character_id"]) isEqual:cid]) [left addObject:chat];
            self.chats = left;
            [self.tableView reloadData];
        });
    });
}
@end

/* ---------- Discover and search ---------- */

@interface DiscoverVC : TableVC <UISearchBarDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) NSArray *sections; /* @[@[title, characters]] */
@property (nonatomic, strong) NSArray *home;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic) NSInteger search;
@property (nonatomic) BOOL forYou; /* the "For You" tab: same feed as the website */
@property (nonatomic, copy) NSString *cursor;
@property (nonatomic) BOOL loading;
@property (nonatomic) BOOL fetched;
@end

@implementation DiscoverVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.forYou ? @"For You" : @"Discover";
    self.tableView.rowHeight = 60;
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    self.searchBar.placeholder = @"Search characters";
    self.searchBar.tintColor = [UIColor colorWithRed:0.55 green:0.62 blue:0.71 alpha:1];
    self.searchBar.backgroundImage = [Skin barImage];
    self.searchBar.delegate = self;
    if (!self.forYou) self.tableView.tableHeaderView = self.searchBar;
    if (!self.forYou) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Link"
        style:UIBarButtonItemStyleBordered target:self action:@selector(link)];
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if ((!self.fetched || !self.home.count) && [CAI token]) {
        NSArray *saved = typed(savedJSON([self saveName]), [NSArray class]);
        if (!self.home.count && saved.count) {
            self.home = saved;
            [self show:saved];
        }
        self.fetched = YES;
        [self load];
    }
}

- (NSString *)saveName { return self.forYou ? @"foryou" : @"discover"; }

- (void)show:(NSArray *)sections {
    self.sections = sections;
    [self.tableView reloadData];
}

/* The website's "For You" feed. more = next page. */
- (void)feed:(BOOL)more {
    if (self.loading || (more && !self.cursor)) return;
    self.loading = YES;
    NSMutableDictionary *body = [@{@"page_size": @10,
        @"options": @{@"component_types": @[@3, @7, @8, @9, @10, @11]}} mutableCopy];
    if (more) body[@"cursor"] = self.cursor;
    NSArray *old = more && self.sections.count ? self.sections[0][1] : @[];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = typed([CAI json:@"https://feed.api.character.ai/api/feed/recommended"
                                     body:body token:[CAI token] error:&error], [NSDictionary class]);
        NSMutableArray *list = [old mutableCopy];
        NSMutableSet *seen = [NSMutableSet set];
        for (NSDictionary *c in list) [seen addObject:str(c[@"external_id"])];
        for (id item in typed(j[@"contents"], [NSArray class])) {
            NSDictionary *c = typed(typed(item, [NSDictionary class])[@"character_item"], [NSDictionary class]);
            if (c && ![seen containsObject:str(c[@"external_id"])]) {
                [seen addObject:str(c[@"external_id"])];
                [list addObject:c];
            }
        }
        UI(^{
            self.loading = NO;
            [self.refreshControl endRefreshing];
            if (!j) { alert(error ?: @"Unexpected answer."); return; }
            /* stop paging when a page brings nothing new */
            self.cursor = list.count > old.count ? typed(j[@"next_cursor"], [NSString class]) : nil;
            self.home = @[@[@"For you", list]];
            [self show:self.home];
            if (!more) saveJSON([self saveName], self.home);
        });
    });
}

- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)p {
    [super tableView:t willDisplayCell:cell forRowAtIndexPath:p];
    if (self.forYou && p.row + 3 == (NSInteger)[self.sections[p.section][1] count]) [self feed:YES];
}

- (void)load {
    if (self.forYou) { [self feed:NO]; return; }
    BG(^{
        NSString *error = nil;
        NSString *token = [CAI token];
        NSMutableArray *found = [NSMutableArray array];
        /* the two requests run side by side */
        __block NSArray *featured = nil;
        dispatch_group_t group = dispatch_group_create();
        dispatch_group_async(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSString *ignored = nil;
            featured = typed([CAI get:@"https://plus.character.ai/chat/characters/featured_v2/"
                                token:token error:&ignored][@"characters"], [NSArray class]);
        });
        NSDictionary *j = [CAI get:@"https://plus.character.ai/chat/curated_categories/characters/"
                                      token:token error:&error];
        dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
        if (featured.count) [found addObject:@[@"Featured", featured]];
        NSDictionary *categories = typed(j[@"characters_by_curated_category"], [NSDictionary class]);
        for (NSString *name in [[categories allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            NSArray *list = typed(categories[name], [NSArray class]);
            if (list.count) [found addObject:@[name, list]];
        }
        UI(^{
            [self.refreshControl endRefreshing];
            /* keep the saved list when nothing came back */
            if (found.count) {
                self.home = found;
                saveJSON([self saveName], found);
                if (!self.searchBar.text.length) [self show:found];
            }
            if (!found.count) alert(error ?: @"No characters to show. Try the search.");
        });
    });
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)bar { [bar setShowsCancelButton:YES animated:YES]; }
- (void)searchBarCancelButtonClicked:(UISearchBar *)bar {
    bar.text = @"";
    self.search++;
    [bar setShowsCancelButton:NO animated:YES];
    [bar resignFirstResponder];
    [self show:self.home];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    NSString *query = [bar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!query.length) return;
    [bar resignFirstResponder];
    NSInteger number = ++self.search;
    /* same call as the website's search page */
    NSString *url = [@"https://neo.character.ai/search/v1/character?query=" stringByAppendingString:escape(query)];
    [UIApplication sharedApplication].networkActivityIndicatorVisible = YES;
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:url token:[CAI token] error:&error];
        NSArray *list = typed(j[@"characters"], [NSArray class]);
        UI(^{
            [UIApplication sharedApplication].networkActivityIndicatorVisible = NO;
            if (number != self.search) return;
            if (!list) { alert(error ?: @"The search returned an unexpected answer."); return; }
            [self show:@[@[list.count ? @"Results" : @"No results", list]]];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [self.sections[s][1] count]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return self.sections[s][0]; }

- (NSDictionary *)person:(NSIndexPath *)p { return typed(self.sections[p.section][1][p.row], [NSDictionary class]); }
- (NSString *)name:(NSDictionary *)c {
    return str(c[@"participant__name"]).length ? str(c[@"participant__name"]) : str(c[@"name"]);
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    NSDictionary *c = [self person:p];
    NSString *detail = str(c[@"title"]).length ? str(c[@"title"]) : str(c[@"greeting"]);
    return personCell(t, [self name:c], plain(detail), str(c[@"avatar_file_name"]));
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    [self.searchBar resignFirstResponder];
    NSDictionary *c = [self person:p];
    showCharacter(self, str(c[@"external_id"]), [self name:c], str(c[@"avatar_file_name"]), c);
}

- (void)link {
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Open a link"
        message:@"Paste the character's link or ID" delegate:self
        cancelButtonTitle:@"Cancel" otherButtonTitles:@"Create", nil];
    a.alertViewStyle = UIAlertViewStylePlainTextInput;
    [a show];
}

- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)index {
    if (index == a.cancelButtonIndex) return;
    NSString *cid = [[a textFieldAtIndex:0].text stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    cid = [[cid componentsSeparatedByString:@"?"][0] lastPathComponent];
    if (cid.length) startChat(self, cid, nil, nil);
}
@end

/* ---------- Creating characters ---------- */

/* Square picture, small enough to upload from an old phone */
static NSData *avatarJPEG(UIImage *image) {
    CGFloat side = 400, scale = side / MIN(image.size.width, image.size.height);
    CGSize s = CGSizeMake(image.size.width * scale, image.size.height * scale);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 1);
    [image drawInRect:CGRectMake((side - s.width) / 2, (side - s.height) / 2, s.width, s.height)];
    UIImage *square = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return UIImageJPEGRepresentation(square, 0.85);
}

@interface CreateVC : TableVC <UITextFieldDelegate, UINavigationControllerDelegate,
    UIImagePickerControllerDelegate>
@property (nonatomic, strong) UITextField *name, *tagline;
@property (nonatomic, strong) UITextView *greeting, *about, *definition;
@property (nonatomic, strong) UISegmentedControl *visibility;
@property (nonatomic, strong) UIImage *picture;
@property (nonatomic, copy) NSString *uploaded; /* path of the picture once sent */
@property (nonatomic, strong) NSDictionary *original; /* set when editing */
@end

@implementation CreateVC
- (UITextField *)line:(NSString *)hint {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(15, 0, self.view.bounds.size.width - 45, 44)];
    f.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    f.placeholder = hint;
    f.delegate = self;
    return f;
}
- (UITextView *)box {
    UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(6, 4, self.view.bounds.size.width - 32, 92)];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    v.font = [UIFont systemFontOfSize:15];
    v.backgroundColor = [UIColor clearColor];
    return v;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"New character";
    self.name = [self line:@"Name (3 to 20 characters)"];
    self.tagline = [self line:@"Short line (optional)"];
    self.greeting = [self box];
    self.about = [self box];
    self.definition = [self box];
    self.visibility = [[UISegmentedControl alloc] initWithItems:@[@"Private", @"Unlisted", @"Public"]];
    self.visibility.selectedSegmentIndex = 0;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Create"
        style:UIBarButtonItemStyleDone target:self action:@selector(create)];
    NSDictionary *c = self.original;
    if (!c) return;
    self.title = @"Edit character";
    self.navigationItem.rightBarButtonItem.title = @"Save";
    self.name.text = str(c[@"name"]).length ? str(c[@"name"]) : str(c[@"participant__name"]);
    self.tagline.text = str(c[@"title"]);
    self.greeting.text = str(c[@"greeting"]);
    self.about.text = str(c[@"description"]);
    self.definition.text = str(c[@"definition"]);
    NSUInteger v = [@[@"PRIVATE", @"UNLISTED", @"PUBLIC"] indexOfObject:str(c[@"visibility"])];
    if (v != NSNotFound) self.visibility.selectedSegmentIndex = (NSInteger)v;
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return NO; }
- (void)scrollViewWillBeginDragging:(UIScrollView *)v { [self.view endEditing:YES]; }

- (void)pick {
    [self.view endEditing:YES];
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.allowsEditing = YES; /* square crop */
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    self.picture = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    self.uploaded = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
    [self.tableView reloadData];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)busy:(BOOL)busy {
    self.view.userInteractionEnabled = !busy;
    self.navigationItem.rightBarButtonItem.enabled = !busy;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = busy;
}

- (void)create {
    [self.view endEditing:YES];
    NSString *name = trim(self.name.text), *tagline = trim(self.tagline.text), *greeting = trim(self.greeting.text);
    NSString *about = trim(self.about.text), *definition = trim(self.definition.text);
    if (name.length < 3 || name.length > 20) { alert(@"The name needs 3 to 20 characters."); return; }
    if (greeting.length < 3 || greeting.length > 4096) { alert(@"The greeting needs 3 to 4096 characters."); return; }
    if (tagline.length && (tagline.length < 3 || tagline.length > 50)) {
        alert(@"The short line needs 3 to 50 characters."); return;
    }
    if (about.length > 500) { alert(@"The description is limited to 500 characters."); return; }
    if (definition.length > 32000) { alert(@"The definition is limited to 32000 characters."); return; }
    NSString *visibility = @[@"PRIVATE", @"UNLISTED", @"PUBLIC"][self.visibility.selectedSegmentIndex];
    NSData *jpeg = self.picture && !self.uploaded ? avatarJPEG(self.picture) : nil;
    NSString *done = self.uploaded;
    NSDictionary *original = self.original;
    [self busy:YES];
    BG(^{
        NSString *error = nil, *token = [CAI token];
        NSString *avatar = jpeg ? [CAI uploadAvatar:jpeg token:token error:&error] : done;
        NSDictionary *character = nil;
        if ((!jpeg || avatar) && original) {
            /* everything the server sent goes back, so nothing gets erased */
            NSMutableDictionary *body = [NSMutableDictionary dictionary];
            [original enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
                if (value != [NSNull null]) body[key] = value;
            }];
            [body addEntriesFromDictionary:@{@"name": name, @"title": tagline, @"greeting": greeting,
                @"description": about, @"definition": definition, @"visibility": visibility,
                @"avatar_rel_path": avatar ?: str(original[@"avatar_file_name"])}];
            NSDictionary *j = typed([CAI json:@"https://neo.character.ai/character/v1/update_character"
                                         body:body token:token error:&error], [NSDictionary class]);
            character = typed(j[@"character"], [NSDictionary class]);
            if (j && !character)
                error = str(j[@"error"]).length ? str(j[@"error"]) : @"Character.AI did not save the changes.";
        } else if (!jpeg || avatar) {
            NSDictionary *body = @{@"avatar_rel_path": avatar ?: @"", @"base_img_prompt": @"", @"categories": @[],
                @"copyable": @NO, @"default_voice_id": @"", @"definition": definition, @"description": about,
                @"greeting": greeting, @"identifier": [@"id:" stringByAppendingString:[CAI uuid]],
                @"img_gen_enabled": @NO, @"name": name, @"strip_img_prompt_from_msg": @NO, @"title": tagline,
                @"visibility": visibility, @"voice_id": @""};
            NSDictionary *j = typed([CAI json:@"https://neo.character.ai/character/v1/create_character"
                                         body:body token:token error:&error], [NSDictionary class]);
            /* only after a clear refusal, so nothing gets created twice */
            if (!j && [error rangeOfString:@"(HTTP 4"].location != NSNotFound)
                j = typed([CAI json:@"https://plus.character.ai/chat/character/create/"
                               body:body token:token error:&error], [NSDictionary class]);
            character = typed(j[@"character"], [NSDictionary class]);
            if (j && !character)
                error = str(j[@"error"]).length ? str(j[@"error"]) : @"Character.AI did not create the character.";
        }
        UI(^{
            [self busy:NO];
            self.uploaded = avatar;
            if (!character) { alert(error ?: @"Not created."); return; }
            /* show the new character in place of the form */
            NSMutableArray *stack = [self.navigationController.viewControllers mutableCopy];
            [stack removeLastObject];
            if (original && [[stack lastObject] isKindOfClass:[CharacterVC class]]) [stack removeLastObject];
            CharacterVC *vc = [[CharacterVC alloc] initWithStyle:UITableViewStyleGrouped];
            vc.characterID = str(character[@"external_id"]);
            vc.info = character;
            vc.name = name;
            vc.avatar = avatar ?: str(character[@"avatar_file_name"]);
            [stack addObject:vc];
            [self.navigationController setViewControllers:stack animated:YES];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 7; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"Picture", @"Name", @"Tagline", @"Greeting (first message)", @"Description", @"Definition",
             @"Who can talk to it"][s];
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section == 0) return 90;
    return p.section >= 3 && p.section <= 5 ? 100 : 44;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (p.section == 0) {
        cell.imageView.image = [Skin avatarPlaceholder];
        if (self.picture) {
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(72, 72), NO, 0);
            [self.picture drawInRect:CGRectMake(0, 0, 72, 72)];
            cell.imageView.image = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        }
        NSString *current = str(self.original[@"avatar_file_name"]);
        if (!self.picture && current.length) {
            __weak UITableViewCell *weak = cell;
            [Skin bigAvatar:current done:^(UIImage *image) { weak.imageView.image = image; [weak setNeedsLayout]; }];
        }
        cell.textLabel.text = self.picture || current.length ? @"Change photo" : @"Choose a photo";
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
        return cell;
    }
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSArray *views = @[self.name, self.tagline, self.greeting, self.about, self.definition, self.visibility];
    UIView *view = views[p.section - 1];
    if (view == self.visibility) {
        view.frame = CGRectMake(8, 7, t.bounds.size.width - 36, 30);
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    }
    [cell.contentView addSubview:view];
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    if (p.section == 0) [self pick];
}
@end

/* The characters you made, private ones included */
@interface MyCharactersVC : TableVC
@property (nonatomic, strong) NSArray *characters;
@end

@implementation MyCharactersVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"My characters";
    self.tableView.rowHeight = 60;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:@"https://neo.character.ai/character/v1/get_characters_created_by_user?get_archived=false"
                             token:[CAI token] error:&error];
        NSArray *list = typed(j[@"characters"], [NSArray class]);
        UI(^{
            if (!list) { alert(error ?: @"Could not load your characters."); return; }
            self.characters = list;
            [self.tableView reloadData];
        });
    });
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.characters.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    NSDictionary *c = typed(self.characters[p.row], [NSDictionary class]);
    NSString *name = str(c[@"participant__name"]).length ? str(c[@"participant__name"]) : str(c[@"name"]);
    return personCell(t, name, plain(str(c[@"title"])), str(c[@"avatar_file_name"]));
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    NSDictionary *c = typed(self.characters[p.row], [NSDictionary class]);
    showCharacter(self, str(c[@"external_id"]), str(c[@"participant__name"]), str(c[@"avatar_file_name"]), c);
}
@end

static NSString *version(void) {
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
}
@implementation CharacterVC (Editing)
- (void)openEditor:(NSDictionary *)character {
    CreateVC *vc = [[CreateVC alloc] initWithStyle:UITableViewStyleGrouped];
    vc.original = character;
    [self.navigationController pushViewController:vc animated:YES];
}
@end

/* ---------- ??? ---------- */
@interface RecapVC : TableVC <UIActionSheetDelegate>
@property (nonatomic, strong) NSArray *sections; /* @[title, @[@[label, value, avatar?]]] */
@end

@implementation RecapVC
static NSString *duration(double seconds) {
    long m = (long)(seconds / 60);
    if (m < 1) return @"less than a minute";
    return m < 60 ? [NSString stringWithFormat:@"%ld min", m]
                  : [NSString stringWithFormat:@"%ld h %ld min", m / 60, m % 60];
}
static NSString *number(id v) { return [NSString stringWithFormat:@"%lld", [v longLongValue]]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Your recap";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Close"
        style:UIBarButtonItemStyleBordered target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Reset"
        style:UIBarButtonItemStyleBordered target:self action:@selector(reset)];
    [self fill];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)reset {
    [[[UIActionSheet alloc] initWithTitle:@"Start counting again from zero?" delegate:self
        cancelButtonTitle:@"Cancel" destructiveButtonTitle:@"Reset" otherButtonTitles:nil]
        showInView:self.view.window];
}
- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index != sheet.destructiveButtonIndex) return;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:statsKey()];
    startClock();
    [self fill];
}

- (void)fill {
    stopClock(); /* include the current visit */
    startClock();
    NSMutableDictionary *d = stats();
    keepStats(d);
    NSArray *top = [[d[@"characters"] allValues] sortedArrayUsingComparator:^NSComparisonResult(id x, id y) {
        return [y[@"n"] compare:x[@"n"]];
    }];
    NSMutableArray *favourites = [NSMutableArray array];
    for (NSDictionary *c in top) {
        if (favourites.count == 5) break;
        int n = [c[@"n"] intValue];
        [favourites addObject:@[c[@"name"],
            [NSString stringWithFormat:@"%d time%@", n, n > 1 ? @"s" : @""], c[@"avatar"]]];
    }
    NSArray *hours = d[@"hours"];
    NSUInteger best = 0;
    for (NSUInteger i = 1; i < hours.count; i++)
        if ([hours[i] intValue] > [hours[best] intValue]) best = i;
    NSString *since = [NSDateFormatter localizedStringFromDate:d[@"since"]
        dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle];
    NSArray *messages = @[
        @[@"Messages sent", number(d[@"sent"])],
        @[@"Letters typed", number(d[@"letters"])],
        @[@"Longest message", [number(d[@"longest"]) stringByAppendingString:@" letters"]],
        @[@"Continue pressed", number(d[@"continued"])],
        @[@"Regenerated", number(d[@"regenerated"])],
        @[@"Favourite hour", hours.count && [hours[best] intValue]
            ? [NSString stringWithFormat:@"%lu:00", (unsigned long)best] : @"-"]];
    NSArray *app = @[
        @[@"Time in OldChat", duration([d[@"seconds"] doubleValue])],
        @[@"Characters met", number(@(top.count))],
        @[@"Counting since", since],
        @[@"OldChat", version()],
        @[@"iOS", [[UIDevice currentDevice] systemVersion]]];
    NSMutableArray *sections = [NSMutableArray array];
    if (favourites.count) [sections addObject:@[@"You talked most with", favourites]];
    [sections addObject:@[@"Your messages", messages]];
    [sections addObject:@[@"The app", app]];
    self.sections = sections;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [self.sections[s][1] count]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return self.sections[s][0]; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == (NSInteger)self.sections.count - 1
        ? @"Counted on this phone since this feature arrived. Nothing is sent anywhere." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    NSArray *row = self.sections[p.section][1][p.row];
    BOOL person = row.count > 2;
    if (person) {
        UITableViewCell *cell = personCell(t, row[0], row[1], row[2]);
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"v"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"v"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
    }
    cell.textLabel.text = row[0];
    cell.detailTextLabel.text = row[1];
    return cell;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
    return [self.sections[p.section][1][p.row] count] > 2 ? 60 : 44;
}
@end

/* ---------- Me ---------- */
static NSString *sha256(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

@interface MeVC : TableVC <UITextFieldDelegate, UIAlertViewDelegate>
@property (nonatomic) int taps;
@property (nonatomic) NSTimeInterval lastTap;
@property (nonatomic, strong) NSDictionary *update; /* release asset */
@property (nonatomic, strong) UIDocumentInteractionController *opener;
@property (nonatomic) BOOL checking;
/* download in progress */
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) NSMutableData *received;
@property (nonatomic, strong) UIView *shade;
@property (nonatomic, strong) UIProgressView *progress;
@property (nonatomic, strong) UILabel *amount;
@property (nonatomic, copy) NSString *file; /* verified download */
@property (nonatomic, strong) UITextField *name, *username;
@property (nonatomic, strong) UITextView *bio;
@property (nonatomic, copy) NSString *avatar, *avatarType, *savedUsername, *loadedToken;
@end

@implementation MeVC
/* what Clear cache removes: pictures and saved copies, never the token or your exports */
- (NSArray *)cached {
    NSString *folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject];
    return @[[folder stringByAppendingPathComponent:@"OldChat-avatars"],
             [folder stringByAppendingPathComponent:@"OldChat-saved"],
             [folder stringByAppendingPathComponent:@"OldChat-chats.json"]];
}
- (NSString *)cacheLabel {
    NSFileManager *files = [NSFileManager defaultManager];
    unsigned long long total = 0;
    for (NSString *path in [self cached]) {
        total += [[files attributesOfItemAtPath:path error:NULL][NSFileType] isEqual:NSFileTypeRegular]
            ? [[files attributesOfItemAtPath:path error:NULL] fileSize] : 0;
        for (NSString *name in [files subpathsOfDirectoryAtPath:path error:NULL])
            total += [[files attributesOfItemAtPath:[path stringByAppendingPathComponent:name]
                                              error:NULL] fileSize];
    }
    if (total < 1024 * 1024) return [NSString stringWithFormat:@"Clear cache (%llu KB)", total / 1024];
    return [NSString stringWithFormat:@"Clear cache (%.1f MB)", total / 1048576.0];
}
- (void)clearCache {
    for (NSString *path in [self cached]) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    [self.tableView reloadData];
    alert(@"Cache cleared.");
}
- (UITextField *)input {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(105, 0, self.view.bounds.size.width - 135, 44)];
    f.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    f.delegate = self;
    return f;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Me";
    self.name = [self input];
    self.username = [self input];
    self.username.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.username.autocorrectionType = UITextAutocorrectionTypeNo;
    self.bio = [[UITextView alloc] initWithFrame:CGRectMake(6, 4, self.view.bounds.size.width - 32, 112)];
    self.bio.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.bio.font = [UIFont systemFontOfSize:15];
    self.bio.backgroundColor = [UIColor clearColor];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Save"
        style:UIBarButtonItemStyleBordered target:self action:@selector(save)];
    self.navigationItem.rightBarButtonItem.enabled = NO;
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return NO; }
- (void)scrollViewWillBeginDragging:(UIScrollView *)v { [self.view endEditing:YES]; }

/* five quick taps on the empty left corner of the bar */
- (void)cornerTap {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    self.taps = now - self.lastTap < 1 ? self.taps + 1 : 1;
    self.lastTap = now;
    if (self.taps < 5) return;
    self.taps = 0;
    [self corner];
}
- (void)corner {
    [self.view endEditing:YES];
    [self presentViewController:[[UINavigationController alloc]
        initWithRootViewController:[[RecapVC alloc] initWithStyle:UITableViewStyleGrouped]]
                       animated:YES completion:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.navigationItem.leftBarButtonItem) {
        UIButton *secret = [UIButton buttonWithType:UIButtonTypeCustom];
        secret.frame = CGRectMake(0, 0, 60, 44);
        [secret addTarget:self action:@selector(cornerTap) forControlEvents:UIControlEventTouchDown];
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:secret];
    }
    /* the size changes while browsing */
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:2 inSection:3]]
                          withRowAnimation:UITableViewRowAnimationNone];
    if (![[CAI token] isEqual:self.loadedToken]) [self load];
}

- (void)load {
    NSString *token = [CAI token];
    if (!token) return;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.name.text = self.username.text = self.bio.text = @"";
    self.tableView.tableHeaderView = nil;
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:@"https://plus.character.ai/chat/user/" token:token error:&error];
        NSDictionary *outer = typed(j[@"user"], [NSDictionary class]);
        NSDictionary *user = typed(outer[@"user"], [NSDictionary class]);
        NSDictionary *account = typed(user[@"account"], [NSDictionary class]);
        NSString *username = str(user[@"username"]);
        NSDictionary *pub = nil;
        if (username.length)
            pub = typed(typed([CAI json:@"https://plus.character.ai/chat/user/public/"
                body:@{@"username": username} token:token error:&error], [NSDictionary class])[@"public_user"],
                [NSDictionary class]);
        NSString *(^first)(NSArray *) = ^NSString *(NSArray *values) {
            for (id v in values) if (str(v).length) return v;
            return @"";
        };
        NSString *name = first(@[str(account[@"name"]), str(outer[@"name"]), str(pub[@"name"])]);
        NSString *bio = first(@[str(user[@"bio"]), str(outer[@"bio"]), str(pub[@"bio"])]);
        NSString *avatar = first(@[str(account[@"avatar_file_name"]), str(pub[@"avatar_file_name"])]);
        /* without the current bio, saving could erase it */
        BOOL complete = username.length && (pub || user[@"bio"] || outer[@"bio"]);
        UI(^{
            if (!complete) { alert(error ?: @"Could not load your profile."); return; }
            self.loadedToken = token;
            self.savedUsername = username;
            self.avatar = avatar;
            self.avatarType = str(account[@"avatar_type"]);
            self.name.text = name;
            self.username.text = username;
            self.bio.text = bio;
            self.tableView.tableHeaderView = profileHeader(self.tableView.bounds.size.width, name,
                [@"@" stringByAppendingString:username], avatar);
            self.navigationItem.rightBarButtonItem.enabled = YES;
        });
    });
}

- (void)save {
    [self.view endEditing:YES];
    NSString *name = trim(self.name.text), *username = trim(self.username.text), *bio = self.bio.text ?: @"";
    if (name.length < 2 || name.length > 50) { alert(@"The name needs 2 to 50 characters."); return; }
    if (username.length < 2 || username.length > 20) { alert(@"The username needs 2 to 20 characters."); return; }
    if (bio.length > 500) { alert(@"The bio is limited to 500 characters."); return; }
    NSMutableDictionary *body = [@{@"name": name, @"username": username, @"bio": bio} mutableCopy];
    /* send the current picture back so that it is kept */
    if (self.avatar.length) {
        body[@"avatar_type"] = self.avatarType.length ? self.avatarType : @"UPLOADED";
        body[@"avatar_rel_path"] = self.avatar;
    } else body[@"avatar_type"] = @"DEFAULT";
    self.navigationItem.rightBarButtonItem.enabled = NO;
    BG(^{
        NSString *error = nil;
        NSDictionary *j = typed([CAI json:@"https://plus.character.ai/chat/user/update/" body:body
                                    token:[CAI token] error:&error], [NSDictionary class]);
        NSString *status = str(j[@"status"]);
        UI(^{
            self.navigationItem.rightBarButtonItem.enabled = YES;
            if (![status isEqual:@"OK"]) { alert(error ?: (status.length ? status : @"Not saved.")); return; }
            self.savedUsername = username;
            self.tableView.tableHeaderView = profileHeader(self.tableView.bounds.size.width, name,
                [@"@" stringByAppendingString:username], self.avatar);
            alert(@"Profile saved.");
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 2 : (s == 1 ? 1 : (s == 2 ? 5 : 4));
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 1 ? @"Bio" : nil;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 3 ? [@"OldChat " stringByAppendingString:version()] : nil;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p { return p.section == 1 ? 120 : 44; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    if (p.section == 2)
        return buttonCell(t, @[@"Create a character", @"My characters", @"Personas", @"Lorebooks",
                               @"View public profile"][p.row]);
    if (p.section == 3) return buttonCell(t, p.row == 0 ? @"Check for updates"
                                        : p.row == 1 ? @"Change token"
                                        : p.row == 2 ? [self cacheLabel]
                                        : [Skin dark] ? @"Dark theme: On" : @"Dark theme: Off");
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (p.section == 1) {
        [cell.contentView addSubview:self.bio];
    } else {
        cell.textLabel.text = p.row ? @"Username" : @"Name";
        cell.textLabel.font = [UIFont boldSystemFontOfSize:14];
        [cell.contentView addSubview:p.row ? self.username : self.name];
    }
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [t deselectRowAtIndexPath:p animated:YES];
    if (p.section < 2) return;
    [self.view endEditing:YES];
    if (p.section == 2) {
        if (p.row == 4) { showUser(self, self.savedUsername); return; }
        UITableViewController *vc;
        if (p.row == 0) vc = [[CreateVC alloc] initWithStyle:UITableViewStyleGrouped];
        else if (p.row == 1) vc = [[MyCharactersVC alloc] initWithStyle:UITableViewStylePlain];
        else if (p.row == 2) vc = [[PersonasVC alloc] initWithStyle:UITableViewStyleGrouped];
        else vc = [[LorebooksVC alloc] initWithStyle:UITableViewStylePlain];
        [self.navigationController pushViewController:vc animated:YES];
    } else if (p.row == 0) {
        [self checkUpdate];
    } else if (p.row == 2) {
        [self clearCache];
    } else if (p.row == 3) {
        /* rebuilding the screens applies the new colours everywhere */
        [Skin setDark:![Skin dark]];
        [Skin apply];
        UITabBarController *tabs = makeTabs();
        tabs.selectedIndex = 3;
        [[[UIApplication sharedApplication] delegate] window].rootViewController = tabs;
    } else {
        __weak MeVC *me = self;
        askToken(self, ^{ [me load]; });
    }
}

/* ---- Updates from the GitHub releases ---- */
- (void)checkUpdate {
    if (self.checking) return;
    self.checking = YES;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = YES;
    /* installed from the .deb (in /Applications) or from the .ipa */
    NSString *bundle = [[[NSBundle mainBundle] bundlePath] lowercaseString];
    NSString *kind = [bundle rangeOfString:@"/containers/"].location != NSNotFound ||
        [bundle rangeOfString:@"/mobile/applications/"].location != NSNotFound ? @".ipa" : @".deb";
    BG(^{
        NSString *error = nil;
        NSData *data = [CAI publicData:@"https://api.github.com/repos/myudreemurr-dev/Oldchat/releases/latest"
                                 error:&error];
        NSDictionary *release = data ? typed([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL],
                                             [NSDictionary class]) : nil;
        NSString *latest = str(release[@"tag_name"]);
        if ([latest hasPrefix:@"v"]) latest = [latest substringFromIndex:1];
        NSDictionary *asset = nil;
        for (id a in typed(release[@"assets"], [NSArray class]))
            if ([str(typed(a, [NSDictionary class])[@"name"]) hasSuffix:kind]) asset = a;
        NSString *date = str(release[@"published_at"]);
        if (date.length > 10) date = [date substringToIndex:10];
        UI(^{
            self.checking = NO;
            [UIApplication sharedApplication].networkActivityIndicatorVisible = NO;
            if (!latest.length) { alert(error ?: @"No release found."); return; }
            NSComparisonResult order = [latest compare:version() options:NSNumericSearch];
            if (order == NSOrderedAscending || (order == NSOrderedSame && !asset)) {
                alert([NSString stringWithFormat:@"You have %@. Latest release: %@ (%@). Nothing to update.",
                       version(), latest, date]);
                return;
            }
            if (!asset) { alert(@"The new release has no file for this install."); return; }
            self.update = asset;
            BOOL same = order == NSOrderedSame;
            UIAlertView *ask = [[UIAlertView alloc]
                initWithTitle:same ? @"You are up to date" : [@"OldChat " stringByAppendingString:latest]
                message:[NSString stringWithFormat:@"%@ released %@", latest, date] delegate:self
                cancelButtonTitle:same ? @"OK" : @"Later"
                otherButtonTitles:same ? @"Download again" : @"Download", nil];
            ask.tag = 1;
            [ask show];
        });
    });
}

- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)index {
    if (index == a.cancelButtonIndex) return;
    if (a.tag == 1) { [self download]; return; }
    /* tag 2: the file is ready */
    if ([[a buttonTitleAtIndex:index] isEqual:@"Open in Filza"]) {
        NSURL *url = [NSURL URLWithString:[@"filza://view" stringByAppendingString:
            [self.file stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]]];
        if (![[UIApplication sharedApplication] openURL:url])
            alert([@"Filza did not open. The file is here:\n" stringByAppendingString:self.file]);
    } else {
        self.opener = [UIDocumentInteractionController interactionControllerWithURL:
            [NSURL fileURLWithPath:self.file]];
        if (![self.opener presentOpenInMenuFromRect:self.view.bounds inView:self.view animated:YES])
            alert([@"No app can take it. The file is here:\n" stringByAppendingString:self.file]);
    }
}

/* Dimmed screen with a progress bar and Cancel */
- (void)showProgress {
    UIWindow *window = self.view.window;
    self.shade = [[UIView alloc] initWithFrame:window.bounds];
    self.shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake((window.bounds.size.width - 280) / 2,
        (window.bounds.size.height - 140) / 2, 280, 140)];
    box.backgroundColor = [UIColor whiteColor];
    box.layer.cornerRadius = 10;
    self.amount = [[UILabel alloc] initWithFrame:CGRectMake(10, 14, 260, 22)];
    self.amount.textAlignment = NSTextAlignmentCenter;
    self.amount.font = [UIFont boldSystemFontOfSize:15];
    self.amount.backgroundColor = [UIColor clearColor];
    self.amount.text = @"Connecting…";
    self.progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progress.frame = CGRectMake(20, 55, 240, 10);
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    cancel.frame = CGRectMake(70, 86, 140, 40);
    [cancel setTitle:@"Cancel" forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(cancelDownload) forControlEvents:UIControlEventTouchUpInside];
    [box addSubview:self.amount];
    [box addSubview:self.progress];
    [box addSubview:cancel];
    [self.shade addSubview:box];
    [window addSubview:self.shade];
}

- (void)endDownload {
    [self.shade removeFromSuperview];
    self.shade = nil;
    self.connection = nil;
    self.received = nil;
    self.checking = NO;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = NO;
}

- (void)cancelDownload {
    [self.connection cancel];
    [self endDownload];
}

- (void)download {
    NSString *url = str(self.update[@"browser_download_url"]);
    if (self.checking || ![url hasPrefix:@"https://github.com/myudreemurr-dev/"]) return;
    self.checking = YES;
    [UIApplication sharedApplication].networkActivityIndicatorVisible = YES;
    [self showProgress];
    self.received = [NSMutableData data];
    /* public file: no token goes to GitHub */
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    [req setValue:@"OldChat" forHTTPHeaderField:@"User-Agent"];
    self.connection = [[NSURLConnection alloc] initWithRequest:req delegate:self];
}

- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)response {
    if (c != self.connection) return;
    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
    if (status != 200) {
        [self cancelDownload];
        alert([NSString stringWithFormat:@"Download failed (HTTP %ld).", (long)status]);
        return;
    }
    self.received.length = 0;
}

- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)data {
    if (c != self.connection) return;
    [self.received appendData:data];
    double total = [self.update[@"size"] doubleValue], done = self.received.length;
    if (total > 0) {
        self.progress.progress = MIN(1, done / total);
        self.amount.text = [NSString stringWithFormat:@"%.0f of %.0f KB", done / 1024, total / 1024];
    } else {
        self.amount.text = [NSString stringWithFormat:@"%.0f KB", done / 1024];
    }
}

- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)error {
    if (c != self.connection) return;
    [self endDownload];
    alert([NSString stringWithFormat:@"Download failed: %@", error.localizedDescription]);
}

- (void)connectionDidFinishLoading:(NSURLConnection *)c {
    if (c != self.connection) return;
    NSData *data = self.received;
    NSString *digest = str(self.update[@"digest"]), *name = [str(self.update[@"name"]) lastPathComponent];
    [self endDownload];
    /* the file must be exactly the one GitHub lists */
    if (![[@"sha256:" stringByAppendingString:sha256(data)] isEqual:digest]) {
        alert(@"The download does not match its SHA-256. Nothing was saved.");
        return;
    }
    NSString *folder = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *path = [folder stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES
                                               attributes:nil error:NULL];
    if (![data writeToFile:path atomically:YES]) { alert(@"Could not save the file."); return; }
    self.file = path;
    UIAlertView *ready = [[UIAlertView alloc] initWithTitle:@"Downloaded and verified" message:path
        delegate:self cancelButtonTitle:@"Later" otherButtonTitles:@"Open in Filza", @"Other app…", nil];
    ready.tag = 2;
    [ready show];
}
@end

/* Tab icon drawn in code */
static UIImage *tabIcon(int kind) { /* 0 bubble, 1 magnifier, 2 star, 3 person */
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(28, 28), NO, 0);
    [[UIColor blackColor] set];
    if (kind == 3) {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8, 2, 12, 12)] fill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3, 16, 22, 11) cornerRadius:6] fill];
    } else if (kind == 2) {
        UIBezierPath *star = [UIBezierPath bezierPath];
        for (int i = 0; i < 10; i++) {
            CGFloat r = i % 2 ? 5.5f : 13, a = -M_PI_2 + i * M_PI / 5;
            CGPoint pt = CGPointMake(14 + r * cosf(a), 15 + r * sinf(a));
            if (i) [star addLineToPoint:pt]; else [star moveToPoint:pt];
        }
        [star fill];
    } else if (kind == 1) {
        UIBezierPath *p = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(4, 4, 15, 15)];
        [p moveToPoint:CGPointMake(17, 17)];
        [p addLineToPoint:CGPointMake(25, 25)];
        p.lineWidth = 3.5f;
        [p stroke];
    } else {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 4, 24, 18)] fill];
        UIBezierPath *tail = [UIBezierPath bezierPath];
        [tail moveToPoint:CGPointMake(7, 17)];
        [tail addLineToPoint:CGPointMake(5, 26)];
        [tail addLineToPoint:CGPointMake(14, 21)];
        [tail fill];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UINavigationController *tab(UIViewController *vc, NSString *title, int kind) {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.navigationBar.translucent = NO;
    nav.tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:tabIcon(kind) tag:0];
    return nav;
}

static UITabBarController *makeTabs(void) {
    UITabBarController *tabs = [[UITabBarController alloc] init];
    DiscoverVC *forYou = [[DiscoverVC alloc] init];
    forYou.forYou = YES;
    tabs.viewControllers = @[tab([[ChatsVC alloc] init], @"Chats", 0),
                             tab(forYou, @"For You", 2),
                             tab([[DiscoverVC alloc] init], @"Discover", 1),
                             tab([[MeVC alloc] initWithStyle:UITableViewStyleGrouped], @"Me", 3)];
    if ([tabs.tabBar respondsToSelector:@selector(setTranslucent:)]) /* missing on iOS 6 */
        [tabs.tabBar setValue:@NO forKey:@"translucent"];
    return tabs;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    /* no web cache on disk: older versions could leave the token in it */
    NSString *web = [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)
        firstObject] stringByAppendingPathComponent:[[NSBundle mainBundle] bundleIdentifier]];
    for (NSString *name in @[@"Cache.db", @"Cache.db-wal", @"Cache.db-shm", @"fsCachedData"])
        [[NSFileManager defaultManager] removeItemAtPath:[web stringByAppendingPathComponent:name] error:NULL];
    [NSURLCache setSharedURLCache:[[NSURLCache alloc] initWithMemoryCapacity:512 * 1024
                                                                diskCapacity:0 diskPath:nil]];
    [CAI token]; /* moves an old plain token right away */
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    [Skin apply];
    UITabBarController *tabs = makeTabs();
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}
- (void)applicationDidBecomeActive:(UIApplication *)app { startClock(); }
- (void)applicationWillResignActive:(UIApplication *)app { stopClock(); }
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
