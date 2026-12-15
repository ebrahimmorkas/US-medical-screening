import { Router } from 'express';
import {
  listMachines,
  createMachine,
  updateMachine,
  replaceKey,
  deleteMachine,
} from '../controllers/wifiMachine.controller.js';

// Admin: Wi-Fi machines and their keys
const router = Router();

router.get('/', listMachines);
router.post('/', createMachine);
router.patch('/:id', updateMachine);
router.post('/:id/key', replaceKey);
router.delete('/:id', deleteMachine);

export default router;
