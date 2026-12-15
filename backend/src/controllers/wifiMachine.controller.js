import mongoose from 'mongoose';
import WifiMachine, { newMachineKey } from '../models/wifiMachine.model.js';
import { READING_KINDS } from '../models/reading.model.js';

// Admin: the Wi-Fi machines that may send readings straight to the server, and their keys.

const MAX_MACHINES = 200;

const toJSON = (m) => ({
  _id: String(m._id),
  name: m.name,
  kind: m.kind,
  tableNumber: m.tableNumber ?? null,
  enabled: m.enabled,
  keyHint: m.keyHint,
  lastSeenAt: m.lastSeenAt,
  lastReadingAt: m.lastReadingAt,
  createdAt: m.createdAt,
});

const cleanName = (value) => String(value ?? '').replace(/\s+/g, ' ').trim();

/** Error message if [name] can't be used (empty, too long, or another machine's). */
const nameProblem = async (name, except) => {
  if (!name) return 'Machine name is required';
  if (name.length > 60) return 'Machine name must be 60 characters or less';
  const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const other = await WifiMachine.findOne({ name: new RegExp(`^${escaped}$`, 'i'), _id: { $ne: except } }).lean();
  return other ? `A machine named "${other.name}" already exists` : null;
};

/** The table number from a request ({ tableNumber: 3 } or null), or { error }. */
const tableOf = (value) => {
  if (value == null || value === '') return { table: null };
  const n = Number(value);
  return Number.isInteger(n) && n >= 1 && n <= 1000 ? { table: n } : { error: 'tableNumber must be a table number or null' };
};

const findMachine = (id) => (mongoose.isValidObjectId(id) ? WifiMachine.findById(id) : null);

// GET /api/wifi-machines
export const listMachines = async (req, res) => {
  const machines = await WifiMachine.find().sort({ kind: 1, name: 1 }).lean();
  res.json({ machines: machines.map(toJSON) });
};

// POST /api/wifi-machines  { name, kind: "bp" | "rbs" | "weight", tableNumber? }  -> 201 { machine, key }
// The key is in this answer only: put it in the machine now.
export const createMachine = async (req, res) => {
  const name = cleanName(req.body?.name);
  const problem = await nameProblem(name);
  if (problem) return res.status(400).json({ error: problem });
  const kind = req.body?.kind;
  if (!READING_KINDS.includes(kind)) return res.status(400).json({ error: `kind must be one of: ${READING_KINDS.join(', ')}` });
  const { table, error } = tableOf(req.body?.tableNumber);
  if (error) return res.status(400).json({ error });
  if ((await WifiMachine.countDocuments()) >= MAX_MACHINES) {
    return res.status(400).json({ error: `At most ${MAX_MACHINES} machines` });
  }

  const { key, keyHash, keyHint } = newMachineKey();
  const machine = await WifiMachine.create({ name, kind, tableNumber: table, keyHash, keyHint, createdBy: req.user._id });
  res.status(201).json({ machine: toJSON(machine), key });
};

// PATCH /api/wifi-machines/:id  { name?, kind?, tableNumber?, enabled? }
export const updateMachine = async (req, res) => {
  const machine = await findMachine(req.params.id);
  if (!machine) return res.status(404).json({ error: 'Machine not found' });
  const body = req.body ?? {};

  if (body.name !== undefined) {
    const name = cleanName(body.name);
    const problem = await nameProblem(name, machine._id);
    if (problem) return res.status(400).json({ error: problem });
    machine.name = name;
  }
  if (body.kind !== undefined) {
    if (!READING_KINDS.includes(body.kind)) {
      return res.status(400).json({ error: `kind must be one of: ${READING_KINDS.join(', ')}` });
    }
    machine.kind = body.kind;
  }
  if (body.tableNumber !== undefined) {
    const { table, error } = tableOf(body.tableNumber);
    if (error) return res.status(400).json({ error });
    machine.tableNumber = table;
  }
  if (body.enabled !== undefined) {
    if (typeof body.enabled !== 'boolean') return res.status(400).json({ error: 'enabled must be true or false' });
    machine.enabled = body.enabled;
  }
  await machine.save();
  res.json({ machine: toJSON(machine) });
};

// POST /api/wifi-machines/:id/key  -> { machine, key }: a new key; the old one stops working at once
export const replaceKey = async (req, res) => {
  const machine = await findMachine(req.params.id);
  if (!machine) return res.status(404).json({ error: 'Machine not found' });
  const { key, keyHash, keyHint } = newMachineKey();
  Object.assign(machine, { keyHash, keyHint });
  await machine.save();
  res.json({ machine: toJSON(machine), key });
};

// DELETE /api/wifi-machines/:id  -> its key stops working; readings it already sent are kept
export const deleteMachine = async (req, res) => {
  const machine = await findMachine(req.params.id);
  if (!machine) return res.status(404).json({ error: 'Machine not found' });
  await machine.deleteOne();
  res.json({ ok: true });
};
