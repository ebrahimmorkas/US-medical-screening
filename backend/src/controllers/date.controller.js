import Participant from '../models/participant.model.js';
import ScreeningTable from '../models/screeningTable.model.js';
import Screening from '../models/screening.model.js';

// GET /api/dates  -> every screening date that has any setup or people, newest first
export const listDates = async (req, res) => {
  const dated = { $match: { screeningDate: { $type: 'string' } } }; // skip any undated records
  const [people, tables, settings] = await Promise.all([
    Participant.aggregate([
      dated,
      {
        $group: {
          _id: '$screeningDate',
          people: { $sum: 1 },
          hofs: { $sum: { $cond: ['$isHof', 1, 0] } },
        },
      },
    ]),
    ScreeningTable.aggregate([dated, { $group: { _id: '$screeningDate', tables: { $sum: 1 } } }]),
    Screening.find(
      { $or: [{ tableMode: { $ne: null } }, { 'tests.0': { $exists: true } }] },
      'screeningDate tableMode tests',
    ).lean(),
  ]);

  const byDate = new Map();
  const entry = (date) =>
    byDate.get(date) ??
    byDate.set(date, { date, tableMode: null, tests: 0, tables: 0, people: 0, hofs: 0 }).get(date);
  people.forEach((p) => Object.assign(entry(p._id), { people: p.people, hofs: p.hofs }));
  tables.forEach((t) => Object.assign(entry(t._id), { tables: t.tables }));
  settings.forEach((s) => Object.assign(entry(s.screeningDate), { tableMode: s.tableMode, tests: s.tests.length }));

  res.json({ dates: [...byDate.values()].sort((a, b) => b.date.localeCompare(a.date)) });
};
