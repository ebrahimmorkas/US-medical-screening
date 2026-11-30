import 'dotenv/config';
import app from './app.js';
import { connectDB } from './config/db.js';
import { ensureSuperAdmin } from './controllers/auth.controller.js';

const PORT = process.env.PORT || 5000;

try {
  await connectDB();
  await ensureSuperAdmin(); // creates the super admin the first time; it creates all other users

  const server = app.listen(PORT);

  // Express 5 calls listen()'s callback even on failure, so use the 'listening' event
  server.on('listening', () => {
    console.log(`Medical Screening API running on http://localhost:${PORT}`);
  });

  server.on('error', (err) => {
    if (err.code === 'EADDRINUSE') {
      console.error(
        `\nPort ${PORT} is already in use by another program.\n` +
          `Stop that program, or change PORT in backend/.env to a free port.\n`,
      );
    } else {
      console.error('Server error:', err.message);
    }
    process.exit(1);
  });
} catch (err) {
  console.error('Failed to start server:', err.message);
  process.exit(1);
}
