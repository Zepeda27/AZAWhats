// Piezas en C puro del respaldo: el cifrado que pide MEGA.
// Se prueban fuera del teléfono compilando con -DAZA_TEST (OpenSSL).
#ifndef AZA_CRYPT_H
#define AZA_CRYPT_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// --- MEGA ---
// Cuenta v2: clave (16) y hash de acceso (16) a partir de la contraseña y la sal.
void aza_mega_derive_v2(const char *pass, const uint8_t *salt, size_t saltLen, uint8_t key[16], uint8_t auth[16]);
// Cuenta v1 (antigua): clave (16) y hash del correo (8).
void aza_mega_derive_v1(const char *pass, const char *email, uint8_t key[16], uint8_t auth[8]);
void aza_ecb(int encrypt, const uint8_t key[16], const uint8_t *in, uint8_t *out, size_t len);   // len múltiplo de 16
void aza_cbc0(int encrypt, const uint8_t key[16], const uint8_t *in, uint8_t *out, size_t len);  // IV = 0
// Sesión: privk ya descifrado (p,q,d en MPI) y csid (MPI). Escribe 43 bytes. 1 = bien.
int  aza_mega_session(const uint8_t *privk, size_t pl, const uint8_t *csid, size_t cl, uint8_t sid[43]);
// Trozo del archivo: cifra en el sitio y da su MAC. `ukey` son 24 bytes al azar.
void aza_mega_chunk(const uint8_t ukey[24], uint64_t start, uint8_t *data, size_t len, uint8_t mac[16]);
// Lo contrario, al bajar: descifra en el sitio y da el MAC para comprobarlo.
void aza_mega_open(const uint8_t ukey[24], uint64_t start, uint8_t *data, size_t len, uint8_t mac[16]);
// De la clave de 32 bytes de un archivo (ya descifrada) a `ukey`; el MAC esperado son sus 8 últimos bytes.
void aza_mega_unkey(const uint8_t key[32], uint8_t ukey[24]);
// Resumen de 8 bytes de todos los MAC en orden
void aza_mega_mac(const uint8_t ukey[24], const uint8_t *macs, size_t n, uint8_t out[8]);
// Clave final del archivo (32 bytes, cifrada con la clave maestra) a partir de los MAC en orden.
void aza_mega_filekey(const uint8_t ukey[24], const uint8_t *macs, size_t n, const uint8_t master[16], uint8_t out[32]);
// Tamaño del trozo número i (0, 1, 2…)
size_t aza_mega_chunk_size(size_t i);
// Prueba de trabajo que MEGA pide a veces al entrar. 1 = resuelta. `stop` permite cancelar.
int  aza_hashcash(const uint8_t *token, size_t tl, int easiness, uint8_t prefix[4], volatile int *stop);

#ifdef __cplusplus
}
#endif
#endif
