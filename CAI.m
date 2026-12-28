#import "CAI.h"
#import <CFNetwork/CFNetwork.h>
#import <Security/Security.h>
#include "ws.h"

#define AGENT @"OldChat/0.1"
#define IDLE_SECONDS 60

/* one WebSocket connection; closed when released */
@interface Link : NSObject {
@public
    CFReadStreamRef in;
    CFWriteStreamRef out;
    NSMutableData *buf;
    NSString *token;
}
@end
@implementation Link
- (id)init {
    if ((self = [super init])) buf = [NSMutableData data];
    return self;
}
- (void)dealloc {
    if (in) { CFReadStreamClose(in); CFRelease(in); }
    if (out) { CFWriteStreamClose(out); CFRelease(out); }
}
@end

@implementation CAI

/* The token lives in the Keychain, encrypted by iOS. The preferences are only
   used if this device's Keychain refuses to keep it. */
static NSString *kept; /* read once per launch */

static NSMutableDictionary *tokenItem(void) {
    return [@{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService: @"local.oldchat",
              (__bridge id)kSecAttrAccount: @"token"} mutableCopy];
}
static NSString *keychainRead(void) {
    NSMutableDictionary *q = tokenItem();
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef found = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &found) != errSecSuccess) return nil;
    NSData *data = CFBridgingRelease(found);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}
/* YES only if the value can be read back */
static BOOL keychainWrite(NSString *token) {
    SecItemDelete((__bridge CFDictionaryRef)tokenItem());
    if (!token.length) return NO;
    NSMutableDictionary *item = tokenItem();
    item[(__bridge id)kSecValueData] = [token dataUsingEncoding:NSUTF8StringEncoding];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    if (SecItemAdd((__bridge CFDictionaryRef)item, NULL) != errSecSuccess) return NO;
    return [keychainRead() isEqualToString:token];
}
/* the plain copy goes away only once the Keychain has it */
static void storeToken(NSString *token) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (keychainWrite(token) || !token.length) [d removeObjectForKey:@"token"];
    else [d setObject:token forKey:@"token"];
    [d synchronize];
    kept = [token copy];
}

+ (NSString *)token {
    @synchronized(self) {
        if (!kept) {
            /* left by an older version: move it, so nobody has to type it again */
            NSString *plain = [[NSUserDefaults standardUserDefaults] stringForKey:@"token"];
            if (plain) storeToken(plain);
            else kept = keychainRead();
        }
        return kept;
    }
}
+ (NSString *)accountID { return [[NSUserDefaults standardUserDefaults] stringForKey:@"account"]; }

+ (void)saveToken:(NSString *)token accountID:(NSString *)accountID {
    @synchronized(self) {
        [[NSUserDefaults standardUserDefaults] setObject:accountID forKey:@"account"];
        storeToken(token);
    }
}

+ (NSString *)uuid {
    CFUUIDRef u = CFUUIDCreate(NULL);
    NSString *s = CFBridgingRelease(CFUUIDCreateString(NULL, u));
    CFRelease(u);
    return [s lowercaseString];
}

+ (NSString *)uploadAvatar:(NSData *)jpeg token:(NSString *)token error:(NSString **)error {
    NSString *mark = [@"OldChat-" stringByAppendingString:[self uuid]];
    NSMutableData *body = [NSMutableData data];
    [body appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"image\"; "
        @"filename=\"avatar.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n", mark]
        dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:jpeg];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", mark] dataUsingEncoding:NSUTF8StringEncoding]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://neo.character.ai/character/v1/upload_character_avatar"]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    req.HTTPMethod = @"POST";
    req.HTTPBody = body;
    [req setValue:[@"Token " stringByAppendingString:token ?: @""] forHTTPHeaderField:@"Authorization"];
    [req setValue:AGENT forHTTPHeaderField:@"User-Agent"];
    [req setValue:[@"multipart/form-data; boundary=" stringByAppendingString:mark]
        forHTTPHeaderField:@"Content-Type"];
    NSHTTPURLResponse *resp = nil;
    NSError *err = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:req returningResponse:&resp error:&err];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    id path = [json isKindOfClass:[NSDictionary class]] ? json[@"value"] : nil;
    if (resp.statusCode / 100 != 2 || ![path isKindOfClass:[NSString class]] || ![path length]) {
        *error = data ? [NSString stringWithFormat:@"The picture was refused (HTTP %ld).", (long)resp.statusCode]
                      : [NSString stringWithFormat:@"Network: %@", err.localizedDescription];
        return nil;
    }
    return path;
}

