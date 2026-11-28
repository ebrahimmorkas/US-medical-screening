import mongoose from 'mongoose';

// A physical screening table/station (Table 1, Table 2, ...) for a given screening date.
const screeningTableSchema = new mongoose.Schema(
  {
    screeningDate: { type: String, required: true }, // YYYY-MM-DD
    number: { type: Number, required: true, min: 1 },
    name: { type: String, trim: true, default: '' },
  },
  { timestamps: true },
);

screeningTableSchema.index({ screeningDate: 1, number: 1 }, { unique: true });

export default mongoose.model('ScreeningTable', screeningTableSchema);
