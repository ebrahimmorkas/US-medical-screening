import { useState } from 'react';
import { api } from '../api/client.js';

const MODES = [
  { value: 'assigned', label: 'Tables will be assigned', hint: 'People are sent to specific screening tables.' },
  { value: 'not_assigned', label: 'Tables will not be assigned', hint: 'No table setup needed for this date.' },
];

export default function ModeSetup({ step, date, mode, tableCount, onChange }) {
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');

  const choose = async (value) => {
    if (value === mode) return;
    setSaving(true);
    setError('');
    try {
      onChange(await api.setTableMode(date, value));
    } catch (err) {
      setError(err.message);
    } finally {
      setSaving(false);
    }
  };

  return (
    <section className="card">
      <h2>Step {step} · Mode</h2>
      <p className="muted">How will this screening run?</p>

      <div className="mode-options" role="radiogroup" aria-label="Mode">
        {MODES.map((m) => (
          <label key={m.value} className={`mode-option${mode === m.value ? ' selected' : ''}`}>
            <input
              type="radio"
              name={`mode-${date}`}
              value={m.value}
              checked={mode === m.value}
              disabled={saving}
              onChange={() => choose(m.value)}
            />
            <span>
              <strong>{m.label}</strong>
              <br />
              <span className="muted">{m.hint}</span>
            </span>
          </label>
        ))}
      </div>

      {!mode && <p className="muted">Choose a mode to continue.</p>}
      {mode === 'not_assigned' && tableCount > 0 && (
        <p className="muted">
          The {tableCount} table{tableCount === 1 ? '' : 's'} set up earlier for this date are kept but not used. Switch
          back to &quot;Tables will be assigned&quot; to use them again.
        </p>
      )}
      {error && <p className="error">{error}</p>}
    </section>
  );
}
