#import <UIKit/UIKit.h>

// Lista de chats para elegir uno (excepciones, estadísticas). Sale de lo que WhatsApp ya
// tiene en el teléfono y no se guarda en ningún lado. Los chats bloqueados nunca aparecen.
@interface AZAChat : NSObject
@property (nonatomic, copy) NSString *jid, *other, *name;     // other: el mismo chat con su otro identificador
@property (nonatomic) long long pk;                           // número del chat en ChatStorage.sqlite
@property (nonatomic) BOOL group;
@property (nonatomic, readonly) UIImage *face;
@property (nonatomic, strong) id session;                     // WAMutableChatSession
@end

#ifdef __cplusplus
extern "C" {
#endif
NSArray<AZAChat *> *AZAChatList(void);                        // en el hilo principal; los más recientes primero
id AZAWAContext(void);                                        // WAContextMain
NSString *AZAJidText(id x);                                   // de un JID, un chat o un mensaje; nil si no se sabe
UIView *AZAFaceView(UIImage *face, BOOL group, CGFloat side);
#ifdef __cplusplus
}
#endif

@interface AZAChatPicker : UITableViewController
+ (void)from:(UIViewController *)vc title:(NSString *)title groups:(BOOL)groups pick:(void (^)(AZAChat *chat))pick;
@end
