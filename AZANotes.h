#import <UIKit/UIKit.h>

// Pendientes en chat: una nota privada por chat (solo en este teléfono).
@interface AZANotes : NSObject
+ (NSString *)textFor:(NSString *)jid;
+ (void)setText:(NSString *)text name:(NSString *)name for:(NSString *)jid;   // vacío = borrar
+ (NSArray<NSDictionary *> *)all;                                             // jid, text, name (recientes primero)
+ (void)editFrom:(UIViewController *)vc jid:(NSString *)jid name:(NSString *)name;
@end
extern NSString *const kAZANotesChanged;

// Respuestas rápidas: /palabra -> mensaje completo.
@interface AZAQuick : NSObject
+ (NSArray<NSDictionary *> *)all;                      // key, text
+ (void)save:(NSArray<NSDictionary *> *)items;
+ (NSString *)textForKey:(NSString *)key;
@end

@interface AZANotesController : UITableViewController
@end
@interface AZAQuickController : UITableViewController
@end
