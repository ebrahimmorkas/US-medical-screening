const BASE = '/api';

const request = async (path, options = {}) => {
  const res = await fetch(`${BASE}${path}`, options);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || `Request failed (${res.status})`);
  return data;
};

const json = (method, body) => ({
  method,
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify(body),
});

// Every screening date has its own tables and people
const q = (params) => `?${new URLSearchParams(params)}`;

export const api = {
  getDates: () => request('/dates'),

  // Mode + tests for a date
  getScreening: (date) => request(`/screening${q({ date })}`),
  setTableMode: (date, tableMode) => request(`/screening/mode${q({ date })}`, json('PUT', { tableMode })),
  addTest: (date, name) => request(`/screening/tests${q({ date })}`, json('POST', { name })),
  renameTest: (date, id, name) => request(`/screening/tests/${id}${q({ date })}`, json('PATCH', { name })),
  removeTest: (date, id) => request(`/screening/tests/${id}${q({ date })}`, { method: 'DELETE' }),

  getTables: (date) => request(`/tables${q({ date })}`),
  setTableCount: (date, count) => request(`/tables${q({ date })}`, json('PUT', { count })),
  renameTable: (date, number, name) => request(`/tables/${number}${q({ date })}`, json('PATCH', { name })),

  getParticipants: (date, { page = 1, limit = 50, search = '', type = '' } = {}) =>
    request(`/participants${q({ date, page, limit, search, type })}`),
  getFamily: (date, its) => request(`/participants/${its}/family${q({ date })}`),
  uploadFamilyExcel: (date, file) => {
    const form = new FormData();
    form.append('file', file);
    return request(`/participants/upload${q({ date })}`, { method: 'POST', body: form });
  },
  templateUrl: `${BASE}/participants/template`,
};
