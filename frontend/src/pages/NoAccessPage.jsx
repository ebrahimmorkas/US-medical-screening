const MESSAGES = {
  scanner: 'Scanner users work in the Android app, scanning people at the screening.',
  reporter: 'Reporter users can view the screening data, but the reports page is not ready yet.',
};

/** Shown on the web to users who can't use the setup page (scanner, reporter). */
export default function NoAccessPage({ user, onSignOut }) {
  return (
    <section className="card">
      <h2>No access to the setup page</h2>
      <p>
        You are signed in as <strong>{user.username}</strong> ({user.role}). Setting up a screening is only for
        admin users.
      </p>
      {MESSAGES[user.role] && <p className="muted">{MESSAGES[user.role]}</p>}
      <button type="button" onClick={onSignOut}>
        Sign out
      </button>
    </section>
  );
}
