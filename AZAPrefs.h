#import <Foundation/Foundation.h>

// El menú avisa cada cambio con esta notificación (object = llave).
static NSString *const kAZAPrefChanged = @"AZAPrefChanged";

// Opciones del menú que todavía no están conectadas: se ven como "Próximamente"
// y no se pueden activar. Al conectar una, quitarla de esta lista.
static inline BOOL AZAPending(NSString *key) {
    static NSSet *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[
            @"scheduled_avail", @"exceptions", @"status_ring", @"schedule_msg", @"auto_reply",
            @"translator", @"time_capsule", @"chat_stats", @"search_by_date", @"self_destruct",
            @"audio_speed", @"record_calls", @"file_viewer", @"transcribe_audio", @"pip_video",
            @"chat_bubble", @"panic_gesture", @"intruder_photo", @"emergency_wipe",
            @"theme_per_chat", @"sounds", @"nav_bar", @"block_ads", @"fake_location",
            @"fake_route", @"saved_locations", @"location_history", @"fake_contact",
            @"backup_export", @"backup_import", @"backup_auto", @"background_mode",
            @"open_links", @"aza_news",
        ]];
    });
    return key && [s containsObject:key];
}

// Llaves que prende de golpe el Modo Fantasma.
static inline NSArray<NSString *> *AZAGhostKeys(void) {
    return @[ @"hide_typing", @"hide_bluetick", @"hide_online", @"hide_audio_mic", @"status_stealth" ];
}

// ¿Está activa esta opción? Las de privacidad también cuentan si el Modo Fantasma está prendido.
static inline BOOL AZAPrefOn(NSString *key) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d boolForKey:key]) return YES;
    return [d boolForKey:@"ghost_mode"] && [AZAGhostKeys() containsObject:key];
}
