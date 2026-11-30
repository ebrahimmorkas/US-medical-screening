import { useCallback, useEffect, useMemo, useState } from 'react';
import { api } from '../api/client.js';
import { ROLE_LABELS, ROLE_INFO } from '../utils/roles.js';


const ASSIGNABLE = ['admin', 'scanner', 'reporter'];
const MIN_PASSWORD = 8;
const USERNAME_HINT = '3-32 characters: lowercase letters, digits, dot, dash or underscore';
const USERNAME_PATTERN = '[a-z0-9][a-z0-9._\\-]{2,31}';

const when = (value) =>
  value ? new Date(value).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' }) : 'never';
const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

// ---------- small form pieces

function RoleSelect({ id, value, onChange, disabled }) {
  return (
    <select id={id} value={value} onChange={(e) => onChange(e.target.value)} disabled={disabled} required>
      {ASSIGNABLE.map((r) => (
        <option key={r} value={r}>
          {ROLE_LABELS[r]} – {ROLE_INFO[r]}
        </option>
      ))}
    </select>
  );
}

function PasswordFields({ password, confirm, onPassword, onConfirm, idPrefix }) {
  const [show, setShow] = useState(false);
  return (
    <>
      <label htmlFor={`${idPrefix}-password`}>Password</label>
      <div className="password-field">
        <input
          id={`${idPrefix}-password`}
          type={show ? 'text' : 'password'}
          value={password}
          onChange={(e) => onPassword(e.target.value)}
          autoComplete="new-password"
          minLength={MIN_PASSWORD}
          required
        />
        <button type="button" className="link" onClick={() => setShow((v) => !v)} aria-pressed={show}>
          {show ? 'Hide' : 'Show'}
        </button>
      </div>
      <label htmlFor={`${idPrefix}-confirm`}>Type the password again</label>
      <input
        id={`${idPrefix}-confirm`}
        type={show ? 'text' : 'password'}
        value={confirm}
        onChange={(e) => onConfirm(e.target.value)}
        autoComplete="new-password"
        required
      />
      {password.length > 0 && password.length < MIN_PASSWORD && (
        <p className="muted small">At least {MIN_PASSWORD} characters.</p>
      )}
      {confirm.length > 0 && confirm !== password && <p className="error small">The two passwords are different.</p>}
    </>
  );
}

const passwordOk = (password, confirm) => password.length >= MIN_PASSWORD && password === confirm;

// ---------- add user

