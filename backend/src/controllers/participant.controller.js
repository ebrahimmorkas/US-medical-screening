import { testsOf } from './screening.controller.js';
import Participant from '../models/participant.model.js';
import ScreeningTable from '../models/screeningTable.model.js';
import Screening from '../models/screening.model.js';
import { tablesWithCounts } from './table.controller.js';
import { ITS_REGEX, readFamilyWorkbook, buildTemplate } from '../utils/excel.js';

// All participant data belongs to a screening date (req.screeningDate, set by requireDate).
// A family = everyone with the same hofId (the family's HOF ID); isHof marks its head.
// A HOF's HOF ID is usually their own ITS number, but may be different.

/**
 * Validates rows from both sheets. Returns the valid records and a list of issues.
 * HOF sheet: HOF ID may be given; if empty, the HOF's own ITS is used. Each HOF needs a different HOF ID.
 * Family sheet: HOF ID must be the HOF ID of a HOF in this file or already uploaded for the same date.
 */
const validate = async ({ hofSheetName, familySheetName, hofs, members }, screeningDate) => {
  const issues = [];
  const seen = new Map(); // its -> "Sheet row N"
  const valid = [];
  const itsInFile = new Set([...hofs, ...members].map((r) => r.itsNumber));

  const check = (r, sheet) => {
    const issue = (message) => issues.push({ sheet, row: r.row, itsNumber: r.itsNumber, name: r.name, message });
    if (!r.itsNumber) return issue('ITS Number is missing');
    if (!ITS_REGEX.test(r.itsNumber)) return issue(`ITS Number "${r.itsNumber}" is not 8 digits`);
    if (seen.has(r.itsNumber)) return issue(`Duplicate: same ITS already in ${seen.get(r.itsNumber)}`);
    seen.set(r.itsNumber, `${sheet} row ${r.row}`);
    return true;
  };

  // --- HOF sheet
  const hofRows = new Map(); // hofId -> row of the HOF using it
  for (const r of hofs) {
    if (check(r, hofSheetName) !== true) continue;
    const issue = (message) => issues.push({ sheet: hofSheetName, row: r.row, itsNumber: r.itsNumber, name: r.name, message });
    const hofId = r.hofId || r.itsNumber;
    if (!ITS_REGEX.test(hofId)) issue(`HOF ID "${hofId}" is not 8 digits`);
    else if (hofRows.has(hofId)) issue(`HOF ID ${hofId} is already used by the HOF in row ${hofRows.get(hofId).row} - each family needs its own HOF ID`);
    else hofRows.set(hofId, r);
  }

  // A HOF ID already used by a different HOF uploaded earlier for this date (who is not in this file) is a clash
  const dbHofs = await Participant.find(
    { screeningDate, isHof: true, hofId: { $in: [...hofRows.keys()] } },
    'itsNumber name hofId',
  ).lean();
  for (const other of dbHofs) {
    const r = hofRows.get(other.hofId);
    if (other.itsNumber === r.itsNumber || itsInFile.has(other.itsNumber)) continue;
    issues.push({ sheet: hofSheetName, row: r.row, itsNumber: r.itsNumber, name: r.name,
      message: `HOF ID ${other.hofId} already belongs to HOF ${other.itsNumber}${other.name ? ` (${other.name})` : ''} uploaded earlier` });
    hofRows.delete(other.hofId);
  }
  const hofIdOfHofIts = new Map(); // HOF's ITS -> their HOF ID (for a helpful message)
  for (const [hofId, r] of hofRows) {
    valid.push({ itsNumber: r.itsNumber, name: r.name, isHof: true, hofId });
    hofIdOfHofIts.set(r.itsNumber, hofId);
  }

  // --- Family Members sheet: HOF IDs not in this file must belong to a HOF already uploaded for the same date
  const outsideIds = [...new Set(members.map((m) => m.hofId).filter((id) => ITS_REGEX.test(id) && !hofRows.has(id)))];
  const knownInDb = new Set(
    (await Participant.find({ screeningDate, isHof: true, hofId: { $in: outsideIds } }, 'hofId').lean()).map((p) => p.hofId),
  );

  for (const r of members) {
    if (check(r, familySheetName) !== true) continue;
    const issue = (message) => issues.push({ sheet: familySheetName, row: r.row, itsNumber: r.itsNumber, name: r.name, message });
    if (!r.hofId) issue(`HOF ID is missing (a HOF belongs in the "${hofSheetName}" sheet)`);
    else if (!ITS_REGEX.test(r.hofId)) issue(`HOF ID "${r.hofId}" is not 8 digits`);
    else if (r.hofId === r.itsNumber) issue(`HOF ID is the person's own ITS - put this person in "${hofSheetName}"`);
    else if (!hofRows.has(r.hofId) && !knownInDb.has(r.hofId)) {
      const realId = hofIdOfHofIts.get(r.hofId);
      issue(realId
        ? `${r.hofId} is the ITS of a HOF whose HOF ID is ${realId} - use HOF ID ${realId}`
        : `No HOF with HOF ID ${r.hofId} in the "${hofSheetName}" sheet`);
    } else valid.push({ itsNumber: r.itsNumber, name: r.name, isHof: false, hofId: r.hofId });
  }

  return { valid, issues };
};

