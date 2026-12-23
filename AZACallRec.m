#import "AZACallRec.h"
#import "AZAVault.h"
#import "AZAPrefs.h"
#import "AZATheme.h"
#import "AZALog.h"
#import <AudioToolbox/AudioToolbox.h>
#import <QuickLook/QuickLook.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <mach/mach.h>
#import <objc/runtime.h>
#import <stdatomic.h>

// =====================================================================
// AZAWhats — Grabar llamadas, SIEMPRE con pitido (call_rec)
// (revisado en WhatsApp 26.49.75)
//
// Las llamadas usan una AudioUnit de iOS:
//   AudioUnitRender(unidad, bus 1)          -> lo que capta el micrófono
//   AudioUnitSetProperty(SetRenderCallback) -> función que entrega la otra voz
// Aquí se copian las dos y se mezclan en un .m4a.
//
// El pitido se suma al micrófono ANTES de que WhatsApp lo mande, así que lo oye
// la otra persona; y no se graba nada hasta que el primer pitido haya salido.
// Con tu micrófono silenciado no saldría: se espera a que lo prendas.
// No hay opción para quitarlo: avisar es parte de la función.
// Sin la opción prendida no se toca nada del audio.
// =====================================================================

static NSString *const kCalls = @"Llamadas";
static NSString *const kCallsChanged = @"AZACallsChanged";
static NSString *T(NSString *es, NSString *en) { return [AZATheme t:es en:en]; }

#pragma mark - Audio (hilos de tiempo real: sin ObjC, sin candados, sin pedir memoria)

typedef struct {
    _Atomic(AudioUnit) unit;
    AudioStreamBasicDescription mic, spk;
    _Atomic int hasSpk;
    int micAsk, spkAsk;                 // último pitido atendido
    int64_t micPos, spkPos;             // muestra del pitido en curso; -1 = callado
} AZAUnit;
typedef struct { AURenderCallback proc; void *ref; AZAUnit *u; } AZAWrap;

#define kUnits 8
static AZAUnit gUnits[kUnits];
static _Atomic(AZAUnit *) gMic, gSpk;   // de qué unidad se toma el micrófono y la otra voz
static atomic_int gPref, gLive, gRec, gBroken;   // opción prendida / hay llamada / ya se puede grabar / no se pudo crear el archivo
static atomic_int gAsk, gAskTwo, gBeeps, gMicSeen, gSpkSeen;
static atomic_int gMicRate, gSpkRate;

#define kRing (1 << 17)                 // 2.7 s a 48 kHz
typedef struct { float d[kRing]; _Atomic uint32_t w, r; } AZARing;
static AZARing gM, gS;

static void AZAPush(AZARing *q, const float *x, uint32_t n) {
    uint32_t w = atomic_load_explicit(&q->w, memory_order_relaxed), r = atomic_load_explicit(&q->r, memory_order_acquire);
    if (kRing - (w - r) < n) return;    // lleno: se pierde este pedacito
    for (uint32_t i = 0; i < n; i++) q->d[(w + i) & (kRing - 1)] = x[i];
    atomic_store_explicit(&q->w, w + n, memory_order_release);
}
static uint32_t AZAReady(AZARing *q) { return atomic_load_explicit(&q->w, memory_order_acquire) - atomic_load_explicit(&q->r, memory_order_relaxed); }
static void AZATake(AZARing *q, float *x, uint32_t n) {
    uint32_t r = atomic_load_explicit(&q->r, memory_order_relaxed);
    if (x) for (uint32_t i = 0; i < n; i++) x[i] = q->d[(r + i) & (kRing - 1)];
    atomic_store_explicit(&q->r, r + n, memory_order_release);
}

