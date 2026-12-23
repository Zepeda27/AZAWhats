#import <Foundation/Foundation.h>

// El menú avisa cada cambio con esta notificación (object = llave).
static NSString *const kAZAPrefChanged = @"AZAPrefChanged";

// Opciones del menú que todavía no están conectadas: se ven como "Próximamente"
// y no se pueden activar. Al conectar una, quitarla de esta lista.
static inline NSArray<NSString *> *AZAPendingKeys(void) {
    return @[
            @"auto_reply",
            @"translator", @"time_capsule", @"search_by_date", @"self_destruct",
            @"audio_speed", @"file_viewer", @"transcribe_audio", @"pip_video",
            @"chat_bubble", @"intruder_photo", @"emergency_wipe",
            @"theme_per_chat", @"sounds", @"fake_location",
            @"fake_route", @"saved_locations", @"location_history", @"fake_contact",
            @"background_mode",
    ];
}
static inline BOOL AZAPending(NSString *key) {
    static NSSet *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSSet setWithArray:AZAPendingKeys()]; });
    return key && [s containsObject:key];
}

// Llaves que prende de golpe el Modo Fantasma.
static inline NSArray<NSString *> *AZAGhostKeys(void) {
    return @[ @"hide_typing", @"hide_bluetick", @"hide_online", @"hide_audio_mic", @"status_stealth" ];
}

#ifdef __cplusplus
extern "C" {
#endif
BOOL AZAScheduleOn(NSString *key);        // AZAPrivacy.m: lo oculta el horario en este momento
#ifdef __cplusplus
}
#endif

// ¿La persona la tiene prendida en el menú? Las de privacidad también cuentan con el Modo Fantasma.
static inline BOOL AZAPrefSet(NSString *key) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d boolForKey:key]) return YES;
    return [d boolForKey:@"ghost_mode"] && [AZAGhostKeys() containsObject:key];
}
// ¿Está activa ahora? Lo del menú, o lo que toca por horario.
static inline BOOL AZAPrefOn(NSString *key) { return AZAPrefSet(key) || AZAScheduleOn(key); }
