import mongoose from 'mongoose';
import User, { ROLES, ASSIGNABLE_ROLES, USERNAME_REGEX } from '../models/user.model.js';
import Session from '../models/session.model.js';
import ScreeningTable from '../models/screeningTable.model.js';
import { hashPassword, MIN_PASSWORD_LENGTH } from '../utils/password.js';

// The Users module. Only the super admin can reach these routes (see RULES in auth.middleware.js).

const ROLE_ORDER = [ROLES.SUPERADMIN, ROLES.ADMIN, ROLES.SCANNER, ROLES.REPORTER];
const MAX_NAME = 100;
const MAX_PASSWORD = 200;

const badRequest = (res, error) => res.status(400).json({ error });

// ---------- checks (each returns an error message, or null if the value is fine)

const usernameProblem = (username) =>
  USERNAME_REGEX.test(username)
    ? null
    : 'Username must be 3-32 characters: lowercase letters, digits, dot, dash or underscore, starting with a letter or digit';

const roleProblem = (role) =>
  ASSIGNABLE_ROLES.includes(role) ? null : `Role must be one of: ${ASSIGNABLE_ROLES.join(', ')}`;

const passwordProblem = (password) => {
  if (password.length < MIN_PASSWORD_LENGTH) return `Password must be at least ${MIN_PASSWORD_LENGTH} characters`;
  if (password.length > MAX_PASSWORD) return 'Password is too long';
  return null;
};

const cleanUsername = (value) => String(value ?? '').trim().toLowerCase();
const cleanName = (value) => String(value ?? '').replace(/\s+/g, ' ').trim();

/** Ends a user's sessions on every device, except [keepSessionId] (the super admin's own browser). */
const signOut = async (userId, keepSessionId) => {
  const { deletedCount } = await Session.deleteMany({ user: userId, _id: { $ne: keepSessionId } });
  return deletedCount;
};

const devicesByUser = async () => {
  const rows = await Session.aggregate([
    { $match: { expiresAt: { $gt: new Date() } } },
    { $group: { _id: '$user', devices: { $sum: 1 } } },
  ]);
  return new Map(rows.map((r) => [String(r._id), r.devices]));
};

const toJSON = (u, devices = 0) => ({
  id: String(u._id),
  username: u.username,
  name: u.name ?? '',
  role: u.role,
  lastLoginAt: u.lastLoginAt,
  passwordChangedAt: u.passwordChangedAt,
  createdAt: u.createdAt,
  devicesSignedIn: devices,
});

/** Loads the user named in :id, or answers 404. */
const findTarget = async (req, res) => {
  const user = mongoose.isValidObjectId(req.params.id) ? await User.findById(req.params.id) : null;
  if (!user) res.status(404).json({ error: 'User not found' });
  return user;
};

/** Frees the tables this user sits at as a reporter (when they are deleted or stop being a reporter). */
const freeReporterTables = (userId) =>
  ScreeningTable.updateMany({ reporter: userId }, { $set: { reporter: null, reporterAssignedBy: null } });

const isDuplicateKey = (err) => err?.code === 11000;

// ---------- routes

// GET /api/users
export const listUsers = async (req, res) => {
  const [users, devices] = await Promise.all([User.find().lean(), devicesByUser()]);
  users.sort(
    (a, b) => ROLE_ORDER.indexOf(a.role) - ROLE_ORDER.indexOf(b.role) || a.username.localeCompare(b.username),
  );
  res.json({ users: users.map((u) => toJSON(u, devices.get(String(u._id)))), roles: ASSIGNABLE_ROLES });
};

// POST /api/users  { username, name?, role, password }
export const createUser = async (req, res) => {
  const username = cleanUsername(req.body?.username);
  const name = cleanName(req.body?.name);
  const role = req.body?.role;
  const password = String(req.body?.password ?? '');

  const problem =
    usernameProblem(username) ??
    roleProblem(role) ??
    passwordProblem(password) ??
    (name.length > MAX_NAME ? `Name must be ${MAX_NAME} characters or less` : null);
  if (problem) return badRequest(res, problem);

  try {
    const user = await User.create({
      username,
      name,
      role,
      passwordHash: await hashPassword(password),
      createdBy: req.user._id,
    });
    res.status(201).json({ user: toJSON(user) });
  } catch (err) {
    if (isDuplicateKey(err)) return res.status(409).json({ error: `The username "${username}" is already taken` });
    throw err;
  }
};

// PATCH /api/users/:id  { username?, name?, role? }
// Changing the role signs the user out everywhere, so their devices pick up the new role at the next sign-in.
export const updateUser = async (req, res) => {
  const user = await findTarget(req, res);
  if (!user) return;
  const body = req.body ?? {};

  if (body.username !== undefined) {
    const username = cleanUsername(body.username);
    const problem = usernameProblem(username);
    if (problem) return badRequest(res, problem);
    user.username = username;
  }
  if (body.name !== undefined) {
    const name = cleanName(body.name);
    if (name.length > MAX_NAME) return badRequest(res, `Name must be ${MAX_NAME} characters or less`);
    user.name = name;
  }
  let roleChanged = false;
  if (body.role !== undefined && body.role !== user.role) {
    if (user.role === ROLES.SUPERADMIN) return badRequest(res, "The super admin's role can't be changed");
    const problem = roleProblem(body.role);
    if (problem) return badRequest(res, problem);
    user.role = body.role;
    roleChanged = true;
  }

  try {
    await user.save();
  } catch (err) {
    if (isDuplicateKey(err)) return res.status(409).json({ error: `The username "${user.username}" is already taken` });
    throw err;
  }
  const signedOutDevices = roleChanged ? await signOut(user._id, req.session._id) : 0;
  if (roleChanged && user.role !== ROLES.REPORTER) await freeReporterTables(user._id);
  res.json({ user: toJSON(user, (await devicesByUser()).get(String(user._id))), signedOutDevices });
};

// PUT /api/users/:id/password  { password }
// Sets a new password and signs the user out on every device (except the super admin's own browser).
export const setPassword = async (req, res) => {
  const user = await findTarget(req, res);
  if (!user) return;
  const password = String(req.body?.password ?? '');
  const problem = passwordProblem(password);
  if (problem) return badRequest(res, problem);

  user.passwordHash = await hashPassword(password);
  user.passwordChangedAt = new Date();
  await user.save();
  res.json({ ok: true, signedOutDevices: await signOut(user._id, req.session._id) });
};

// POST /api/users/:id/logout-all  -> signs the user out on every device (e.g. a lost phone)
export const signOutEverywhere = async (req, res) => {
  const user = await findTarget(req, res);
  if (!user) return;
  res.json({ ok: true, signedOutDevices: await signOut(user._id, req.session._id) });
};

// DELETE /api/users/:id  -> removes the user and signs them out everywhere
export const deleteUser = async (req, res) => {
  const user = await findTarget(req, res);
  if (!user) return;
  if (user.role === ROLES.SUPERADMIN) return badRequest(res, "The super admin can't be deleted");

  await Session.deleteMany({ user: user._id });
  await freeReporterTables(user._id);
  await user.deleteOne();
  res.json({ ok: true, deleted: user.username });
};
