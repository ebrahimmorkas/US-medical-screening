import { useCallback, useEffect, useState } from 'react';
import { api, session } from './api/client.js';
import LoginPage from './pages/LoginPage.jsx';
import SetupPage from './pages/SetupPage.jsx';
import UsersPage from './pages/UsersPage.jsx';
import NoAccessPage from './pages/NoAccessPage.jsx';
import { ROLE_LABELS, SETUP_ROLES } from './utils/roles.js';

const SIGNED_OUT = { status: 'signedOut', user: null, notice: '' };

/**
 * Sign-in shell: decides what each account sees.
 * Super admin: Setup + Users. Admin: Setup. Scanner / reporter: a "no access" page.
 */
export default function App() {
  // checking -> signedOut | signedIn | offline
  const [auth, setAuth] = useState(() =>
    session.hasToken() ? { status: 'checking', user: null, notice: '' } : SIGNED_OUT,
  );
  const [tab, setTab] = useState('setup');

  // A saved sign-in from an earlier visit: ask the server if it is still valid
  const check = useCallback(() => {
    api
      .me()
      .then((user) => setAuth({ status: 'signedIn', user, notice: '' }))
      .catch((err) =>
        setAuth(
          err.status === 401
            ? { ...SIGNED_OUT, notice: 'Please sign in again.' }
            : { status: 'offline', user: null, notice: err.status ? err.message : 'Cannot reach the server.' },
        ),
      );
  }, []);

  useEffect(() => {
    // The server says the sign-in expired (or the password was changed): back to the login page
    session.onSignedOut((reason) => setAuth({ ...SIGNED_OUT, notice: reason || 'Please sign in again.' }));
    if (session.hasToken()) check();
  }, [check]);

  const signOut = async () => {
    await api.logout().catch(() => {});
    setTab('setup');
    setAuth(SIGNED_OUT);
  };

  if (auth.status === 'checking') return <p className="container muted">Loading…</p>;

  if (auth.status === 'offline') {
    return (
      <main className="container">
        <section className="card">
          <h2>Cannot reach the server</h2>
          <p className="muted">{auth.notice}</p>
          <button type="button" onClick={() => (setAuth({ ...auth, status: 'checking' }), check())}>
            Try again
          </button>
        </section>
      </main>
    );
  }

  if (auth.status === 'signedOut') {
    return <LoginPage notice={auth.notice} onSignedIn={(user) => setAuth({ status: 'signedIn', user, notice: '' })} />;
  }

  const { user } = auth;
  const canSetup = SETUP_ROLES.includes(user.role);
  const canManageUsers = user.role === 'superadmin';

  return (
    <main className="container">
      <header className="top-bar">
        <div>
          <h1>Medical Screening</h1>
          <p className="muted">Umoor Sehhat</p>
        </div>
        <div className="row user-box">
          <span className="muted">
            Signed in as <strong>{user.name || user.username}</strong> · {ROLE_LABELS[user.role] ?? user.role}
          </span>
          <button type="button" className="secondary" onClick={signOut}>
            Sign out
          </button>
        </div>
      </header>

      {canSetup ? (
        <>
          {canManageUsers && (
            <nav className="tabs" aria-label="Sections">
              <button type="button" className={tab === 'setup' ? 'active' : ''} onClick={() => setTab('setup')}>
                Setup
              </button>
              <button type="button" className={tab === 'users' ? 'active' : ''} onClick={() => setTab('users')}>
                Users
              </button>
            </nav>
          )}
          {canManageUsers && tab === 'users' ? <UsersPage currentUser={user} /> : <SetupPage />}
        </>
      ) : (
        <NoAccessPage user={user} onSignOut={signOut} />
      )}
    </main>
  );
}
