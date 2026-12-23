#include "AZAGeo.h"
#include <math.h>
#define RAD (M_PI / 180)
double azaGeoDist(double la1, double lo1, double la2, double lo2) {
    double a = sin((la2 - la1) * RAD / 2), b = sin((lo2 - lo1) * RAD / 2);
    double h = a * a + cos(la1 * RAD) * cos(la2 * RAD) * b * b;
    return 2 * 6371008.8 * asin(sqrt(h > 1 ? 1 : h));
}
double azaGeoLen(const double *p, int n) {
    double t = 0;
    for (int i = 1; i < n; i++) t += azaGeoDist(p[2 * i - 2], p[2 * i - 1], p[2 * i], p[2 * i + 1]);
    return t;
}
static double wrap(double d) { return d > 180 ? d - 360 : d < -180 ? d + 360 : d; }
static double heading(double la1, double lo1, double la2, double lo2) {
    double y = sin((lo2 - lo1) * RAD) * cos(la2 * RAD), x = cos(la1 * RAD) * sin(la2 * RAD) - sin(la1 * RAD) * cos(la2 * RAD) * cos((lo2 - lo1) * RAD);
    double c = atan2(y, x) / RAD;
    return c < 0 ? c + 360 : c;
}
int azaGeoAlong(const double *p, int n, double m, double *lat, double *lon, double *course) {
    if (n < 1) return 0;
    if (m < 0) m = 0;
    double c = 0;
    for (int i = 1; i < n; i++) {
        const double *a = p + 2 * i - 2, *b = p + 2 * i;
        double d = azaGeoDist(a[0], a[1], b[0], b[1]);
        if (d <= 0) continue;
        c = heading(a[0], a[1], b[0], b[1]);
        if (m < d) {
            double f = m / d;
            *lat = a[0] + (b[0] - a[0]) * f; *lon = wrap(a[1] + wrap(b[1] - a[1]) * f); *course = c;
            return 1;
        }
        m -= d;
    }
    *lat = p[2 * n - 2]; *lon = p[2 * n - 1]; *course = c;
    return 0;
}
