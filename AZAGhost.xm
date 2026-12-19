#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <string.h>
#import <dlfcn.h>

// =====================================================================
// AZAWhats — "Modo Fantasma" de dylibs (igual que Watusi)
// Esconde las librerías del tweak y del motor (CydiaSubstrate) de la
// lista de imágenes cargadas, para que WhatsApp no detecte el tweak.
// Además neutraliza el alert de "dispositivo jailbroken no soportado".
// Se controla con el interruptor "antidetect" (activado de fábrica).
// =====================================================================

// MSHookFunction se resuelve en tiempo de ejecución (CydiaSubstrate inyectado),
// así no depende de la librería al compilar.
typedef void (*MSHookFunction_t)(void *symbol, void *hook, void **old);

static inline BOOL ghostOn(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"antidetect"];
}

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

// ---- originales guardados ----
static uint32_t (*o_count)(void);
static const char * (*o_name)(uint32_t);
static const struct mach_header * (*o_header)(uint32_t);
static intptr_t (*o_slide)(uint32_t);
static void (*o_jbAlert)(id);

// índice visible -> índice real (saltando las imágenes escondidas)
static uint32_t AZARealIndex(uint32_t vis) {
    uint32_t total = o_count(), seen = 0;
    for (uint32_t i = 0; i < total; i++) {
        if (AZAHidden(o_name(i))) continue;
        if (seen == vis) return i;
        seen++;
    }
    return vis;
}

static uint32_t h_count(void) {
    if (!ghostOn()) return o_count();
    uint32_t total = o_count(), hid = 0;
    for (uint32_t i = 0; i < total; i++) if (AZAHidden(o_name(i))) hid++;
    return total - hid;
}
static const char * h_name(uint32_t i) {
    return ghostOn() ? o_name(AZARealIndex(i)) : o_name(i);
}
static const struct mach_header * h_header(uint32_t i) {
    return ghostOn() ? o_header(AZARealIndex(i)) : o_header(i);
}
static intptr_t h_slide(uint32_t i) {
    return ghostOn() ? o_slide(AZARealIndex(i)) : o_slide(i);
}

// Alert "dispositivo jailbroken no soportado": no mostrarlo
static void h_jbAlert(id completion) {
    if (ghostOn()) return;
    if (o_jbAlert) o_jbAlert(completion);
}

%ctor {
    MSHookFunction_t Hook = (MSHookFunction_t)dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (!Hook) return;   // sin CydiaSubstrate no hay nada que hacer

    Hook((void *)_dyld_image_count,            (void *)h_count,  (void **)&o_count);
    Hook((void *)_dyld_get_image_name,         (void *)h_name,   (void **)&o_name);
    Hook((void *)_dyld_get_image_header,       (void *)h_header, (void **)&o_header);
    Hook((void *)_dyld_get_image_vmaddr_slide, (void *)h_slide,  (void **)&o_slide);

    void *jb = dlsym(RTLD_DEFAULT, "WAPresentJailbrokenDeviceNotSupportedAlertViewIfNeededWithCompletion");
    if (jb) Hook(jb, (void *)h_jbAlert, (void **)&o_jbAlert);
}
