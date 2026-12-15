import express, { Router } from 'express';
import { machineAuth, machineInfo, receiveReadings } from '../controllers/machine.controller.js';

// Called by Wi-Fi machines with their machine key (not a user's sign-in).
const router = Router();

// Machines and small gateways don't always say "Content-Type: application/json": read any body as JSON
router.use(express.json({ type: () => true, limit: '200kb' }));
router.use(machineAuth);

router.get('/', machineInfo);
router.post('/readings', receiveReadings);

export default router;
