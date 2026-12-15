import { useCallback, useEffect, useState } from 'react';
import { api, apiAddress } from '../api/client.js';

// Wi-Fi machines send their readings straight to the server (no reporter's phone). The admin adds each machine
// here and puts its key in the machine. The machines are kept from date to date; the readings list is the date's.

const KINDS = [
  { value: 'bp', label: 'BP machine' },
  { value: 'rbs', label: 'RBS glucometer' },
  { value: 'weight', label: 'Weighing scale' },
];
const KIND_LABEL = { bp: 'BP', rbs: 'RBS', weight: 'Weight' };
const REFRESH_MS = 10_000;

const when = (value) =>
  value ? new Date(value).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' }) : 'never';
const time = (value) => new Date(value).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' });

const display = (r) => {
  const v = r.values ?? {};
  if (r.kind === 'bp') return `${v.systolic}/${v.diastolic} mmHg${v.pulse != null ? ` · pulse ${v.pulse}` : ''}`;
  if (r.kind === 'rbs') return `${v.glucose} mg/dL`;
  return `${Number(v.weight).toFixed(1)} kg`;
};

const EXAMPLE = {
  bp: '{ "systolic": 128, "diastolic": 84, "pulse": 72 }',
  rbs: '{ "glucose": 112, "unit": "mg/dL" }',
  weight: '{ "weight": 72.4, "unit": "kg" }',
};

/** How to set up the machine, shown with its new key (the only time the key can be seen). */
function KeyBox({ machine, keyValue, onClose }) {
  const url = `${apiAddress()}/machine/readings`;
  const [copied, setCopied] = useState('');
  const copy = async (what, text) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(what);
    } catch {
      setCopied('');
    }
  };
  return (
    <div className="key-box setup-help" role="status">
      <p>
        <b>Key for "{machine.name}"</b>. Put it in the machine now: it is shown only this once.
      </p>
      <p className="row">
        <code>{keyValue}</code>
        <button type="button" className="secondary" onClick={() => copy('key', keyValue)}>
          {copied === 'key' ? 'Copied' : 'Copy key'}
        </button>
      </p>
      <p>
        The machine (or its Wi-Fi gateway) sends each reading as JSON to <code>POST {url}</code> with the header{' '}
        <code>Authorization: Bearer {'<key>'}</code>. For this {KIND_LABEL[machine.kind]} machine:
      </p>
      <pre>{EXAMPLE[machine.kind]}</pre>
      <p className="muted small">
        Optional: <code>takenAt</code> (time of the reading) and <code>id</code> (the machine's own reading number,
        so a reading sent twice is stored once). Test it without a machine: in <code>backend/</code>, run{' '}
        <code>npm run wifi-sim -- {'<key>'} 3 {apiAddress().replace(/\/api$/, '')}</code>
      </p>
      <p className="row">
        <button type="button" className="secondary" onClick={() => copy('url', url)}>
          {copied === 'url' ? 'Copied' : 'Copy address'}
        </button>
        <button type="button" onClick={onClose}>
          Done, the key is in the machine
        </button>
      </p>
    </div>
  );
}

