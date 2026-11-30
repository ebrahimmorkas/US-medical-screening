import { Router } from 'express';
import { login, me, logout } from '../controllers/auth.controller.js';
import { authenticate } from '../middleware/auth.middleware.js';

const router = Router();

router.post('/login', login); // the only route that works without a token

router.use(authenticate);
router.get('/me', me);
router.post('/logout', logout);

export default router;
