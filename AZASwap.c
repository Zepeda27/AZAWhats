#include "AZASwap.h"
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *X[3] = { "", "-wal", "-shm" };
#ifdef AZA_TEST
int aza_mv(const char *a, const char *b);      // la prueba simula cortes y fallos aquí
#else
static int aza_mv(const char *a, const char *b) { return !rename(a, b); }
#endif
static int there(const char *p) { struct stat s; return !lstat(p, &s); }
static void in(char *o, size_t c, const char *dir, const char *name, const char *x) { snprintf(o, c, "%s/%s%s", dir, name, x); }
static void at(char *o, size_t c, const char *dst, const char *x) { snprintf(o, c, "%s%s", dst, x); }

int aza_exchange(const char **names, const char **dst, int n, const char *src, const char *keep, const char *flag) {
    char d[2048], o[2048]; int ok = 1;
    if (!there(flag)) {                                             // 1ª mitad: apartar lo actual
        for (int i = 0; ok && i < n; i++) for (int j = 0; ok && j < 3; j++) {
            at(d, sizeof d, dst[i], X[j]); in(o, sizeof o, keep, names[i], X[j]);
            if (there(d)) ok = !there(o) && aza_mv(d, o);
        }
        if (ok) { int f = open(flag, O_CREAT | O_WRONLY, 0600); ok = f >= 0; if (ok) { fsync(f); close(f); } }
    }
    for (int i = 0; ok && i < n; i++) for (int j = 0; ok && j < 3; j++) {      // 2ª mitad: poner lo nuevo
        in(o, sizeof o, src, names[i], X[j]); at(d, sizeof d, dst[i], X[j]);
        if (there(o)) ok = !there(d) && aza_mv(o, d);
    }
    if (ok) return 1;

    if (there(flag)) {                                              // deshacer: primero lo nuevo, luego lo de antes
        for (int i = 0; i < n; i++) for (int j = 0; j < 3; j++) {
            in(o, sizeof o, src, names[i], X[j]); at(d, sizeof d, dst[i], X[j]);
            if (there(d) && !there(o)) rename(d, o);
        }
        unlink(flag);
    }
    for (int i = 0; i < n; i++) for (int j = 0; j < 3; j++) {
        in(o, sizeof o, keep, names[i], X[j]); at(d, sizeof d, dst[i], X[j]);
        if (there(o) && !there(d)) rename(o, d);
    }
    return 0;
}
