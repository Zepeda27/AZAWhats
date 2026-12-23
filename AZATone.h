#ifndef AZATONE_H
#define AZATONE_H
#ifdef __cplusplus
extern "C" {
#endif
// Sonidos cortos hechos con cuentas, sin archivos. 44100 Hz, mono, 16 bits.
enum { AZA_TONES = 8, AZA_RATE = 44100 };
int aza_tone(int which, short *out, int max);        // muestras escritas; 0 si no existe
#ifdef __cplusplus
}
#endif
#endif
