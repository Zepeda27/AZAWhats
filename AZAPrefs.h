#import <Foundation/Foundation.h>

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
