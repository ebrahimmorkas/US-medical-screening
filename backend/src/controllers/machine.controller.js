import { randomUUID } from 'node:crypto';
import Reading from '../models/reading.model.js';
import Screening from '../models/screening.model.js';
import { findMachineByKey } from '../models/wifiMachine.model.js';
import { isValidDate } from '../middleware/date.middleware.js';
import { valuesProblem, cleanValues } from './reading.controller.js';
import { testsOf } from './screening.controller.js';

// What a Wi-Fi machine calls, with its key instead of a user's sign-in (see models/wifiMachine.model.js).
// For now its readings are only received and stored: they are not tagged to a person.

const MAX_READINGS = 200; // per request

// The screening date of a reading that doesn't say: the day it arrives, in the screening's time zone
// (SCREENING_TIMEZONE, default India), not the server's (hosted servers run in UTC).
const TIME_ZONE = process.env.SCREENING_TIMEZONE || 'Asia/Kolkata';
const dayFormat = new Intl.DateTimeFormat('en-CA', { timeZone: TIME_ZONE, year: 'numeric', month: '2-digit', day: '2-digit' });
export const screeningDayOf = (date) => dayFormat.format(date); // en-CA gives YYYY-MM-DD

const fail = (res, status, code, error) => res.status(status).json({ error, code });

/** Reads the machine key ("Authorization: Bearer <key>" or "X-Machine-Key: <key>") and puts the machine on req.machine. */
export const machineAuth = async (req, res, next) => {
  const [scheme, bearer] = String(req.headers.authorization ?? '').split(' ');
  const key = String(req.headers['x-machine-key'] ?? '').trim() || (scheme?.toLowerCase() === 'bearer' ? bearer : '');
  if (!key) return fail(res, 401, 'MACHINE_KEY_REQUIRED', 'Send the machine key: Authorization: Bearer <key>');
  const machine = await findMachineByKey(key);
  if (!machine) return fail(res, 401, 'MACHINE_KEY_INVALID', 'Unknown or disabled machine key');
  req.machine = machine;
  machine.lastSeenAt = new Date();
  next();
};

// Machines and gateways often send numbers as text ("128")
const toNumber = (v) => {
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (typeof v === 'string' && v.trim() !== '' && Number.isFinite(Number(v))) return Number(v);
  return null;
};

/**
 * The values of one reading from a Wi-Fi machine of [kind], in the units the server stores, or { error }.
 * Accepted (at the top level or inside "values"):
 *   bp:     systolic, diastolic (mmHg), pulse (bpm, optional)
 *   rbs:    glucose, unit "mg/dL" (default) or "mmol/L"
 *   weight: weight, unit "kg" (default) or "lb"
 */
export const machineValues = (kind, body) => {
  const v = { ...body, ...(body.values && typeof body.values === 'object' ? body.values : {}) };
  const unit = String(v.unit ?? '').trim().toLowerCase();
  let values;
  if (kind === 'bp') {
    values = { systolic: toNumber(v.systolic), diastolic: toNumber(v.diastolic), pulse: toNumber(v.pulse) };
  } else if (kind === 'rbs') {
    const g = toNumber(v.glucose);
    if (unit && unit !== 'mg/dl' && unit !== 'mmol/l') return { error: 'unit must be mg/dL or mmol/L' };
    values = { glucose: g != null && unit === 'mmol/l' ? Math.round(g * 18.016) : g };
  } else {
    const w = toNumber(v.weight);
    if (unit && unit !== 'kg' && unit !== 'lb' && unit !== 'lbs') return { error: 'unit must be kg or lb' };
    values = { weight: w != null && unit.startsWith('lb') ? w * 0.45359237 : w };
  }
  const problem = valuesProblem(kind, values);
  return problem ? { error: problem } : { values: cleanValues(kind, values) };
};

/** When the reading was taken: the machine's time if it sends a sensible one, else now. */
const takenAtOf = (value, now) => {
  if (value == null || value === '') return now;
  const d = new Date(typeof value === 'number' && value < 1e12 ? value * 1000 : value); // epoch seconds or ms, or ISO
  if (Number.isNaN(d.getTime())) return null;
  // A machine whose clock was never set says 2000-01-01; a reading can't be from the future either
  if (d.getTime() > now.getTime() + 5 * 60 * 1000 || d.getFullYear() < 2020) return now;
  return d;
};

