#pragma once
// Cuentas de mapa en C puro. pts = lat, lon, lat, lon… en grados; metros.
#ifdef __cplusplus
extern "C" {
#endif
double azaGeoDist(double lat1, double lon1, double lat2, double lon2);
double azaGeoLen(const double *pts, int n);                                                         // n = cuántos puntos
// Dónde se está después de avanzar esos metros; al llegar se queda en el último. Devuelve 0 si ya llegó
int azaGeoAlong(const double *pts, int n, double meters, double *lat, double *lon, double *course);
#ifdef __cplusplus
}
#endif