+ (NSData *)publicData:(NSString *)url error:(NSString **)error {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    [req setValue:AGENT forHTTPHeaderField:@"User-Agent"];
    NSHTTPURLResponse *resp = nil;
    NSError *err = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:req returningResponse:&resp error:&err];
    if (!data || resp.statusCode != 200) {
        *error = data ? [NSString stringWithFormat:@"GitHub answered HTTP %ld.", (long)resp.statusCode]
                      : [NSString stringWithFormat:@"Network: %@", err.localizedDescription];
        return nil;
    }
    return data;
}

+ (NSDictionary *)get:(NSString *)url token:(NSString *)token error:(NSString **)error {
    id json = [self json:url token:token error:error];
    if (json && ![json isKindOfClass:[NSDictionary class]]) {
        *error = @"Unexpected answer.";
        return nil;
    }
    return json;
}

+ (id)json:(NSString *)url token:(NSString *)token error:(NSString **)error {
    return [self json:url body:nil token:token error:error];
}

+ (id)json:(NSString *)url body:(NSDictionary *)body token:(NSString *)token error:(NSString **)error {
    return [self send:body ? @"POST" : @"GET" url:url body:body token:token error:error];
}

+ (id)send:(NSString *)method url:(NSString *)url body:(NSDictionary *)body token:(NSString *)token
     error:(NSString **)error {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    req.HTTPMethod = method;
    [req setValue:[@"Token " stringByAppendingString:token ?: @""] forHTTPHeaderField:@"Authorization"];
    [req setValue:AGENT forHTTPHeaderField:@"User-Agent"];
    if (body) {
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    NSHTTPURLResponse *resp = nil;
    NSError *err = nil;
    /* old API, but available from iOS 6 to 10 */
    NSData *data = [NSURLConnection sendSynchronousRequest:req returningResponse:&resp error:&err];
    /* iOS reports a 401 as a "cancelled by user" error */
    if (resp.statusCode == 401 || resp.statusCode == 403 || err.code == NSURLErrorUserCancelledAuthentication) {
        *error = @"Character.AI refused the token.";
        return nil;
    }
    if (!data) {
        *error = [NSString stringWithFormat:@"Network (%ld): %@", (long)err.code, err.localizedDescription];
        return nil;
    }
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    BOOL success = resp.statusCode >= 200 && resp.statusCode < 300;
    if (success && !json && ![method isEqual:@"GET"]) json = @{};
    if (!success || !json) {
        NSString *why = @"";
        if ([json isKindOfClass:[NSDictionary class]])
            for (NSString *k in @[@"comment", @"error", @"message"])
                if ([json[k] isKindOfClass:[NSString class]]) { why = json[k]; break; }
        *error = [NSString stringWithFormat:@"Unexpected answer (HTTP %ld). %@", (long)resp.statusCode, why];
        return nil;
    }
    return json;
}

static BOOL writeAll(CFWriteStreamRef out, const uint8_t *p, size_t len) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:IDLE_SECONDS];
    while (len > 0) {
        CFStreamStatus st = CFWriteStreamGetStatus(out);
        if (st == kCFStreamStatusError || st == kCFStreamStatusClosed || [limit timeIntervalSinceNow] < 0) return NO;
        if (!CFWriteStreamCanAcceptBytes(out)) { [NSThread sleepForTimeInterval:0.02]; continue; }
        CFIndex n = CFWriteStreamWrite(out, p, (CFIndex)len);
        if (n <= 0) return NO;
        p += n;
        len -= (size_t)n;
    }
    return YES;
}

