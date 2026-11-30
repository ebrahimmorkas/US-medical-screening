import ScreeningTable from '../models/screeningTable.model.js';
import Participant from '../models/participant.model.js';
import User, { ROLES } from '../models/user.model.js';

// All tables belong to a screening date (req.screeningDate, set by requireDate).

export const MAX_TABLES = 100;

const tablesFor = (screeningDate) => ScreeningTable.find({ screeningDate }).sort({ number: 1 });

/**
 * A table may point at a reporter who was deleted or given another role since: free those tables.
 * Returns the remaining reporters by id.
 */
const checkReporters = async (screeningDate) => {
  const tables = await ScreeningTable.find({ screeningDate, reporter: { $ne: null } }, 'reporter').lean();
  if (!tables.length) return new Map();
  const users = await User.find({ _id: { $in: tables.map((t) => t.reporter) }, role: ROLES.REPORTER }, 'username name').lean();
  const byId = new Map(users.map((u) => [String(u._id), u]));
  const stale = tables.filter((t) => !byId.has(String(t.reporter))).map((t) => t._id);
  if (stale.length) await ScreeningTable.updateMany({ _id: { $in: stale } }, { $set: { reporter: null, reporterAssignedBy: null } });
  return byId;
};

const reporterJson = (u, assignedBy) =>
  u ? { id: String(u._id), username: u.username, name: u.name ?? '', assignedBy: assignedBy ?? 'admin' } : null;

/**
 * Tables of the date, each with `people` = how many people are assigned to it,
 * and `reporter` = who sits there ({ id, username, name, assignedBy } or null).
 */
export const tablesWithCounts = async (screeningDate) => {
  const reporters = await checkReporters(screeningDate);
  const [tables, counts] = await Promise.all([
    tablesFor(screeningDate).lean(),
    Participant.aggregate([
      { $match: { screeningDate, tableNumber: { $ne: null } } },
      { $group: { _id: '$tableNumber', n: { $sum: 1 } } },
    ]),
  ]);
  const countMap = new Map(counts.map((c) => [c._id, c.n]));
  return tables.map((t) => ({
    ...t,
    people: countMap.get(t.number) ?? 0,
    reporter: t.reporter ? reporterJson(reporters.get(String(t.reporter)), t.reporterAssignedBy) : null,
  }));
};

// GET /api/tables?date=YYYY-MM-DD  (each table includes its current `people` count)
export const getTables = async (req, res) => {
  const tables = await tablesWithCounts(req.screeningDate);
  res.json({ screeningDate: req.screeningDate, count: tables.length, tables });
};

// PUT /api/tables?date=YYYY-MM-DD  { count: 5 }
// Sets the total number of tables for that date: creates missing ones, removes extras.
// People assigned to a removed table become unassigned.
export const setTableCount = async (req, res) => {
  const { screeningDate } = req;
  const count = Number(req.body?.count);
  if (!Number.isInteger(count) || count < 1 || count > MAX_TABLES) {
    return res.status(400).json({ error: `count must be a whole number between 1 and ${MAX_TABLES}` });
  }

  await ScreeningTable.deleteMany({ screeningDate, number: { $gt: count } });
  await Participant.updateMany(
    { screeningDate, tableNumber: { $gt: count } },
    { $set: { tableNumber: null, tableAssignedAt: null } },
  );
  await ScreeningTable.bulkWrite(
    Array.from({ length: count }, (_, i) => ({
      updateOne: {
        filter: { screeningDate, number: i + 1 },
        update: { $setOnInsert: { screeningDate, number: i + 1, name: `Table ${i + 1}` } },
        upsert: true,
      },
    })),
  );

  const tables = await tablesWithCounts(screeningDate);
  res.json({ screeningDate, count: tables.length, tables });
};

// PATCH /api/tables/:number?date=YYYY-MM-DD  { name: "BP Check" }
export const renameTable = async (req, res) => {
  const name = String(req.body?.name ?? '').trim();
  if (!name) return res.status(400).json({ error: 'name is required' });

  const table = await ScreeningTable.findOneAndUpdate(
    { screeningDate: req.screeningDate, number: Number(req.params.number) },
    { name },
    { new: true },
  );
  if (!table) return res.status(404).json({ error: 'Table not found' });
  res.json(table);
};

// GET /api/tables/reporters?date=YYYY-MM-DD  -> every reporter account, and the table each one has on that date
export const listReporters = async (req, res) => {
  const tables = await tablesWithCounts(req.screeningDate); // also frees tables of removed reporters
  const tableOf = new Map(tables.filter((t) => t.reporter).map((t) => [t.reporter.id, t.number]));
  const users = await User.find({ role: ROLES.REPORTER }, 'username name').sort({ username: 1 }).lean();
  res.json({
    reporters: users.map((u) => ({
      id: String(u._id),
      username: u.username,
      name: u.name ?? '',
      table: tableOf.get(String(u._id)) ?? null,
    })),
  });
};

// PUT /api/tables/:number/reporter?date=YYYY-MM-DD  { userId: "..." | null }
// The admin seats a reporter at this table (moving them off another table that date), or clears it.
export const setTableReporter = async (req, res) => {
  const { screeningDate } = req;
  const number = Number(req.params.number);
  const table = await ScreeningTable.findOne({ screeningDate, number });
  if (!table) return res.status(404).json({ error: `Table ${req.params.number} not found` });

  const userId = req.body?.userId ?? null;
  if (userId !== null) {
    const user = await User.findOne({ _id: String(userId), role: ROLES.REPORTER }).lean().catch(() => null);
    if (!user) return res.status(400).json({ error: 'That user is not a reporter' });
    // One table per reporter: take them off any other table of this date first
    await ScreeningTable.updateMany(
      { screeningDate, reporter: user._id, number: { $ne: number } },
      { $set: { reporter: null, reporterAssignedBy: null } },
    );
    table.reporter = user._id;
    table.reporterAssignedBy = 'admin';
  } else {
    table.reporter = null;
    table.reporterAssignedBy = null;
  }
  await table.save();
  const tables = await tablesWithCounts(screeningDate);
  res.json({ screeningDate, count: tables.length, tables });
};
