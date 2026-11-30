import { createHash, randomBytes } from 'node:crypto';
import mongoose from 'mongoose';

// A signed-in device (a browser or a phone). The token itself is never stored, only its SHA-256 hash,
// so someone who reads the database cannot use it to sign in.
//
// Sessions expire after SESSION_DAYS without use. Every use pushes the expiry forward, so a scanner
// phone stays signed in through a screening day even while offline, but one that is never used
// again stops working on its own.
export const SESSION_DAYS = Number(process.env.SESSION_DAYS) || 30;
const DAY_MS = 24 * 60 * 60 * 1000;
const TOUCH_EVERY_MS = 60 * 60 * 1000; // update lastUsedAt / expiresAt at most once an hour

const sessionSchema = new mongoose.Schema(
  {
    tokenHash: { type: String, required: true, unique: true },
    user: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true, index: true },
    client: { type: String, enum: ['web', 'app', 'other'], default: 'other' },
    deviceName: { type: String, default: '', maxlength: 100 },
    lastUsedAt: { type: Date, default: Date.now },
    expiresAt: { type: Date, required: true },
  },
  { timestamps: true },
);

// MongoDB deletes expired sessions by itself
sessionSchema.index({ expiresAt: 1 }, { expireAfterSeconds: 0 });

export const hashToken = (token) => createHash('sha256').update(token).digest('hex');

const Session = mongoose.model('Session', sessionSchema);

/** Creates a session and returns the token (shown to the client once). */
export const createSession = async (userId, { client = 'other', deviceName = '' } = {}) => {
  const token = randomBytes(32).toString('base64url');
  const expiresAt = new Date(Date.now() + SESSION_DAYS * DAY_MS);
  await Session.create({ tokenHash: hashToken(token), user: userId, client, deviceName, expiresAt });
  return { token, expiresAt };
};

/** Finds the live session for a token (with its user), extending it if it is being used. */
export const findSession = async (token) => {
  const session = await Session.findOne({ tokenHash: hashToken(token), expiresAt: { $gt: new Date() } }).populate(
    'user',
  );
  if (!session?.user) return null;

  if (Date.now() - session.lastUsedAt.getTime() > TOUCH_EVERY_MS) {
    session.lastUsedAt = new Date();
    session.expiresAt = new Date(Date.now() + SESSION_DAYS * DAY_MS);
    await Session.updateOne({ _id: session._id }, { lastUsedAt: session.lastUsedAt, expiresAt: session.expiresAt });
  }
  return session;
};

export default Session;
