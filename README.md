# AZAWhats

Tweak de privacidad y extras para WhatsApp — **Grupo AZA**.

- Menú propio dentro de WhatsApp, con el logo **AW** dorado y acento según tu tema.
- **Licencia por aprobación** (sin código): el tweak queda bloqueado hasta que AZA aprueba el dispositivo desde Telegram.
- Dos idiomas: **español / inglés**.
- Se compila solo con **GitHub Actions** y publica el release con changelog.

## Estructura

| Archivo | Qué es |
|---|---|
| `Tweak.x` | Punto de entrada dentro de WhatsApp (botón flotante AW). La fase 2 conecta los ganchos por versión. |
| `AZASettingsController.m` | El menú de ajustes (secciones e interruptores). Autocontenido. |
| `AZALicense.m` | Cliente de licencia (dispositivo, modelo, usuario; pide/consulta al servidor). |
| `AZATheme.m` | Colores (dorado AZA / acento del tema) e idioma. |
| `server/` | Servidor de licencias para tu VPS, con aprobación por Telegram. |
| `.github/workflows/build.yml` | Compila y publica el release. |

## Compilar

1. Subí estos archivos al repo **Zepeda27/AZAWhats** en GitHub.
2. Poné la URL de tu servidor en `AZALicense.m` (`kServerBase`).
3. Creá un tag para publicar: `v1.0.0`. GitHub Actions compila y sube el `.deb` y el `AZAWhats.dylib`.
4. Firmá/inyectá el `.dylib` en el IPA de WhatsApp con AZASing (sideload, sin jailbreak).

## Servidor de licencias

En tu VPS: `cd server && npm install express node-telegram-bot-api`, configurá `BOT_TOKEN` y `ADMIN_ID`, y `node azawhats-license.js` detrás de HTTPS.

## Fase 2 (por versión de WhatsApp)

Los ganchos a WhatsApp (ocultar escribiendo/visto/en línea, fila en Configuración, botón junto a “Chats”, etc.) se completan con el volcado de headers de **WhatsApp 26.44.74**.

— AZA · Soporte: @Zfull27
