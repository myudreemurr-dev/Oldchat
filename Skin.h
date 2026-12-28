#import <UIKit/UIKit.h>

/* Old-school look: everything is drawn in code, same result from iOS 6 to 10. */
@interface Skin : NSObject
+ (void)apply;
+ (BOOL)dark;
+ (void)setDark:(BOOL)dark;
+ (UIColor *)ground;                      /* screen background */
+ (UIColor *)card;                        /* table cells */
+ (UIColor *)ink;                         /* main text */
+ (UIColor *)faded;                       /* secondary text */
/* Gives the characters iOS has no glyph for a bundled font. Returns YES if any needed it. */
+ (BOOL)addSymbols:(NSMutableAttributedString *)text size:(CGFloat)size;
+ (UIColor *)paper;                       /* pinstripe background */
+ (UIImage *)bubble:(BOOL)mine;
+ (UIImage *)barImage;                    /* silver input bar */
+ (UIImage *)buttonImage:(BOOL)pressed;
+ (UIImage *)avatarPlaceholder;
/* Loads an avatar (cached) and calls done on the main thread. */
/* 80-point version for profile pages */
+ (void)bigAvatar:(NSString *)file done:(void (^)(UIImage *))done;
/* Full picture, downloaded now. Blocking. */
+ (UIImage *)picture:(NSString *)file;
+ (void)avatar:(NSString *)file done:(void (^)(UIImage *image))done;
@end
