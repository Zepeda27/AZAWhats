// Abrir los .zip del respaldo (iOS sabe crearlos, pero no da forma de abrirlos).
#ifndef AZA_UNZIP_H
#define AZA_UNZIP_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// `where` recibe la ruta dentro del zip y escribe en `out` (tamaño `cap`) dónde guardarla; 0 = saltarla.
// Devuelve cuántos archivos sacó, o -1 si el zip está dañado o no se pudo escribir.
typedef int (*azaunzip_where)(const char *name, uint64_t size, char *out, int cap, void *ctx);
int azaunzip(const char *zip, azaunzip_where where, void *ctx);
#ifdef __cplusplus
}
#endif
#endif
