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
static uint32_t (*o_count)(void) = NULL;
static const char * (*o_name)(uint32_t) = NULL;
static const struct mach_header * (*o_header)(uint32_t) = NULL;
static intptr_t (*o_slide)(uint32_t) = NULL;

// índice visible -> índice real (saltando las imágenes escondidas)
static uint32_t AZARealIndex(uint32_t vis) {
    if (!o_count || !o_name) return vis;
    uint32_t total = o_count(), seen = 0;
    for (uint32_t i = 0; i < total; i++) {
        if (AZAHidden(o_name(i))) continue;
        if (seen == vis) return i;
        seen++;
    }
    return vis;
}

static uint32_t h_count(void) {
    if (!o_count) return 0;
    if (!gGhost) return o_count();
    uint32_t total = o_count(), hid = 0;
    for (uint32_t i = 0; i < total; i++) if (AZAHidden(o_name(i))) hid++;
    return total - hid;
}
static const char * h_name(uint32_t i) {
    if (!o_name) return NULL;
    return gGhost ? o_name(AZARealIndex(i)) : o_name(i);
}
static const struct mach_header * h_header(uint32_t i) {
    if (!o_header) return NULL;
    return gGhost ? o_header(AZARealIndex(i)) : o_header(i);
}
static intptr_t h_slide(uint32_t i) {
    if (!o_slide) return 0;
    return gGhost ? o_slide(AZARealIndex(i)) : o_slide(i);
}

%ctor {
    // Leer el flag una vez (default ON si la clave no existe todavía).
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"antidetect"];
    gGhost = (v == nil) ? YES : [v boolValue];

    struct rebinding r[4] = {
        { "_dyld_image_count",            (void *)h_count,  (void **)&o_count  },
        { "_dyld_get_image_name",         (void *)h_name,   (void **)&o_name   },
        { "_dyld_get_image_header",       (void *)h_header, (void **)&o_header },
        { "_dyld_get_image_vmaddr_slide", (void *)h_slide,  (void **)&o_slide  },
    };
    rebind_symbols(r, 4);
}
