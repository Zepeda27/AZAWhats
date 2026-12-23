#import <UIKit/UIKit.h>

extern NSString *const kAZABackupChanged;     // cambió el estado o el avance

// Junta lo necesario de WhatsApp y lo manda a la nube vinculada.
@interface AZABackup : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, readonly) NSString *status;        // texto para la pantalla
@property (nonatomic, readonly) double progress;         // 0 a 1 de lo que se está subiendo
@property (nonatomic, readonly) NSDate *last;            // último respaldo completo
@property (nonatomic, readonly) NSDate *due;             // cuándo toca el siguiente; nil = ya, o nunca
@property (nonatomic) NSInteger every;                   // 0 nunca, 1 diario, 7 semanal, 30 mensual
@property (nonatomic) BOOL wifiOnly, media, calls;
- (void)start:(BOOL)manual;
- (void)stop;
- (void)exportChats:(void (^)(NSURL *zip, NSString *error))done;   // para guardarlo a mano en otra app
// Para restaurar
+ (id)manager;                                              // WALocalStorageURLManager que tiene los chats
+ (NSArray<NSURL *> *)databases;                            // las mismas que WhatsApp mete en su propio respaldo
+ (NSDictionary<NSString *, NSURL *> *)mediaRoots;          // carpeta dentro del .zip -> carpeta de WhatsApp
+ (NSArray *)clouds;                                        // todas las nubes (id<AZACloud>)
+ (id)linked;                                               // nube vinculada (id<AZACloud>) o nil
+ (NSURL *)freshFolder:(NSString *)name;                    // carpeta temporal vacía
+ (BOOL)copyDB:(NSURL *)from to:(NSURL *)to;
@end

// Todo el respaldo en una sola pantalla (AZABackupScreen.m)
@interface AZABackupController : UIViewController
@end