// 1 = enteros de 16 bits, 2 = float de 32, 0 = otro (no se graba)
static int AZAKind(const AudioStreamBasicDescription *f) {
    if (f->mFormatID != kAudioFormatLinearPCM || f->mSampleRate < 8000 || (f->mFormatFlags & kAudioFormatFlagIsBigEndian)) return 0;
    if ((f->mFormatFlags & kAudioFormatFlagIsFloat) && f->mBitsPerChannel == 32) return 2;
    return (f->mFormatFlags & kAudioFormatFlagIsSignedInteger) && f->mBitsPerChannel == 16 ? 1 : 0;
}
static uint32_t AZAFrames(const AudioBuffer *b, int kind, uint32_t n) {
    uint32_t have = b->mDataByteSize / ((kind == 1 ? 2 : 4) * MAX(1u, (uint32_t)b->mNumberChannels));
    return MIN(n, have);
}

// Pitido suave: 1400 Hz, 0.2 s, con entrada y salida graduales. El primero es doble.
static float AZATone(int64_t i, double rate, int two, int *over) {
    double t = i / rate, len = 0.2, gap = 0.15;
    *over = t >= (two ? 2 * len + gap : len);
    if (two && t >= len + gap) t -= len + gap;
    if (*over || t >= len) return 0;
    double fade = MIN(1.0, MIN(t, len - t) / 0.015);
    return (float)(sin(2 * M_PI * 1400 * t) * fade);
}
// Suma el pitido al audio. Devuelve 1 cuando acaba de terminar.
static int AZABeep(AudioBufferList *io, const AudioStreamBasicDescription *f, uint32_t n, float vol, int *seen, int64_t *pos) {
    int ask = atomic_load(&gAsk);
    if (ask != *seen) { *seen = ask; *pos = 0; }
    if (*pos < 0) return 0;
    int kind = AZAKind(f), two = atomic_load(&gAskTwo), over = 0;
    for (UInt32 k = 0; k < io->mNumberBuffers; k++) {
        AudioBuffer *b = &io->mBuffers[k];
        if (!b->mData) continue;
        uint32_t ch = MAX(1u, (uint32_t)b->mNumberChannels), m = AZAFrames(b, kind, n);
        for (uint32_t i = 0; i < m; i++) {
            float s = AZATone(*pos + i, f->mSampleRate, two, &over) * vol;
            for (uint32_t c = 0; c < ch; c++) {
                if (kind == 1) { int16_t *p = (int16_t *)b->mData + i * ch + c; float v = *p + s * 32767; *p = (int16_t)MAX(-32768, MIN(32767, v)); }
                else { float *p = (float *)b->mData + i * ch + c; *p = MAX(-1, MIN(1, *p + s)); }
            }
        }
    }
    *pos += n;
    AZATone(*pos, f->mSampleRate, two, &over);
    if (!over) return 0;
    *pos = -1;
    return 1;
}
// Pasa el audio (un canal) a la cola
static void AZACopy(const AudioBufferList *io, const AudioStreamBasicDescription *f, uint32_t n, AZARing *q) {
    int kind = AZAKind(f);
    const AudioBuffer *b = &io->mBuffers[0];
    if (!kind || !io->mNumberBuffers || !b->mData) return;
    uint32_t ch = MAX(1u, (uint32_t)b->mNumberChannels), m = AZAFrames(b, kind, n);
    float t[512];
    for (uint32_t at = 0; at < m; ) {
        uint32_t c = MIN(512u, m - at);
        for (uint32_t i = 0; i < c; i++)
            t[i] = kind == 1 ? ((const int16_t *)b->mData)[(at + i) * ch] / 32768.0f : ((const float *)b->mData)[(at + i) * ch];
        AZAPush(q, t, c);
        at += c;
    }
}

static AZAUnit *AZAFind(AudioUnit u, int make) {
    for (int i = 0; i < kUnits; i++) if (atomic_load(&gUnits[i].unit) == u) return &gUnits[i];
    if (!make) return NULL;
    static int next = 0;
    AZAUnit *x = &gUnits[next++ % kUnits];
    atomic_store(&x->unit, NULL);
    memset(&x->mic, 0, sizeof x->mic); memset(&x->spk, 0, sizeof x->spk);
    atomic_store(&x->hasSpk, 0);
    x->micPos = x->spkPos = -1;
    x->micAsk = x->spkAsk = atomic_load(&gAsk);
    atomic_store(&x->unit, u);
    return x;
}

