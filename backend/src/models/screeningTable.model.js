import mongoose from 'mongoose';

// A physical screening table/station (Table 1, Table 2, ...) for a given screening date.
const screeningTableSchema = new mongoose.Schema(
  {
    screeningDate: { type: String, required: true }, // YYYY-MM-DD
    number: { type: Number, required: true, min: 1 },
    name: { type: String, trim: true, default: '' },
    // The reporter sitting at this table on this date (User _id), and who decided it:
    // 'admin' (Setup page) or 'self' (the reporter chose a free table in the app)
    reporter: { type: mongoose.Schema.Types.ObjectId, ref: 'User', default: null },
    reporterAssignedBy: { type: String, enum: ['admin', 'self', null], default: null },
  },
  { timestamps: true },
);

screeningTableSchema.index({ screeningDate: 1, number: 1 }, { unique: true });
// A reporter sits at only one table per date
screeningTableSchema.index(
  { screeningDate: 1, reporter: 1 },
  { unique: true, partialFilterExpression: { reporter: { $type: 'objectId' } }, name: 'one_table_per_reporter' },
);

export default mongoose.model('ScreeningTable', screeningTableSchema);
