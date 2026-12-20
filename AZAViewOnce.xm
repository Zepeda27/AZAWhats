#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — "Ver una vez" sin límite
// Hace que los mensajes de "ver una vez" se traten como normales:
// no desaparecen y se pueden ver las veces que quieras.
// Enganche: WAMessageAttachments isViewOnce -> NO (si la llave está ON).
// Llave: view_once.
// =====================================================================

@interface WAMessageAttachments : NSObject
@end

%hook WAMessageAttachments
- (BOOL)isViewOnce {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"view_once"]) return NO;
    return %orig;
}
%end
