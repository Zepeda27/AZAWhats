// Cambiar bases de datos de sitio sin perder nada aunque el iPhone se apague a la mitad.
#ifndef AZA_SWAP_H
#define AZA_SWAP_H
#ifdef __cplusplus
extern "C" {
#endif
// Para cada i: lo que hay en dst[i] (y sus -wal y -shm) pasa a keep/names[i], y luego src/names[i] pasa a dst[i].
// `flag` es un archivo que marca que la primera mitad terminó; lo borra quien llama, cuando ya anotó el resultado.
// Se puede repetir la llamada después de un corte: sigue donde iba. 1 = hecho; 0 = no se pudo y todo volvió a su lugar.
int aza_exchange(const char **names, const char **dst, int n, const char *src, const char *keep, const char *flag);
#ifdef __cplusplus
}
#endif
#endif
