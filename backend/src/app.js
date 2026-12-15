import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import morgan from 'morgan';
import healthRoutes from './routes/health.routes.js';
import tableRoutes from './routes/table.routes.js';
import participantRoutes from './routes/participant.routes.js';
import dateRoutes from './routes/date.routes.js';
import screeningRoutes from './routes/screening.routes.js';
import scanRoutes from './routes/scan.routes.js';
import authRoutes from './routes/auth.routes.js';
import userRoutes from './routes/user.routes.js';
import deskRoutes from './routes/desk.routes.js';
import readingRoutes from './routes/reading.routes.js';
import machineRoutes from './routes/machine.routes.js';
import wifiMachineRoutes from './routes/wifiMachine.routes.js';
import { authenticate, authorize } from './middleware/auth.middleware.js';
import { notFound, errorHandler } from './middleware/error.middleware.js';

const app = express();

// Behind a hosting proxy (e.g. Render), set TRUST_PROXY=1 so req.ip is the user's address, not the proxy's
// (the wrong-password lock counts per address).
if (process.env.TRUST_PROXY) app.set('trust proxy', Number(process.env.TRUST_PROXY) || process.env.TRUST_PROXY);

app.use(helmet());
// CLIENT_ORIGIN may list several origins, comma-separated. Outside production, any localhost page
// is also allowed (e.g. the Flutter app running in Chrome, which uses a random port).
const allowedOrigins = (process.env.CLIENT_ORIGIN || 'http://localhost:5173').split(',').map((o) => o.trim());
const isLocalhost = (origin) => /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
app.use(
  cors({
    origin: (origin, cb) =>
      cb(null, !origin || allowedOrigins.includes(origin) || (process.env.NODE_ENV !== 'production' && isLocalhost(origin))),
  }),
);
app.use(express.json());
app.use(morgan('dev'));

app.get('/', (req, res) => {
  res.json({ name: 'Medical Screening API', version: '1.0.0' });
});

// Open to everyone
app.use('/api/health', healthRoutes);
app.use('/api/auth', authRoutes); // login is open; the rest of /api/auth checks the token itself
// Wi-Fi machines: they send their own machine key instead of a user's sign-in
app.use('/api/machine', machineRoutes);

// Everything below needs a signed-in account whose role is allowed
// (see RULES in middleware/auth.middleware.js; anything not listed there is admin-only)
app.use('/api', authenticate, authorize);
app.use('/api/tables', tableRoutes);
app.use('/api/participants', participantRoutes);
app.use('/api/dates', dateRoutes);
app.use('/api/screening', screeningRoutes);
app.use('/api/scans', scanRoutes);
app.use('/api/users', userRoutes); // the Users module (super admin only)
app.use('/api/desk', deskRoutes); // the reporter's table
app.use('/api/readings', readingRoutes); // BP / RBS / weight machine readings tagged to people
app.use('/api/wifi-machines', wifiMachineRoutes); // admin: Wi-Fi machines and their keys

app.use(notFound);
app.use(errorHandler);

export default app;
