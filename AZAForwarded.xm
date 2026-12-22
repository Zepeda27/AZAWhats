#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "AZALog.h"

// =====================================================================
// AZAWhats — Ocultar la etiqueta "Reenviado"
//
// La etiqueta NO depende de WAMessage, sino del modelo del globo. Se pinta
// según showsForwardedLabelInTimestampRow / showsForwardedLabelBeforeTimestamp:
// (en la fila de la hora) y hasForwardedSlicesAboveContent: (arriba del texto).
// Enganchamos esos getters en TODAS las clases que los tengan y devolvemos NO
// cuando el interruptor está prendido.
//
// Llave: hide_forwarded.
// =====================================================================

static BOOL AZAFwdOn(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"hide_forwarded"];
}

static NSMutableDictionary<NSString *, NSValue *> *gAZAFwd0;   // getters sin args
static NSMutableDictionary<NSString *, NSValue *> *gAZAFwd1;   // getters con 1 arg

static BOOL AZAFwdRepl0(id self, SEL _cmd) {
    if (AZAFwdOn()) return NO;
    Class k = object_getClass(self);
    while (k) {
        NSValue *v = gAZAFwd0[[NSString stringWithFormat:@"%s::%s", class_getName(k), sel_getName(_cmd)]];
        if (v) { BOOL (*o)(id, SEL) = (BOOL (*)(id, SEL))[v pointerValue]; return o(self, _cmd); }
        k = class_getSuperclass(k);
    }
    return NO;
}

static BOOL AZAFwdRepl1(id self, SEL _cmd, id a) {
    if (AZAFwdOn()) return NO;
    Class k = object_getClass(self);
    while (k) {
        NSValue *v = gAZAFwd1[[NSString stringWithFormat:@"%s::%s", class_getName(k), sel_getName(_cmd)]];
        if (v) { BOOL (*o)(id, SEL, id) = (BOOL (*)(id, SEL, id))[v pointerValue]; return o(self, _cmd, a); }
        k = class_getSuperclass(k);
    }
    return NO;
}

static void AZAFwdSwizzle(SEL sel, IMP repl, NSMutableDictionary *store, int *cnt, NSMutableArray *names) {
    unsigned int n = 0;
    Class *cls = objc_copyClassList(&n);
    if (!cls) return;
    for (unsigned int i = 0; i < n; i++) {
        Class c = cls[i];
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        if (!ms) continue;
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(ms[j]) == sel) {
                const char *e = method_getTypeEncoding(ms[j]);
                if (e && (e[0] == 'c' || e[0] == 'B')) {   // devuelve BOOL
                    IMP o = method_getImplementation(ms[j]);
                    store[[NSString stringWithFormat:@"%s::%s", class_getName(c), sel_getName(sel)]] = [NSValue valueWithPointer:(const void *)o];
                    method_setImplementation(ms[j], repl);
                    (*cnt)++;
                    if (names.count < 10) [names addObject:[NSString stringWithUTF8String:class_getName(c)]];
                }
                break;
            }
        }
        free(ms);
    }
    free(cls);
}

%ctor {
    gAZAFwd0 = [NSMutableDictionary new];
    gAZAFwd1 = [NSMutableDictionary new];
    int c0 = 0, c1 = 0;
    NSMutableArray *n0 = [NSMutableArray array], *n1 = [NSMutableArray array];
    AZAFwdSwizzle(@selector(showsForwardedLabelInTimestampRow), (IMP)AZAFwdRepl0, gAZAFwd0, &c0, n0);
    AZAFwdSwizzle(@selector(hasForwardedSlicesAboveContent:),  (IMP)AZAFwdRepl1, gAZAFwd1, &c1, n1);
    AZAFwdSwizzle(@selector(showsForwardedLabelBeforeTimestamp:), (IMP)AZAFwdRepl1, gAZAFwd1, &c1, n1);
    AZALog(@"🧩 reenviado: label(0-arg) en %d clases (%@); slices(1-arg) en %d (%@)",
           c0, [n0 componentsJoinedByString:@","], c1, [n1 componentsJoinedByString:@","]);
}