/* Appends incoming data to buf; NO on disconnect or long silence. */
static BOOL readMore(CFReadStreamRef in, NSMutableData *buf, NSTimeInterval wait) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:wait];
    while ([limit timeIntervalSinceNow] > 0) {
        CFStreamStatus st = CFReadStreamGetStatus(in);
        if (st == kCFStreamStatusError || st == kCFStreamStatusClosed || st == kCFStreamStatusAtEnd) return NO;
        if (!CFReadStreamHasBytesAvailable(in)) { [NSThread sleepForTimeInterval:0.02]; continue; }
        uint8_t tmp[4096];
        CFIndex n = CFReadStreamRead(in, tmp, sizeof tmp);
        if (n <= 0) return NO;
        [buf appendBytes:tmp length:(NSUInteger)n];
        return YES;
    }
    return NO;
}

static BOOL sendFrame(CFWriteStreamRef out, int opcode, NSData *payload) {
    uint8_t mask[4];
    if (SecRandomCopyBytes(kSecRandomDefault, 4, mask) != 0) return NO;
    NSMutableData *frame = [NSMutableData dataWithLength:payload.length + 14];
    size_t n = ws_encode(frame.mutableBytes, opcode, payload.bytes, payload.length, mask);
    return writeAll(out, frame.bytes, n);
}

/* The chat socket is kept open: connecting and its TLS handshake are slow on a 4s. */
static Link *shared;     /* guarded by sharedLock() */
static NSLock *sharedLock(void) {
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    return lock;
}

/* A new connection, upgraded to a WebSocket; nil on failure. */
static Link *openLink(NSString *token) {
    Link *link = [[Link alloc] init];
    CFStreamCreatePairWithSocketToHost(NULL, CFSTR("neo.character.ai"), 443, &link->in, &link->out);
    CFReadStreamSetProperty(link->in, kCFStreamPropertySocketSecurityLevel, kCFStreamSocketSecurityLevelNegotiatedSSL);
    CFWriteStreamSetProperty(link->out, kCFStreamPropertySocketSecurityLevel, kCFStreamSocketSecurityLevelNegotiatedSSL);
    if (!CFReadStreamOpen(link->in) || !CFWriteStreamOpen(link->out)) return nil;
    NSString *hello = [NSString stringWithFormat:
        @"GET /ws/ HTTP/1.1\r\nHost: neo.character.ai\r\nUpgrade: websocket\r\n"
        @"Connection: Upgrade\r\nSec-WebSocket-Key: dmlldXhjaGF0LWNsZS0xNg==\r\n"
        @"Sec-WebSocket-Version: 13\r\nOrigin: https://neo.character.ai\r\nUser-Agent: %@\r\n"
        @"Cookie: HTTP_AUTHORIZATION=\"Token %@\"\r\n\r\n", AGENT, token];
    NSData *h = [hello dataUsingEncoding:NSUTF8StringEncoding];
    NSData *end = [NSData dataWithBytes:"\r\n\r\n" length:4];
    NSRange r = NSMakeRange(NSNotFound, 0);
    if (!writeAll(link->out, h.bytes, h.length)) return nil;
    while (r.location == NSNotFound && link->buf.length < 65536 && readMore(link->in, link->buf, IDLE_SECONDS))
        r = [link->buf rangeOfData:end options:0 range:NSMakeRange(0, link->buf.length)];
    if (r.location == NSNotFound || link->buf.length <= 12 || memcmp(link->buf.bytes, "HTTP/1.1 101", 12) != 0)
        return nil;
    [link->buf replaceBytesInRange:NSMakeRange(0, NSMaxRange(r)) withBytes:NULL length:0];
    link->token = [token copy];
    return link;
}

