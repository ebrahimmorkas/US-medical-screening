import { useState } from 'react';
import { api } from '../api/client.js';

// Which machine gives a test's reading. One test per machine.
const KINDS = [
  { value: 'bp', label: 'BP machine' },
  { value: 'rbs', label: 'RBS glucometer' },
  { value: 'weight', label: 'Weighing scale' },
  { value: 'other', label: 'No machine' },
];

// How a machine test's readings reach the server
const CONNECTIONS = [
  { value: 'bluetooth', label: 'Bluetooth · via reporter phone' },
  { value: 'wifi', label: 'Wi-Fi · straight to server' },
];

export default function TestsSetup({ step, date, tests, onChange }) {
  const [name, setName] = useState('');
  const [kind, setKind] = useState(''); // '' = guess from the name
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const run = async (action) => {
    setBusy(true);
    setError('');
    try {
      onChange(await action());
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
    if (!name.trim()) return;
    if (await run(() => api.addTest(date, name, kind || undefined))) {
      setName('');
      setKind('');
    }
  };

  const rename = (test, value) => {
    if (!value.trim() || value.trim() === test.name) return;
    run(() => api.renameTest(date, test._id, value));
  };

  // A machine already used by another test can't be picked again
  const takenBy = (k, except) => tests.find((t) => t.kind === k && k !== 'other' && t._id !== except?._id);

  return (
    <section className="card">
      <h2>Step {step} · Tests</h2>
      <p className="muted">
        Add every test done at this screening (e.g. Blood Pressure, Blood Sugar, Weight). For each test, choose the
        machine that gives its reading and how the reading arrives:
      </p>
      <ul className="muted small">
        <li>
          <b>Bluetooth</b>: the machine sends to the reporter's phone, which tags each reading to people in the order
          they are searched.
        </li>
        <li>
          <b>Wi-Fi</b>: the machine sends straight to the server, with no phone needed (add the machine under Wi-Fi
          machines below). These readings are received but not tagged to people yet.
        </li>
      </ul>

      <form onSubmit={add} className="row">
        <input
          type="text"
          placeholder="Test name"
          value={name}
          maxLength={100}
          onChange={(e) => setName(e.target.value)}
          aria-label="Test name"
          className="grow"
        />
        <select value={kind} onChange={(e) => setKind(e.target.value)} aria-label="Machine for the new test">
          <option value="">Machine: guess from name</option>
          {KINDS.map((k) => (
            <option key={k.value} value={k.value} disabled={Boolean(takenBy(k.value))}>
              {k.label}
              {takenBy(k.value) ? ` (used by ${takenBy(k.value).name})` : ''}
            </option>
          ))}
        </select>
        <button type="submit" disabled={busy || !name.trim()}>
          + Add
        </button>
      </form>

      {error && <p className="error">{error}</p>}

      {tests.length === 0 ? (
        <p className="muted">No tests added yet.</p>
      ) : (
        <ol className="tests">
          {tests.map((t, i) => (
            <li key={t._id}>
              <span className="badge">{i + 1}</span>
              <input
                defaultValue={t.name}
                key={t.name /* resets the box if the name is changed */}
                maxLength={100}
                onBlur={(e) => rename(t, e.target.value)}
                aria-label={`Name of test ${i + 1}`}
              />
              <select
                value={t.kind ?? 'other'}
                onChange={(e) => run(() => api.setTestKind(date, t._id, e.target.value))}
                disabled={busy}
                aria-label={`Machine for ${t.name}`}
              >
                {KINDS.map((k) => (
                  <option key={k.value} value={k.value} disabled={Boolean(takenBy(k.value, t))}>
                    {k.label}
                    {takenBy(k.value, t) ? ` (used by ${takenBy(k.value, t).name})` : ''}
                  </option>
                ))}
              </select>
              {t.kind && t.kind !== 'other' && (
                <select
                  value={t.connection ?? 'bluetooth'}
                  onChange={(e) => run(() => api.setTestConnection(date, t._id, e.target.value))}
                  disabled={busy}
                  aria-label={`How ${t.name} readings arrive`}
                  className={t.connection === 'wifi' ? 'wifi' : undefined}
                >
                  {CONNECTIONS.map((c) => (
                    <option key={c.value} value={c.value}>
                      {c.label}
                    </option>
                  ))}
                </select>
              )}
              <button
                type="button"
                className="icon-button"
                onClick={() => run(() => api.removeTest(date, t._id))}
                disabled={busy}
                aria-label={`Remove ${t.name}`}
                title="Remove"
              >
                ✕
              </button>
            </li>
          ))}
        </ol>
      )}
    </section>
  );
}
