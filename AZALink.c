#include "AZALink.h"
#include <ctype.h>
#include <stdio.h>
#include <string.h>

// Marca: cómo se escribe, si basta con que aparezca dentro de una palabra, y sus dominios de verdad
typedef struct { const char *name, *show; int inside; const char *real; } Brand;
static const Brand B[] = {
    { "whatsapp", "WhatsApp", 1, "whatsapp.com whatsapp.net wa.me whatsappbusiness.com" }, { "facebook", "Facebook", 1, "facebook.com facebook.net fb.com fb.me facebookmail.com" },
    { "instagram", "Instagram", 1, "instagram.com ig.me cdninstagram.com" }, { "telegram", "Telegram", 0, "telegram.org telegram.me t.me telegram.dog" },
    { "paypal", "PayPal", 1, "paypal.com paypal.me paypalobjects.com" }, { "netflix", "Netflix", 1, "netflix.com nflxext.com" },
    { "amazon", "Amazon", 0, "amazon.com amazonaws.com amazon.dev" }, { "microsoft", "Microsoft", 1, "microsoft.com microsoftonline.com" }, { "icloud", "iCloud", 1, "icloud.com" },
    { "appleid", "Apple", 1, "apple.com" }, { "apple", "Apple", 0, "apple.com apple.news" }, { "google", "Google", 0, "google.com googleapis.com googleusercontent.com google.dev" },
    { "tiktok", "TikTok", 1, "tiktok.com tiktokv.com" }, { "spotify", "Spotify", 1, "spotify.com spotify.link" }, { "binance", "Binance", 1, "binance.com binance.us" },
    { "coinbase", "Coinbase", 1, "coinbase.com" }, { "mercadolibre", "Mercado Libre", 1, "mercadolibre.com" }, { "mercadopago", "Mercado Pago", 1, "mercadopago.com" },
    { "bancoatlantida", "Banco Atlántida", 1, "bancatlan.hn bancoatlantida.com" }, { "bancatlan", "Banco Atlántida", 1, "bancatlan.hn" }, { "ficohsa", "Ficohsa", 1, "ficohsa.com ficohsa.hn" },
    { "banpais", "Banpaís", 1, "banpais.hn" }, { "davivienda", "Davivienda", 1, "davivienda.com davivienda.hn" }, { "bancolombia", "Bancolombia", 1, "bancolombia.com" }, { "nequi", "Nequi", 0, "nequi.com nequi.com.co" },
    { "bbva", "BBVA", 0, "bbva.com" }, { "santander", "Santander", 0, "santander.com" }, { "bancomer", "BBVA", 1, "bbva.mx" }, { "baccredomatic", "BAC Credomatic", 1, "baccredomatic.com" },
    { "westernunion", "Western Union", 1, "westernunion.com" }, { "remitly", "Remitly", 0, "remitly.com" }, { "zelle", "Zelle", 0, "zellepay.com zelle.com" },
    { "dhl", "DHL", 0, "dhl.com" }, { "fedex", "FedEx", 0, "fedex.com" }, { "usps", "USPS", 0, "usps.com" }, { "correos", "Correos", 0, "correos.es correos.com" },
    { "walmart", "Walmart", 1, "walmart.com" }, { "steamcommunity", "Steam", 1, "steamcommunity.com" }, { "roblox", "Roblox", 1, "roblox.com" }, { "disneyplus", "Disney+", 1, "disneyplus.com" },
};
static const char *RISKY = " xyz top click icu buzz tk ml ga cf gq cfd sbs rest quest cyou monster bond lol work support loan win bid stream download review country kim zip mov ";
static const char *SHORTS = " bit.ly tinyurl.com cutt.ly t.ly is.gd rb.gy shorturl.at acortar.link goo.su v.gd ow.ly tiny.cc rebrand.ly s.id n9.cl ";
static const char *BAIT[] = { "premio", "gratis", "regalo", "sorteo", "ganaste", "ganador", "bono ", "bonus", "subsidio", "gold", "verifica", "login", "seguridad", "security", "cuenta suspendida", "account", "free",
    "gift", "winner", "claim", "prize", "reward", "reclama", "ayuda del gobierno", "giftcard", "recarga", "datos ilimitados", "actualiza tu", "confirma tu", "iniciar-sesion", "iniciosesion", "signin", "desbloquea", "bitcoin", "crypto", "invierte", 0 };
static const char *PROGRAM[] = { ".apk", ".exe", ".scr", ".bat", ".msi", ".vbs", ".jar", ".cmd", 0 };

