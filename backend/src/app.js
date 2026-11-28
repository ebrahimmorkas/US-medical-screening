import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import morgan from 'morgan';
import healthRoutes from './routes/health.routes.js';
import tableRoutes from './routes/table.routes.js';
import participantRoutes from './routes/participant.routes.js';
import dateRoutes from './routes/date.routes.js';
import screeningRoutes from './routes/screening.routes.js';
import { notFound, errorHandler } from './middleware/error.middleware.js';

const app = express();

app.use(helmet());
app.use(cors({ origin: process.env.CLIENT_ORIGIN || 'http://localhost:5173' }));
app.use(express.json());
app.use(morgan('dev'));

app.get('/', (req, res) => {
  res.json({ name: 'Medical Screening API', version: '1.0.0' });
});

app.use('/api/health', healthRoutes);
app.use('/api/tables', tableRoutes);
app.use('/api/participants', participantRoutes);
app.use('/api/dates', dateRoutes);
app.use('/api/screening', screeningRoutes);

app.use(notFound);
app.use(errorHandler);

export default app;
