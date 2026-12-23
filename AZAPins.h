#import <UIKit/UIKit.h>

// Más chats fijos (more_pins): una fila propia de caras arriba de los filtros de Chats
@interface AZAPinsController : UITableViewController
@end
@interface AZAPinsRow : UIView
@property (nonatomic, weak) UIViewController *host;
- (void)refresh;
@end
#ifdef __cplusplus
extern "C" {
#endif
BOOL AZAPinsOn(void);                                    // prendida y con al menos un chat
CGFloat AZAPinsHeight(void);
NSUInteger AZAPinsCount(void);
BOOL AZAPinned(NSString *jid, NSString *other);
void AZAPinSet(NSString *jid, NSString *other, BOOL on);
#ifdef __cplusplus
}
#endif
