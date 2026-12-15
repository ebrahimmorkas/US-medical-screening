import mongoose from 'mongoose';

export const READING_KINDS = ['bp', 'rbs', 'weight'];

// How the reading reached the server: from the reporter's phone (Bluetooth machine or simulator, tagged to a person)
// or straight from a Wi-Fi machine (not tagged to a person yet).
export const READING_CHANNELS = ['bluetooth', 'wifi'];

// One reading from a machine at a table (BP monitor, glucometer or weighing scale), tagged to the person it belongs to.
// The reporter's phone pairs readings with the people in its line (1st reading -> 1st person, ...) and sends
// the result here. If the reporter fixes the line (removes a person, discards a reading) the pairing shifts
// and the phone sends the reading again with a higher `version`; only the newest version is kept.
// Wi-Fi machines send their readings here directly (channel 'wifi', version 1, its null, readingId 'wifi:...').
const readingSchema = new mongoose.Schema(
  {
    readingId: { type: String, required: true, unique: true }, // made by the phone
    screeningDate: { type: String, required: true }, // YYYY-MM-DD
    tableNumber: { type: Number, default: null }, // always set by the phone; a Wi-Fi machine's table, if it has one
    kind: { type: String, required: true, enum: READING_KINDS },
    // bp: systolic / diastolic (mmHg) and pulse (bpm); rbs: glucose (mg/dL); weight: weight (kg, 1 decimal)
    values: {
      systolic: Number,
      diastolic: Number,
      pulse: Number,
      glucose: Number,
      weight: Number,
    },
    takenAt: { type: Date, required: true }, // when the phone received it from the machine
    its: { type: String, default: null }, // the person it is tagged to (null = waiting for an ITS)
    discarded: { type: Boolean, default: false }, // thrown away by the reporter (e.g. a retaken BP)
    version: { type: Number, required: true },
    deviceId: { type: String, default: '' },
    source: { type: String, default: '' }, // e.g. 'simulator', or the machine's name
    reporter: { type: mongoose.Schema.Types.ObjectId, ref: 'User', default: null },
    channel: { type: String, enum: READING_CHANNELS, default: 'bluetooth' },
    machine: { type: mongoose.Schema.Types.ObjectId, ref: 'WifiMachine', default: null }, // the Wi-Fi machine that sent it
  },
  { timestamps: true },
);

readingSchema.index({ screeningDate: 1, its: 1 });
readingSchema.index({ screeningDate: 1, tableNumber: 1 });
readingSchema.index({ screeningDate: 1, channel: 1, takenAt: -1 });

export default mongoose.model('Reading', readingSchema);
