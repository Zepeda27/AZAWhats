# AZAWhats — Auto-firma (self-signing updater)

Objetivo: el bot le instala el certificado del cliente a AZAWhats; cuando llega una
actualización, la propia app re-firma el IPA nuevo en el teléfono (con ese certificado)
y se auto-instala por OTA. El cliente no vuelve al bot en cada update.

## Receta (igual que hace Feather, open-source)
1. **Re-firmar en el teléfono**: motor tipo `zsign` (C++ + OpenSSL) re-firma el IPA nuevo
   con el .p12 + perfil guardados en la app.
2. **Servidor HTTPS local**: la app levanta un mini-servidor HTTPS con un certificado de
   "localhost" firmado por una CA pública (truco de Feather: dominios tipo localhost.direct
   / backloop.dev que resuelven a 127.0.0.1 pero traen SSL válido) y sirve el IPA + manifest.plist.
3. **Instalar**: se abre una página en un webview de Safari que dispara
   `itms-services://?action=download-manifest&url=https://localhost.../manifest.plist`.
   iOS instala encima de la app actual (mismo bundle id -> se conservan los chats).

## Dónde vive el certificado
El bot, al firmar para cada cliente, deja dentro del app (grupo de app / Documents):
  certs/cert.p12 , certs/perfil.mobileprovision , certs/clave  (cifrados)
La app los lee para re-firmar.

## Fases (se hace por partes, probando en tu dispositivo cada una)
- F0  Plan + rama separada (esta). Nada toca la versión de tus clientes hasta probarse.
- F1  Prueba de la INSTALACIÓN on-device (lo más crítico): servidor HTTPS local + cert
      de localhost + itms-services, instalando un IPA de prueba. Si esto jala, lo demás sigue.
- F2  Motor de firma: compilar zsign (o un port) para iOS arm64, re-firmar un IPA con el .p12.
- F3  Flujo de update: detectar versión nueva -> descargar IPA (~200 MB) -> F2 -> F1 -> borrar temporales.
- F4  Lectura del certificado que deja el bot + pantalla "Auto-firma" en ajustes + manejo de vencimiento.
- F5  Endurecer: cifrar cert en disco, limpiar temporales, manejo de errores y reintentos.

## Riesgos / notas honestas
- Es crítico: si falla la instalación, se rompe el update (no los chats). Por eso rama aparte.
- No se puede probar sin dispositivo real -> cada fase la prueba Alex.
- Referencia: github.com/khcrysalis/Feather (HOW_IT_WORKS) + zsign.
