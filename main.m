#import <UIKit/UIKit.h>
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

static NSDictionary *candidate(NSDictionary *turn) {
    NSArray *all = typed(turn[@"candidates"], [NSArray class]);
    for (NSDictionary *c in all)
        if ([str(c[@"candidate_id"]) isEqual:str(turn[@"primary_candidate_id"])]) return c;
    return [all lastObject];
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
    return a;
}
static NSString *plain(NSString *raw) { return [rich(raw, 12, [UIColor blackColor]) string]; }

static void flatLayout(UIViewController *vc) {
    if ([vc respondsToSelector:@selector(setEdgesForExtendedLayout:)])
        [vc setValue:@0 forKey:@"edgesForExtendedLayout"];
}

/* ---------- Token ---------- */
@interface SetupVC : UIViewController <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *field;
@property (nonatomic, copy) void (^done)(void);
@end

@implementation SetupVC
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

/* ---------- Conversation ---------- */
@interface ChatVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, copy) NSString *chatID, *characterID, *avatar;
@property (nonatomic, strong) UIImage *face;
@property (nonatomic, strong) NSMutableArray *messages; /* @{me, text} */
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UITextField *field;
@property (nonatomic, strong) UIButton *button;
@end

@implementation ChatVC
- (void)viewDidLoad {
    [super viewDidLoad];
    flatLayout(self);
    self.view.backgroundColor = [UIColor whiteColor];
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
    self.bar.backgroundColor = [UIColor colorWithPatternImage:[Skin barImage]];
    self.field = [[UITextField alloc] initWithFrame:CGRectMake(6, 6, s.width - 82, 32)];
    self.field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.field.borderStyle = UITextBorderStyleRoundedRect;
    self.field.placeholder = @"Message";
    self.field.returnKeyType = UIReturnKeySend;
    self.field.delegate = self;
    self.button = [UIButton buttonWithType:UIButtonTypeCustom];
    [self.button setBackgroundImage:[Skin buttonImage:NO] forState:UIControlStateNormal];
    [self.button setBackgroundImage:[Skin buttonImage:YES] forState:UIControlStateHighlighted];
    self.button.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    self.button.frame = CGRectMake(s.width - 72, 6, 66, 32);
    self.button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.button setTitle:@"Send" forState:UIControlStateNormal];
    [self.button addTarget:self action:@selector(send) forControlEvents:UIControlEventTouchUpInside];
    [self.bar addSubview:self.field];
    [self.bar addSubview:self.button];
    [self.view addSubview:self.table];
    [self.view addSubview:self.bar];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboard:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
    __weak ChatVC *weakSelf = self;
    [Skin avatar:self.avatar done:^(UIImage *image) {
        weakSelf.face = image;
        [weakSelf.table reloadData];
    }];
    [self load];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)keyboard:(NSNotification *)n {
    CGRect k = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat bottom = MIN(CGRectGetMinY(k), self.view.bounds.size.height);
    CGFloat w = self.view.bounds.size.width;
    self.bar.frame = CGRectMake(0, bottom - 44, w, 44);
    self.table.frame = CGRectMake(0, 0, w, bottom - 44);
    [self scrollDown];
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

- (void)load {
    [self busy:YES];
    NSString *url = [NSString stringWithFormat:@"https://neo.character.ai/turns/%@/", self.chatID];
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:url token:[CAI token] error:&error];
        NSMutableArray *list = [NSMutableArray array];
        for (NSDictionary *turn in typed(j[@"turns"], [NSArray class])) {
            NSDictionary *author = typed(turn[@"author"], [NSDictionary class]);
            /* the API returns the newest turns first */
            [list insertObject:@{@"me": @([author[@"is_human"] boolValue]), @"text": str(candidate(turn)[@"raw_content"])} atIndex:0];
        }
        UI(^{
            [self busy:NO];
            if (!j) { alert(error); return; }
            self.messages = list;
            [self refresh];
        });
    });
}

- (BOOL)textFieldShouldReturn:(UITextField *)field { [self send]; return NO; }

