import ScreeningTable from '../models/screeningTable.model.js';

// All tables belong to a screening date (req.screeningDate, set by requireDate).

export const MAX_TABLES = 100;

const tablesFor = (screeningDate) => ScreeningTable.find({ screeningDate }).sort({ number: 1 });

// GET /api/tables?date=YYYY-MM-DD
export const getTables = async (req, res) => {
  const tables = await tablesFor(req.screeningDate);
  res.json({ screeningDate: req.screeningDate, count: tables.length, tables });
};

// PUT /api/tables?date=YYYY-MM-DD  { count: 5 }
// Sets the total number of tables for that date: creates missing ones, removes extras.
export const setTableCount = async (req, res) => {
  const { screeningDate } = req;
  const count = Number(req.body?.count);
  if (!Number.isInteger(count) || count < 1 || count > MAX_TABLES) {
    return res.status(400).json({ error: `count must be a whole number between 1 and ${MAX_TABLES}` });
  }

  await ScreeningTable.deleteMany({ screeningDate, number: { $gt: count } });
  await ScreeningTable.bulkWrite(
    Array.from({ length: count }, (_, i) => ({
      updateOne: {
        filter: { screeningDate, number: i + 1 },
        update: { $setOnInsert: { screeningDate, number: i + 1, name: `Table ${i + 1}` } },
        upsert: true,
      },
    })),
  );

  const tables = await tablesFor(screeningDate);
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
