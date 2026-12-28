#import <Foundation/Foundation.h>

/* Everything that talks to Character.AI. Unofficial API: it can change. */
@interface CAI : NSObject
+ (NSString *)token;
+ (NSString *)accountID;
+ (void)saveToken:(NSString *)token accountID:(NSString *)accountID;
/* Blocking calls: run them off the main thread. */
+ (NSDictionary *)get:(NSString *)url token:(NSString *)token error:(NSString **)error;
+ (id)json:(NSString *)url token:(NSString *)token error:(NSString **)error;
/* Same, as a POST with a JSON body (nil body = GET). */
+ (id)json:(NSString *)url body:(NSDictionary *)body token:(NSString *)token error:(NSString **)error;
/* Any method (PUT, PATCH...). An empty 2xx answer to a non-GET gives @{}. */
+ (id)send:(NSString *)method url:(NSString *)url body:(NSDictionary *)body token:(NSString *)token
     error:(NSString **)error;
/* Connects the WebSocket ahead of time. Blocking. */
+ (void)warm;
/* Sends a WebSocket command; the handler returns YES when done. */
+ (BOOL)command:(NSDictionary *)command error:(NSString **)error
        handler:(BOOL (^)(NSDictionary *reply))handler;
/* Uploads a JPEG as a character picture; returns its path on Character.AI. */
+ (NSString *)uploadAvatar:(NSData *)jpeg token:(NSString *)token error:(NSString **)error;
/* Public download: no token is ever sent there. */
+ (NSData *)publicData:(NSString *)url error:(NSString **)error;
+ (NSString *)uuid;
@end
