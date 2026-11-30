import mongoose from 'mongoose';

const ITS = [/^\d{8}$/, 'must be exactly 8 digits'];

// A person to be screened on a given screening date, identified by ITS number.
// Everyone in a family shares the same hofId (the family's HOF ID); isHof marks the Head of Family.
// The HOF ID is usually the HOF's own ITS number, but it does not have to be.
const participantSchema = new mongoose.Schema(
  {
    screeningDate: { type: String, required: true }, // YYYY-MM-DD
    itsNumber: { type: String, required: true, match: ITS },
    name: { type: String, trim: true, default: '' },
    isHof: { type: Boolean, required: true, default: false },
    hofId: { type: String, required: true, match: ITS },
    // Screening table this person was sent to (null = not assigned yet)
    tableNumber: { type: Number, default: null, min: 1 },
    tableAssignedAt: { type: Date, default: null },
    // First time this person was saved as present by the scanning app (null = not yet)
    checkedInAt: { type: Date, default: null },
    uploadBatch: { type: String },
  },
  { timestamps: true },
);

// The same ITS can appear once per date
participantSchema.index({ screeningDate: 1, itsNumber: 1 }, { unique: true });
participantSchema.index({ screeningDate: 1, hofId: 1 });
participantSchema.index({ screeningDate: 1, tableNumber: 1 });
// One HOF per HOF ID per date
participantSchema.index(
  { screeningDate: 1, hofId: 1, isHof: 1 },
  { unique: true, partialFilterExpression: { isHof: true }, name: 'one_hof_per_family' },
);

const Participant = mongoose.model('Participant', participantSchema);

// Older records stored a HOF as hofId = null (and had no isHof). Convert them to the current shape.
export const migrateParticipants = async () => {
  const col = Participant.collection;
  const hofs = await col.updateMany({ hofId: null }, [{ $set: { isHof: true, hofId: '$itsNumber' } }]);
  const members = await col.updateMany({ isHof: { $exists: false } }, { $set: { isHof: false } });
  const changed = hofs.modifiedCount + members.modifiedCount;
  if (changed) console.log(`Migrated ${changed} participant records to isHof/hofId`);
};

export default Participant;