// POST /api/participants/upload?date=YYYY-MM-DD  (multipart/form-data, field "file")
export const uploadFamilyExcel = async (req, res) => {
  if (!req.file) return res.status(400).json({ error: 'Please attach an .xlsx file in the "file" field' });
  const { screeningDate } = req;

  const workbook = await readFamilyWorkbook(req.file.buffer);
  const { valid, issues } = await validate(workbook, screeningDate);

  // Insert new people, update changed ones, leave identical ones alone (all within this date)
  const existing = new Map(
    (await Participant.find({ screeningDate, itsNumber: { $in: valid.map((v) => v.itsNumber) } }).lean())
      .map((p) => [p.itsNumber, p]),
  );
  const uploadBatch = `${new Date().toISOString()} ${req.file.originalname}`;
  const toInsert = [];
  const toUpdate = [];
  for (const v of valid) {
    const old = existing.get(v.itsNumber);
    if (!old) {
      toInsert.push({ ...v, screeningDate, uploadBatch });
      continue;
    }
    // A blank name in the new file keeps the name already saved
    const name = v.name || old.name;
    if (old.name !== name || old.hofId !== v.hofId || old.isHof !== v.isHof) toUpdate.push({ ...v, name });
  }

  // Updates first, so a HOF giving up a HOF ID frees it before a new HOF takes it
  if (toUpdate.length) {
    await Participant.bulkWrite(
      toUpdate.map(({ itsNumber, name, isHof, hofId }) => ({
        updateOne: { filter: { screeningDate, itsNumber }, update: { $set: { name, isHof, hofId, uploadBatch } } },
      })),
    );
  }
  if (toInsert.length) await Participant.insertMany(toInsert, { ordered: false });

  res.status(201).json({
    screeningDate,
    fileName: req.file.originalname,
    totalRows: workbook.hofs.length + workbook.members.length,
    hofs: valid.filter((v) => v.isHof).length,
    familyMembers: valid.filter((v) => !v.isHof).length,
    inserted: toInsert.length,
    updated: toUpdate.length,
    unchanged: valid.length - toInsert.length - toUpdate.length,
    issues,
  });
};

// GET /api/participants?date=YYYY-MM-DD&page=1&limit=50&search=&type=hof|member
export const listParticipants = async (req, res) => {
  const { screeningDate } = req;
  const page = Math.max(1, parseInt(req.query.page, 10) || 1);
  const limit = Math.min(500, Math.max(1, parseInt(req.query.limit, 10) || 50));
  const search = String(req.query.search ?? '').trim();

  const filter = { screeningDate };
  if (/^\d+$/.test(search)) filter.$or = [{ itsNumber: { $regex: `^${search}` } }, { hofId: { $regex: `^${search}` } }];
  else if (search) filter.name = { $regex: search.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), $options: 'i' };
  if (req.query.type === 'hof') filter.isHof = true;
  if (req.query.type === 'member') filter.isHof = false;

  const [total, participants] = await Promise.all([
    Participant.countDocuments(filter),
    Participant.find(filter).sort({ hofId: 1, isHof: -1, itsNumber: 1 }).skip((page - 1) * limit).limit(limit).lean(),
  ]);

  // Enrich: member count for HOFs, HOF name for family members
  const hofFamilies = participants.filter((p) => p.isHof).map((p) => p.hofId);
  const memberFamilies = [...new Set(participants.filter((p) => !p.isHof).map((p) => p.hofId))];
  const [counts, hofNames] = await Promise.all([
    Participant.aggregate([
      { $match: { screeningDate, isHof: false, hofId: { $in: hofFamilies } } },
      { $group: { _id: '$hofId', n: { $sum: 1 } } },
    ]),
    Participant.find({ screeningDate, isHof: true, hofId: { $in: memberFamilies } }, 'hofId name').lean(),
  ]);
  const countMap = new Map(counts.map((c) => [c._id, c.n]));
  const nameMap = new Map(hofNames.map((h) => [h.hofId, h.name]));

  res.json({
    screeningDate,
    total,
    page,
    limit,
    participants: participants.map((p) => ({
      ...p,
      ...(p.isHof ? { familyCount: countMap.get(p.hofId) ?? 0 } : { hofName: nameMap.get(p.hofId) ?? '' }),
    })),
  });
};

