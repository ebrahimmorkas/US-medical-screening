import mongoose from 'mongoose';

// One "Save" from the scanning app: these people were present (and sent to a table, if tables are assigned).
// The app creates clientId itself, so a save that is sent twice (e.g. after a lost connection) is stored once.
const scanSchema = new mongoose.Schema(
  {
    clientId: { type: String, required: true, unique: true },
    screeningDate: { type: String, required: true }, // YYYY-MM-DD
    deviceId: { type: String, default: '' },
    scannedIts: { type: String, default: '' }, // the card that was scanned/typed
    itsNumbers: { type: [String], required: true }, // everyone saved together
    tableNumber: { type: Number, default: null },
    scannedAt: { type: Date, required: true }, // when the scanner pressed Save (device clock)
    notes: { type: [String], default: [] }, // e.g. ITS numbers that no longer exist
  },
  { timestamps: true }, // createdAt = when the server received it
);

scanSchema.index({ screeningDate: 1, scannedAt: 1 });

export default mongoose.model('Scan', scanSchema);
