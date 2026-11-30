import User, { ROLES, USERNAME_REGEX } from '../models/user.model.js';
import Session, { createSession } from '../models/session.model.js';
import { hashPassword, verifyPassword, wasteTime, generatePassword, MIN_PASSWORD_LENGTH } from '../utils/password.js';

// ---------- first start: make sure the super admin exists

/**
 * Creates the super admin if there is none yet. Username and first password come from
 * SUPERADMIN_USERNAME (default "superadmin") and SUPERADMIN_PASSWORD in .env; if the password
 * isn't set, a random one is generated and printed once.
 * All other users are created by the super admin in the Users module.
 */
export const ensureSuperAdmin = async () => {
  await Promise.all([User.syncIndexes(), Session.syncIndexes()]);
  if (await User.exists({ role: ROLES.SUPERADMIN })) return;

  const username = String(process.env.SUPERADMIN_USERNAME || 'superadmin').trim().toLowerCase();
  if (!USERNAME_REGEX.test(username)) {
    throw new Error(`SUPERADMIN_USERNAME "${username}" is not a valid username (3-32 letters, digits, . _ -)`);
  }
  if (await User.exists({ username })) {
    throw new Error(
      `Cannot create the super admin: the username "${username}" is already taken. ` +
        'Set SUPERADMIN_USERNAME in backend/.env to a different name.',
    );
  }

  const fromEnv = process.env.SUPERADMIN_PASSWORD;
  const password = fromEnv && fromEnv.length >= MIN_PASSWORD_LENGTH ? fromEnv : generatePassword();
  await User.create({ username, name: 'Super Admin', role: ROLES.SUPERADMIN, passwordHash: await hashPassword(password) });
  console.log(
    password === fromEnv
      ? `Created the super admin "${username}" (password from SUPERADMIN_PASSWORD in .env)`
      : `Created the super admin "${username}" with password: ${password}   <- write this down, it is not shown again`,
  );
};

// ---------- sign in / out

// Slows down password guessing: after 10 wrong passwords for the same username from the
// same address, further tries are refused for 15 minutes.
const MAX_FAILURES = 10;
const LOCK_MS = 15 * 60 * 1000;
const failures = new Map(); // "ip|username" -> { count, since }

const tooManyFailures = (key) => {
  const f = failures.get(key);
  if (!f) return false;
  if (Date.now() - f.since > LOCK_MS) {
    failures.delete(key);
    return false;
  }
  return f.count >= MAX_FAILURES;
};
const recordFailure = (key) => {
  const f = failures.get(key);
  if (!f || Date.now() - f.since > LOCK_MS) failures.set(key, { count: 1, since: Date.now() });
  else f.count += 1;
};

export const publicUser = (u) => ({ id: String(u._id), username: u.username, name: u.name ?? '', role: u.role });
const CLIENTS = ['web', 'app'];

// POST /api/auth/login  { username, password, client: "web" | "app", deviceName? }
export const login = async (req, res) => {
  const username = String(req.body?.username ?? '').trim().toLowerCase();
  const password = String(req.body?.password ?? '');
  if (!username || !password) return res.status(400).json({ error: 'Username and password are required' });

  const key = `${req.ip}|${username}`;
  if (tooManyFailures(key)) {
    return res.status(429).json({ error: 'Too many wrong passwords. Please wait 15 minutes and try again.' });
  }

  const user = await User.findOne({ username });
  const ok = user ? await verifyPassword(password, user.passwordHash) : (await wasteTime(password), false);
  if (!ok) {
    recordFailure(key);
    return res.status(401).json({ error: 'Wrong username or password', code: 'BAD_CREDENTIALS' });
  }
  failures.delete(key);

  const client = CLIENTS.includes(req.body?.client) ? req.body.client : 'other';
  const deviceName = String(req.body?.deviceName ?? req.headers['user-agent'] ?? '').slice(0, 100);
  const { token, expiresAt } = await createSession(user._id, { client, deviceName });
  user.lastLoginAt = new Date();
  await user.save();

  res.json({ token, expiresAt, user: publicUser(user) });
};

// GET /api/auth/me  -> who is signed in (the app calls this to check its saved token)
export const me = (req, res) => {
  res.json({ user: publicUser(req.user), expiresAt: req.session.expiresAt });
};

// POST /api/auth/logout  -> ends this device's session
export const logout = async (req, res) => {
  await Session.deleteOne({ _id: req.session._id });
  res.json({ ok: true });
};