// ---- Bocina: la otra voz ----
static OSStatus AZASpeaker(void *ref, AudioUnitRenderActionFlags *fl, const AudioTimeStamp *ts, UInt32 bus, UInt32 n, AudioBufferList *io) {
    AZAWrap *w = ref;
    OSStatus r = w->proc(w->ref, fl, ts, bus, n, io);
    if (r != noErr || !io || !atomic_load(&gLive)) return r;
    AZAUnit *u = w->u, *mine = atomic_load(&gSpk);
    if (!AZAKind(&u->spk)) return r;
    if (!mine || (mine != u && atomic_load(&gMic) == u)) { atomic_store(&gSpk, u); mine = u; }
    if (mine != u) return r;
    atomic_store(&gSpkSeen, 1);
    atomic_store(&gSpkRate, (int)u->spk.mSampleRate);
    if (atomic_load(&gRec)) AZACopy(io, &u->spk, n, &gS);          // antes del pitido: ese ya viene en el micrófono
    AZABeep(io, &u->spk, n, 0.03f, &u->spkAsk, &u->spkPos);        // para que tú también lo oigas
    return r;
}

// ---- Micrófono ----
static OSStatus (*oRender)(AudioUnit, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *);
static OSStatus nRender(AudioUnit unit, AudioUnitRenderActionFlags *fl, const AudioTimeStamp *ts, UInt32 bus, UInt32 n, AudioBufferList *io) {
    OSStatus r = oRender(unit, fl, ts, bus, n, io);
    if (r != noErr || bus != 1 || !io || !atomic_load(&gLive)) return r;
    AZAUnit *u = AZAFind(unit, 0);
    if (!u || !AZAKind(&u->mic)) return r;
    AZAUnit *mine = atomic_load(&gMic);
    if (!mine || (mine != u && atomic_load(&u->hasSpk) && !atomic_load(&mine->hasSpk))) { atomic_store(&gMic, u); mine = u; }
    int done = AZABeep(io, &u->mic, n, 0.08f, &u->micAsk, &u->micPos);
    if (mine != u) return r;
    atomic_store(&gMicSeen, 1);
    atomic_store(&gMicRate, (int)u->mic.mSampleRate);
    if (atomic_load(&gRec)) AZACopy(io, &u->mic, n, &gM);
    if (done) atomic_fetch_add(&gBeeps, 1);
    return r;
}

// ---- Preparación de la unidad (hilo normal) ----
static OSStatus (*oSet)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);
static OSStatus nSet(AudioUnit unit, AudioUnitPropertyID id, AudioUnitScope scope, AudioUnitElement el, const void *data, UInt32 size) {
    if (!atomic_load(&gPref) || !data) return oSet(unit, id, scope, el, data, size);
    if (id == kAudioOutputUnitProperty_EnableIO) AZAFind(unit, 1);        // solo unidades de entrada/salida, como la de las llamadas
    AZAUnit *u = AZAFind(unit, 0);
    if (u && id == kAudioUnitProperty_StreamFormat && size >= sizeof(AudioStreamBasicDescription)) {
        OSStatus r = oSet(unit, id, scope, el, data, size);
        if (r == noErr && scope == kAudioUnitScope_Output && el == 1) u->mic = *(const AudioStreamBasicDescription *)data;
        if (r == noErr && scope == kAudioUnitScope_Input && el == 0) u->spk = *(const AudioStreamBasicDescription *)data;
        return r;
    }
    if (u && id == kAudioUnitProperty_SetRenderCallback && el == 0 && size == sizeof(AURenderCallbackStruct)
        && ((const AURenderCallbackStruct *)data)->inputProc) {
        const AURenderCallbackStruct *was = data;
        AZAWrap *w = malloc(sizeof *w);                               // vive lo que viva la unidad; son 24 bytes por llamada
        if (w) {
            *w = (AZAWrap){ was->inputProc, was->inputProcRefCon, u };
            AURenderCallbackStruct mineCb = { AZASpeaker, w };
            OSStatus r = oSet(unit, id, scope, el, &mineCb, size);
            if (r == noErr) { atomic_store(&u->hasSpk, 1); return r; }
            free(w);
        }
    }
    return oSet(unit, id, scope, el, data, size);
}