export default function WifiMachines({ step, date, tests }) {
  const [machines, setMachines] = useState(null);
  const [readings, setReadings] = useState([]);
  const [form, setForm] = useState({ name: '', kind: 'bp', tableNumber: '' });
  const [newKey, setNewKey] = useState(null); // { machine, key }
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const loadMachines = useCallback(() => {
    api
      .getWifiMachines()
      .then((data) => setMachines(data.machines))
      .catch((err) => setError(err.message));
  }, []);
  useEffect(loadMachines, [loadMachines]);

  // The date's Wi-Fi readings, refreshed while the page is open
  useEffect(() => {
    let current = true;
    const load = () =>
      api
        .getReadings(date, { channel: 'wifi' })
        .then((data) => current && setReadings(data.readings.slice().reverse()))
        .catch(() => {});
    load();
    const timer = setInterval(load, REFRESH_MS);
    return () => {
      current = false;
      clearInterval(timer);
    };
  }, [date]);

  const run = async (action) => {
    setBusy(true);
    setError('');
    try {
      await action();
      loadMachines();
      return true;
    } catch (err) {
      setError(err.message);
      return false;
    } finally {
      setBusy(false);
    }
  };

  const add = async (e) => {
    e.preventDefault();
    await run(async () => {
      const data = await api.createWifiMachine({
        name: form.name,
        kind: form.kind,
        tableNumber: form.tableNumber === '' ? null : Number(form.tableNumber),
      });
      setNewKey({ machine: data.machine, key: data.key });
      setForm({ name: '', kind: form.kind, tableNumber: '' });
    });
  };

  const replaceKey = (m) => {
    if (!window.confirm(`Make a new key for "${m.name}"? The old key stops working at once.`)) return;
    run(async () => {
      const data = await api.replaceWifiMachineKey(m._id);
      setNewKey({ machine: data.machine, key: data.key });
    });
  };

  const remove = (m) => {
    if (!window.confirm(`Delete "${m.name}"? Its key stops working. Readings it already sent are kept.`)) return;
    run(() => api.deleteWifiMachine(m._id));
  };

  // Tests of this date that use Wi-Fi but have no machine yet, and machines whose test is not on Wi-Fi today
  const wifiTests = tests.filter((t) => t.connection === 'wifi');
  const enabled = (machines ?? []).filter((m) => m.enabled);
  const missing = wifiTests.filter((t) => !enabled.some((m) => m.kind === t.kind));
  const testFor = (kind) => tests.find((t) => t.kind === kind);

  return (
    <section className="card">
      <h2>Step {step} · Wi-Fi machines</h2>
      <p className="muted">
        Machines that send readings straight to the server over Wi-Fi, for tests set to <b>Wi-Fi</b> above. Add each
        machine once; it is kept for every screening date. Its readings are listed below as they arrive (not tagged
        to people yet).
      </p>

      {wifiTests.length === 0 && <p className="muted small">No test of this date uses Wi-Fi.</p>}
      {missing.map((t) => (
        <p key={t._id} className="warn">
          "{t.name}" is set to Wi-Fi, but no {KINDS.find((k) => k.value === t.kind)?.label.toLowerCase()} is added
          here.
        </p>
      ))}

      <form onSubmit={add} className="machine-form">
        <input
          type="text"
          placeholder="Machine name, e.g. BP 1"
          value={form.name}
          maxLength={60}
          onChange={(e) => setForm({ ...form, name: e.target.value })}
          aria-label="Machine name"
          className="grow"
        />
        <select value={form.kind} onChange={(e) => setForm({ ...form, kind: e.target.value })} aria-label="Machine type">
          {KINDS.map((k) => (
            <option key={k.value} value={k.value}>
              {k.label}
            </option>
          ))}
        </select>
        <input
          type="number"
          min={1}
          placeholder="Table (opt.)"
          value={form.tableNumber}
          onChange={(e) => setForm({ ...form, tableNumber: e.target.value })}
          aria-label="Table number (optional)"
        />
        <button type="submit" disabled={busy || !form.name.trim()}>
          + Add machine
        </button>
      </form>

      {error && <p className="error">{error}</p>}
      {newKey && <KeyBox machine={newKey.machine} keyValue={newKey.key} onClose={() => setNewKey(null)} />}

      {machines === null ? (
        <p className="muted">Loading…</p>
      ) : machines.length === 0 ? (
        <p className="muted">No Wi-Fi machines added yet.</p>
      ) : (
        <ul className="machines">
          {machines.map((m) => {
            const test = testFor(m.kind);
            return (
              <li key={m._id}>
                <div className="machine-head">
                  <div>
                    <b>{m.name}</b> <span className="tag wifi">{KIND_LABEL[m.kind]}</span>{' '}
                    {m.tableNumber && <span className="tag">Table {m.tableNumber}</span>}{' '}
                    {!m.enabled && <span className="tag off">Disabled</span>}
                    <div className="muted small">
                      Key …{m.keyHint} · last reading {when(m.lastReadingAt)} · last contact {when(m.lastSeenAt)}
                    </div>
                    {m.enabled && test && test.connection !== 'wifi' && (
                      <div className="warn small">"{test.name}" is set to Bluetooth on this date.</div>
                    )}
                  </div>
                  <div className="row">
                    <button
                      type="button"
                      className="secondary"
                      disabled={busy}
                      onClick={() => run(() => api.updateWifiMachine(m._id, { enabled: !m.enabled }))}
                    >
                      {m.enabled ? 'Disable' : 'Enable'}
                    </button>
                    <button type="button" className="secondary" disabled={busy} onClick={() => replaceKey(m)}>
                      New key
                    </button>
                    <button type="button" className="secondary danger" disabled={busy} onClick={() => remove(m)}>
                      Delete
                    </button>
                  </div>
                </div>
              </li>
            );
          })}
        </ul>
      )}

      <h3 style={{ marginTop: 20 }}>
        Wi-Fi readings received on this date <span className="muted small">({readings.length})</span>
      </h3>
      {readings.length === 0 ? (
        <p className="muted">None yet. This list refreshes every few seconds.</p>
      ) : (
        <table className="compact">
          <thead>
            <tr>
              <th>Time</th>
              <th>Machine</th>
              <th>Test</th>
              <th>Reading</th>
              <th>Table</th>
            </tr>
          </thead>
          <tbody>
            {readings.slice(0, 200).map((r) => (
              <tr key={r.readingId}>
                <td>{time(r.takenAt)}</td>
                <td>{r.machine?.name ?? r.source}</td>
                <td>{KIND_LABEL[r.kind]}</td>
                <td>{display(r)}</td>
                <td>{r.tableNumber ?? '–'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {readings.length > 200 && <p className="muted small">Showing the latest 200.</p>}
    </section>
  );
}
