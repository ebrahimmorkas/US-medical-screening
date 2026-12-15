// Local development: '/api' (Vite forwards it to the backend). Hosted (e.g. Vercel): set VITE_API_URL to the
// backend's address, e.g. https://medical-screening-api.onrender.com (no trailing / and no /api).
const BASE = `${(import.meta.env.VITE_API_URL ?? '').replace(/\/+$/, '')}/api`;

// ---------- sign-in token
// Kept in this browser's localStorage so a page reload stays signed in.
// Sent as "Authorization: Bearer <token>" (the Android app does the same).

const TOKEN_KEY = 'medicalScreening.token';

const readToken = () => {
  try {
    return localStorage.getItem(TOKEN_KEY);
  } catch {
    return null;
  }
};

let token = readToken();
let onSignedOut = () => {};

const setToken = (value) => {
  token = value;
  try {
    if (value) localStorage.setItem(TOKEN_KEY, value);
    else localStorage.removeItem(TOKEN_KEY);
  } catch {
    // storage blocked (private window): stays signed in until the page is closed
  }
};

export const session = {
  hasToken: () => Boolean(token),
  /** Called when the server says the sign-in is missing or expired. */
  onSignedOut: (fn) => {
    onSignedOut = fn;
  },
};

// ---------- requests

const send = async (path, options = {}) => {
  const headers = new Headers(options.headers);
  if (token) headers.set('Authorization', `Bearer ${token}`);
  const res = await fetch(`${BASE}${path}`, { ...options, headers });
  if (res.status === 401) {
    const data = await res.clone().json().catch(() => ({}));
    if (data.code === 'AUTH_REQUIRED' && token) {
      setToken(null);
      onSignedOut(data.error);
    }
  }
  return res;
};

const request = async (path, options = {}) => {
  const res = await send(path, options);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    throw Object.assign(new Error(data.error || `Request failed (${res.status})`), {
      status: res.status,
      code: data.code,
    });
  }
  return data;
};

const json = (method, body) => ({
  method,
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify(body),
});

/** Downloads a file that needs the sign-in token (a plain link can't send it). */
const downloadFile = async (path, fileName) => {
  const res = await send(path);
  if (!res.ok) {
    const data = await res.json().catch(() => ({}));
    throw new Error(data.error || `Download failed (${res.status})`);
  }
  const url = URL.createObjectURL(await res.blob());
  const a = Object.assign(document.createElement('a'), { href: url, download: fileName });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
};

// Every screening date has its own tables and people
const q = (params) => `?${new URLSearchParams(params)}`;

export const api = {
  // Sign in / out
  login: async (username, password) => {
    const data = await request('/auth/login', json('POST', { username, password, client: 'web' }));
    setToken(data.token);
    return data.user;
  },
  me: () => request('/auth/me').then((data) => data.user),
  logout: async () => {
    try {
      await request('/auth/logout', { method: 'POST' });
    } finally {
      setToken(null);
    }
  },

  // Users module (super admin)
  getUsers: () => request('/users'),
  createUser: (user) => request('/users', json('POST', user)),
  updateUser: (id, changes) => request(`/users/${id}`, json('PATCH', changes)),
  setUserPassword: (id, password) => request(`/users/${id}/password`, json('PUT', { password })),
  signOutUser: (id) => request(`/users/${id}/logout-all`, { method: 'POST' }),
  deleteUser: (id) => request(`/users/${id}`, { method: 'DELETE' }),

  getDates: () => request('/dates'),

  // Mode + tests for a date
  getScreening: (date) => request(`/screening${q({ date })}`),
  setTableMode: (date, tableMode) => request(`/screening/mode${q({ date })}`, json('PUT', { tableMode })),
  // kind: 'bp' | 'rbs' | 'weight' | 'other' - which machine gives the reading; left out = guessed from the name
  addTest: (date, name, kind) => request(`/screening/tests${q({ date })}`, json('POST', kind ? { name, kind } : { name })),
  setTestKind: (date, id, kind) => request(`/screening/tests/${id}${q({ date })}`, json('PATCH', { kind })),
  // connection: 'bluetooth' (machine -> reporter's phone) | 'wifi' (machine -> server directly)
  setTestConnection: (date, id, connection) =>
    request(`/screening/tests/${id}${q({ date })}`, json('PATCH', { connection })),
  renameTest: (date, id, name) => request(`/screening/tests/${id}${q({ date })}`, json('PATCH', { name })),
  removeTest: (date, id) => request(`/screening/tests/${id}${q({ date })}`, { method: 'DELETE' }),

  getTables: (date) => request(`/tables${q({ date })}`),
  setTableCount: (date, count) => request(`/tables${q({ date })}`, json('PUT', { count })),
  renameTable: (date, number, name) => request(`/tables/${number}${q({ date })}`, json('PATCH', { name })),
  getReporters: (date) => request(`/tables/reporters${q({ date })}`),
  setTableReporter: (date, number, userId) =>
    request(`/tables/${number}/reporter${q({ date })}`, json('PUT', { userId })),

  getParticipants: (date, { page = 1, limit = 50, search = '', type = '' } = {}) =>
    request(`/participants${q({ date, page, limit, search, type })}`),
  getFamily: (date, its) => request(`/participants/${its}/family${q({ date })}`),
  uploadFamilyExcel: (date, file) => {
    const form = new FormData();
    form.append('file', file);
    return request(`/participants/upload${q({ date })}`, { method: 'POST', body: form });
  },
  downloadTemplate: () => downloadFile('/participants/template', 'hof-family-template.xlsx'),

  // Wi-Fi machines (not tied to a date) and the readings they sent
  getWifiMachines: () => request('/wifi-machines'),
  createWifiMachine: (machine) => request('/wifi-machines', json('POST', machine)),
  updateWifiMachine: (id, changes) => request(`/wifi-machines/${id}`, json('PATCH', changes)),
  replaceWifiMachineKey: (id) => request(`/wifi-machines/${id}/key`, { method: 'POST' }),
  deleteWifiMachine: (id) => request(`/wifi-machines/${id}`, { method: 'DELETE' }),
  getReadings: (date, filters = {}) => request(`/readings${q({ date, ...filters })}`),
};

/** The full address of the API (e.g. https://api.example.com/api), for setting up Wi-Fi machines. */
export const apiAddress = () => new URL(BASE, window.location.href).href.replace(/\/+$/, '');