function AddUserForm({ onCreated, onCancel }) {
  const [form, setForm] = useState({ username: '', name: '', role: 'scanner', password: '', confirm: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const set = (key) => (value) => setForm((f) => ({ ...f, [key]: value }));

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      const { user } = await api.createUser({
        username: form.username,
        name: form.name,
        role: form.role,
        password: form.password,
      });
      onCreated(user);
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <form className="user-form card-inset" onSubmit={submit}>
      <h3>Add a user</h3>
      <label htmlFor="new-username">Username</label>
      <input
        id="new-username"
        value={form.username}
        onChange={(e) => set('username')(e.target.value.toLowerCase())}
        pattern={USERNAME_PATTERN}
        title={USERNAME_HINT}
        autoComplete="off"
        autoCapitalize="none"
        spellCheck={false}
        autoFocus
        required
      />
      <p className="muted small">{USERNAME_HINT}. Used to sign in.</p>

      <label htmlFor="new-name">Full name (optional)</label>
      <input id="new-name" value={form.name} onChange={(e) => set('name')(e.target.value)} maxLength={100} />

      <label htmlFor="new-role">Role</label>
      <RoleSelect id="new-role" value={form.role} onChange={set('role')} />

      <PasswordFields
        idPrefix="new"
        password={form.password}
        confirm={form.confirm}
        onPassword={set('password')}
        onConfirm={set('confirm')}
      />

      {error && <p className="error">{error}</p>}
      <div className="row">
        <button type="submit" disabled={busy || !form.username || !passwordOk(form.password, form.confirm)}>
          {busy ? 'Creating…' : 'Create user'}
        </button>
        <button type="button" className="secondary" onClick={onCancel}>
          Cancel
        </button>
      </div>
    </form>
  );
}

// ---------- edit / password, shown inside a user's row

function EditUserForm({ user, onSaved, onCancel }) {
  const [form, setForm] = useState({ username: user.username, name: user.name, role: user.role });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const isSuper = user.role === 'superadmin';
  const roleChanged = form.role !== user.role;

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      const changes = { username: form.username, name: form.name, ...(isSuper ? {} : { role: form.role }) };
      const { user: saved, signedOutDevices } = await api.updateUser(user.id, changes);
      onSaved(
        `Saved ${saved.username}.` +
          (signedOutDevices ? ` Role changed: signed out on ${plural(signedOutDevices, 'device')}.` : ''),
      );
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <form className="user-form" onSubmit={submit}>
      <label htmlFor={`edit-username-${user.id}`}>Username</label>
      <input
        id={`edit-username-${user.id}`}
        value={form.username}
        onChange={(e) => setForm({ ...form, username: e.target.value.toLowerCase() })}
        pattern={USERNAME_PATTERN}
        title={USERNAME_HINT}
        autoCapitalize="none"
        spellCheck={false}
        required
      />
      <label htmlFor={`edit-name-${user.id}`}>Full name (optional)</label>
      <input
        id={`edit-name-${user.id}`}
        value={form.name}
        onChange={(e) => setForm({ ...form, name: e.target.value })}
        maxLength={100}
      />
      <label htmlFor={`edit-role-${user.id}`}>Role</label>
      {isSuper ? (
        <p className="muted small">The super admin&apos;s role can&apos;t be changed.</p>
      ) : (
        <RoleSelect id={`edit-role-${user.id}`} value={form.role} onChange={(role) => setForm({ ...form, role })} />
      )}
      {roleChanged && <p className="notice small">Changing the role signs this user out on all their devices.</p>}
      {error && <p className="error">{error}</p>}
      <div className="row">
        <button type="submit" disabled={busy}>
          {busy ? 'Saving…' : 'Save'}
        </button>
        <button type="button" className="secondary" onClick={onCancel}>
          Cancel
        </button>
      </div>
    </form>
  );
}

function SetPasswordForm({ user, isSelf, onSaved, onCancel }) {
  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const submit = async (e) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      const { signedOutDevices } = await api.setUserPassword(user.id, password);
      onSaved(
        `New password set for ${user.username}.` +
          (signedOutDevices ? ` Signed out on ${plural(signedOutDevices, 'device')}.` : '') +
          (isSelf ? ' This browser stays signed in.' : ''),
      );
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <form className="user-form" onSubmit={submit}>
      <PasswordFields
        idPrefix={`pw-${user.id}`}
        password={password}
        confirm={confirm}
        onPassword={setPassword}
        onConfirm={setConfirm}
      />
      <p className="muted small">The user is signed out on all their devices and must sign in with the new password.</p>
      {error && <p className="error">{error}</p>}
      <div className="row">
        <button type="submit" disabled={busy || !passwordOk(password, confirm)}>
          {busy ? 'Saving…' : 'Set password'}
        </button>
        <button type="button" className="secondary" onClick={onCancel}>
          Cancel
        </button>
      </div>
    </form>
  );
}

// ---------- page

