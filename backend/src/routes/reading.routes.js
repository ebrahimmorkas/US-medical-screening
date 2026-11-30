import { Router } from 'express';
import { saveReadings, listReadings } from '../controllers/reading.controller.js';
import { requireDate } from '../middleware/date.middleware.js';

const router = Router();

router.post('/', saveReadings); // each reading carries its own screeningDate
router.get('/', requireDate, listReadings);

export default router;
