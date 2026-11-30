import { Router } from 'express';
import { getDesk, claimTable, releaseTable, findPerson } from '../controllers/desk.controller.js';
import { requireDate } from '../middleware/date.middleware.js';

// The reporter's table (reporter accounts only - see RULES in middleware/auth.middleware.js)
const router = Router();

router.use(requireDate);
router.get('/', getDesk);
router.get('/person', findPerson);
router.post('/claim', claimTable);
router.post('/release', releaseTable);

export default router;
