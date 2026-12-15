import Reading, { READING_KINDS } from '../models/reading.model.js';
import Participant from '../models/participant.model.js';
import '../models/wifiMachine.model.js'; // for populate('machine')
import { isValidDate } from '../middleware/date.middleware.js';
import { ITS_REGEX } from '../utils/excel.js';

const MAX_READINGS = 200; // per request

const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);

/** Error message if a reading's values are missing or out of range, or null if they are fine. */
export const valuesProblem = (kind, values) => {
  const v = values ?? {};
  if (kind === 'bp') {
    const [s, d, p] = [num(v.systolic), num(v.diastolic), num(v.pulse)];
    if (s == null || s < 40 || s > 300) return 'systolic must be 40-300 mmHg';
    if (d == null || d < 20 || d > 200) return 'diastolic must be 20-200 mmHg';
    if (p != null && (p < 20 || p > 250)) return 'pulse must be 20-250 bpm';
  } else if (kind === 'rbs') {
    const g = num(v.glucose);
    if (g == null || g < 10 || g > 1000) return 'glucose must be 10-1000 mg/dL';
  } else {
    const w = num(v.weight);
    if (w == null || w < 1 || w > 350) return 'weight must be 1-350 kg';
  }
  return null;
};

/** The values stored for a reading (call after valuesProblem). */
export const cleanValues = (kind, v) => {
  if (kind === 'bp') return { systolic: v.systolic, diastolic: v.diastolic, pulse: num(v.pulse) };
  if (kind === 'rbs') return { glucose: v.glucose };
  return { weight: Math.round(v.weight * 10) / 10 }; // kg, 1 decimal
};

/** Error message, or null if the reading is well formed. */
const invalidReason = (r) => {
  if (!r || typeof r !== 'object') return 'Not a reading object';
  if (typeof r.readingId !== 'string' || !r.readingId.trim() || r.readingId.length > 64) return 'readingId is required';
  if (!isValidDate(String(r.screeningDate ?? ''))) return 'screeningDate must be YYYY-MM-DD';
  if (!Number.isInteger(r.tableNumber) || r.tableNumber < 1) return 'tableNumber must be a table number';
  if (!READING_KINDS.includes(r.kind)) return `kind must be one of: ${READING_KINDS.join(', ')}`;
  if (!Number.isInteger(r.version) || r.version < 1) return 'version must be a whole number from 1';
  if (Number.isNaN(new Date(r.takenAt).getTime())) return 'takenAt must be a date';
  if (r.its != null && !ITS_REGEX.test(String(r.its))) return 'its must be 8 digits or null';
  if (r.readingId.startsWith('wifi:')) return 'readingId must not start with "wifi:"';
  return valuesProblem(r.kind, r.values);
};

// POST /api/readings  { readings: [{ readingId, screeningDate, tableNumber, kind, values, takenAt, its, discarded, version, deviceId, source }] }
// Stores each reading (or its newer version). Results per reading:
//   saved    - stored / updated
//   stale    - the server already has this version or a newer one (nothing changed)
//   rejected - malformed, will never succeed
export const saveReadings = async (req, res) => {
  const list = req.body?.readings;
  if (!Array.isArray(list) || list.length === 0) return res.status(400).json({ error: 'readings must be a non-empty list' });
  if (list.length > MAX_READINGS) return res.status(400).json({ error: `At most ${MAX_READINGS} readings per request` });

  const results = [];
  for (const r of list) {
    const reason = invalidReason(r);
    if (reason) {
      results.push({ readingId: r?.readingId ?? null, status: 'rejected', message: reason });
      continue;
    }
    const its = r.its == null ? null : String(r.its);
    const doc = {
      screeningDate: r.screeningDate,
      tableNumber: r.tableNumber,
      kind: r.kind,
      values: cleanValues(r.kind, r.values),
      takenAt: new Date(r.takenAt),
      its,
      discarded: Boolean(r.discarded),
      version: r.version,
      deviceId: String(r.deviceId ?? '').slice(0, 64),
      source: String(r.source ?? '').slice(0, 64),
      reporter: req.user?._id ?? null,
    };
    try {
      // Only a newer version replaces what is stored (versions can arrive out of order after a lost reply).
      // Never a Wi-Fi machine's reading (the phone doesn't send those).
      await Reading.updateOne(
        { readingId: r.readingId, version: { $lt: r.version }, channel: { $ne: 'wifi' } },
        { $set: doc, $setOnInsert: { readingId: r.readingId } },
        { upsert: true },
      );
    } catch (err) {
      if (err.code !== 11000) throw err;
      results.push({ readingId: r.readingId, status: 'stale' }); // the stored version is the same or newer
      continue;
    }
    const message =
      its && !(await Participant.exists({ screeningDate: r.screeningDate, itsNumber: its }))
        ? `ITS ${its} is not in the list for ${r.screeningDate}`
        : undefined;
    results.push({ readingId: r.readingId, status: 'saved', ...(message ? { message } : {}) });
  }
  res.json({ results });
};

// GET /api/readings?date=YYYY-MM-DD[&its=...][&table=N][&channel=bluetooth|wifi][&kind=bp|rbs|weight]
//   -> readings of the date (discarded ones left out), oldest first
export const listReadings = async (req, res) => {
  const filter = { screeningDate: req.screeningDate, discarded: false };
  if (req.query.its) filter.its = String(req.query.its);
  if (req.query.table) filter.tableNumber = Number(req.query.table);
  if (req.query.channel) filter.channel = String(req.query.channel);
  if (req.query.kind) filter.kind = String(req.query.kind);
  const readings = await Reading.find(filter, '-_id -__v')
    .populate('machine', 'name')
    .sort({ takenAt: 1 })
    .limit(5000)
    .lean();
  res.json({ screeningDate: req.screeningDate, count: readings.length, readings });
};

/**
 * Which device tests each person already has a reading for: Map its -> Set of kinds.
 */
export const readingKindsByIts = async (screeningDate, itsNumbers) => {
  if (!itsNumbers.length) return new Map();
  const rows = await Reading.aggregate([
    { $match: { screeningDate, its: { $in: itsNumbers }, discarded: false } },
    { $group: { _id: '$its', kinds: { $addToSet: '$kind' } } },
  ]);
  return new Map(rows.map((r) => [r._id, new Set(r.kinds)]));
};
