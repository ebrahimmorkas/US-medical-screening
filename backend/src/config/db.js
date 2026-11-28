import mongoose from 'mongoose';
import Participant, { migrateParticipants } from '../models/participant.model.js';
import ScreeningTable from '../models/screeningTable.model.js';

export const connectDB = async () => {
  const uri = process.env.MONGODB_URI;
  if (!uri) throw new Error('MONGODB_URI is not set in .env');

  await mongoose.connect(uri);
  console.log(`MongoDB connected: ${mongoose.connection.name}`);

  await migrateParticipants(); // before syncIndexes: the new indexes expect the new shape

  // Make the database indexes match the models (drops outdated ones, e.g. old unique-ITS index)
  await Promise.all([Participant.syncIndexes(), ScreeningTable.syncIndexes()]);
};
