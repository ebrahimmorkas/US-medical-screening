import { useState } from 'react';
import { api } from '../api/client.js';

export default function TestsSetup({ step, date, tests, onChange }) {
  const [name, setName] = useState('');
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
    if (await run(() => api.addTest(date, name))) setName('');
  };

  const rename = (test, value) => {
    if (!value.trim() || value.trim() === test.name) return;
    run(() => api.renameTest(date, test._id, value));
  };

  return (
    <section className="card">
      <h2>Step {step} · Tests</h2>
      <p className="muted">Add every test done at this screening (e.g. Blood Pressure, Blood Sugar, BMI).</p>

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