// Cambia la función que WhatsApp importa del sistema, solo en su ejecutable
static BOOL AZAImport(const char *name, void *repl, void **orig) {
    const struct mach_header_64 *h = NULL; intptr_t slide = 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct mach_header *x = _dyld_get_image_header(i);
        if (x && x->magic == MH_MAGIC_64 && x->filetype == MH_EXECUTE) { h = (const void *)x; slide = _dyld_get_image_vmaddr_slide(i); break; }
    }
    if (!h) return NO;
    const struct segment_command_64 *link = NULL; const struct symtab_command *st = NULL; const struct dysymtab_command *dy = NULL;
    const uint8_t *p = (const uint8_t *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++, p += ((const struct load_command *)p)->cmdsize) {
        uint32_t c = ((const struct load_command *)p)->cmd;
        if (c == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)p)->segname, "__LINKEDIT")) link = (const void *)p;
        else if (c == LC_SYMTAB) st = (const void *)p;
        else if (c == LC_DYSYMTAB) dy = (const void *)p;
    }
    if (!link || !st || !dy) return NO;
    uintptr_t base = (uintptr_t)slide + link->vmaddr - link->fileoff;
    const struct nlist_64 *syms = (const void *)(base + st->symoff);
    const char *strs = (const char *)(base + st->stroff);
    const uint32_t *ind = (const void *)(base + dy->indirectsymoff);
    p = (const uint8_t *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++, p += ((const struct load_command *)p)->cmdsize) {
        const struct segment_command_64 *seg = (const void *)p;
        if (seg->cmd != LC_SEGMENT_64) continue;
        const struct section_64 *s = (const void *)(seg + 1);
        for (uint32_t k = 0; k < seg->nsects; k++, s++) {
            uint32_t ty = s->flags & SECTION_TYPE;
            if (ty != S_NON_LAZY_SYMBOL_POINTERS && ty != S_LAZY_SYMBOL_POINTERS) continue;
            void **slot = (void **)((uintptr_t)slide + s->addr);
            for (uint64_t j = 0; j < s->size / 8; j++) {
                uint32_t x = ind[s->reserved1 + j];
                if (x & (INDIRECT_SYMBOL_ABS | INDIRECT_SYMBOL_LOCAL)) continue;
                const char *n = strs + syms[x].n_un.n_strx;
                if (n[0] != '_' || strcmp(n + 1, name)) continue;
                uintptr_t page = (uintptr_t)&slot[j] & ~(uintptr_t)(vm_page_size - 1);
                if (vm_protect(mach_task_self(), page, vm_page_size, 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return NO;
                *orig = slot[j];
                atomic_thread_fence(memory_order_seq_cst);
                slot[j] = repl;
                if (!strcmp(seg->segname, "__DATA_CONST")) vm_protect(mach_task_self(), page, vm_page_size, 0, VM_PROT_READ);
                return YES;
            }
        }
    }
    return NO;
}

#pragma mark - Archivo

static dispatch_queue_t gQueue;
static dispatch_source_t gTick;
static ExtAudioFileRef gFile;
static NSString *gTemp;
static int gFileRate;
static double gSeconds;

static void AZAOpen(int rate) {
    AudioStreamBasicDescription in = { rate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked, 4, 1, 4, 1, 32, 0 };
    if (gFile) {                                                      // cambió la salida (bocina, Bluetooth…) a mitad de llamada
        if (ExtAudioFileSetProperty(gFile, kExtAudioFileProperty_ClientDataFormat, sizeof in, &in) == noErr) gFileRate = rate;
        return;
    }
    NSString *dir = [AZAVault folder:kCalls];
    for (int plain = 0; plain < 2 && !gFile; plain++) {               // AAC; si no se puede, sin comprimir
        AudioStreamBasicDescription out = { rate, kAudioFormatMPEG4AAC, 0, 0, 0, 0, 1, 0, 0 };
        if (plain) out = (AudioStreamBasicDescription){ rate, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 2, 1, 2, 1, 16, 0 };
        gTemp = [dir stringByAppendingPathComponent:plain ? @".grabando.wav" : @".grabando.m4a"];
        OSStatus e = ExtAudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:gTemp], plain ? kAudioFileWAVEType : kAudioFileM4AType,
                                               &out, NULL, kAudioFileFlags_EraseFile, &gFile);
        if (e == noErr && !plain) {
            UInt32 soft = kAppleSoftwareAudioCodecManufacturer;       // el chip de audio lo usa la llamada
            ExtAudioFileSetProperty(gFile, kExtAudioFileProperty_CodecManufacturer, sizeof soft, &soft);
        }
        if (e == noErr) e = ExtAudioFileSetProperty(gFile, kExtAudioFileProperty_ClientDataFormat, sizeof in, &in);
        if (e != noErr) { AZALog(@"📼 no se pudo crear el archivo (%d, sin comprimir=%d)", (int)e, plain); if (gFile) ExtAudioFileDispose(gFile); gFile = NULL; }
    }
    gFileRate = gFile ? rate : 0;
    if (!gFile) { atomic_store(&gBroken, 1); atomic_store(&gRec, 0); }
    // Con la pantalla bloqueada también tiene que poder escribir
    if (gFile) [NSFileManager.defaultManager setAttributes:@{ NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication } ofItemAtPath:gTemp error:nil];
}

