import { useEffect, useState } from 'react';
import { api } from '../api/client.js';

export default function TablesSetup({ step, date, onSaved }) {
  const [tables, setTables] = useState([]);
  const [count, setCount] = useState('');
  const [error, setError] = useState('');
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    api
      .getTables(date)
      .then((data) => {
        setTables(data.tables);
        setCount(data.count || '');
      })
      .catch((err) => setError(err.message));
  }, [date]);

  const save = async (e) => {
    e.preventDefault();
    const n = Number(count);
    if (tables.length > n && !window.confirm(`This will remove tables ${n + 1}–${tables.length}. Continue?`)) return;
    setSaving(true);
    setError('');
    try {
      const data = await api.setTableCount(date, n);
      setTables(data.tables);
      onSaved?.();
    } catch (err) {
      setError(err.message);
    } finally {
      setSaving(false);
    }
  };

  const rename = async (table, name) => {
    if (!name.trim() || name === table.name) return;
    try {
      const updated = await api.renameTable(date, table.number, name);
      setTables((prev) => prev.map((t) => (t.number === updated.number ? updated : t)));
    } catch (err) {
      setError(err.message);
    }
  };

  return (
    <section className="card">
      <h2>Step {step} · Screening tables</h2>
      <p className="muted">Set how many tables (stations) the screening has. You can rename each one.</p>

      <form onSubmit={save} className="row">
        <label htmlFor="table-count">Number of tables</label>
        <input
          id="table-count"
          type="number"
          min="1"
          max="100"
          value={count}
          onChange={(e) => setCount(e.target.value)}
          required
        />
        <button type="submit" disabled={saving}>
          {saving ? 'Saving…' : 'Save'}
        </button>
      </form>

      {error && <p className="error">{error}</p>}

      {tables.length > 0 && (
        <ul className="tables">
          {tables.map((t) => (
            <li key={t._id}>
              <span className="badge">{t.number}</span>
              <input defaultValue={t.name} onBlur={(e) => rename(t, e.target.value)} aria-label={`Name of table ${t.number}`} />
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