// GET /api/participants/sync?date=YYYY-MM-DD&version=<token>
// Everything the scanning app needs for the date in one compact response, kept offline on the device:
// the table mode, the tables (with how many people each has) and every person (with their table).
// `version` changes whenever people, tables or settings change. If the app sends the version
// it already has and nothing changed, only { upToDate: true } is returned (no data transferred).
export const syncParticipants = async (req, res) => {
  const { screeningDate } = req;
  const lastChange = (Model) =>
    Model.aggregate([
      { $match: { screeningDate } },
      { $group: { _id: null, count: { $sum: 1 }, lastUpdated: { $max: '$updatedAt' } } },
    ]).then(([s]) => s ?? { count: 0, lastUpdated: null });
  const [people, tables, settings] = await Promise.all([
    lastChange(Participant),
    lastChange(ScreeningTable),
    Screening.findOne({ screeningDate }, 'tableMode tests updatedAt').lean(),
  ]);
  const stamp = (d) => (d ? d.getTime() : 0);
  const version = [
    people.count, stamp(people.lastUpdated), tables.count, stamp(tables.lastUpdated), stamp(settings?.updatedAt),
  ].join('-');

  if (req.query.version === version) {
    return res.json({ screeningDate, version, upToDate: true, count: people.count });
  }

  const [list, tableList] = await Promise.all([
    Participant.find({ screeningDate }, 'itsNumber name isHof hofId tableNumber checkedInAt -_id').sort({ itsNumber: 1 }).lean(),
    tablesWithCounts(screeningDate),
  ]);
  res.json({
    screeningDate,
    version,
    upToDate: false,
    count: list.length,
    tableMode: settings?.tableMode ?? null,
    tests: testsOf(settings),
    tables: tableList.map((t) => ({ number: t.number, name: t.name, people: t.people })),
    // A family = everyone with the same hofId; isHof marks its head. table = assigned table number or null;
    // checkedIn = already saved as present by a scanner.
    participants: list.map((p) => ({
      its: p.itsNumber,
      name: p.name,
      isHof: p.isHof,
      hofId: p.hofId,
      table: p.tableNumber ?? null,
      checkedIn: Boolean(p.checkedInAt),
    })),
  });
};

// GET /api/participants/:its/family?date=YYYY-MM-DD  -> the HOF and all members of that person's family
export const getFamily = async (req, res) => {
  const { screeningDate } = req;
  const person = await Participant.findOne({ screeningDate, itsNumber: req.params.its });
  if (!person) return res.status(404).json({ error: 'ITS number not found for this date' });

  const { hofId } = person;
  const [hof, members] = await Promise.all([
    Participant.findOne({ screeningDate, hofId, isHof: true }),
    Participant.find({ screeningDate, hofId, isHof: false }).sort({ itsNumber: 1 }),
  ]);
  res.json({ hofId, hof, members });
};

// DELETE /api/participants?date=YYYY-MM-DD  (clears that date's people only)
export const clearParticipants = async (req, res) => {
  const { deletedCount } = await Participant.deleteMany({ screeningDate: req.screeningDate });
  res.json({ deleted: deletedCount });
};

// GET /api/participants/template
export const downloadTemplate = async (req, res) => {
  const buffer = await buildTemplate();
  res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  res.setHeader('Content-Disposition', 'attachment; filename="hof-family-template.xlsx"');
  res.send(Buffer.from(buffer));
};
