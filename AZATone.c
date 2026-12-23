#include "AZATone.h"
#include <math.h>
#include <string.h>

// Una nota: empieza en t0, va de f0 a f1 y se apaga sola. `odd` le pone armónicos (timbre más de madera o campana).
typedef struct { float t0, f0, f1, len, amp, odd; } Note;
#define TAU 6.28318530718

static void note(float *b, int n, Note k) {
    int s0 = (int)(k.t0 * AZA_RATE), c = (int)(k.len * AZA_RATE);
    double ph = 0;
    for (int i = 0; i < c && s0 + i < n; i++) {
        double t = (double)i / c, f = k.f0 + (k.f1 - k.f0) * t;
        double in = i < 90 ? i / 90.0 : 1, out = exp(-5.2 * t) * (1 - t);      // entra sin chasquido y se va apagando
        ph += TAU * f / AZA_RATE;
        double v = sin(ph) + k.odd * (0.5 * sin(ph * 2.76) * exp(-6 * t) + 0.25 * sin(ph * 5.4) * exp(-12 * t));
        b[s0 + i] += (float)(k.amp * in * out * v);
    }
}
static void hush(float *b, int n, float len, float amp) {                      // aire: ruido suave que sube y baja
    unsigned r = 22222; float lp = 0, lp2 = 0;
    int c = (int)(len * AZA_RATE);
    for (int i = 0; i < c && i < n; i++) {
        r = r * 1103515245u + 12345u;
        float w = ((r >> 16) & 0x7fff) / 16384.0f - 1, t = (float)i / c;
        float a = 0.05f + 0.35f * t;
        lp += a * (w - lp); lp2 += 0.03f * (lp - lp2);
        b[i] += amp * (lp - lp2) * sinf(3.14159265f * t) * sinf(3.14159265f * t);
    }
}
int aza_tone(int which, short *out, int max) {
    static const Note drop[]    = { { 0, 420, 1500, .13f, .8f, 0 } };
    static const Note bubble[]  = { { 0, 300, 820, .10f, .7f, 0 }, { .09f, 460, 1250, .12f, .6f, 0 } };
    static const Note bell[]    = { { 0, 1175, 1175, .95f, .55f, .8f } };
    static const Note glass[]   = { { 0, 2093, 2093, .60f, .40f, .25f }, { .05f, 3136, 3136, .55f, .25f, .1f } };
    static const Note wood[]    = { { 0, 620, 480, .11f, .9f, .9f } };
    static const Note duo[]     = { { 0, 659, 659, .22f, .55f, .1f }, { .12f, 988, 988, .38f, .55f, .1f } };
    static const Note harp[]    = { { 0, 523, 523, .50f, .40f, .3f }, { .07f, 659, 659, .50f, .40f, .3f }, { .14f, 784, 784, .50f, .40f, .3f }, { .21f, 1047, 1047, .60f, .40f, .3f } };
    static const struct { const Note *n; int c; float len; } all[AZA_TONES] = {
        { drop, 1, .16f }, { bubble, 2, .24f }, { bell, 1, .97f }, { glass, 2, .64f }, { wood, 1, .14f }, { duo, 2, .54f }, { harp, 4, .85f }, { 0, 0, .34f },
    };
    static float b[AZA_RATE * 2];
    if (which < 0 || which >= AZA_TONES) return 0;
    int n = (int)(all[which].len * AZA_RATE);
    if (n > max) n = max;
    memset(b, 0, sizeof b);
    for (int i = 0; i < all[which].c; i++) note(b, n, all[which].n[i]);
    if (which == 7) hush(b, n, all[which].len, 2.4f);
    float top = 0;
    for (int i = 0; i < n; i++) if (fabsf(b[i]) > top) top = fabsf(b[i]);
    float k = top > 0 ? 0.5f * 32767 / top : 0;                                // todos al mismo volumen, sin pasarse
    for (int i = 0; i < n; i++) out[i] = (short)lrintf(b[i] * k);
    return n;
}
