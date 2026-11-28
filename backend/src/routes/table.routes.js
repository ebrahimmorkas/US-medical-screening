import { Router } from 'express';
import { getTables, setTableCount, renameTable } from '../controllers/table.controller.js';
import { requireDate } from '../middleware/date.middleware.js';

const router = Router();

router.use(requireDate); // every table route needs ?date=YYYY-MM-DD

router.get('/', getTables);
router.put('/', setTableCount);
router.patch('/:number', renameTable);

export default router;
