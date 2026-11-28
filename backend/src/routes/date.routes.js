import { Router } from 'express';
import { listDates } from '../controllers/date.controller.js';

const router = Router();

router.get('/', listDates);

export default router;
