import mongoose from 'mongoose';

export const TABLE_MODES = {
  ASSIGNED: 'assigned', // Tables will be assigned
  NOT_ASSIGNED: 'not_assigned', // Tables will not be assigned
};

const testSchema = new mongoose.Schema({
  name: { type: String, required: true, trim: true, maxlength: 100 },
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
