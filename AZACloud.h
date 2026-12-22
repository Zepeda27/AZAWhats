#import <UIKit/UIKit.h>

// Una nube donde guardar. Los métodos de archivos bloquean: llamarlos fuera del hilo principal.
@protocol AZACloud <NSObject>
@property (nonatomic, readonly) NSString *name, *account;      // account = nil si no está vinculada
@property (nonatomic, readonly) BOOL available;                // NO = falta configurarla en AZAWhats
- (void)linkFrom:(UIViewController *)vc done:(void (^)(NSString *error))done;   // error nil = bien; @"" = canceló
- (void)unlink;
- (long long)freeBytes;                                        // -1 = no se sabe
// `p` recibe el avance (0 a 1) y devuelve NO para cancelar.
- (NSString *)upload:(NSURL *)file name:(NSString *)name progress:(BOOL (^)(double))p error:(NSError **)e;  // id del archivo
- (NSArray<NSDictionary *> *)list:(NSError **)e;               // id, name, size, date (los más nuevos primero); nil = error
- (BOOL)download:(NSString *)fileID to:(NSURL *)file progress:(BOOL (^)(double))p error:(NSError **)e;
- (BOOL)remove:(NSString *)fileID;
@end

@interface AZADropbox : NSObject <AZACloud>
+ (instancetype)shared;
@end

@interface AZAMega : NSObject <AZACloud>
+ (instancetype)shared;
@end

// Llavero: secretos de las nubes, solo en este teléfono.
NSDictionary *AZASecret(NSString *name);
BOOL AZASetSecret(NSString *name, NSDictionary *value);        // nil = borrar
NSError *AZAErr(NSString *es, NSString *en);
NSError *AZAStopped(void);                                     // lo canceló la persona o iOS
// Petición que espera la respuesta (nunca en el hilo principal).
NSData *AZAFetch(NSURLRequest *r, NSURL *bodyFile, NSHTTPURLResponse **resp, NSError **e);
