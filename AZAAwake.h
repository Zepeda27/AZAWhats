#import <Foundation/Foundation.h>

// Revisar mensajes con WhatsApp cerrado (background_mode)
#ifdef __cplusplus
extern "C" {
#endif
NSString *AZAAwakeText(void);        // cuántas veces lo despertó iOS hoy; nil si no hay nada que contar
#ifdef __cplusplus
}
#endif