static int in(const char *list, const char *w) {              // palabra completa, separada por espacios
    size_t n = strlen(w);
    for (const char *p = list; n && (p = strstr(p, w)); p++) if ((p == list || p[-1] == ' ') && (p[n] == ' ' || !p[n])) return 1;
    return 0;
}
// "login.paypal.com" → "paypal.com"; "amazon.com.mx" → "amazon.com.mx"
static const char *site(const char *h) {
    const char *d[4] = { 0 }; int n = 0;
    for (const char *p = h + strlen(h); p > h && n < 4; p--) if (p[-1] == '.') d[n++] = p;
    if (!n) return h;
    if (n == 1) return h;
    size_t last = strlen(d[0]), mid = d[0] - d[1] - 1;
    char m[8] = "";
    if (mid < sizeof m) { memcpy(m, d[1], mid); m[mid] = 0; }
    if (last == 2 && in(" com co org net gob gov edu ac or ne go mil ", m)) return n > 2 ? d[2] : h;
    return d[1];
}
static int official(const Brand *b, const char *s) {
    if (in(b->real, s)) return 1;
    size_t n = strlen(b->name);                               // la marca con el dominio de un país: amazon.es, google.com.hn
    if (strncmp(s, b->name, n) || s[n] != '.') return 0;
    const char *tld = strrchr(s, '.') + 1;
    return !in(RISKY, tld) && (strlen(tld) == 2 || !strcmp(tld, "com") || !strcmp(tld, "net") || !strcmp(tld, "org") || !strcmp(tld, "app") || !strcmp(tld, "dev"));
}
static void plain(const char *s, char *out) {                 // paypa1 → paypal, arnazon → amazon
    while (*s) {
        if (s[0] == 'r' && s[1] == 'n') { *out++ = 'm'; s += 2; continue; }
        if (s[0] == 'v' && s[1] == 'v') { *out++ = 'w'; s += 2; continue; }
        char c = *s++;
        *out++ = c == '0' ? 'o' : c == '1' ? 'l' : c == '3' ? 'e' : c == '4' ? 'a' : c == '5' ? 's' : c == '7' ? 't' : c;
    }
    *out = 0;
}

int azaLinkRisk(const char *url, const char *text, char *host, char *brand) {
    host[0] = brand[0] = 0;
    const char *p = strstr(url, "://");
    if (!p || (strncmp(url, "http://", 7) && strncmp(url, "https://", 8))) return AZALinkOK;
    p += 3;
    size_t n = strcspn(p, "/?#\\");
    char auth[600];
    if (n == 0 || n >= sizeof auth) return AZALinkOK;
    memcpy(auth, p, n); auth[n] = 0;
    const char *path = p + n;
    char *at = strrchr(auth, '@'), *h = at ? at + 1 : auth;
    if (*h == '[') { snprintf(host, 256, "%.255s", h); return AZALinkIP; }
    h[strcspn(h, ":")] = 0;
    n = strlen(h);
    while (n && h[n - 1] == '.') h[--n] = 0;
    if (!strncmp(h, "www.", 4)) h += 4;
    if (!*h || strlen(h) > 255) return AZALinkOK;
    strcpy(host, h);
    if (at) return AZALinkHidden;                             // https://banco.com@otro.com lleva a otro.com

    int a, b, c, d; char x;
    if (sscanf(h, "%d.%d.%d.%d%c", &a, &b, &c, &d, &x) == 4) return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b < 32) ? AZALinkOK : AZALinkIP;
    if (!strchr(h, '.')) return AZALinkOK;

    const char *s = site(h), *tld = strrchr(h, '.') + 1;
    char words[256];
    strcpy(words, h);
    for (size_t i = 0; i < sizeof B / sizeof *B; i++) if (official(&B[i], s)) return AZALinkOK;      // la marca de verdad
    for (char *w = strtok(words, ".-_"); w; w = strtok(0, ".-_")) {
        if (!strncmp(w, "xn", 2)) continue;                   // letras de otros alfabetos: eso ya lo avisa WhatsApp
        char same[256];
        plain(w, same);
        for (size_t i = 0; i < sizeof B / sizeof *B; i++) {
            const Brand *k = &B[i];
            if (k->inside ? strstr(w, k->name) != 0 : !strcmp(w, k->name)) { snprintf(brand, 32, "%s", k->show); return AZALinkBrand; }
            if (strcmp(same, w) && (k->inside ? strstr(same, k->name) != 0 : !strcmp(same, k->name))) { snprintf(brand, 32, "%s", k->show); return AZALinkTypo; }
        }
    }
    size_t pl = strcspn(path, "?#");
    for (int i = 0; PROGRAM[i]; i++) { size_t e = strlen(PROGRAM[i]); if (pl > e && !strncmp(path + pl - e, PROGRAM[i], e)) return AZALinkProgram; }
    int bait = 0;
    for (int i = 0; BAIT[i]; i++) if (strstr(url, BAIT[i]) || (text && strstr(text, BAIT[i]))) { bait = 1; break; }
    if (bait && in(RISKY, tld)) return AZALinkBait;
    if (bait && in(SHORTS, s)) return AZALinkShort;
    return AZALinkOK;
}
