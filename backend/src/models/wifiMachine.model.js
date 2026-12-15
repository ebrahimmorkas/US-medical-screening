import { randomBytes } from 'node:crypto';
import mongoose from 'mongoose';
import { hashToken } from './session.model.js';
import { READING_KINDS } from './reading.model.js';

// A BP monitor, glucometer or weighing scale that sends its readings straight to the server over Wi-Fi
// (no reporter's phone in between). The admin adds it on the website and gets a key, which is set in the machine
// (or the small gateway in front of it). The machine sends the key with every reading:
//   POST /api/machine/readings   Authorization: Bearer <key>   (or X-Machine-Key: <key>)
// Like sign-in tokens, the key itself is never stored, only its SHA-256 hash; it is shown once, when made.
// Machines are not tied to a screening date: the same machine is used day after day.
const wifiMachineSchema = new mongoose.Schema(
  {
    name: { type: String, required: true, trim: true, maxlength: 60 },
    kind: { type: String, required: true, enum: READING_KINDS }, // what it measures: bp / rbs / weight
    tableNumber: { type: Number, default: null }, // the table it stands at, if any (stored with each reading)
    enabled: { type: Boolean, default: true }, // a disabled machine's readings are refused
    keyHash: { type: String, required: true, unique: true },
    keyHint: { type: String, default: '' }, // last 4 characters of the key, to tell keys apart
    lastSeenAt: { type: Date, default: null }, // last request with this key
    lastReadingAt: { type: Date, default: null }, // last reading saved
    createdBy: { type: mongoose.Schema.Types.ObjectId, ref: 'User', default: null },
  },
  { timestamps: true },
);

/** A new random machine key: { key, keyHash, keyHint }. */
export const newMachineKey = () => {
  const key = `wm_${randomBytes(24).toString('base64url')}`;
  return { key, keyHash: hashToken(key), keyHint: key.slice(-4) };
};

/** The enabled machine with this key, or null. */
export const findMachineByKey = (key) =>
  key ? WifiMachine.findOne({ keyHash: hashToken(key), enabled: true }) : null;

const WifiMachine = mongoose.model('WifiMachine', wifiMachineSchema);

export default WifiMachine;
