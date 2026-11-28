import { Router } from 'express';
import {
  getScreening,
  setTableMode,
  addTest,
  renameTest,
  removeTest,
} from '../controllers/screening.controller.js';
import { requireDate } from '../middleware/date.middleware.js';

const router = Router();

router.use(requireDate); // every route needs ?date=YYYY-MM-DD

router.get('/', getScreening);
router.put('/mode', setTableMode);
router.post('/tests', addTest);
router.patch('/tests/:testId', renameTest);
router.delete('/tests/:testId', removeTest);

export default router;