static void AZADrain(BOOL all) {
    int rate = atomic_load(&gMicRate), other = atomic_load(&gSpkRate) ?: rate;
    if (!rate) return;
    static float m[8192], s[8192 * 7];
    for (;;) {
        double k = (double)other / rate;
        uint32_t a = AZAReady(&gM), b = (uint32_t)(AZAReady(&gS) / k), lag = rate * 2 / 5;
        uint32_t n = MIN(a, b);
        // Si una de las dos voces no llega, no se espera más de 0.4 s: silencio de ese lado
        if (all) n = MAX(a, b);
        else if (MAX(a, b) - n > lag) n = MAX(a, b) - lag / 2;
        n = MIN(n, 8192u);
        if (!n || k > 6.5) return;
        uint32_t am = MIN(n, a), want = (uint32_t)(n * k), sm = MIN(want, AZAReady(&gS));
        memset(m, 0, n * sizeof(float)); memset(s, 0, (want + 1) * sizeof(float));
        AZATake(&gM, m, am); AZATake(&gS, s, sm);
        for (uint32_t i = 0; i < n; i++) {
            double x = i * k; uint32_t j = (uint32_t)x; float f = (float)(x - j);
            float v = m[i] + s[j] * (1 - f) + (f > 0 ? s[j + 1] * f : 0);
            m[i] = MAX(-1, MIN(1, v * 0.9f));
        }
        if (rate != gFileRate) AZAOpen(rate);
        if (!gFile) return;
        AudioBufferList l = { 1, { { 1, (UInt32)(n * 4), m } } };
        if (ExtAudioFileWrite(gFile, n, &l) == noErr) gSeconds += (double)n / rate;
    }
}

#pragma mark - Llamada

@interface NSObject (AZACall)
- (BOOL)isCallActive;
- (BOOL)isBotCall;
- (id)callDataManager;
- (id)currentCallData;
- (id)selfParticipant;
- (BOOL)isMuted;
- (BOOL)isGroupCall;
- (id)peerJID;
- (id)userContext;
- (id)nameDirectory;
- (NSString *)fullNameForJID:(id)jid;
@end
static id AZAGet(id o, SEL s) {
    if (![o respondsToSelector:s]) return nil;
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    return [o performSelector:s];
    #pragma clang diagnostic pop
}
static __weak id gManager;
static NSTimer *gWatch;
static NSString *gWho;
static double gLastAsk, gBegan;

