import { Router } from 'express';
import { saveScans, listScans } from '../controllers/scan.controller.js';
import { requireDate } from '../middleware/date.middleware.js';

const router = Router();

router.post('/', saveScans); // each scan carries its own screeningDate
router.get('/', requireDate, listScans);

export default router;
