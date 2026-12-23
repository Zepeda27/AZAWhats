#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <execinfo.h>
#import <fcntl.h>
#import <mach-o/dyld.h>
#import <signal.h>
#import <sys/ucontext.h>
#import <unistd.h>
#import "AZALog.h"

// =====================================================================
// AZAWhats — Anotar por qué se cerró WhatsApp
// Si se cierra de golpe, deja en un archivo el lugar del código donde pasó. Al
// volver a abrir se copia al registro (AZA › Registro). Son solo direcciones de
// código: nada de chats, nombres ni números. Después deja que WhatsApp y iOS
// hagan lo suyo, como siempre.
// =====================================================================

enum { kImages = 3, kFrames = 40 };                    // WhatsApp, SharedModules, AZAWhats
static uintptr_t gFrom[kImages], gTo[kImages];
static char gPath[1024], gStepPath[1024];
static const int kSignals[] = { SIGTRAP, SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE };
static struct sigaction gOld[32];
static NSUncaughtExceptionHandler *gNext;
static volatile sig_atomic_t gDone;

// Dentro de un cierre no se puede pedir memoria: todo a mano
static void AZAPut(int fd, const char *s) { size_t n = strlen(s); (void)!write(fd, s, n); }
static void AZAHexTo(int fd, uintptr_t v) {
    char b[19]; int i = 18; b[i] = 0;
    do { b[--i] = "0123456789abcdef"[v & 15]; v >>= 4; } while (v && i > 2);
    b[--i] = 'x'; b[--i] = '0';
    AZAPut(fd, b + i);
}
static void AZAPlaceTo(int fd, uintptr_t pc) {
    pc &= 0x0000000fffffffffULL;                       // sin la firma de punteros
    for (int i = 0; i < kImages; i++)
        if (pc >= gFrom[i] && pc < gTo[i]) { AZAPut(fd, " "); AZAPut(fd, i == 0 ? "W" : i == 1 ? "S" : "AZA"); AZAPut(fd, "+"); AZAHexTo(fd, pc - gFrom[i]); return; }
    AZAPut(fd, " ios");
}
static void AZASignal(int sig, siginfo_t *info, void *ctx) {
    if (!gDone) {
        gDone = 1;
        int fd = open(gPath, O_WRONLY | O_CREAT | O_APPEND, 0600);
        if (fd >= 0) {
            char n[4] = { (char)('0' + sig / 10), (char)('0' + sig % 10), 0 };
            AZAPut(fd, "señal "); AZAPut(fd, n); AZAPut(fd, ":");
#if defined(__arm64__)
            ucontext_t *u = ctx;
            if (u && u->uc_mcontext) {
                AZAPlaceTo(fd, (uintptr_t)__darwin_arm_thread_state64_get_pc(u->uc_mcontext->__ss));
                AZAPlaceTo(fd, (uintptr_t)__darwin_arm_thread_state64_get_lr(u->uc_mcontext->__ss));
            }
#endif
            AZAPut(fd, " |");
            void *f[kFrames];
            int c = backtrace(f, kFrames);
            for (int i = 0; i < c; i++) AZAPlaceTo(fd, (uintptr_t)f[i]);
            AZAPut(fd, "\n");
            close(fd);
        }
    }
    sigaction(sig, &gOld[sig], NULL);                  // que siga el que estaba antes
    if (sig == SIGABRT || (info && info->si_code <= 0)) raise(sig);   // no se repite sola al volver
}
static void AZAException(NSException *e) {
    int fd = gDone ? -1 : open(gPath, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd >= 0) {
        AZAPut(fd, "excepción "); AZAPut(fd, e.name.UTF8String ?: "?"); AZAPut(fd, ":");
        // Del motivo, solo clase y método: puede traer textos de la persona
        NSRange r = [e.reason ?: @"" rangeOfString:@"[-+]\\[[A-Za-z0-9_.$]+ [A-Za-z0-9_:]+\\]" options:NSRegularExpressionSearch];
        if (r.location != NSNotFound) { AZAPut(fd, " "); AZAPut(fd, [e.reason substringWithRange:r].UTF8String); }
        AZAPut(fd, " |");
        NSUInteger n = 0;
        for (NSNumber *a in e.callStackReturnAddresses) { if (n++ >= kFrames) break; AZAPlaceTo(fd, a.unsignedLongValue); }
        AZAPut(fd, "\n");
        close(fd);
        gDone = 1;
    }
    if (gNext) gNext(e);
}

static void AZAImage(int k, const void *head) {
    const struct mach_header_64 *h = head;
    const struct load_command *lc = (const void *)(h + 1);
    for (uint32_t j = 0; j < h->ncmds; j++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
        const struct segment_command_64 *s = (const void *)lc;
        if (lc->cmd != LC_SEGMENT_64 || strcmp(s->segname, "__TEXT")) continue;
        gFrom[k] = (uintptr_t)h; gTo[k] = (uintptr_t)h + s->vmsize;
    }
}
static void AZAWatch(void) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *p = _dyld_get_image_name(i), *n = p ? strrchr(p, '/') : NULL;
        const void *h = _dyld_get_image_header(i);
        if (!n || !h) continue;
        if (!strcmp(n, "/WhatsApp")) AZAImage(0, h); else if (!strcmp(n, "/SharedModules")) AZAImage(1, h);
    }
    Dl_info me;                                        // el nombre propio está escondido (AZAGhost.xm)
    if (dladdr((const void *)AZASignal, &me) && me.dli_fbase) AZAImage(2, me.dli_fbase);
    void *warm[2]; backtrace(warm, 2);                 // la primera vez carga cosas: mejor ahora
    gNext = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(AZAException);
    struct sigaction a = { 0 };
    a.sa_sigaction = AZASignal;
    a.sa_flags = SA_SIGINFO;
    sigemptyset(&a.sa_mask);
    for (size_t i = 0; i < sizeof(kSignals) / sizeof(*kSignals); i++) sigaction(kSignals[i], &a, &gOld[kSignals[i]]);
}

void AZAStep(const char *what) {
    static const char *now;
    if (!gStepPath[0] || now == what || (now && what && !strcmp(now, what))) return;
    now = what;
    if (!what) { unlink(gStepPath); return; }
    int fd = open(gStepPath, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd >= 0) { AZAPut(fd, what); close(fd); }
}

__attribute__((constructor)) static void AZACrashLoad(void) {
    if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    NSString *p = [AZALogPath().stringByDeletingLastPathComponent stringByAppendingPathComponent:@"AZAWhats-cierre.txt"];
    strlcpy(gPath, p.fileSystemRepresentation, sizeof gPath);
    NSString *old = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
    if (old.length) {
        NSDate *when = [[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil] fileModificationDate];
        [NSFileManager.defaultManager removeItemAtPath:p error:nil];
        AZALog(@"💥 WhatsApp se cerró de golpe (%@): %@", when, [old substringToIndex:MIN(old.length, (NSUInteger)3000)]);
    }
    NSString *q = [AZALogPath().stringByDeletingLastPathComponent stringByAppendingPathComponent:@"AZAWhats-paso.txt"];
    strlcpy(gStepPath, q.fileSystemRepresentation, sizeof gStepPath);
    NSString *step = [NSString stringWithContentsOfFile:q encoding:NSUTF8StringEncoding error:nil];
    if (step.length) { unlink(gStepPath); AZALog(@"💥 la última vez WhatsApp se cerró al: %@", step); }
    // Si la persona sale de WhatsApp o lo cierra a mano, no fue un error
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) { AZAStep(NULL); }];
    // Después de que WhatsApp ponga lo suyo
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ AZAWatch(); });
    }];
}
