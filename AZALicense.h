#import <Foundation/Foundation.h>

// AZALicense — control de acceso por aprobación (sin código).
// El tweak queda bloqueado hasta que AZA aprueba el dispositivo desde Telegram.
@interface AZALicense : NSObject

+ (instancetype)shared;

// ¿Está activado este dispositivo? (estado cacheado; se refresca con checkWithServer)
@property (nonatomic, readonly) BOOL isActivated;

// Datos que se le muestran a AZA en la solicitud.
@property (nonatomic, readonly) NSString *deviceID;   // identifierForVendor
@property (nonatomic, readonly) NSString *deviceModel; // ej. iPhone 13 Pro
@property (nonatomic, readonly) NSString *username;    // nombre de usuario de WhatsApp

// Pregunta al servidor si este dispositivo está autorizado. Guarda el resultado.
- (void)checkWithServer:(void (^)(BOOL activated))completion;

// Envía la solicitud de activación (dispositivo, modelo, nombre de usuario) al servidor,
// que a su vez le avisa a AZA por Telegram con botones Aprobar / Rechazar.
- (void)requestActivation:(void (^)(BOOL ok, NSString *message))completion;

@end
