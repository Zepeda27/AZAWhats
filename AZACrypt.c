#include "AZACrypt.h"
#include <stdlib.h>
#include <string.h>

#ifdef AZA_TEST
#include <openssl/evp.h>
#include <openssl/sha.h>
static void aes(int enc, int mode, const uint8_t *key, const uint8_t *iv, const uint8_t *in, uint8_t *out, size_t len) {
    EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new(); int n;
    const EVP_CIPHER *t = mode == 0 ? EVP_aes_128_ecb() : mode == 1 ? EVP_aes_128_cbc() : EVP_aes_128_ctr();
    EVP_CipherInit_ex(c, t, NULL, key, iv, enc); EVP_CIPHER_CTX_set_padding(c, 0);
    EVP_CipherUpdate(c, out, &n, in, (int)len); EVP_CIPHER_CTX_free(c);
}
static void sha256(const void *d, size_t n, uint8_t *o) { SHA256(d, n, o); }
static void pbkdf(const char *p, const uint8_t *s, size_t sl, uint8_t *o, size_t n) {
    PKCS5_PBKDF2_HMAC(p, (int)strlen(p), s, (int)sl, 100000, EVP_sha512(), (int)n, o);
}
#else
#include <CommonCrypto/CommonCrypto.h>
static void aes(int enc, int mode, const uint8_t *key, const uint8_t *iv, const uint8_t *in, uint8_t *out, size_t len) {
    CCCryptorRef c = NULL; size_t n = 0;
    CCCryptorCreateWithMode(enc ? kCCEncrypt : kCCDecrypt, mode == 0 ? kCCModeECB : mode == 1 ? kCCModeCBC : kCCModeCTR,
                            kCCAlgorithmAES, ccNoPadding, iv, key, 16, NULL, 0, 0, mode == 2 ? kCCModeOptionCTR_BE : 0, &c);
    if (!c) return;
    CCCryptorUpdate(c, in, len, out, len, &n);
    CCCryptorRelease(c);
}
static void sha256(const void *d, size_t n, uint8_t *o) { CC_SHA256(d, (CC_LONG)n, o); }
static void pbkdf(const char *p, const uint8_t *s, size_t sl, uint8_t *o, size_t n) {
    CCKeyDerivationPBKDF(kCCPBKDF2, p, strlen(p), s, sl, kCCPRFHmacAlgSHA512, 100000, o, n);
}
#endif

static const uint8_t kZero[16];

void aza_ecb(int e, const uint8_t k[16], const uint8_t *in, uint8_t *out, size_t len)  { aes(e, 0, k, kZero, in, out, len); }
void aza_cbc0(int e, const uint8_t k[16], const uint8_t *in, uint8_t *out, size_t len) { aes(e, 1, k, kZero, in, out, len); }

#pragma mark - Contraseña

void aza_mega_derive_v2(const char *pass, const uint8_t *salt, size_t sl, uint8_t key[16], uint8_t auth[16]) {
    uint8_t d[32]; pbkdf(pass, salt, sl, d, 32);
    memcpy(key, d, 16); memcpy(auth, d + 16, 16); memset(d, 0, 32);
}

void aza_mega_derive_v1(const char *pass, const char *email, uint8_t key[16], uint8_t auth[8]) {
    static const uint8_t start[16] = { 0x93,0xC4,0x67,0xE3, 0x7D,0xB0,0xC7,0xA4, 0xD1,0xBE,0x3F,0x81, 0x01,0x52,0xCB,0x56 };
    size_t n = strlen(pass), blocks = (n + 15) / 16;
    uint8_t *ks = calloc(blocks ? blocks : 1, 16), t[16];
    memcpy(ks, pass, n); memcpy(key, start, 16);
    for (int r = 0; r < 65536; r++) for (size_t b = 0; b < blocks; b++) { aes(1, 0, ks + 16 * b, kZero, key, t, 16); memcpy(key, t, 16); }
    memset(ks, 0, blocks * 16); free(ks);
    uint8_t h[16] = {0};
    for (size_t i = 0, m = strlen(email); i < m; i++) h[i & 15] ^= (uint8_t)email[i];
    for (int r = 0; r < 16384; r++) { aes(1, 0, key, kZero, h, t, 16); memcpy(h, t, 16); }
    memcpy(auth, h, 4); memcpy(auth + 4, h + 8, 4);
}

#pragma mark - RSA (solo m^d mod n, hasta 4096 bits)

#define LIMBS 130
typedef struct { uint32_t v[LIMBS]; int n; } big;      // little-endian de 32 bits

