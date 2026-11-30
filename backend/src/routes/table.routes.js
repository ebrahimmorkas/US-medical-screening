import { Router } from 'express';
import { getTables, setTableCount, renameTable, listReporters, setTableReporter } from '../controllers/table.controller.js';
import { requireDate } from '../middleware/date.middleware.js';

const router = Router();

router.use(requireDate); // every table route needs ?date=YYYY-MM-DD

router.get('/', getTables);
router.get('/reporters', listReporters);
router.put('/', setTableCount);
router.patch('/:number', renameTable);
router.put('/:number/reporter', setTableReporter);

export default router;
