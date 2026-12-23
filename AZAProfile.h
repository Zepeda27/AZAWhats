#import <UIKit/UIKit.h>

// Cabecera del menú: tu perfil de WhatsApp (foto, info, nombre y número) con la versión de AZAWhats.
@interface AZAProfileView : UIView
+ (instancetype)headerForWidth:(CGFloat)width;
- (void)reload;
@end
