// AZAWhats — servidor de licencias (para tu VPS)
// Recibe solicitudes del tweak, te avisa por Telegram con botones Aprobar/Rechazar,
// y responde si un dispositivo está autorizado.
//
// Instalar:  npm install express node-telegram-bot-api
// Configurar: BOT_TOKEN y ADMIN_ID (tu chat de Telegram).
// Correr:     node azawhats-license.js   (detrás de HTTPS, ej. con Nginx)

const express = require("express");
const fs = require("fs");
const TelegramBot = require("node-telegram-bot-api");

// ====== CONFIG ======
const BOT_TOKEN = process.env.BOT_TOKEN || "TU_BOT_TOKEN";
const ADMIN_ID  = process.env.ADMIN_ID  || "TU_CHAT_ID"; // tu id de Telegram (@Zfull27)
const PORT      = process.env.PORT || 3000;
const DB_FILE   = "./allowed.json";
// ====================

const bot = new TelegramBot(BOT_TOKEN, { polling: true });
const app = express();
app.use(express.json());

function load() { try { return JSON.parse(fs.readFileSync(DB_FILE)); } catch { return {}; } }
function save(db) { fs.writeFileSync(DB_FILE, JSON.stringify(db, null, 2)); }

// El tweak pregunta si está autorizado
app.get("/status", (req, res) => {
  const db = load();
  res.json({ activated: !!db[req.query.device]?.active });
});

// El tweak envía una solicitud de activación
app.post("/request", (req, res) => {
  const { device, model, username } = req.body;
  if (!device) return res.status(400).json({ ok: false });

  const db = load();
  db[device] = { ...(db[device] || {}), model, username, active: db[device]?.active || false };
  save(db);

  bot.sendMessage(ADMIN_ID,
    `🔔 *Nueva solicitud AZAWhats*\n\n` +
    `👤 Usuario: ${username || "—"}\n` +
    `📱 Modelo: ${model || "—"}\n` +
    `🆔 Dispositivo: \`${device}\``,
    { parse_mode: "Markdown", reply_markup: { inline_keyboard: [[
        { text: "✅ Aprobar",  callback_data: `ok:${device}` },
        { text: "❌ Rechazar", callback_data: `no:${device}` },
    ]] } });

  res.json({ ok: true });
});

// Vos aprobás o rechazás desde Telegram
bot.on("callback_query", (q) => {
  const [action, device] = q.data.split(":");
  const db = load();
  if (!db[device]) db[device] = {};
  db[device].active = action === "ok";
  save(db);
  bot.answerCallbackQuery(q.id, { text: action === "ok" ? "Aprobado" : "Rechazado" });
  bot.editMessageText(
    `${action === "ok" ? "✅ Aprobado" : "❌ Rechazado"} — ${db[device].username || device}`,
    { chat_id: q.message.chat.id, message_id: q.message.message_id });
});

// Comando para revocar: /revocar <device>
bot.onText(/\/revocar (.+)/, (msg, m) => {
  if (String(msg.chat.id) !== String(ADMIN_ID)) return;
  const db = load(); const device = m[1].trim();
  if (db[device]) { db[device].active = false; save(db); bot.sendMessage(msg.chat.id, "Revocado ✅"); }
});

app.listen(PORT, () => console.log(`AZAWhats license server en :${PORT}`));
