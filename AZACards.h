#import <UIKit/UIKit.h>

// Piezas de las pantallas de tarjetas (Almacenamiento, Respaldo, Barra inferior)
#ifdef __cplusplus
extern "C" {
#endif
UIColor *AZAHex(uint32_t c);
UIColor *AZAInkOn(UIColor *back);                                     // letra que se lea sobre ese color
UILabel *AZAText(NSString *s, CGFloat size, UIFontWeight w, UIColor *c);
UIStackView *AZAStack(UILayoutConstraintAxis axis, CGFloat gap, NSArray *views);
void AZAKeep(UIView *v);                                              // que no se encoja ni se estire a lo ancho
UIView *AZASymbol(NSString *name, UIColor *color);
UIView *AZABadge(NSString *text, UIColor *color);
UIView *AZAArrow(void);
UITableViewCell *AZACard(UIView *content, CGFloat pad);
UITableViewCell *AZACardTitle(NSString *title, NSString *info);       // encabezado dentro de la tarjeta
// Fila: icono, título con etiqueta opcional, explicación y lo que vaya a la derecha
UITableViewCell *AZACardRow(NSString *icon, UIColor *tint, NSString *title, UIColor *titleColor, UIView *badge, NSString *info, NSArray<UIView *> *right);
// Fila con un menú a la derecha: options = @[@[valor, nombre], …]
UITableViewCell *AZACardMenu(NSString *icon, NSString *title, NSString *info, NSArray<NSArray *> *options, NSInteger now, void (^set)(NSInteger));
UIButton *AZABigButton(UIViewController *vc, SEL tap);                // el botón fijo de abajo
UITableView *AZACardTable(UIViewController<UITableViewDataSource, UITableViewDelegate> *vc, CGFloat bottom);
#ifdef __cplusplus
}
#endif

// Barra de trozos de colores: parts = @[@[valor, color], …]; full = cuánto es la barra entera
@interface AZABar : UIView
@property (nonatomic, copy) NSArray<NSArray *> *parts;
@property (nonatomic) double full;
@end
