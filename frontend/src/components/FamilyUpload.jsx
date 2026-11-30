import { Fragment, useCallback, useEffect, useRef, useState } from 'react';
import { api } from '../api/client.js';
import { formatDate } from '../utils/date.js';

const PAGE_SIZE = 50;

function UploadResult({ result }) {
  return (
    <div className="result">
      <p>
        <strong>{result.fileName}</strong> → {formatDate(result.screeningDate)}: {result.totalRows} rows read ·{' '}
        <strong>{result.hofs}</strong> HOFs · <strong>{result.familyMembers}</strong> family members
      </p>
      <p>
        <span className="ok">{result.inserted} added</span> · {result.updated} updated · {result.unchanged} unchanged ·{' '}
        <span className={result.issues.length ? 'error' : ''}>{result.issues.length} rows with problems</span>
      </p>
      {result.issues.length > 0 && (
        <details open={result.issues.length <= 10}>
          <summary>Rows not uploaded – fix these in Excel and upload again</summary>
          <table className="compact">
            <thead>
              <tr>
                <th>Sheet</th>
                <th>Row</th>
                <th>ITS</th>
                <th>Name</th>
                <th>Problem</th>
              </tr>
            </thead>
            <tbody>
              {result.issues.map((i) => (
                <tr key={`${i.sheet}-${i.row}`}>
                  <td>{i.sheet}</td>
                  <td>{i.row}</td>
                  <td>{i.itsNumber}</td>
                  <td>{i.name}</td>
                  <td className="error">{i.message}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </details>
      )}
    </div>
  );
}

export default function FamilyUpload({ step, date, onUploaded }) {
  const fileRef = useRef(null);
  const [uploading, setUploading] = useState(false);
  const [result, setResult] = useState(null);
  const [error, setError] = useState('');

  const [list, setList] = useState({ total: 0, participants: [] });
  const [page, setPage] = useState(1);
  const [search, setSearch] = useState('');
  const [type, setType] = useState('');
  const [openFamily, setOpenFamily] = useState(null); // { its, members }

  const load = useCallback(() => {
    api
      .getParticipants(date, { page, limit: PAGE_SIZE, search, type })
      .then(setList)
      .catch((err) => setError(err.message));
  }, [date, page, search, type]);

  useEffect(load, [load]);

  const upload = async (e) => {
    e.preventDefault();
    const file = fileRef.current?.files[0];
    if (!file) return;
    setUploading(true);
    setError('');
    setResult(null);
    try {
      setResult(await api.uploadFamilyExcel(date, file));
      onUploaded?.();
      fileRef.current.value = '';
      setPage(1);
      load();
    } catch (err) {
      setError(err.message);
    } finally {
      setUploading(false);
    }
  };

  const toggleFamily = async (its) => {
    if (openFamily?.its === its) return setOpenFamily(null);
    try {
      const { members } = await api.getFamily(date, its);
      setOpenFamily({ its, members });
    } catch (err) {
      setError(err.message);
    }
  };

  const pages = Math.max(1, Math.ceil(list.total / PAGE_SIZE));
  const resetPage = (setter) => (e) => {
    setter(e.target.value);
    setPage(1);
  };

  return (
    <section className="card">
      <h2>Step {step} · Upload HOF &amp; family members</h2>
      <p className="muted">
        Upload one Excel (.xlsx) file with two sheets: <strong>HOF</strong> and <strong>Family Members</strong>. Columns
        in both: Sr No. | Name | ITS Number | HOF ID | Photo. HOF ID is the family&apos;s HOF ID: usually the HOF&apos;s
        own ITS Number (used when left empty in the HOF sheet), but it can be different. Family members use the same
        HOF ID as their HOF. Photo is ignored for now.
      </p>

      <button
        type="button"
        className="secondary"
        onClick={() => api.downloadTemplate().catch((err) => setError(err.message))}
      >
        ⬇ Download Excel format
      </button>

      <form onSubmit={upload} className="row">
        <input ref={fileRef} type="file" accept=".xlsx" required />
        <button type="submit" disabled={uploading}>
          {uploading ? 'Uploading…' : 'Upload'}
        </button>
      </form>

      {error && <p className="error">{error}</p>}
      {result && <UploadResult result={result} />}

      <div className="row list-head">
        <h3>Uploaded people ({list.total})</h3>
        <div className="row">
          <select value={type} onChange={resetPage(setType)} aria-label="Filter by type">
            <option value="">All</option>
            <option value="hof">HOFs only</option>
            <option value="member">Family members only</option>
          </select>
          <input type="search" placeholder="Search ITS or name…" value={search} onChange={resetPage(setSearch)} />
        </div>
      </div>

      <table>
        <thead>
          <tr>
            <th>ITS Number</th>
            <th>Name</th>
            <th>Type</th>
            <th>HOF / Family</th>
          </tr>
        </thead>
        <tbody>
          {list.participants.map((p) => (
            <Fragment key={p._id}>
              <tr>
                <td>{p.itsNumber}</td>
                <td>{p.name}</td>
                <td>{p.isHof ? <span className="tag hof">HOF</span> : <span className="tag">Family</span>}</td>
                <td>
                  {p.isHof ? (
                    <span>
                      {p.hofId !== p.itsNumber && <span className="muted">HOF ID: {p.hofId} · </span>}
                      <button className="link" onClick={() => toggleFamily(p.itsNumber)} disabled={!p.familyCount}>
                        {p.familyCount} member{p.familyCount === 1 ? '' : 's'} {p.familyCount > 0 && (openFamily?.its === p.itsNumber ? '▲' : '▼')}
                      </button>
                    </span>
                  ) : (
                    <span>
                      HOF: {p.hofId} {p.hofName && <span className="muted">({p.hofName})</span>}
                    </span>
                  )}
                </td>
              </tr>
              {openFamily?.its === p.itsNumber &&
                openFamily.members.map((m) => (
                  <tr key={m._id} className="family-row">
                    <td>↳ {m.itsNumber}</td>
                    <td>{m.name}</td>
                    <td>
                      <span className="tag">Family</span>
                    </td>
                    <td />
                  </tr>
                ))}
            </Fragment>
          ))}
          {list.participants.length === 0 && (
            <tr>
              <td colSpan="4" className="muted">
                Nothing uploaded yet.
              </td>
            </tr>
          )}
        </tbody>
      </table>

      {pages > 1 && (
        <div className="row pager">
          <button disabled={page <= 1} onClick={() => setPage(page - 1)}>
            Previous
          </button>
          <span>
            Page {page} of {pages}
          </span>
          <button disabled={page >= pages} onClick={() => setPage(page + 1)}>
            Next
          </button>
        </div>
      )}
    </section>
  );
}