static id AZACallData(void) { return AZAGet(AZAGet(gManager, @selector(callDataManager)), @selector(currentCallData)); }
static NSString *AZAWho(void) {
    id d = AZACallData();
    if ([d respondsToSelector:@selector(isGroupCall)] && [d isGroupCall]) return T(@"Llamada grupal", @"Group call");
    id jid = AZAGet(d, @selector(peerJID)), dir = AZAGet(AZAGet(gManager, @selector(userContext)), @selector(nameDirectory));
    NSString *n = jid && [dir respondsToSelector:@selector(fullNameForJID:)] ? [dir fullNameForJID:jid] : nil;
    if (![n isKindOfClass:NSString.class] || !n.length) return T(@"Llamada", @"Call");
    n = [[n componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:?%*|\"<>\n\r"]] componentsJoinedByString:@" "];
    return n.length > 60 ? [n substringToIndex:[n rangeOfComposedCharacterSequenceAtIndex:60].location] : n;
}

static void AZACallStop(void);
static void AZAWatch(void) {
    if (![gManager isCallActive]) { AZACallStop(); return; }
    if (atomic_load(&gBroken)) return;                                // sin grabación no hace falta pitar
    double now = CFAbsoluteTimeGetCurrent();
    id me = AZAGet(AZACallData(), @selector(selfParticipant));
    BOOL muted = [me respondsToSelector:@selector(isMuted)] && [me isMuted];
    BOOL first = atomic_load(&gBeeps) == 0;
    // Silenciado no lo oiría nadie: el pitido espera. Si el primero no salió, se repite enseguida.
    if (!muted && now - gLastAsk >= (first ? 3 : 15)) {
        gLastAsk = now;
        atomic_store(&gAskTwo, first);
        atomic_fetch_add(&gAsk, 1);
    }
    if (!first && !atomic_load(&gRec)) {
        AZATake(&gM, NULL, AZAReady(&gM)); AZATake(&gS, NULL, AZAReady(&gS));
        atomic_store(&gRec, 1);
        AZALog(@"📼 pitido enviado, grabando (mic %d Hz, voz %d Hz)", atomic_load(&gMicRate), atomic_load(&gSpkRate));
    }
    static double told;
    if (first && now - gBegan > 10 && told != gBegan) {
        told = gBegan;
        AZALog(@"📼 todavía sin grabar: micrófono=%d, voz=%d, silenciado=%d", atomic_load(&gMicSeen), atomic_load(&gSpkSeen), muted);
    }
}

static void AZACallStart(id manager) {
    if (gWatch || !atomic_load(&gPref)) return;
    gManager = manager;
    gWho = AZAWho();
    gLastAsk = 0; gBegan = CFAbsoluteTimeGetCurrent();
    atomic_store(&gRec, 0); atomic_store(&gBeeps, 0); atomic_store(&gMicSeen, 0); atomic_store(&gSpkSeen, 0);
    atomic_store(&gMicRate, 0); atomic_store(&gSpkRate, 0); atomic_store(&gMic, NULL); atomic_store(&gSpk, NULL); atomic_store(&gBroken, 0);
    atomic_store(&gLive, 1);
    gWatch = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) { AZAWatch(); }];
    [NSRunLoop.mainRunLoop addTimer:gWatch forMode:NSRunLoopCommonModes];
    gTick = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
    dispatch_source_set_timer(gTick, DISPATCH_TIME_NOW, NSEC_PER_SEC / 5, NSEC_PER_SEC / 20);
    dispatch_source_set_event_handler(gTick, ^{ if (atomic_load(&gRec)) AZADrain(NO); });
    dispatch_resume(gTick);
    AZALog(@"📼 llamada conectada: primero el pitido");
}

