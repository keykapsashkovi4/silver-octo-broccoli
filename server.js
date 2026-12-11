// Бэкенд для ЮKassa. Запуск: SHOP_ID=... SECRET_KEY=... RETURN_URL=https://... node server.js
// Node 18+, без зависимостей. Секретный ключ хранится только здесь.
const http = require('http');
const crypto = require('crypto');

const { SHOP_ID, SECRET_KEY, RETURN_URL = 'https://example.com/return', PORT = 3000 } = process.env;
if (!SHOP_ID || !SECRET_KEY) { console.error('Задайте SHOP_ID и SECRET_KEY'); process.exit(1); }

const AUTH = 'Basic ' + Buffer.from(`${SHOP_ID}:${SECRET_KEY}`).toString('base64');
const API = 'https://api.yookassa.ru/v3/payments';

async function yk(path, opts = {}) {
  const r = await fetch(API + path, { ...opts, headers: { Authorization: AUTH, 'Content-Type': 'application/json', ...(opts.headers || {}) } });
  const j = await r.json();
  if (!r.ok) throw Object.assign(new Error(j.description || 'yookassa error'), { status: r.status });
  return j;
}

const readBody = (req) => new Promise((res, rej) => {
  let d = ''; req.on('data', c => { d += c; if (d.length > 1e5) req.destroy(); });
  req.on('end', () => { try { res(JSON.parse(d || '{}')); } catch (e) { rej(e); } });
});
const send = (res, code, obj) => { res.writeHead(code, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(obj)); };

http.createServer(async (req, res) => {
  try {
    if (req.method === 'POST' && req.url === '/pay') {
      const { amount, description, method } = await readBody(req);
      const value = Number(amount);
      if (!(value > 0) || value > 1e6) return send(res, 400, { error: 'bad amount' });
      const body = {
        amount: { value: value.toFixed(2), currency: 'RUB' },
        capture: true,
        description: String(description || 'Оплата').slice(0, 128),
        confirmation: { type: 'redirect', return_url: RETURN_URL },
      };
      if (method === 'sbp') body.payment_method_data = { type: 'sbp' };
      const p = await yk('', { method: 'POST', headers: { 'Idempotence-Key': crypto.randomUUID() }, body: JSON.stringify(body) });
      return send(res, 200, { id: p.id, confirmation_url: p.confirmation.confirmation_url });
    }
    const m = req.method === 'GET' && req.url.match(/^\/status\/([\w-]+)$/);
    if (m) {
      const p = await yk('/' + m[1]);
      return send(res, 200, { status: p.status });
    }
    send(res, 404, { error: 'not found' });
  } catch (e) {
    console.error(e.message);
    send(res, e.status || 500, { error: e.message });
  }
}).listen(PORT, () => console.log('listening on ' + PORT));
