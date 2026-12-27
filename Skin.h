#import <UIKit/UIKit.h>

/* Old-school look: everything is drawn in code, same result from iOS 6 to 10. */
@interface Skin : NSObject
+ (void)apply;
/* Gives the characters iOS has no glyph for a bundled font. Returns YES if any needed it. */
+ (BOOL)addSymbols:(NSMutableAttributedString *)text size:(CGFloat)size;
+ (UIColor *)paper;                       /* pinstripe background */
+ (UIImage *)bubble:(BOOL)mine;
+ (UIImage *)barImage;                    /* silver input bar */
+ (UIImage *)buttonImage:(BOOL)pressed;
+ (UIImage *)avatarPlaceholder;
/* Loads an avatar (cached) and calls done on the main thread. */
+ (void)avatar:(NSString *)file done:(void (^)(UIImage *image))done;
@end
