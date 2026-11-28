import { formatDate, todayString } from '../utils/date.js';

// Picks the screening date. Each date has its own tables and people.
export default function DatePicker({ date, onChange, dates }) {
  const known = dates.some((d) => d.date === date);

  return (
    <section className="card date-card">
      <div className="row">
        <label htmlFor="screening-date">
          <strong>Screening date</strong>
        </label>
        <input id="screening-date" type="date" value={date} onChange={(e) => e.target.value && onChange(e.target.value)} />
        {date !== todayString() && (
          <button type="button" className="link" onClick={() => onChange(todayString())}>
            Go to today
          </button>
        )}
        {!known && <span className="tag new">New date – no data yet</span>}
      </div>

      {dates.length > 0 && (
        <div className="date-chips">
          <span className="muted">Dates with data:</span>
          {dates.map((d) => (
            <button
              key={d.date}
              type="button"
              className={`chip${d.date === date ? ' active' : ''}`}
              onClick={() => onChange(d.date)}
              title={`${d.tables} tables · ${d.hofs} HOFs · ${d.people} people`}
            >
              {formatDate(d.date)} <span className="chip-count">{d.people}</span>
            </button>
          ))}
        </div>
      )}
    </section>
  );
}