static NSDateFormatter *AZAStamp(void) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH-mm-ss";
    return f;
}
static void AZACallStop(void) {
    if (!gWatch) return;
    [gWatch invalidate]; gWatch = nil;
    dispatch_source_cancel(gTick); gTick = nil;
    BOOL had = atomic_exchange(&gRec, 0);
    atomic_store(&gLive, 0);
    NSString *who = gWho;
    UIApplication *app = UIApplication.sharedApplication;
    __block UIBackgroundTaskIdentifier bg = [app beginBackgroundTaskWithExpirationHandler:^{ [app endBackgroundTask:bg]; bg = UIBackgroundTaskInvalid; }];
    dispatch_async(gQueue, ^{
        if (had) AZADrain(YES);
        AZATake(&gM, NULL, AZAReady(&gM)); AZATake(&gS, NULL, AZAReady(&gS));
        if (gFile) {
            ExtAudioFileDispose(gFile); gFile = NULL;                 // aquí se cierra el .m4a
            NSString *to = [[AZAVault folder:kCalls] stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%@ · %@.%@", who, [AZAStamp() stringFromDate:NSDate.date], gTemp.pathExtension]];
            NSError *e = nil;
            if (gSeconds >= 1) [NSFileManager.defaultManager moveItemAtPath:gTemp toPath:to error:&e];
            else [NSFileManager.defaultManager removeItemAtPath:gTemp error:nil];
            AZALog(@"📼 grabación terminada: %.0f s%@", gSeconds, e ? [@" — error: " stringByAppendingString:e.localizedDescription] : @"");
        }
        gFileRate = 0; gSeconds = 0; gTemp = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:kCallsChanged object:nil];
            if (bg != UIBackgroundTaskInvalid) { [app endBackgroundTask:bg]; bg = UIBackgroundTaskInvalid; }
        });
    });
}

static void (*oState)(id, SEL, NSInteger, NSInteger, id);
static void nState(id self, SEL _cmd, NSInteger to, NSInteger from, id callID) {
    oState(self, _cmd, to, from, callID);
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL bot = [self respondsToSelector:@selector(isBotCall)] && [self isBotCall];
        if ([self isCallActive] && !bot) AZACallStart(self);
        else AZACallStop();
    });
}

static void AZACallInstall(void) {
    static BOOL audio, calls;
    if (!gQueue) gQueue = dispatch_queue_create("aza.calls", DISPATCH_QUEUE_SERIAL);
    if (!audio) {
        // Primero el micrófono (con el pitido): sin él no se toca lo demás
        audio = AZAImport("AudioUnitRender", (void *)nRender, (void **)&oRender)
             && AZAImport("AudioUnitSetProperty", (void *)nSet, (void **)&oSet);
    }
    Class c = objc_getClass("WACallManager");
    Method m = class_getInstanceMethod(c, NSSelectorFromString(@"voipBridgeDidChangeToCallState:fromCallState:forCallID:"));
    if (audio && !calls && m && [c instancesRespondToSelector:@selector(isCallActive)]) {
        oState = (void (*)(id, SEL, NSInteger, NSInteger, id))method_getImplementation(m);
        method_setImplementation(m, (IMP)nState);
        calls = YES;
    }
    AZALog(@"📼 grabar llamadas: audio=%d, llamadas=%d", audio, calls);
}

__attribute__((constructor)) static void AZACallInit(void) {
    void (^sync)(void) = ^{
        BOOL on = AZAPrefOn(@"call_rec");
        atomic_store(&gPref, on);
        if (on) AZACallInstall();
        else AZACallStop();
    };
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *n) { sync(); }];
    [nc addObserverForName:kAZAPrefChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([n.object isEqual:@"call_rec"]) dispatch_async(dispatch_get_main_queue(), sync);
    }];
}

#pragma mark - Lista

@interface AZACallItem : NSObject <QLPreviewItem>
@property (nonatomic, copy) NSString *path, *who, *detail;
@property (nonatomic, strong) NSDate *date;
@end
@implementation AZACallItem
- (NSURL *)previewItemURL { return [NSURL fileURLWithPath:self.path]; }
- (NSString *)previewItemTitle { return self.who; }
@end