// How the date's test for [kind] gets its readings: 'wifi', 'bluetooth', or null (no such test that day)
const connectionOn = async (screeningDate, kind) => {
  const doc = await Screening.findOne({ screeningDate }, 'tests').lean();
  return testsOf(doc).find((t) => t.kind === kind)?.connection ?? null;
};

const MACHINE_NAMES = { bp: 'BP', rbs: 'RBS', weight: 'weight' };

// GET /api/machine  -> who this key belongs to and today's screening date (for setting up / testing the machine)
export const machineInfo = async (req, res) => {
  const m = req.machine;
  await m.save();
  const now = new Date();
  const screeningDate = screeningDayOf(now);
  res.json({
    name: m.name,
    kind: m.kind,
    tableNumber: m.tableNumber,
    screeningDate,
    // How today's test for this machine's kind is set up: 'wifi', 'bluetooth', or null (no such test today)
    connection: await connectionOn(screeningDate, m.kind),
    serverTime: now.toISOString(),
  });
};

// POST /api/machine/readings
//   one reading:  { systolic: 128, diastolic: 84, pulse: 72, takenAt?: "...", id?: "...", screeningDate?: "YYYY-MM-DD" }
//   or several:   { readings: [ ...the same... ] }   (e.g. a machine that kept readings while offline)
// The kind is the machine's own (set by the admin). Without screeningDate, the reading goes to the day it arrives,
// and one taken on another day (an old one from the machine's memory) is rejected. `id` is the machine's id for the reading, if it has one:
// a reading sent again with the same id is stored once ("duplicate").
// Results per reading: saved, duplicate, or rejected (with a message). A single rejected reading answers 400.
export const receiveReadings = async (req, res) => {
  const m = req.machine;
  const body = req.body && typeof req.body === 'object' ? req.body : {};
  const batch = Array.isArray(body.readings);
  const list = batch ? body.readings : [body];
  if (list.length === 0) return res.status(400).json({ error: 'readings must not be empty' });
  if (list.length > MAX_READINGS) return res.status(400).json({ error: `At most ${MAX_READINGS} readings per request` });

  const now = new Date();
  const connections = new Map(); // screeningDate -> this kind's connection that day
  const results = [];
  for (const item of list) {
    const r = item && typeof item === 'object' ? item : {};
    const id = r.id == null ? null : String(r.id).trim().slice(0, 64) || null;
    const reject = (message) => results.push({ id, status: 'rejected', message });

    if (r.screeningDate != null && !isValidDate(String(r.screeningDate))) {
      reject('screeningDate must be YYYY-MM-DD');
      continue;
    }
    const takenAt = takenAtOf(r.takenAt, now);
    if (!takenAt) {
      reject('takenAt must be a date (ISO text or epoch seconds/ms)');
      continue;
    }
    const { values, error } = machineValues(m.kind, r);
    if (error) {
      reject(error);
      continue;
    }

    const screeningDate = r.screeningDate ? String(r.screeningDate) : screeningDayOf(now);
    // Like Bluetooth machines: an old reading from the machine's memory is not today's screening
    if (!r.screeningDate && screeningDayOf(takenAt) !== screeningDate) {
      reject(`Old reading from the machine's memory (taken ${screeningDayOf(takenAt)}), not from today`);
      continue;
    }
    const readingId = `wifi:${m._id}:${id ?? randomUUID()}`;
    try {
      await Reading.create({
        readingId,
        screeningDate,
        tableNumber: m.tableNumber ?? null,
        kind: m.kind,
        values,
        takenAt,
        its: null, // not tagged to a person yet
        version: 1,
        deviceId: String(m._id),
        source: m.name,
        channel: 'wifi',
        machine: m._id,
      });
    } catch (err) {
      if (err.code !== 11000) throw err;
      results.push({ id, status: 'duplicate' });
      continue;
    }
    m.lastReadingAt = now;

    if (!connections.has(screeningDate)) connections.set(screeningDate, await connectionOn(screeningDate, m.kind));
    const connection = connections.get(screeningDate);
    const message =
      connection === 'wifi'
        ? undefined
        : connection === 'bluetooth'
          ? `Saved, but the ${MACHINE_NAMES[m.kind]} test on ${screeningDate} is set to Bluetooth`
          : `Saved, but there is no ${MACHINE_NAMES[m.kind]} test on ${screeningDate}`;
    results.push({ id, status: 'saved', screeningDate, ...(message ? { message } : {}) });
  }
  await m.save(); // lastSeenAt / lastReadingAt

  const status = !batch && results[0].status === 'rejected' ? 400 : 200;
  res.status(status).json({ machine: m.name, kind: m.kind, results });
};
