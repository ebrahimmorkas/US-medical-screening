export const ROLE_LABELS = {
  superadmin: 'Super admin',
  admin: 'Admin',
  scanner: 'Scanner',
  reporter: 'Reporter',
};

export const ROLE_INFO = {
  superadmin: 'Manages users. Can also do everything an admin can.',
  admin: 'Sets up screenings on this website (mode, tables, tests, uploads).',
  scanner: 'Signs in on the Android app to scan people.',
  reporter: 'Can view the data, but not change it.',
};

/** Roles that may use the setup page. */
export const SETUP_ROLES = ['superadmin', 'admin'];
