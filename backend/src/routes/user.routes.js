import { Router } from 'express';
import {
  listUsers,
  createUser,
  updateUser,
  setPassword,
  signOutEverywhere,
  deleteUser,
} from '../controllers/user.controller.js';

// The Users module (super admin only - enforced by authorize, see RULES in auth.middleware.js)
const router = Router();

router.get('/', listUsers);
router.post('/', createUser);
router.patch('/:id', updateUser);
router.put('/:id/password', setPassword);
router.post('/:id/logout-all', signOutEverywhere);
router.delete('/:id', deleteUser);

export default router;
