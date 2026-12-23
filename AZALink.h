#pragma once
// ¿Es peligroso este enlace? Todo se decide aquí, sin internet. En C puro para poder probarlo aparte.
enum { AZALinkOK = 0, AZALinkBrand, AZALinkTypo, AZALinkHidden, AZALinkIP, AZALinkBait, AZALinkShort, AZALinkProgram };
#ifdef __cplusplus
extern "C" {
#endif
// url y text en minúsculas y sin acentos (text puede ser NULL). host: 256 letras; brand: 32
int azaLinkRisk(const char *url, const char *text, char *host, char *brand);
#ifdef __cplusplus
}
#endif