- (void)send {
    NSString *text = [self.field.text stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length || !self.button.enabled) return;
    self.field.text = @"";
    [self busy:YES];
    [self.messages addObject:@{@"me": @YES, @"text": text}];
    NSUInteger answer = self.messages.count;
    [self.messages addObject:@{@"me": @NO, @"text": @"…"}];
    [self refresh];

    NSMutableDictionary *notes = [NSMutableDictionary dictionary];
    for (NSString *k in [@"bad_memory boring ends_chat_early funny helpful inaccurate interesting long "
                         @"not_bad_memory not_boring not_ends_chat_early not_funny not_helpful "
                         @"not_inaccurate not_interesting not_long not_out_of_character not_repetitive "
                         @"not_short out_of_character repetitive short" componentsSeparatedByString:@" "])
        notes[k] = @0;
    NSString *cand = [CAI uuid];
    NSDictionary *command = @{
        @"command": @"create_and_generate_turn", @"origin_id": @"web-next", @"request_id": [CAI uuid],
        @"payload": @{
            @"character_id": self.characterID, @"num_candidates": @1, @"previous_annotations": notes,
            @"selected_language": @"", @"tts_enabled": @NO, @"user_name": @"",
            @"turn": @{
                @"author": @{@"author_id": [CAI accountID], @"is_human": @YES, @"name": @""},
                @"candidates": @[@{@"candidate_id": cand, @"raw_content": text}],
                @"primary_candidate_id": cand,
                @"turn_key": @{@"chat_id": self.chatID, @"turn_id": [CAI uuid]}}}};
    BG(^{
        NSString *error = nil;
        BOOL ok = [CAI command:command error:&error handler:^BOOL(NSDictionary *reply) {
            NSString *name = reply[@"command"];
            if (![name isEqual:@"add_turn"] && ![name isEqual:@"update_turn"]) return NO;
            NSDictionary *turn = typed(reply[@"turn"], [NSDictionary class]);
            NSDictionary *author = typed(turn[@"author"], [NSDictionary class]);
            if (!turn || [author[@"is_human"] boolValue]) return NO;
            NSDictionary *c = candidate(turn);
            NSDictionary *m = @{@"me": @NO, @"text": str(c[@"raw_content"])};
            UI(^{ self.messages[answer] = m; [self refresh]; });
            return [c[@"is_final"] boolValue];
        }];
        UI(^{
            [self busy:NO];
            if (!ok) { self.field.text = text; alert(error); [self load]; }
        });
    });
}

- (NSAttributedString *)text:(NSInteger)row {
    return rich(str(self.messages[row][@"text"]), 15, [UIColor blackColor]);
}
- (CGSize)textSize:(NSInteger)row width:(CGFloat)width {
    CGSize size = [[self text:row] boundingRectWithSize:CGSizeMake(width - 126, 100000)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading context:nil].size;
    return CGSizeMake(MAX(ceilf(size.width) + 1, 20), MAX(ceilf(size.height) + 1, 18));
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
/* Tapping a message copies it */
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    [UIPasteboard generalPasteboard].string = self.messages[p.row][@"text"];
}
@end

/* ---------- Lists ---------- */

static void openChat(UIViewController *from, NSString *chat, NSString *character, NSString *name,
                     NSString *avatar) {
    ChatVC *vc = [[ChatVC alloc] init];
    vc.chatID = chat;
    vc.characterID = character;
    vc.avatar = avatar;
    vc.title = name;
    vc.hidesBottomBarWhenPushed = YES;
    [from.navigationController pushViewController:vc animated:YES];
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
static UITableViewCell *personCell(UITableView *t, NSString *title, NSString *detail, NSString *avatar) {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"c"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:17];
        cell.detailTextLabel.numberOfLines = 2;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    cell.textLabel.text = title;
    cell.detailTextLabel.text = detail;
    cell.imageView.image = [Skin avatarPlaceholder];
    cell.tag++; /* do not apply the picture of a recycled row */
    NSInteger tag = cell.tag;
    __weak UITableViewCell *weak = cell;
    [Skin avatar:avatar done:^(UIImage *image) {
        if (weak.tag == tag) { weak.imageView.image = image; [weak setNeedsLayout]; }
    }];
    return cell;
}

@interface ChatsVC : UITableViewController
@property (nonatomic, strong) NSArray *chats;
@end

@implementation ChatsVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chats";
    self.tableView.rowHeight = 60;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Token"
        style:UIBarButtonItemStyleBordered target:self action:@selector(askToken)];
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (![CAI token]) [self askToken]; else [self load];
}

- (void)askToken {
    SetupVC *setup = [[SetupVC alloc] init];
    __weak ChatsVC *me = self;
    setup.done = ^{ me.chats = nil; [me.tableView reloadData]; [me dismissViewControllerAnimated:YES completion:nil]; };
    if ([CAI token])
        setup.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
            initWithTitle:@"Cancel" style:UIBarButtonItemStyleBordered target:self action:@selector(close)];
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:setup]
                       animated:YES completion:nil];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)load {
    BG(^{
        NSString *error = nil;
        NSDictionary *j = [CAI get:@"https://neo.character.ai/chats/recent/" token:[CAI token] error:&error];
        UI(^{
            [self.refreshControl endRefreshing];
            if (!j) { alert(error); return; }
            self.chats = typed(j[@"chats"], [NSArray class]);
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.chats.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    NSDictionary *chat = self.chats[p.row];
    NSDictionary *last = [typed(chat[@"preview_turns"], [NSArray class]) firstObject];
    return personCell(t, str(chat[@"character_name"]), plain(str(candidate(last)[@"raw_content"])),
                      str(chat[@"character_avatar_uri"]));
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    NSDictionary *chat = self.chats[p.row];
    [t deselectRowAtIndexPath:p animated:YES];
    openChat(self, str(chat[@"chat_id"]), str(chat[@"character_id"]), str(chat[@"character_name"]),
             str(chat[@"character_avatar_uri"]));
}
@end

/* ---------- Discover and search ---------- */

static NSString *escape(NSString *s) {
    return CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)s, NULL,
        CFSTR("!*'();:@&=+$,/?%#[]{}\"<>\\^`| "), kCFStringEncodingUTF8));
}

@interface DiscoverVC : UITableViewController <UISearchBarDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) NSArray *sections; /* @[@[title, characters]] */
@property (nonatomic, strong) NSArray *home;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) NSDictionary *picked;
@property (nonatomic) NSInteger search;
@property (nonatomic) BOOL forYou; /* the "For You" tab: same feed as the website */
@property (nonatomic, copy) NSString *cursor;
@property (nonatomic) BOOL loading;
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
    if (!self.home.count && [CAI token]) [self load];
}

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
        });
    });
}

- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)p {
    if (self.forYou && p.row + 3 == (NSInteger)[self.sections[p.section][1] count]) [self feed:YES];
}

- (void)load {
    if (self.forYou) { [self feed:NO]; return; }
    BG(^{
        NSString *error = nil;
        NSString *token = [CAI token];
        NSMutableArray *found = [NSMutableArray array];
        NSArray *sources = @[@[@"Featured", @"https://plus.character.ai/chat/characters/featured_v2/"]];
        for (NSArray *source in sources) {
            NSArray *list = typed([CAI get:source[1] token:token error:&error][@"characters"], [NSArray class]);
            if (list.count) [found addObject:@[source[0], list]];
        }
        NSDictionary *j = [CAI get:@"https://plus.character.ai/chat/curated_categories/characters/"
                                      token:token error:&error];
        NSDictionary *categories = typed(j[@"characters_by_curated_category"], [NSDictionary class]);
        for (NSString *name in [[categories allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            NSArray *list = typed(categories[name], [NSArray class]);
            if (list.count) [found addObject:@[name, list]];
        }
        UI(^{
            [self.refreshControl endRefreshing];
            self.home = found;
            if (!self.searchBar.text.length) [self show:found];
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
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"0": @{@"json": @{@"searchQuery": escape(query)}}}
                                                   options:0 error:NULL];
    NSString *input = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *url = [@"https://character.ai/api/trpc/search.search?batch=1&input=" stringByAppendingString:escape(input)];
    [UIApplication sharedApplication].networkActivityIndicatorVisible = YES;
    BG(^{
        NSString *error = nil;
        id j = [CAI json:url token:[CAI token] error:&error];
        id first = [typed(j, [NSArray class]) firstObject];
        id node = typed(first, [NSDictionary class]);
        for (NSString *key in @[@"result", @"data", @"json"]) node = typed(node[key], [NSDictionary class]);
        NSArray *list = typed(node[@"characters"], [NSArray class]);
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
    self.picked = [self person:p];
    NSString *about = str(self.picked[@"title"]).length ? str(self.picked[@"title"]) : str(self.picked[@"greeting"]);
    about = plain(about);
    if (about.length > 250) about = [[about substringToIndex:250] stringByAppendingString:@"…"];
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:[self name:self.picked] message:about delegate:self
        cancelButtonTitle:@"Cancel" otherButtonTitles:@"Chat", nil];
    a.tag = 1;
    [a show];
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
    if (a.tag == 1) {
        NSString *cid = str(self.picked[@"external_id"]);
        if (cid.length) startChat(self, cid, [self name:self.picked], str(self.picked[@"avatar_file_name"]));
        return;
    }
    NSString *cid = [[a textFieldAtIndex:0].text stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    cid = [[cid componentsSeparatedByString:@"?"][0] lastPathComponent];
    if (cid.length) startChat(self, cid, nil, nil);
}
@end

/* Tab icon drawn in code (bubble or magnifier) */
static UIImage *tabIcon(int kind) { /* 0 bubble, 1 magnifier, 2 star */
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(28, 28), NO, 0);
    [[UIColor blackColor] set];
    if (kind == 2) {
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

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    [Skin apply];
    UITabBarController *tabs = [[UITabBarController alloc] init];
    DiscoverVC *forYou = [[DiscoverVC alloc] init];
    forYou.forYou = YES;
    tabs.viewControllers = @[tab([[ChatsVC alloc] init], @"Chats", 0),
                             tab(forYou, @"For You", 2),
                             tab([[DiscoverVC alloc] init], @"Discover", 1)];
    if ([tabs.tabBar respondsToSelector:@selector(setTranslucent:)]) /* missing on iOS 6 */
        [tabs.tabBar setValue:@NO forKey:@"translucent"];
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
