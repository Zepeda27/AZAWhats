#import <UIKit/UIKit.h>

// AZATheme — colores de AZAWhats.
// El acento se toma del tema que el usuario tenga activo en WhatsApp (tintColor
// de la ventana). Si no se puede leer, cae al dorado AZA.
@interface AZATheme : NSObject

// Dorado AZA (color de marca, fijo).
+ (UIColor *)gold;

// Acento actual: intenta seguir el tema de WhatsApp; si no, usa el dorado.
+ (UIColor *)accent;

// Aspecto de la pantalla "Tú" de WhatsApp: fondo, tarjetas, líneas y flechas.
+ (UIColor *)background;
+ (UIColor *)card;
+ (UIColor *)separator;
+ (UIColor *)chevron;
+ (void)styleTable:(UITableView *)table;

// Idioma actual de AZAWhats: "es" o "en" (sigue el idioma del teléfono por defecto).
+ (NSString *)language;
+ (void)setLanguage:(NSString *)lang;

// Texto localizado es/en.
+ (NSString *)t:(NSString *)es en:(NSString *)en;

@end
