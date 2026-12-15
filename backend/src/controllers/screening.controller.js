import Screening, { TABLE_MODES, TEST_KINDS, CONNECTIONS, guessKind } from '../models/screening.model.js';

// Settings for one screening date (req.screeningDate, set by requireDate).

export const MAX_TESTS = 100;

/**
 * The tests of a settings document, each with its kind (guessed from the name for older tests) and, for a
 * machine test, how its readings arrive: 'bluetooth' (via the reporter's phone) or 'wifi' (straight to the server).
 */
export const testsOf = (doc) =>
  (doc?.tests ?? []).map((t) => {
    const kind = t.kind ?? guessKind(t.name);
    return { _id: String(t._id), name: t.name, kind, connection: kind === 'other' ? null : (t.connection ?? 'bluetooth') };
  });

/** Machine kinds of the date's tests whose readings come over Wi-Fi, e.g. ['bp']. */
export const wifiKindsOf = (doc) => testsOf(doc).filter((t) => t.connection === 'wifi').map((t) => t.kind);

const connectionProblem = (connection) =>
  CONNECTIONS.includes(connection) ? null : `connection must be one of: ${CONNECTIONS.join(', ')}`;

const toJSON = (screeningDate, doc) => ({
  screeningDate,
  tableMode: doc?.tableMode ?? null,
  tests: testsOf(doc),
});

/** Error message if [kind] can't be used (unknown, or a machine kind another test already has). */
const MACHINE_NAMES = { bp: 'BP machine', rbs: 'RBS glucometer', weight: 'weighing scale' };

const kindProblem = (doc, kind, except) => {
  if (!TEST_KINDS.includes(kind)) return `kind must be one of: ${TEST_KINDS.join(', ')}`;
  if (kind === 'other') return null;
  const other = testsOf(doc).find((t) => t.kind === kind && t._id !== String(except?._id));
  return other ? `"${other.name}" already gets the ${MACHINE_NAMES[kind]}'s readings` : null;
};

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

// POST /api/screening/tests?date=YYYY-MM-DD
//   { name: "Blood Pressure", kind?: "bp" | "rbs" | "weight" | "other", connection?: "bluetooth" | "wifi" }
export const addTest = async (req, res) => {
  const name = cleanName(req.body?.name);
  if (!name) return res.status(400).json({ error: 'Test name is required' });
  if (name.length > 100) return res.status(400).json({ error: 'Test name must be 100 characters or less' });

  const doc = await getOrCreate(req.screeningDate);
  if (doc.tests.some((t) => sameName(t.name, name))) {
    return res.status(409).json({ error: `"${name}" is already added` });
  }
  if (doc.tests.length >= MAX_TESTS) return res.status(400).json({ error: `At most ${MAX_TESTS} tests` });
  const kind = req.body?.kind ?? guessKind(name);
  const problem = kindProblem(doc, kind);
  if (problem) return res.status(400).json({ error: problem });
  const connection = req.body?.connection ?? 'bluetooth';
  const badConnection = connectionProblem(connection);
  if (badConnection) return res.status(400).json({ error: badConnection });

  doc.tests.push({ name, kind, connection });
  await doc.save();
  res.status(201).json(toJSON(req.screeningDate, doc));
};

// PATCH /api/screening/tests/:testId?date=YYYY-MM-DD
//   { name?: "BP", kind?: "bp" | "rbs" | "weight" | "other", connection?: "bluetooth" | "wifi" }
export const renameTest = async (req, res) => {
  const doc = await Screening.findOne({ screeningDate: req.screeningDate });
  const test = doc?.tests.id(req.params.testId);
  if (!test) return res.status(404).json({ error: 'Test not found' });

  if (req.body?.name !== undefined) {
    const name = cleanName(req.body.name);
    if (!name) return res.status(400).json({ error: 'Test name is required' });
    if (name.length > 100) return res.status(400).json({ error: 'Test name must be 100 characters or less' });
    if (doc.tests.some((t) => t !== test && sameName(t.name, name))) {
      return res.status(409).json({ error: `"${name}" is already added` });
    }
    test.name = name;
  }
  if (req.body?.kind !== undefined) {
    const problem = kindProblem(doc, req.body.kind, test);
    if (problem) return res.status(400).json({ error: problem });
    test.kind = req.body.kind;
  }
  if (req.body?.connection !== undefined) {
    const problem = connectionProblem(req.body.connection);
    if (problem) return res.status(400).json({ error: problem });
    test.connection = req.body.connection;
  }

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
