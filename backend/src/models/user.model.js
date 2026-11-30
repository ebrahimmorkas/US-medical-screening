import mongoose from 'mongoose';

export const ROLES = {
  SUPERADMIN: 'superadmin', // manages users; can also do everything an admin can
  ADMIN: 'admin', // the web setup page
  SCANNER: 'scanner', // the Android scanning app
  REPORTER: 'reporter', // read-only access to the data
};

/** Roles the super admin can give to a user. There is only one super admin, created at first start. */
export const ASSIGNABLE_ROLES = [ROLES.ADMIN, ROLES.SCANNER, ROLES.REPORTER];

/** 3-32 characters: lowercase letters, digits, dot, dash, underscore; starts with a letter or digit. */
export const USERNAME_REGEX = /^[a-z0-9][a-z0-9._-]{2,31}$/;

const userSchema = new mongoose.Schema(
  {
    username: { type: String, required: true, unique: true, lowercase: true, trim: true, match: USERNAME_REGEX },
    name: { type: String, trim: true, maxlength: 100, default: '' }, // full name, optional
    role: { type: String, required: true, enum: Object.values(ROLES) },
    passwordHash: { type: String, required: true },
    passwordChangedAt: { type: Date, default: Date.now },
    lastLoginAt: { type: Date, default: null },
    createdBy: { type: mongoose.Schema.Types.ObjectId, ref: 'User', default: null },
  },
  { timestamps: true },
);

// Only one super admin can exist
userSchema.index(
  { role: 1 },
  { unique: true, partialFilterExpression: { role: ROLES.SUPERADMIN }, name: 'one_superadmin' },
);

export default mongoose.model('User', userSchema);
