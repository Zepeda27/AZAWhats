#import <UIKit/UIKit.h>

// El tema de los chats, también en Chats, Novedades, Llamadas y Tú (theme_all)
#ifdef __cplusplus
extern "C" {
#endif
UIColor *AZAWallAccent(void);                            // color del tema elegido; nil si es el verde de siempre o está apagado
void AZAWallRefresh(void);                               // volver a pintar lo que se ve
#ifdef __cplusplus
}
#endif