/** Super admin only: create, edit and delete users, set their role and password. */
export default function UsersPage({ currentUser }) {
  const [users, setUsers] = useState([]);
  const [loading, setLoading] = useState(true);
  const [adding, setAdding] = useState(false);
  const [open, setOpen] = useState(null); // { id, mode: 'edit' | 'password' }
  const [search, setSearch] = useState('');
  const [roleFilter, setRoleFilter] = useState('');
  const [message, setMessage] = useState('');
  const [error, setError] = useState('');

  const load = useCallback(() => {
    api
      .getUsers()
      .then((data) => setUsers(data.users))
      .catch((err) => setError(err.message))
      .finally(() => setLoading(false));
  }, []);
  useEffect(load, [load]);

  const done = (text) => {
    setOpen(null);
    setAdding(false);
    setError('');
    setMessage(text);
    load();
  };

  const signOutEverywhere = async (user) => {
    const self = user.id === currentUser.id ? ' (this browser stays signed in)' : '';
    if (!window.confirm(`Sign out ${user.username} on every device${self}?`)) return;
    try {
      const { signedOutDevices } = await api.signOutUser(user.id);
      done(`${user.username}: signed out on ${plural(signedOutDevices, 'device')}.`);
    } catch (err) {
      setError(err.message);
    }
  };

  const remove = async (user) => {
    if (!window.confirm(`Delete the user "${user.username}"? They will be signed out and can't sign in again.`)) return;
    try {
      await api.deleteUser(user.id);
      done(`Deleted ${user.username}.`);
    } catch (err) {
      setError(err.message);
    }
  };

  const counts = useMemo(
    () => users.reduce((c, u) => ({ ...c, [u.role]: (c[u.role] ?? 0) + 1 }), {}),
    [users],
  );
  const shown = users.filter((u) => {
    const s = search.trim().toLowerCase();
    return (
      (!roleFilter || u.role === roleFilter) &&
      (!s || u.username.includes(s) || u.name.toLowerCase().includes(s))
    );
  });

  return (
    <section className="card">
      <div className="row list-head users-head">
        <div>
          <h2>Users</h2>
          <p className="muted">
            {plural(users.length, 'user')}
            {ASSIGNABLE.map((r) => (counts[r] ? ` · ${counts[r]} ${ROLE_LABELS[r].toLowerCase()}` : '')).join('')}
          </p>
        </div>
        {!adding && (
          <button type="button" onClick={() => (setAdding(true), setOpen(null), setMessage(''))}>
            + Add user
          </button>
        )}
      </div>

      {message && <p className="ok">{message}</p>}
      {error && <p className="error">{error}</p>}

      {adding && <AddUserForm onCreated={(u) => done(`Created ${u.username} (${ROLE_LABELS[u.role]}).`)} onCancel={() => setAdding(false)} />}

      {users.length > 4 && (
        <div className="row">
          <input
            type="search"
            placeholder="Search username or name…"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="grow"
            aria-label="Search users"
          />
          <select value={roleFilter} onChange={(e) => setRoleFilter(e.target.value)} aria-label="Filter by role">
            <option value="">All roles</option>
            {Object.keys(ROLE_LABELS).map((r) => (
              <option key={r} value={r}>
                {ROLE_LABELS[r]}
              </option>
            ))}
          </select>
        </div>
      )}

      {loading && <p className="muted">Loading…</p>}
      {!loading && shown.length === 0 && <p className="muted">No users match.</p>}

      <ul className="accounts">
        {shown.map((u) => {
          const isSelf = u.id === currentUser.id;
          const isSuper = u.role === 'superadmin';
          const mode = open?.id === u.id ? open.mode : null;
          return (
            <li key={u.id}>
              <div className="account-head">
                <div>
                  <div>
                    <strong>{u.username}</strong> <span className={`tag role-${u.role}`}>{ROLE_LABELS[u.role]}</span>
                    {isSelf && <span className="muted"> (you)</span>}
                  </div>
                  {u.name && <div>{u.name}</div>}
                  <div className="muted small">{ROLE_INFO[u.role]}</div>
                  <div className="muted small">
                    Last sign-in: {when(u.lastLoginAt)} · Signed in on {plural(u.devicesSignedIn, 'device')} · Password
                    set: {when(u.passwordChangedAt)}
                  </div>
                </div>
                {!mode && (
                  <div className="row account-actions">
                    <button type="button" className="secondary" onClick={() => setOpen({ id: u.id, mode: 'edit' })}>
                      Edit
                    </button>
                    <button type="button" className="secondary" onClick={() => setOpen({ id: u.id, mode: 'password' })}>
                      Password
                    </button>
                    <button
                      type="button"
                      className="secondary"
                      onClick={() => signOutEverywhere(u)}
                      disabled={!u.devicesSignedIn || (isSelf && u.devicesSignedIn <= 1)}
                    >
                      Sign out everywhere
                    </button>
                    {!isSuper && (
                      <button type="button" className="secondary danger" onClick={() => remove(u)}>
                        Delete
                      </button>
                    )}
                  </div>
                )}
              </div>

              {mode === 'edit' && <EditUserForm user={u} onSaved={done} onCancel={() => setOpen(null)} />}
              {mode === 'password' && (
                <SetPasswordForm user={u} isSelf={isSelf} onSaved={done} onCancel={() => setOpen(null)} />
              )}
            </li>
          );
        })}
      </ul>
    </section>
  );
}