static void bfrom(big *b, const uint8_t *d, size_t len) {
    memset(b, 0, sizeof *b);
    for (size_t i = 0; i < len; i++) { size_t p = len - 1 - i; b->v[p / 4] |= (uint32_t)d[i] << (8 * (p % 4)); }
    b->n = LIMBS; while (b->n > 0 && !b->v[b->n - 1]) b->n--;
}
static int bge(const uint32_t *a, const uint32_t *b, int n) {
    for (int i = n - 1; i >= 0; i--) if (a[i] != b[i]) return a[i] > b[i];
    return 1;
}
static uint32_t bsub(uint32_t *a, const uint32_t *b, int n) {
    int64_t c = 0;
    for (int i = 0; i < n; i++) { c += (int64_t)a[i] - b[i]; a[i] = (uint32_t)c; c >>= 32; }
    return (uint32_t)(c & 1);
}
// Montgomery: r = a*b/R mod m
static void mont(uint32_t *r, const uint32_t *a, const uint32_t *b, const uint32_t *m, uint32_t inv, int n) {
    uint32_t t[LIMBS * 2 + 2]; memset(t, 0, sizeof(uint32_t) * (size_t)(n + 2));
    for (int i = 0; i < n; i++) {
        uint64_t c = 0;
        for (int j = 0; j < n; j++) { c += (uint64_t)a[i] * b[j] + t[j]; t[j] = (uint32_t)c; c >>= 32; }
        c += t[n]; t[n] = (uint32_t)c; t[n + 1] = (uint32_t)(c >> 32);
        uint32_t q = t[0] * inv;
        c = (uint64_t)q * m[0] + t[0]; c >>= 32;
        for (int j = 1; j < n; j++) { c += (uint64_t)q * m[j] + t[j]; t[j - 1] = (uint32_t)c; c >>= 32; }
        c += t[n]; t[n - 1] = (uint32_t)c; t[n] = t[n + 1] + (uint32_t)(c >> 32); t[n + 1] = 0;
    }
    if (t[n] || bge(t, m, n)) bsub(t, m, n);
    memcpy(r, t, sizeof(uint32_t) * (size_t)n);
}
static int modexp(const big *base, const big *e, const big *m, uint32_t *out) {
    int n = m->n;
    if (n < 1 || !(m->v[0] & 1) || base->n > n || (base->n == n && bge(base->v, m->v, n))) return 0;
    uint32_t inv = 1; for (int i = 0; i < 5; i++) inv *= 2 - m->v[0] * inv;   // inverso mod 2^32
    inv = -inv;
    uint32_t rr[LIMBS] = {0}, x[LIMBS], y[LIMBS], one[LIMBS] = {1};
    rr[0] = 1;                                                             // R^2 mod m a base de duplicar
    if (bge(rr, m->v, n)) return 0;
    for (int i = 0; i < 64 * n; i++) {
        uint32_t top = rr[n - 1] >> 31;
        for (int j = n - 1; j > 0; j--) rr[j] = (rr[j] << 1) | (rr[j - 1] >> 31);
        rr[0] <<= 1;
        if (top || bge(rr, m->v, n)) bsub(rr, m->v, n);
    }
    mont(x, base->v, rr, m->v, inv, n);
    mont(y, one, rr, m->v, inv, n);
    for (int i = e->n * 32 - 1; i >= 0; i--) {
        mont(y, y, y, m->v, inv, n);
        if (e->v[i / 32] >> (i % 32) & 1) mont(y, y, x, m->v, inv, n);
    }
    mont(out, y, one, m->v, inv, n);
    return 1;
}
static const uint8_t *mpi(const uint8_t *p, const uint8_t *end, big *b) {
    if (!p || end - p < 2) return NULL;
    size_t len = ((size_t)p[0] * 256 + p[1] + 7) >> 3;
    if ((size_t)(end - p - 2) < len || len > 512) return NULL;
    bfrom(b, p + 2, len);
    return p + 2 + len;
}
int aza_mega_session(const uint8_t *privk, size_t pl, const uint8_t *csid, size_t cl, uint8_t sid[43]) {
    big p, q, d, c, m; uint32_t r[LIMBS] = {0};
    const uint8_t *e = privk + pl, *x = mpi(privk, e, &p);
    x = mpi(x, e, &q); x = mpi(x, e, &d);
    if (!x || !mpi(csid, csid + cl, &c) || p.n + q.n > LIMBS - 2) return 0;
    memset(&m, 0, sizeof m);
    for (int i = 0; i < p.n; i++) {
        uint64_t k = 0;
        for (int j = 0; j < q.n; j++) { k += (uint64_t)p.v[i] * q.v[j] + m.v[i + j]; m.v[i + j] = (uint32_t)k; k >>= 32; }
        m.v[i + q.n] = (uint32_t)k;
    }
    m.n = p.n + q.n; while (m.n > 0 && !m.v[m.n - 1]) m.n--;
    int ok = modexp(&c, &d, &m, r);
    if (ok) {
        int n = m.n * 4; while (n > 0 && !(r[(n - 1) / 4] >> (8 * ((n - 1) % 4)) & 255)) n--;   // sin ceros delante
        ok = n >= 43;
        for (int i = 0; ok && i < 43; i++) { int at = n - 1 - i; sid[i] = (uint8_t)(r[at / 4] >> (8 * (at % 4))); }
    }
    memset(&d, 0, sizeof d); memset(&p, 0, sizeof p); memset(&q, 0, sizeof q);
    return ok;
}

