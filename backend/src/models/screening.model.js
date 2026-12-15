import mongoose from 'mongoose';

export const TABLE_MODES = {
  ASSIGNED: 'assigned', // Tables will be assigned
  NOT_ASSIGNED: 'not_assigned', // Tables will not be assigned
};

// Which machine gives a test's reading: 'bp' (BP monitor), 'rbs' (glucometer), 'weight' (weighing scale),
// 'other' (no machine yet)
export const TEST_KINDS = ['bp', 'rbs', 'weight', 'other'];

// How a machine test's readings reach the server:
//   bluetooth - the machine sends them to the reporter's phone, which tags each to the person in its line
//   wifi      - the machine sends them straight to the server (POST /api/machine/readings); not tagged to a person yet
export const CONNECTIONS = ['bluetooth', 'wifi'];

/** For tests saved before `kind` existed: guess from the name. */
export const guessKind = (name) =>
  /\b(bp|blood\s*pressure)\b/i.test(name)
    ? 'bp'
    : /\b(rbs|sugar|glucose|diabet\w*)\b/i.test(name)
      ? 'rbs'
      : /\b(weight|wt|weigh\w*)\b/i.test(name)
        ? 'weight'
        : 'other';

const testSchema = new mongoose.Schema({
  name: { type: String, required: true, trim: true, maxlength: 100 },
  kind: { type: String, enum: TEST_KINDS, default: null },
  connection: { type: String, enum: CONNECTIONS, default: 'bluetooth' },
});

// Settings for one screening date: the mode and the list of tests.
const screeningSchema = new mongoose.Schema(
  {
    screeningDate: { type: String, required: true, unique: true }, // YYYY-MM-DD
    tableMode: { type: String, enum: Object.values(TABLE_MODES), default: null },
    tests: { type: [testSchema], default: [] },
  },
  { timestamps: true },
);

export default mongoose.model('Screening', screeningSchema);
