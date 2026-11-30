import Scan from '../models/scan.model.js';
import Participant from '../models/participant.model.js';
import ScreeningTable from '../models/screeningTable.model.js';
import { tablesWithCounts } from './table.controller.js';
import { tableOf } from './desk.controller.js';
import { ROLES } from '../models/user.model.js';
import { isValidDate } from '../middleware/date.middleware.js';
import { ITS_REGEX } from '../utils/excel.js';

const MAX_SCANS = 100; // per request (the app sends its queue in chunks)
const MAX_PEOPLE = 50; // per scan (one family)

/** Returns an error message, or null if the scan is well formed. */
const invalidReason = (s) => {
  if (!s || typeof s !== 'object') return 'Not a scan object';
  if (typeof s.clientId !== 'string' || !s.clientId.trim() || s.clientId.length > 64) return 'clientId is required (max 64 characters)';
  if (!isValidDate(String(s.screeningDate ?? ''))) return 'screeningDate must be YYYY-MM-DD';
  if (!Array.isArray(s.itsNumbers) || s.itsNumbers.length === 0) return 'itsNumbers must be a non-empty list';
  if (s.itsNumbers.length > MAX_PEOPLE) return `At most ${MAX_PEOPLE} people per scan`;
  const bad = s.itsNumbers.filter((its) => !ITS_REGEX.test(String(its)));
  if (bad.length) return `Not 8-digit ITS numbers: ${bad.join(', ')}`;
  if (s.tableNumber != null && !(Number.isInteger(s.tableNumber) && s.tableNumber >= 1)) return 'tableNumber must be a whole number from 1, or null';
  if (Number.isNaN(new Date(s.scannedAt).getTime())) return 'scannedAt must be a date';
  return null;
};

/**
 * Applies one scan to the people of its date. Safe to run twice for the same scan:
 * - checkedInAt keeps the earliest save time;
 * - the table is only changed if this scan is newer than the one that set the current table,
 *   so saves arriving late (from a phone that was offline) never undo a newer assignment.
 */
const applyScan = async (s, notes) => {
  const { screeningDate } = s;
  const itsNumbers = [...new Set(s.itsNumbers.map(String))];
  const scannedAt = new Date(s.scannedAt);

  const found = new Set(
    (await Participant.find({ screeningDate, itsNumber: { $in: itsNumbers } }, 'itsNumber').lean()).map((p) => p.itsNumber),
  );
  const missing = itsNumbers.filter((its) => !found.has(its));
  if (missing.length) notes.push(`Not in the list for ${screeningDate} (skipped): ${missing.join(', ')}`);
  const present = itsNumbers.filter((its) => found.has(its));
  if (!present.length) return;

  // Native driver: a pipeline update (keeps the earliest checkedInAt in one step)
  await Participant.collection.updateMany({ screeningDate, itsNumber: { $in: present } }, [
    { $set: { checkedInAt: { $min: [{ $ifNull: ['$checkedInAt', scannedAt] }, scannedAt] }, updatedAt: '$$NOW' } },
  ]);

  let table = s.tableNumber ?? null;
  if (table != null && !(await ScreeningTable.exists({ screeningDate, number: table }))) {
    notes.push(`Table ${table} does not exist any more - saved as present without a table`);
    table = null;
  }
  if (table != null) {
    await Participant.updateMany(
      {
        screeningDate,
        itsNumber: { $in: present },
        $or: [{ tableAssignedAt: null }, { tableAssignedAt: { $lte: scannedAt } }],
      },
      { $set: { tableNumber: table, tableAssignedAt: scannedAt } },
    );
  }
};

// POST /api/scans  { scans: [{ clientId, screeningDate, deviceId, scannedIts, itsNumbers, tableNumber, scannedAt }] }
// Saves queued scans from the app, in order. Each gets a result:
//   saved     - stored now
//   duplicate - this clientId was stored before (e.g. the reply was lost) - nothing changed
//   rejected  - malformed, will never succeed (the app shows it and stops retrying);
//               also a reporter sending people anywhere but their own table
// Also returns the latest table counts for every date in the request.
export const saveScans = async (req, res) => {
  const scans = req.body?.scans;
  if (!Array.isArray(scans) || scans.length === 0) return res.status(400).json({ error: 'scans must be a non-empty list' });
  if (scans.length > MAX_SCANS) return res.status(400).json({ error: `At most ${MAX_SCANS} scans per request` });

  const results = [];
  const dates = new Set();
  const isReporter = req.user?.role === ROLES.REPORTER;
  const ownTable = new Map(); // date -> the reporter's table number (or null)
  for (const s of scans) {
    const reason = invalidReason(s);
    if (reason) {
      results.push({ clientId: s?.clientId ?? null, status: 'rejected', message: reason });
      continue;
    }
    dates.add(s.screeningDate);
    if (await Scan.exists({ clientId: s.clientId })) {
      results.push({ clientId: s.clientId, status: 'duplicate' });
      continue;
    }

    if (isReporter) {
      if (!ownTable.has(s.screeningDate)) {
        ownTable.set(s.screeningDate, (await tableOf(s.screeningDate, req.user._id))?.number ?? null);
      }
      const own = ownTable.get(s.screeningDate);
      if (own == null || s.tableNumber !== own) {
        results.push({
          clientId: s.clientId,
          status: 'rejected',
          message: own == null ? `You have no table on ${s.screeningDate}` : `Reporters can only send people to their own table (Table ${own})`,
        });
        continue;
      }
    }

    const notes = [];
    await applyScan(s, notes);
    try {
      await Scan.create({
        clientId: s.clientId,
        screeningDate: s.screeningDate,
        deviceId: String(s.deviceId ?? ''),
        scannedIts: String(s.scannedIts ?? ''),
        itsNumbers: s.itsNumbers.map(String),
        tableNumber: s.tableNumber ?? null,
        scannedAt: new Date(s.scannedAt),
        notes,
      });
    } catch (err) {
      if (err.code !== 11000) throw err; // the same scan arrived twice at the same moment
      results.push({ clientId: s.clientId, status: 'duplicate' });
      continue;
    }
    results.push({ clientId: s.clientId, status: 'saved', ...(notes.length ? { message: notes.join('; ') } : {}) });
  }

  const tables = {};
  for (const d of dates) {
    tables[d] = (await tablesWithCounts(d)).map((t) => ({ number: t.number, name: t.name, people: t.people }));
  }
  res.json({ results, tables });
};

// GET /api/scans?date=YYYY-MM-DD  -> the saves received for that date, newest first
export const listScans = async (req, res) => {
  const { screeningDate } = req;
  const [scans, checkedIn] = await Promise.all([
    Scan.find({ screeningDate }).sort({ scannedAt: -1 }).limit(1000).lean(),
    Participant.countDocuments({ screeningDate, checkedInAt: { $ne: null } }),
  ]);
  res.json({ screeningDate, count: scans.length, checkedIn, scans });
};
