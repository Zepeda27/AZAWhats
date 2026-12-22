#import <UIKit/UIKit.h>

// Volver a poner una copia de los chats.
@interface AZARestore : NSObject
+ (void)applyIfReady:(NSURL *)container;      // al abrirse WhatsApp, antes de que abra las bases
+ (BOOL)busy;
+ (NSString *)status;                         // avance o último resultado; nil = nada que decir
+ (void)stop;
+ (BOOL)canUndo;
+ (void)fromCloud:(UIViewController *)vc;
+ (void)fromFile:(UIViewController *)vc;
+ (void)mediaFromCloud:(UIViewController *)vc;
+ (void)undo:(UIViewController *)vc;
@end
