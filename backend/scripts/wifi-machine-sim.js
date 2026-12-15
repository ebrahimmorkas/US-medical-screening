// Pretends to be a Wi-Fi machine: sends readings to the server with a machine key, like a real
// BP monitor / glucometer / weighing scale on Wi-Fi would. For testing without a machine.
//
//   npm run wifi-sim -- <machine key> [count] [server]
//   npm run wifi-sim -- wm_abc123... 5 https://us-medical-screening-fy2l.onrender.com
//
// The server defaults to http://localhost:$PORT (backend/.env). Get a key on the website:
// Setup page -> Wi-Fi machines -> Add machine.
import 'dotenv/config';

const [key, countArg, serverArg] = process.argv.slice(2);
if (!key) {
  console.error('Usage: npm run wifi-sim -- <machine key> [count] [server]');
  process.exit(1);
}
const count = Math.max(1, Number(countArg) || 1);
const server = (serverArg || `http://localhost:${process.env.PORT || 5000}`).replace(/\/+$/, '');
const headers = { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };

const between = (lo, hi) => lo + Math.floor(Math.random() * (hi - lo + 1));
const reading = (kind) =>
  kind === 'bp'
    ? { systolic: between(100, 160), diastolic: between(60, 100), pulse: between(55, 110) }
    : kind === 'rbs'
      ? { glucose: between(70, 250), unit: 'mg/dL' }
      : { weight: between(250, 1100) / 10, unit: 'kg' };

const call = async (method, path, body) => {
  const res = await fetch(`${server}/api/machine${path}`, { method, headers, body: body && JSON.stringify(body) });
  const data = await res.json().catch(() => ({}));
  if (!res.ok && !data.results) throw new Error(`${res.status}: ${data.error ?? res.statusText}`);
  return data;
};

try {
  const me = await call('GET', '');
  console.log(
    `Machine "${me.name}" (${me.kind}) · screening date ${me.screeningDate} · today's test: ${me.connection ?? 'none'}`,
  );
  for (let i = 0; i < count; i++) {
    const body = { ...reading(me.kind), takenAt: new Date().toISOString(), id: `sim-${Date.now()}-${i}` };
    const { results } = await call('POST', '/readings', body);
    const r = results[0];
    console.log(`${JSON.stringify(body)} -> ${r.status}${r.message ? ` (${r.message})` : ''}`);
  }
} catch (err) {
  console.error(`Failed: ${err.message}`);
  process.exit(1);
}
