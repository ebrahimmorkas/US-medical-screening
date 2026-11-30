import { findSession } from '../models/session.model.js';
import { ROLES } from '../models/user.model.js';

const { SUPERADMIN, ADMIN, SCANNER, REPORTER } = ROLES;

/**
 * Who may call what. Paths are relative to /api. The first matching rule wins.
 * Anything not listed here is admin-only, so a new endpoint is safe until it is added.
 * The super admin may call everything.
 *
 *   superadmin - everything, including the Users module
 *   admin      - everything except users (the web setup page)
 *   scanner    - the Android app: download the day's people/tables and send scans
 *   reporter   - the app at a screening table: sees their table's people and may send people
 *                (only) to their own table (enforced in scan.controller); otherwise read-only
 */
const RULES = [
  { method: '*', path: /^\/users(\/.*)?$/, roles: [] }, // super admin only
  { method: 'GET', path: /^\/dates\/?$/, roles: [ADMIN, SCANNER, REPORTER] },
  { method: 'GET', path: /^\/participants\/sync\/?$/, roles: [ADMIN, SCANNER, REPORTER] },
  { method: 'GET', path: /^\/tables\/?$/, roles: [ADMIN, SCANNER, REPORTER] },
  { method: 'POST', path: /^\/scans\/?$/, roles: [ADMIN, SCANNER, REPORTER] },
  { method: '*', path: /^\/desk(\/.*)?$/, roles: [REPORTER] },
  { method: 'POST', path: /^\/readings\/?$/, roles: [ADMIN, REPORTER] },
  { method: 'GET', path: /^\/(participants|screening|scans|readings)(\/.*)?$/, roles: [ADMIN, REPORTER] },
];

export const allowedRoles = (method, path) => {
  const m = method === 'HEAD' ? 'GET' : method;
  const rule = RULES.find((r) => (r.method === '*' || r.method === m) && r.path.test(path));
  return [SUPERADMIN, ...(rule?.roles ?? [ADMIN])];
};

const fail = (res, status, code, error) => res.status(status).json({ error, code });

/** Reads "Authorization: Bearer <token>" and puts the user on req.user (401 if missing or expired). */
export const authenticate = async (req, res, next) => {
  const [scheme, token] = String(req.headers.authorization ?? '').split(' ');
  if (scheme?.toLowerCase() !== 'bearer' || !token) {
    return fail(res, 401, 'AUTH_REQUIRED', 'Please sign in');
  }
  const session = await findSession(token);
  if (!session) return fail(res, 401, 'AUTH_REQUIRED', 'Your sign-in has expired. Please sign in again.');

  req.session = session;
  req.user = session.user;
  next();
};

const roleLabel = (role) => (role === SUPERADMIN ? 'super admin' : role);

/** Checks req.user's role against the RULES table (use after authenticate). */
export const authorize = (req, res, next) => {
  const roles = allowedRoles(req.method, req.path);
  if (!roles.includes(req.user.role)) {
    return fail(res, 403, 'FORBIDDEN', `The ${roleLabel(req.user.role)} account can't do this`);
  }
  next();
};
