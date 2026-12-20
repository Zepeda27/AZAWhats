#import <Foundation/Foundation.h>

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
