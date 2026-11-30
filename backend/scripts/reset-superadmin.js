// Recovery: sets a new password for the super admin (e.g. when it is forgotten).
// Run on the server computer, from the backend folder:
//
//   npm run reset-superadmin                 -> generates a new password and prints it
//   npm run reset-superadmin -- "MyNewPass1" -> uses the password you give (min 8 characters)
//
// The super admin is signed out on every device.
import 'dotenv/config';
import mongoose from 'mongoose';
import User, { ROLES } from '../src/models/user.model.js';
import Session from '../src/models/session.model.js';
import { hashPassword, generatePassword, MIN_PASSWORD_LENGTH } from '../src/utils/password.js';

const given = process.argv[2];
if (given !== undefined && given.length < MIN_PASSWORD_LENGTH) {
  console.error(`The password must be at least ${MIN_PASSWORD_LENGTH} characters.`);
  process.exit(1);
}

try {
  await mongoose.connect(process.env.MONGODB_URI);
  const user = await User.findOne({ role: ROLES.SUPERADMIN });
  if (!user) {
    console.error('There is no super admin yet. Start the backend once and it will be created from .env.');
    process.exit(1);
  }

  const password = given ?? generatePassword();
  user.passwordHash = await hashPassword(password);
  user.passwordChangedAt = new Date();
  await user.save();
  const { deletedCount } = await Session.deleteMany({ user: user._id });

  console.log(`New password for the super admin "${user.username}": ${given ? '(the one you gave)' : password}`);
  console.log(`Signed out on ${deletedCount} device(s).`);
} finally {
  await mongoose.disconnect();
}
