#include "AZAUnzip.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <zlib.h>

static uint32_t g16(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8; }
static uint32_t g32(const uint8_t *p) { return g16(p) | g16(p + 2) << 16; }
static uint64_t g64(const uint8_t *p) { return g32(p) | (uint64_t)g32(p + 4) << 32; }
static int at(FILE *f, uint64_t o, void *b, size_t n) { return !fseeko(f, (off_t)o, SEEK_SET) && fread(b, 1, n, f) == n; }

// Nada de rutas que se salgan de la carpeta
static int safe(const char *n) {
    if (!*n || *n == '/' || strchr(n, '\\')) return 0;
    for (const char *p = n; p; p = strchr(p, '/') ? strchr(p, '/') + 1 : NULL)
        if (p[0] == '.' && p[1] == '.' && (p[2] == '/' || !p[2])) return 0;
    return 1;
}

static int extract(FILE *f, uint64_t off, int method, uint64_t csize, uint64_t usize, uint32_t crc, const char *to) {
    enum { B = 262144 };
    uint8_t h[30]; if (!at(f, off, h, 30) || g32(h) != 0x04034b50) return 0;
    if (fseeko(f, (off_t)(off + 30 + g16(h + 26) + g16(h + 28)), SEEK_SET)) return 0;
    FILE *o = fopen(to, "wb"); if (!o) return 0;
    uint8_t *ib = malloc(B), *ob = malloc(B); int ok = 1, end = 0; uint64_t left = csize, got = 0; uLong c = crc32(0, NULL, 0);
    z_stream s; memset(&s, 0, sizeof s);
    if (method == 8 && inflateInit2(&s, -15) != Z_OK) ok = 0;
    while (ok && left) {
        size_t n = left < B ? (size_t)left : B;
        if (fread(ib, 1, n, f) != n) { ok = 0; break; }
        left -= n;
        if (method == 0) { c = crc32(c, ib, (uInt)n); got += n; ok = fwrite(ib, 1, n, o) == n; continue; }
        s.next_in = ib; s.avail_in = (uInt)n;
        do {
            s.next_out = ob; s.avail_out = B;
            int r = inflate(&s, Z_NO_FLUSH); size_t w = B - s.avail_out;
            if (r != Z_OK && r != Z_STREAM_END && r != Z_BUF_ERROR) { ok = 0; break; }
            c = crc32(c, ob, (uInt)w); got += w;
            if (got > usize || fwrite(ob, 1, w, o) != w) { ok = 0; break; }
            if (r == Z_STREAM_END) { end = 1; break; }
        } while (!s.avail_out);
        if (end) break;
    }
    if (method == 8) { inflateEnd(&s); if (!end && usize) ok = 0; }
    free(ib); free(ob);
    ok = !fclose(o) && ok && got == usize && (uint32_t)c == crc;
    if (!ok) unlink(to);
    return ok;
}

int azaunzip(const char *zip, azaunzip_where where, void *ctx) {
    FILE *f = fopen(zip, "rb"); if (!f) return -1;
    int result = -1; uint8_t *tail = NULL, *cd = NULL;
    if (fseeko(f, 0, SEEK_END)) goto out;
    uint64_t size = (uint64_t)ftello(f), tn = size < 65557 ? size : 65557;
    if (size < 22 || !(tail = malloc(tn)) || !at(f, size - tn, tail, tn)) goto out;
    int64_t e = (int64_t)tn - 22; while (e >= 0 && g32(tail + e) != 0x06054b50) e--;
    if (e < 0) goto out;
    uint64_t n = g16(tail + e + 10), cs = g32(tail + e + 12), co = g32(tail + e + 16);
    if ((n == 0xFFFF || cs == 0xFFFFFFFF || co == 0xFFFFFFFF) && e >= 20 && g32(tail + e - 20) == 0x07064b50) {
        uint8_t z[56]; if (!at(f, g64(tail + e - 12), z, 56) || g32(z) != 0x06064b50) goto out;
        n = g64(z + 32); cs = g64(z + 40); co = g64(z + 48);
    }
    if (cs > size || co > size - cs || cs > 512u << 20 || !(cd = malloc(cs + 1)) || !at(f, co, cd, cs)) goto out;
    uint64_t p = 0; int count = 0;
    for (uint64_t i = 0; i < n; i++) {
        if (cs - p < 46 || g32(cd + p) != 0x02014b50) goto out;
        const uint8_t *h = cd + p; uint32_t nl = g16(h + 28), xl = g16(h + 30), cl = g16(h + 32);
        if (cs - p < 46ull + nl + xl + cl) goto out;
        uint64_t c = g32(h + 20), u = g32(h + 24), o = g32(h + 42); int method = (int)g16(h + 10);
        for (const uint8_t *x = h + 46 + nl, *xe = x + xl; xe - x >= 4; ) {
            uint32_t id = g16(x), sz = g16(x + 2); const uint8_t *d = x + 4; if ((uint64_t)(xe - d) < sz) break;
            if (id == 1) {
                const uint8_t *de = d + sz;
                if (u == 0xFFFFFFFF && de - d >= 8) { u = g64(d); d += 8; }
                if (c == 0xFFFFFFFF && de - d >= 8) { c = g64(d); d += 8; }
                if (o == 0xFFFFFFFF && de - d >= 8) o = g64(d);
            }
            x += 4 + sz;
        }
        char name[2048], to[4096];
        if (nl && nl < sizeof name) {
            memcpy(name, h + 46, nl); name[nl] = 0;
            if (name[nl - 1] != '/' && strlen(name) == nl && safe(name) && where(name, u, to, sizeof to, ctx)) {
                if ((method != 0 && method != 8) || (g16(h + 8) & 1) || !extract(f, o, method, c, u, g32(h + 16), to)) goto out;
                count++;
            }
        }
        p += 46ull + nl + xl + cl;
    }
    result = count;
out:
    free(tail); free(cd); fclose(f);
    return result;
}