/* The next frame: its opcode, or -1 when the connection is gone or silent too long. */
static int nextFrame(Link *link, NSData **payload, int *fin, NSTimeInterval wait) {
    for (;;) {
        int op = 0;
        size_t off = 0, len = 0;
        long used = ws_parse(link->buf.bytes, link->buf.length, fin, &op, &off, &len);
        if (used < 0) return -1;
        if (used == 0) {
            if (!readMore(link->in, link->buf, wait)) return -1;
            continue;
        }
        *payload = [link->buf subdataWithRange:NSMakeRange(off, len)];
        [link->buf replaceBytesInRange:NSMakeRange(0, (NSUInteger)used) withBytes:NULL length:0];
        return op;
    }
}

/* Is a kept connection still working? Also throws away whatever an earlier
   command left unread, so it cannot be mistaken for the next answer. */
static BOOL alive(Link *link, NSString *token) {
    if (!link || ![link->token isEqualToString:token]) return NO;
    if (!sendFrame(link->out, 9, [NSData dataWithBytes:"o" length:1])) return NO;
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:3];
    while ([limit timeIntervalSinceNow] > 0) {
        @autoreleasepool {
            NSData *payload = nil;
            int fin = 0, op = nextFrame(link, &payload, &fin, 3);
            if (op == 10) return YES; /* pong */
            if (op < 0 || op == 8) return NO;
            if (op == 9) sendFrame(link->out, 10, payload);
        }
    }
    return NO;
}

/* Opens the connection ahead of time, so the first message leaves sooner. Blocking. */
+ (void)warm {
    NSString *token = [self token];
    if (!token.length || ![sharedLock() tryLock]) return;
    if (!alive(shared, token)) shared = openLink(token);
    [sharedLock() unlock];
}

+ (BOOL)command:(NSDictionary *)command error:(NSString **)error
        handler:(BOOL (^)(NSDictionary *))handler {
    NSString *token = [self token] ?: @"";
    /* busy with another reply for long: this command gets its own connection */
    BOOL mine = [sharedLock() lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:4]];
    Link *link = mine && alive(shared, token) ? shared : openLink(token);
    BOOL ok = NO;
    *error = @"Could not connect to the chat.";
    if (link) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:command options:0 error:NULL];
        NSMutableData *message = [NSMutableData data];
        BOOL done = !sendFrame(link->out, 1, json);
        *error = @"The connection dropped before the answer ended.";
        while (!done) {
            @autoreleasepool {
                NSData *payload = nil;
                int fin = 0, op = nextFrame(link, &payload, &fin, IDLE_SECONDS);
                if (op < 0 || op == 8) break;                              /* gone or closed */
                if (op == 9) { sendFrame(link->out, 10, payload); continue; } /* ping */
                if (op > 2) continue;
                [message appendData:payload];
                if (!fin) continue;
                NSDictionary *reply = [NSJSONSerialization JSONObjectWithData:message options:0 error:NULL];
                [message setLength:0];
                if (![reply isKindOfClass:[NSDictionary class]]) continue;
                NSString *name = reply[@"command"];
                if ([name isEqual:@"neo_error"]) {
                    *error = [NSString stringWithFormat:@"Character.AI: %@", reply[@"comment"]];
                    break;
                }
                if ([name isEqual:@"filter_user_input_self_harm"]) {
                    *error = @"Message blocked by the safety filter. If you are struggling, "
                             @"please talk to someone: 988 in the US, 3114 in France.";
                    break;
                }
                if (handler(reply)) { ok = done = YES; }
            }
        }
    }
    if (mine) {
        shared = ok ? link : nil; /* after any failure, start afresh */
        [sharedLock() unlock];
    }
    return ok;
}
@end