@interface AZACallsController () <QLPreviewControllerDataSource>
@end
@implementation AZACallsController { NSMutableArray<AZACallItem *> *_items; }
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = T(@"Llamadas grabadas", @"Recorded calls");
    [AZATheme styleTable:self.tableView];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(load) name:kCallsChanged object:nil];
    [self load];
}
- (void)load {
    NSString *dir = [AZAVault folder:kCalls];
    _items = [NSMutableArray array];
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        if ([f hasPrefix:@"."]) continue;
        AZACallItem *i = [AZACallItem new];
        i.path = [dir stringByAppendingPathComponent:f];
        i.who = [f.stringByDeletingPathExtension componentsSeparatedByString:@" · "].firstObject;
        i.date = [AZAStamp() dateFromString:[f.stringByDeletingPathExtension componentsSeparatedByString:@" · "].lastObject]
              ?: [[NSFileManager.defaultManager attributesOfItemAtPath:i.path error:nil] fileModificationDate] ?: NSDate.distantPast;
        [_items addObject:i];
    }
    [_items sortUsingComparator:^NSComparisonResult(AZACallItem *a, AZACallItem *b) { return [b.date compare:a.date]; }];
    [self.tableView reloadData];
}
+ (NSString *)detail:(AZACallItem *)i {
    AudioFileID a = NULL; Float64 s = 0; UInt32 z = sizeof s;
    if (AudioFileOpenURL((__bridge CFURLRef)i.previewItemURL, kAudioFileReadPermission, 0, &a) == noErr) {
        AudioFileGetProperty(a, kAudioFilePropertyEstimatedDuration, &z, &s);
        AudioFileClose(a);
    }
    return [NSString stringWithFormat:@"%@  ·  %d:%02d", [NSDateFormatter localizedStringFromDate:i.date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle],
            (int)s / 60, (int)s % 60];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _items.count; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return _items.count ? T(@"Desliza una hacia la izquierda para compartirla o borrarla.", @"Swipe left to share or delete.")
                        : T(@"Todavía no hay grabaciones. Con \"Grabar llamadas\" prendido, cada llamada se guarda aquí al colgar.",
                            @"No recordings yet. With \"Record calls\" on, each call is saved here when you hang up.");
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    AZACallItem *i = _items[ip.row];
    if (!i.detail) i.detail = [AZACallsController detail:i];
    c.backgroundColor = [AZATheme card];
    c.imageView.image = [UIImage systemImageNamed:@"play.circle.fill"];
    c.imageView.tintColor = [AZATheme accent];
    c.textLabel.text = i.who;
    c.detailTextLabel.text = i.detail;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    QLPreviewController *q = [QLPreviewController new];
    q.dataSource = self;
    q.currentPreviewItemIndex = ip.row;
    [self presentViewController:q animated:YES completion:nil];
}
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)q { return _items.count; }
- (id<QLPreviewItem>)previewController:(QLPreviewController *)q previewItemAtIndex:(NSInteger)i { return _items[i]; }
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    AZACallItem *i = _items[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:T(@"Borrar", @"Delete")
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            BOOL ok = [NSFileManager.defaultManager removeItemAtPath:i.path error:nil];
            done(ok);
            if (ok) [self load];
        }];
    UIContextualAction *share = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:T(@"Compartir", @"Share")
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            UIActivityViewController *s = [[UIActivityViewController alloc] initWithActivityItems:@[i.previewItemURL] applicationActivities:nil];
            s.popoverPresentationController.sourceView = self.view;
            s.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), 80, 1, 1);
            [self presentViewController:s animated:YES completion:nil];
        }];
    UISwipeActionsConfiguration *c = [UISwipeActionsConfiguration configurationWithActions:@[del, share]];
    c.performsFirstActionWithFullSwipe = NO;
    return c;
}
@end
