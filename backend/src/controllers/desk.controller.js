import ScreeningTable from '../models/screeningTable.model.js';
import Participant from '../models/participant.model.js';
import Screening from '../models/screening.model.js';
import { tablesWithCounts } from './table.controller.js';
import { ITS_REGEX } from '../utils/excel.js';
import { testsOf } from './screening.controller.js';
import { readingKindsByIts } from './reading.controller.js';

// The reporter's desk: a reporter sits at one table per screening date.
// The admin can give them a table (Setup page), or they choose a free one here.
// A table never has two reporters, and a reporter never has two tables on the same date.

/** The table this user sits at on [screeningDate], or null. */
export const tableOf = (screeningDate, userId) => ScreeningTable.findOne({ screeningDate, reporter: userId }).lean();

const tableJson = (t) => ({ number: t.number, name: t.name || `Table ${t.number}` });

const deskFor = async (screeningDate, user) => {
  const [settings, mine, tables] = await Promise.all([
    Screening.findOne({ screeningDate }, 'tableMode tests').lean(),
    tableOf(screeningDate, user._id),
    tablesWithCounts(screeningDate),
  ]);
  const people = mine
    ? await Participant.find({ screeningDate, tableNumber: mine.number }, 'itsNumber name isHof hofId tableAssignedAt -_id')
        .sort({ tableAssignedAt: -1 })
        .lean()
    : [];
  // A person is done when every Bluetooth machine test of the day (BP, RBS, weight) has a reading tagged to them.
  // Wi-Fi machines send straight to the server and are not tagged to people yet, so they don't count here.
  const tests = testsOf(settings);
  const machineKinds = tests.filter((t) => t.connection === 'bluetooth').map((t) => t.kind);
  const have = await readingKindsByIts(screeningDate, people.map((p) => p.itsNumber));
  const isDone = (its) => machineKinds.length > 0 && machineKinds.every((k) => have.get(its)?.has(k));

  return {
    screeningDate,
    tableMode: settings?.tableMode ?? null,
    tests,
    // null = this reporter has no table yet (choose one from `tables`)
    table: mine ? { ...tableJson(mine), assignedBy: mine.reporterAssignedBy ?? 'admin' } : null,
    // Pending = assigned to this table and still missing a reading for a machine test
    pending: people.filter((p) => !isDone(p.itsNumber)).length,
    people: people.map((p) => ({
      done: isDone(p.itsNumber),
      readings: [...(have.get(p.itsNumber) ?? [])],
      its: p.itsNumber,
      name: p.name,
      isHof: p.isHof,
      hofId: p.hofId,
      assignedAt: p.tableAssignedAt,
    })),
    tables: tables.map((t) => ({
      ...tableJson(t),
      people: t.people,
      reporter: t.reporter,
      mine: Boolean(mine && mine.number === t.number),
    })),
  };
};

// GET /api/desk?date=YYYY-MM-DD  -> my table, its pending count and people, and every table (to choose one)
export const getDesk = async (req, res) => {
  res.json(await deskFor(req.screeningDate, req.user));
};

// POST /api/desk/claim?date=YYYY-MM-DD  { number: 3 }  -> sit at a free table
export const claimTable = async (req, res) => {
  const { screeningDate, user } = req;
  const number = Number(req.body?.number);
  if (!Number.isInteger(number) || number < 1) return res.status(400).json({ error: 'number must be a table number' });

  const mine = await tableOf(screeningDate, user._id);
  if (mine) {
    if (mine.number === number) return res.json(await deskFor(screeningDate, user));
    return res.status(409).json({ error: `You already have ${tableJson(mine).name} today. Leave it first.` });
  }

  let table;
  try {
    // Only if nobody sits there (atomic, so two reporters can't take the same table)
    table = await ScreeningTable.findOneAndUpdate(
      { screeningDate, number, reporter: null },
      { $set: { reporter: user._id, reporterAssignedBy: 'self' } },
      { returnDocument: 'after' },
    );
  } catch (err) {
    if (err.code === 11000) return res.status(409).json({ error: 'You already have a table today' });
    throw err;
  }
  if (!table) {
    const exists = await ScreeningTable.exists({ screeningDate, number });
    return exists
      ? res.status(409).json({ error: `Table ${number} is already taken by another reporter` })
      : res.status(404).json({ error: `Table ${number} not found` });
  }
  res.json(await deskFor(screeningDate, user));
};

// POST /api/desk/release?date=YYYY-MM-DD  -> leave the table I chose (a table given by the admin stays)
export const releaseTable = async (req, res) => {
  const { screeningDate, user } = req;
  const mine = await tableOf(screeningDate, user._id);
  if (!mine) return res.json(await deskFor(screeningDate, user));
  if ((mine.reporterAssignedBy ?? 'admin') === 'admin') {
    return res.status(403).json({ error: 'The admin gave you this table. Ask the admin to change it.' });
  }
  await ScreeningTable.updateOne({ _id: mine._id }, { $set: { reporter: null, reporterAssignedBy: null } });
  res.json(await deskFor(screeningDate, user));
};

// GET /api/desk/person?date=YYYY-MM-DD&its=30451201  -> the latest assignment of one person
export const findPerson = async (req, res) => {
  const { screeningDate } = req;
  const its = String(req.query.its ?? '');
  if (!ITS_REGEX.test(its)) return res.status(400).json({ error: 'ITS number must be 8 digits' });

  const p = await Participant.findOne({ screeningDate, itsNumber: its }).lean();
  if (!p) return res.status(404).json({ error: 'ITS Not present', code: 'ITS_NOT_PRESENT' });
  const table = p.tableNumber ? await ScreeningTable.findOne({ screeningDate, number: p.tableNumber }).lean() : null;
  res.json({
    its: p.itsNumber,
    name: p.name,
    isHof: p.isHof,
    hofId: p.hofId,
    checkedIn: Boolean(p.checkedInAt),
    table: table ? tableJson(table) : null,
  });
};
