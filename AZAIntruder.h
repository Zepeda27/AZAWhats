#import <UIKit/UIKit.h>

// Foto a quien falle el acceso (intruder_photo). Trabaja con el Bloqueo con Face ID.
#ifdef __cplusplus
extern "C" {
#endif
void AZAIntruderSnap(void);                              // alguien no pudo entrar
void AZAIntruderReport(void);                            // ya entró el dueño: avisarle si hubo fotos
void AZAIntruderAsk(void (^done)(BOOL ok));              // permiso de cámara
UIViewController *AZAIntruderGallery(void);
#ifdef __cplusplus
}
#endif
