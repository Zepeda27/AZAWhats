#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// =====================================================================
// AZAWhats — "Ver una vez" sin límite
// Hace que los mensajes de "ver una vez" se traten como normales:
// no desaparecen y se pueden ver las veces que quieras.
// Enganche: WAMessageAttachments isViewOnce -> NO (si la llave está ON).
// Llave: view_once.
// =====================================================================

static BOOL AZAVO(void) { return [[NSUserDefaults standardUserDefaults] boolForKey:@"view_once"]; }

@interface WAMessageAttachments : NSObject
@end
@interface WAMessageContainerModel : NSObject
@end
@interface XMPPConnectionMain : NSObject
@end
@interface WARemoveExpiredEphemeralMessagesTask : NSObject
@end
@interface WAMessageContextMenuActionsControl : NSObject
@end
@interface WAMediaBrowserViewController : UIViewController
@end
@interface WAGenericMediaBrowserViewController : UIViewController
@end

%hook WAMessageAttachments
- (BOOL)isViewOnce {
    if (AZAVO()) return NO;
    return %orig;
}
// Quitar el flag DESDE EL ORIGEN: así el mensaje nunca queda como "ver una vez".
- (void)setIsViewOnce:(BOOL)v {
    if (AZAVO()) { %orig(NO); return; }
    %orig(v);
}
%end

// El modelo que maneja el chat: lo que decide si se trata como "ver una vez".
%hook WAMessageContainerModel
- (BOOL)isViewOnceMessage {
    if (AZAVO()) return NO;
    return %orig;
}
%end

// Evitar enviar el recibo de "reproducido/abierto" (técnica de Watusi:
// DISABLE_MARK_VIEW_ONCE_MEDIA_OPENED). Ojo: también afecta el aviso de
// notas de voz reproducidas mientras esté prendido.
%hook XMPPConnectionMain
- (void)sendPlayedReceiptsForMessages:(id)messages {
    if (AZAVO()) return;
    %orig;
}
%end

// Bloquear la LIMPIEZA/BORRADO del contenido "ver una vez" después de verlo,
// para que el archivo no se elimine y se pueda volver a ver.
%hook WARemoveExpiredEphemeralMessagesTask
- (void)clearSomeViewOnceContentPastItsViewingWindowInContext:(id)ctx {
    if (AZAVO()) { return; }
    %orig;
}
%end

// Permitir mostrar el contenido "ver una vez" (reabrir).
%hook WAMessageContextMenuActionsControl
- (BOOL)canShowViewOnceData {
    if (AZAVO()) return YES;
    return %orig;
}
%end

// DESACTIVAR el bloqueo de captura: cuando hacés un screenshot del "ver una vez",
// WhatsApp detecta y esconde la foto mostrando "Captura bloqueada". Si ignoramos
// ese aviso, la foto NO se esconde → el screenshot normal queda con la foto real.
%hook WAMediaBrowserViewController
- (void)userDidTakeScreenshot:(id)arg {
    if (AZAVO()) { return; }   // no esconder la foto, no avisar al remitente
    %orig;
}
%end

%hook WAGenericMediaBrowserViewController
- (void)userDidTakeScreenshot:(id)arg {
    if (AZAVO()) { return; }
    %orig;
}
- (void)verifyScreenshotProtection {
    if (AZAVO()) { return; }
    %orig;
}
%end
