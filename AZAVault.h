#import <UIKit/UIKit.h>

// Carpeta propia de AZAWhats (no se mezcla con Fotos ni la borra "Borrar caché").
@interface AZAVault : NSObject
+ (NSString *)folder:(NSString *)name;                    // la crea si hace falta
+ (NSString *)keepStatusFile:(NSString *)path;            // ruta guardada (la misma si ya estaba); nil si falla
+ (NSString *)keepStatusImage:(UIImage *)image;
@end

// Galería de los estados guardados: ver, compartir, pasar a Fotos y borrar.
@interface AZAStatusVaultController : UICollectionViewController
+ (instancetype)folder:(NSString *)folder title:(NSString *)title none:(NSString *)none;      // la misma, para otra carpeta y con la fecha a la vista
@end
