#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =====================================================================
// AZAWhats — funciones reales conectadas a WhatsApp 26.49.74
// Cada gancho solo actúa si su interruptor está PRENDIDO en el menú.
// Apagados por defecto = seguro, no cambia nada hasta que vos lo actives.
// =====================================================================

static inline BOOL AZAOn(NSString *k) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:k];
}

// ---- Ocultar "escribiendo…" / "grabando…" y Visto azul ----
%hook WAChatManager

// No enviar el estado de "escribiendo/grabando"
- (void)changeOutgoingChatState:(NSInteger)state forChatJID:(id)jid {
    if (AZAOn(@"hide_typing")) return;
    %orig;
}
- (void)changeOutgoingChatState:(NSInteger)state forChatJID:(id)jid needsChatStateUpdate:(BOOL)needs isMetaAIMentioned:(BOOL)ai mentionedAgentJID:(id)agent {
    if (AZAOn(@"hide_typing")) return;
    %orig;
}

// No enviar el visto azul (read receipt)
- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs isMarkedByUser:(BOOL)user {
    if (AZAOn(@"hide_bluetick")) return;
    %orig;
}
- (void)sendReadReceiptsForMessagesBeforeAndIncludingMessage:(id)msg inChatSession:(id)cs isMarkedByUser:(BOOL)user peripheralDeviceOrigin:(id)origin {
    if (AZAOn(@"hide_bluetick")) return;
    %orig;
}

// Ver estados sin que se note (no mandar el "visto" del estado)
- (void)markStatusAsSeen:(id)status sendReadReceipts:(BOOL)send skipUpdateChatSession:(BOOL)skip {
    if (AZAOn(@"status_stealth")) send = NO;
    %orig(status, send, skip);
}

%end

// ---- Ocultar "en línea" ----
%hook XMPPPresenceControllerMain
- (void)sendPresenceWithNickname:(id)nick deviceAvailable:(BOOL)available {
    if (AZAOn(@"hide_online")) return;   // no transmitir presencia "disponible"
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
