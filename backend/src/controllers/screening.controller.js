import Screening, { TABLE_MODES } from '../models/screening.model.js';

// Settings for one screening date (req.screeningDate, set by requireDate).

export const MAX_TESTS = 100;

const toJSON = (screeningDate, doc) => ({
  screeningDate,
  tableMode: doc?.tableMode ?? null,
  tests: doc?.tests ?? [],
});

const cleanName = (value) => String(value ?? '').replace(/\s+/g, ' ').trim();
const sameName = (a, b) => a.toLowerCase() === b.toLowerCase();

// Creates the settings document for the date if it doesn't exist yet
const getOrCreate = (screeningDate) =>
  Screening.findOneAndUpdate(
    { screeningDate },
    { $setOnInsert: { screeningDate } },
    { upsert: true, new: true },
  );

// GET /api/screening?date=YYYY-MM-DD
export const getScreening = async (req, res) => {
  const doc = await Screening.findOne({ screeningDate: req.screeningDate });
  res.json(toJSON(req.screeningDate, doc));
};

// PUT /api/screening/mode?date=YYYY-MM-DD  { tableMode: "assigned" | "not_assigned" }
export const setTableMode = async (req, res) => {
  const tableMode = req.body?.tableMode;
  if (!Object.values(TABLE_MODES).includes(tableMode)) {
    return res.status(400).json({ error: `tableMode must be one of: ${Object.values(TABLE_MODES).join(', ')}` });
  }
  const doc = await Screening.findOneAndUpdate(
    { screeningDate: req.screeningDate },
    { $set: { tableMode }, $setOnInsert: { screeningDate: req.screeningDate } },
    { upsert: true, new: true },
  );
  res.json(toJSON(req.screeningDate, doc));
};

// POST /api/screening/tests?date=YYYY-MM-DD  { name: "Blood Pressure" }
export const addTest = async (req, res) => {
  const name = cleanName(req.body?.name);
  if (!name) return res.status(400).json({ error: 'Test name is required' });
  if (name.length > 100) return res.status(400).json({ error: 'Test name must be 100 characters or less' });

  const doc = await getOrCreate(req.screeningDate);
  if (doc.tests.some((t) => sameName(t.name, name))) {
    return res.status(409).json({ error: `"${name}" is already added` });
  }
  if (doc.tests.length >= MAX_TESTS) return res.status(400).json({ error: `At most ${MAX_TESTS} tests` });

  doc.tests.push({ name });
  await doc.save();
  res.status(201).json(toJSON(req.screeningDate, doc));
};

// PATCH /api/screening/tests/:testId?date=YYYY-MM-DD  { name: "BP" }
export const renameTest = async (req, res) => {
  const name = cleanName(req.body?.name);
  if (!name) return res.status(400).json({ error: 'Test name is required' });
  if (name.length > 100) return res.status(400).json({ error: 'Test name must be 100 characters or less' });

  const doc = await Screening.findOne({ screeningDate: req.screeningDate });
  const test = doc?.tests.id(req.params.testId);
  if (!test) return res.status(404).json({ error: 'Test not found' });
  if (doc.tests.some((t) => t !== test && sameName(t.name, name))) {
    return res.status(409).json({ error: `"${name}" is already added` });
  }

  test.name = name;
  await doc.save();
  res.json(toJSON(req.screeningDate, doc));
};

// DELETE /api/screening/tests/:testId?date=YYYY-MM-DD
export const removeTest = async (req, res) => {
  const doc = await Screening.findOne({ screeningDate: req.screeningDate });
  const test = doc?.tests.id(req.params.testId);
  if (!test) return res.status(404).json({ error: 'Test not found' });

  test.deleteOne();
  await doc.save();
  res.json(toJSON(req.screeningDate, doc));
};
