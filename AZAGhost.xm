#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <string.h>
#import "fishhook.h"

// =====================================================================
// AZAWhats — "Modo Fantasma" de dylibs (misma técnica que Watusi)
// Usa fishhook (_fr_rebind_symbols) para reescribir las referencias a
// _dyld_image_count / _dyld_get_image_name / etc. en TODAS las imágenes,
// escondiendo las librerías del tweak y del motor (CydiaSubstrate) de la
// enumeración de imágenes. Así WhatsApp no detecta el tweak.
// Controlado por el interruptor "antidetect" (activado de fábrica).
// Se aplica al iniciar la app (si lo cambiás, reiniciá WhatsApp).
// =====================================================================

// Flag cacheado una sola vez al arranque (NO leer NSUserDefaults en el
// camino caliente de dyld: se llama muy temprano y muy seguido).
static BOOL gGhost = YES;

// ¿Esta imagen es de un tweak y hay que esconderla?
static BOOL AZAHidden(const char *n) {
    if (!n) return NO;
    static const char *bad[] = {
        "AZAWhats", "AZAShareFix", "CydiaSubstrate", "MobileSubstrate",
        "libsubstrate", "Substrate", "Watusi", "WatusiExt", "TweakInject",
        "libhooker", "ellekit", "RocketBootstrap", "Cephei", NULL
    };
    for (int i = 0; bad[i]; i++) if (strstr(n, bad[i])) return YES;
    return NO;
}

// ---- originales guardados (los rellena fishhook) ----
static const char * (*o_name)(uint32_t) = NULL;

// Nombre benigno para las imágenes del tweak (lo que lee la detección de
// WhatsApp). Vacío = no coincide con ningún patrón de tweak, y es inofensivo.
static const char *AZA_FAKE = "";

// IMPORTANTE: NO tocamos _dyld_image_count / _header / _slide ni remapeamos
// índices. El runtime de ObjC/Swift usa esas funciones para cargar clases;
// si cambiamos el conteo o los índices, recibe una imagen equivocada y crashea
// (p.ej. al cargar la tabla de países en el registro). Solo enmascaramos el
// NOMBRE de las imágenes del tweak, manteniendo el índice real intacto.
static const char * h_name(uint32_t i) {
    if (!o_name) return NULL;
    const char *n = o_name(i);
    if (gGhost && AZAHidden(n)) return AZA_FAKE;   // esconder solo el nombre
    return n;
}

%ctor {
    // Leer el flag una vez (default ON si la clave no existe todavía).
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"antidetect"];
    gGhost = (v == nil) ? YES : [v boolValue];

    struct rebinding r[1] = {
        { "_dyld_get_image_name", (void *)h_name, (void **)&o_name },
    };
    rebind_symbols(r, 1);
}
