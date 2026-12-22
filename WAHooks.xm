#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — funciones reales conectadas a WhatsApp 26.49.74
// Cada gancho solo actúa si su interruptor está PRENDIDO en el menú.
// Apagados por defecto = seguro.
// =====================================================================

static inline BOOL AZAOn(NSString *k) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:k];
}

%hook WAChatManager

// ---- Ocultar "escribiendo…" / "grabando…" ----
- (void)changeOutgoingChatState:(NSInteger)state forChatJID:(id)jid {
    if (AZAOn(@"hide_typing")) return;
    %orig;
}
- (void)changeOutgoingChatState:(NSInteger)state forChatJID:(id)jid needsChatStateUpdate:(BOOL)needs isMetaAIMentioned:(BOOL)ai mentionedAgentJID:(id)agent {
    if (AZAOn(@"hide_typing")) return;
    %orig;
}

// ---- Ocultar visto azul: ruta al abrir el chat (marcar leído) ----
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send error:(id *)err {
    if (AZAOn(@"hide_bluetick")) send = NO;
    return %orig(cs, read, send, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send peripheralDeviceOrigin:(NSInteger)origin error:(id *)err {
    if (AZAOn(@"hide_bluetick")) send = NO;
    return %orig(cs, read, send, origin, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send isMarkedByUser:(BOOL)user error:(id *)err {
    if (AZAOn(@"hide_bluetick")) send = NO;
    return %orig(cs, read, send, user, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send isMarkedByUser:(BOOL)user peripheralDeviceOrigin:(NSInteger)origin error:(id *)err {
    if (AZAOn(@"hide_bluetick")) send = NO;
    return %orig(cs, read, send, user, origin, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send readSource:(NSInteger)src error:(id *)err {
    if (AZAOn(@"hide_bluetick")) send = NO;
    return %orig(cs, read, send, src, err);
}
- (BOOL)markChatSessions:(id)cs read:(BOOL)read sendReadReceipts:(BOOL)send readSource:(NSInteger)src peripheralDeviceOrigin:(NSInteger)origin error:(id *)err {
    if (AZAOn(@"hide_bluetick")) send = NO;
    return %orig(cs, read, send, src, origin, err);
}

// ---- Ocultar visto azul: ruta por mensaje ----
- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs isMarkedByUser:(BOOL)user {
    if (AZAOn(@"hide_bluetick")) return;
    %orig;
}
- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs isMarkedByUser:(BOOL)user peripheralDeviceOrigin:(NSInteger)origin {
    if (AZAOn(@"hide_bluetick")) return;
    %orig;
}

// ---- Ver estados sin que se note ----
- (void)markStatusAsSeen:(id)status sendReadReceipts:(BOOL)send skipUpdateChatSession:(BOOL)skip {
    if (AZAOn(@"status_stealth")) send = NO;
    %orig(status, send, skip);
}

%end

// ---- Ocultar "en línea" ----
%hook XMPPPresenceControllerMain
- (void)sendPresenceWithNickname:(id)nick deviceAvailable:(BOOL)available {
    if (AZAOn(@"hide_online")) return;
    %orig;
}
- (void)reallySendPresenceWithNickname:(id)nick presence:(NSInteger)presence {
    if (AZAOn(@"hide_online")) return;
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

// ---- Ocultar la etiqueta "Reenviado" / "Reenviado muchas veces" ----
// La etiqueta se pinta mirando isForwarded Y forwardScore (nº de reenvíos),
// así que hay que anular los dos.
%hook WAMessage
- (BOOL)isForwarded {
    if (AZAOn(@"hide_forwarded")) return NO;
    return %orig;
}
- (BOOL)isForwardedPTT {
    if (AZAOn(@"hide_forwarded")) return NO;
    return %orig;
}
- (BOOL)isFrequentlyForwarded {
    if (AZAOn(@"hide_forwarded")) return NO;
    return %orig;
}
- (NSInteger)forwardScore {
    if (AZAOn(@"hide_forwarded")) return 0;
    return %orig;
}
%end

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