#pragma mark - Archivo

size_t aza_mega_chunk_size(size_t i) { return i < 8 ? (i + 1) * 131072 : 1048576; }

// MAC = último bloque del CBC (relleno con ceros), en tandas para no duplicar memoria
static void chunk_mac(const uint8_t u[24], const uint8_t *data, size_t len, uint8_t mac[16]) {
    if (!len) { memset(mac, 0, 16); return; }
    memcpy(mac, u + 16, 8); memcpy(mac + 8, u + 16, 8);
    uint8_t iv[16], *tmp = malloc(65536);
    size_t full = len & ~(size_t)15;
    for (size_t at = 0; at < full; ) {
        size_t n = full - at < 65536 ? full - at : 65536;
        memcpy(iv, mac, 16);
        aes(1, 1, u, iv, data + at, tmp, n); memcpy(mac, tmp + n - 16, 16); at += n;
    }
    free(tmp);
    if (len > full) {
        uint8_t last[16] = {0}; memcpy(last, data + full, len - full); memcpy(iv, mac, 16);
        aes(1, 1, u, iv, last, mac, 16);
    }
}
static void chunk_ctr(const uint8_t u[24], uint64_t start, uint8_t *data, size_t len) {
    uint8_t ctr[16]; memcpy(ctr, u + 16, 8);
    uint64_t b = start / 16; for (int i = 0; i < 8; i++) ctr[15 - i] = (uint8_t)(b >> (8 * i));
    if (len) aes(1, 2, u, ctr, data, data, len);
}
void aza_mega_chunk(const uint8_t u[24], uint64_t start, uint8_t *d, size_t len, uint8_t mac[16]) { chunk_mac(u, d, len, mac); chunk_ctr(u, start, d, len); }
void aza_mega_open(const uint8_t u[24], uint64_t start, uint8_t *d, size_t len, uint8_t mac[16])  { chunk_ctr(u, start, d, len); chunk_mac(u, d, len, mac); }

void aza_mega_mac(const uint8_t u[24], const uint8_t *macs, size_t n, uint8_t out[8]) {
    uint8_t m[16] = {0}, t[16];
    for (size_t i = 0; i < n; i++) { aes(1, 1, u, m, macs + 16 * i, t, 16); memcpy(m, t, 16); }
    for (int i = 0; i < 4; i++) { out[i] = m[i] ^ m[i + 4]; out[i + 4] = m[i + 8] ^ m[i + 12]; }
}
void aza_mega_unkey(const uint8_t k[32], uint8_t u[24]) {
    for (int i = 0; i < 16; i++) u[i] = k[i] ^ k[16 + i];
    memcpy(u + 16, k + 16, 8);
}
void aza_mega_filekey(const uint8_t u[24], const uint8_t *macs, size_t n, const uint8_t master[16], uint8_t out[32]) {
    uint8_t mm[8], k[32];
    aza_mega_mac(u, macs, n, mm);
    for (int i = 0; i < 8; i++) { k[i] = u[i] ^ u[16 + i]; k[8 + i] = u[8 + i] ^ mm[i]; k[16 + i] = u[16 + i]; k[24 + i] = mm[i]; }
    aes(1, 0, master, kZero, k, out, 32);      // cada bloque por separado
}

int aza_hashcash(const uint8_t *token, size_t tl, int e, uint8_t prefix[4], volatile int *stop) {
    enum { N = 262144, S = 48 };
    if (tl > S || e < 0 || e > 255) return 0;
    uint32_t limit = (uint32_t)((((uint64_t)(e & 63) << 1) + 1) << ((e >> 6) * 7 + 3));
    size_t size = 4 + (size_t)N * S;
    uint8_t *buf = calloc(1, size), h[32]; if (!buf) return 0;
    for (size_t i = 0; i < N; i++) memcpy(buf + 4 + i * S, token, tl);
    int ok = 0;
    while (!(stop && *stop)) {
        int j = 0; while (j < 4 && !++buf[j]) j++;
        if (j == 4) break;
        sha256(buf, size, h);
        if ((((uint32_t)h[0] << 24) | ((uint32_t)h[1] << 16) | ((uint32_t)h[2] << 8) | h[3]) <= limit) { memcpy(prefix, buf, 4); ok = 1; break; }
    }
    free(buf);
    return ok;
}
