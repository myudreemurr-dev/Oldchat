#import "CAI.h"
#import <CFNetwork/CFNetwork.h>
#import <Security/Security.h>
#include "ws.h"

#define AGENT @"OldChat/0.1"
#define IDLE_SECONDS 60

@implementation CAI

+ (NSString *)token { return [[NSUserDefaults standardUserDefaults] stringForKey:@"token"]; }
+ (NSString *)accountID { return [[NSUserDefaults standardUserDefaults] stringForKey:@"account"]; }

+ (void)saveToken:(NSString *)token accountID:(NSString *)accountID {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:token forKey:@"token"];
    [d setObject:accountID forKey:@"account"];
    [d synchronize];
}

+ (NSString *)uuid {
    CFUUIDRef u = CFUUIDCreate(NULL);
    NSString *s = CFBridgingRelease(CFUUIDCreateString(NULL, u));
    CFRelease(u);
    return [s lowercaseString];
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
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    [req setValue:[@"Token " stringByAppendingString:token ?: @""] forHTTPHeaderField:@"Authorization"];
    [req setValue:AGENT forHTTPHeaderField:@"User-Agent"];
    if (body) {
        req.HTTPMethod = @"POST";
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
    if (resp.statusCode != 200 || !json) {
        *error = [NSString stringWithFormat:@"Unexpected answer (HTTP %ld).", (long)resp.statusCode];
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
static BOOL readMore(CFReadStreamRef in, NSMutableData *buf) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:IDLE_SECONDS];
    while ([limit timeIntervalSinceNow] > 0) {
        CFStreamStatus st = CFReadStreamGetStatus(in);
        if (st == kCFStreamStatusError || st == kCFStreamStatusClosed || st == kCFStreamStatusAtEnd) return NO;
        if (!CFReadStreamHasBytesAvailable(in)) { [NSThread sleepForTimeInterval:0.05]; continue; }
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

+ (BOOL)command:(NSDictionary *)command error:(NSString **)error
        handler:(BOOL (^)(NSDictionary *))handler {
    CFReadStreamRef in = NULL;
    CFWriteStreamRef out = NULL;
    CFStreamCreatePairWithSocketToHost(NULL, CFSTR("neo.character.ai"), 443, &in, &out);
    CFReadStreamSetProperty(in, kCFStreamPropertySocketSecurityLevel, kCFStreamSocketSecurityLevelNegotiatedSSL);
    CFWriteStreamSetProperty(out, kCFStreamPropertySocketSecurityLevel, kCFStreamSocketSecurityLevelNegotiatedSSL);
    BOOL ok = NO;
    *error = @"Could not connect to the chat.";
    if (CFReadStreamOpen(in) && CFWriteStreamOpen(out)) {
        NSString *hello = [NSString stringWithFormat:
            @"GET /ws/ HTTP/1.1\r\nHost: neo.character.ai\r\nUpgrade: websocket\r\n"
            @"Connection: Upgrade\r\nSec-WebSocket-Key: dmlldXhjaGF0LWNsZS0xNg==\r\n"
            @"Sec-WebSocket-Version: 13\r\nOrigin: https://neo.character.ai\r\nUser-Agent: %@\r\n"
            @"Cookie: HTTP_AUTHORIZATION=\"Token %@\"\r\n\r\n", AGENT, [self token]];
        NSData *h = [hello dataUsingEncoding:NSUTF8StringEncoding];
        NSMutableData *buf = [NSMutableData data];
        NSData *end = [NSData dataWithBytes:"\r\n\r\n" length:4];
        NSRange r = NSMakeRange(NSNotFound, 0);
        if (writeAll(out, h.bytes, h.length)) {
            while (r.location == NSNotFound && buf.length < 65536 && readMore(in, buf))
                r = [buf rangeOfData:end options:0 range:NSMakeRange(0, buf.length)];
        }
        if (r.location != NSNotFound && buf.length > 12 &&
            [[buf subdataWithRange:NSMakeRange(0, 12)] isEqualToData:[NSData dataWithBytes:"HTTP/1.1 101" length:12]]) {
            [buf replaceBytesInRange:NSMakeRange(0, NSMaxRange(r)) withBytes:NULL length:0];
            NSData *json = [NSJSONSerialization dataWithJSONObject:command options:0 error:NULL];
            NSMutableData *message = [NSMutableData data];
            BOOL done = !sendFrame(out, 1, json);
            *error = @"The connection dropped before the answer ended.";
            while (!done) {
                @autoreleasepool {
                    int fin = 0, op = 0;
                    size_t off = 0, len = 0;
                    long used = ws_parse(buf.bytes, buf.length, &fin, &op, &off, &len);
                    if (used < 0) break;
                    if (used == 0) { if (!readMore(in, buf)) break; continue; }
                    NSData *payload = [buf subdataWithRange:NSMakeRange(off, len)];
                    [buf replaceBytesInRange:NSMakeRange(0, (NSUInteger)used) withBytes:NULL length:0];
                    if (op == 8) break;                              /* close */
                    if (op == 9) { sendFrame(out, 10, payload); continue; } /* ping */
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
    }
    CFReadStreamClose(in);
    CFWriteStreamClose(out);
    CFRelease(in);
    CFRelease(out);
    return ok;
}
@end
