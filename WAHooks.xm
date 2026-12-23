#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "AZAPrefs.h"
#import "AZAPrivacy.h"
#import "AZALog.h"

// =====================================================================
// AZAWhats — funciones reales conectadas a WhatsApp 26.49.74
// Cada gancho solo actúa si su interruptor está PRENDIDO en el menú.
// Apagados por defecto = seguro.
// =====================================================================

@interface NSObject (AZAPresenceHook)
- (NSUInteger)lastSentPresence;
@end

static inline BOOL AZAOn(NSString *k) { return AZAPrefOn(k); }   // incluye Modo Fantasma y horario
// Visto azul de uno o varios chats: con que a uno haya que ocultárselo, no se manda en esa tanda
static BOOL AZAHideTicks(id chats) {
    if (![chats conformsToProtocol:@protocol(NSFastEnumeration)]) return AZAHideFor(@"hide_bluetick", chats);
    BOOL any = NO;
    for (id c in chats) { any = YES; if (AZAHideFor(@"hide_bluetick", c)) return YES; }
    return any ? NO : AZAOn(@"hide_bluetick");
}

%hook WAChatManager

// ---- Ocultar "escribiendo…" / "grabando…" ----
- (void)changeOutgoingChatState:(NSInteger)state forChatJID:(id)jid {
    if (AZAHideFor(@"hide_typing", jid)) return;
    %orig;
}
- (void)changeOutgoingChatState:(NSInteger)state forChatJID:(id)jid needsChatStateUpdate:(BOOL)needs isMetaAIMentioned:(BOOL)ai mentionedAgentJID:(id)agent {
    if (AZAHideFor(@"hide_typing", jid)) return;
    %orig;
}

// ---- Ocultar visto azul: ruta al abrir el chat (marcar leído) ----
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send error:(id *)err {
    if (read && AZAQuietOnly(cs)) return YES;                 // leer sin marcar: sigue como no leído
    if (send && AZAHideTicks(cs)) send = NO;
    return %orig(cs, read, send, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send peripheralDeviceOrigin:(NSInteger)origin error:(id *)err {
    if (read && AZAQuietOnly(cs)) return YES;                 // leer sin marcar: sigue como no leído
    if (send && AZAHideTicks(cs)) send = NO;
    return %orig(cs, read, send, origin, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send isMarkedByUser:(BOOL)user error:(id *)err {
    if (read && AZAQuietOnly(cs)) return YES;                 // leer sin marcar: sigue como no leído
    if (send && AZAHideTicks(cs)) send = NO;
    return %orig(cs, read, send, user, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send isMarkedByUser:(BOOL)user peripheralDeviceOrigin:(NSInteger)origin error:(id *)err {
    if (read && AZAQuietOnly(cs)) return YES;                 // leer sin marcar: sigue como no leído
    if (send && AZAHideTicks(cs)) send = NO;
    return %orig(cs, read, send, user, origin, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send readSource:(NSInteger)src error:(id *)err {
    if (read && AZAQuietOnly(cs)) return YES;                 // leer sin marcar: sigue como no leído
    if (send && AZAHideTicks(cs)) send = NO;
    return %orig(cs, read, send, src, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send readSource:(NSInteger)src peripheralDeviceOrigin:(NSInteger)origin error:(id *)err {
    if (read && AZAQuietOnly(cs)) return YES;                 // leer sin marcar: sigue como no leído
    if (send && AZAHideTicks(cs)) send = NO;
    return %orig(cs, read, send, src, origin, err);
}

// ---- Ocultar visto azul: ruta por mensaje ----
- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs isMarkedByUser:(BOOL)user {
    if (AZAHideTicks(cs)) return;
    %orig;
}
- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs isMarkedByUser:(BOOL)user peripheralDeviceOrigin:(NSInteger)origin {
    if (AZAHideTicks(cs)) return;
    %orig;
}

- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs readSource:(NSInteger)src {
    if (AZAHideTicks(cs)) return;
    %orig;
}
- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs readSource:(NSInteger)src peripheralDeviceOrigin:(NSInteger)origin {
    if (AZAHideTicks(cs)) return;
    %orig;
}

// ---- Ver estados sin que se note ----
- (void)markStatusAsSeen:(id)status sendReadReceipts:(BOOL)send skipUpdateChatSession:(BOOL)skip {
    if (AZAOn(@"status_stealth")) send = NO;
    %orig(status, send, skip);
}

%end

// ---- Ocultar "en línea" ----
static __weak id gPresence;           // para volver a avisar cuando cambia la opción
static NSString *gNick;
@interface NSObject (AZAPresenceSend)
- (void)sendPresenceWithNickname:(id)nick deviceAvailable:(BOOL)available;
@end
void AZAPresenceRefresh(void) {       // en el hilo principal
    id p = gPresence;
    Ivar v = p ? class_getInstanceVariable(object_getClass(p), "_queue") : NULL;
    dispatch_queue_t q = v ? (dispatch_queue_t)object_getIvar(p, v) : nil;
    if (!q || ![p respondsToSelector:@selector(lastSentPresence)]) return;
    BOOL front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    dispatch_async(q, ^{
        NSUInteger last = [p lastSentPresence];
        // Oculto y todavía "en línea": el gancho de abajo lo convierte en "ya no". Visible y con WhatsApp abierto: volver a salir.
        if (AZAOn(@"hide_online") ? last == 1 : (front && last == 3)) [p sendPresenceWithNickname:gNick deviceAvailable:YES];
    });
}

%hook XMPPPresenceControllerMain
// Si ya habíamos salido "en línea" (1) y la opción se prende con WhatsApp abierto,
// se avisa UNA vez que ya no (3); si no, quedarías en línea hasta cerrar la app.
- (void)sendPresenceWithNickname:(id)nick deviceAvailable:(BOOL)available {
    gPresence = self;
    gNick = [nick isKindOfClass:NSString.class] ? [nick copy] : nil;
    if (AZAOn(@"hide_online")) {
        if ([(id)self lastSentPresence] == 1) %orig(nick, NO);
        return;
    }
    %orig;
}
- (void)reallySendPresenceWithNickname:(id)nick presence:(NSInteger)presence {
    if (AZAOn(@"hide_online") && !(presence == 3 && [(id)self lastSentPresence] == 1)) return;
    %orig;
}
%end

// ---- Ver estados sin que se note (servicio de estados) ----
%hook WAStatusXMPPService
- (void)sendReadReceiptsForStatuses:(id)statuses {
    if (AZAOn(@"status_stealth")) return;
    %orig;
}
%end

// (La etiqueta "Reenviado" se maneja en AZAForwarded.xm — no depende de WAMessage.)

// =====================================================================
// Protección anti-detección (viene activada de fábrica)
// Evita que WhatsApp "note" el tweak inyectado y el jailbreak/sideload.
// Baja el riesgo de banner y de baneo, pero NO lo elimina del todo.
// =====================================================================
%hook FBAppJobsDylibListener
// No reportar que se cargó un dylib inyectado (nuestro tweak)
- (void)dylibAnnouncer:(id)announcer didDetectDylibLoad:(id)load {
    if (AZAOn(@"antidetect")) return;
    %orig;
}
%end

%hook WASafeModeLogUploaderDependencies
// Reportar el dispositivo como NO jailbroken
- (BOOL)isDeviceJailbroken {
    if (AZAOn(@"antidetect")) return NO;
    return %orig;
}
%end
