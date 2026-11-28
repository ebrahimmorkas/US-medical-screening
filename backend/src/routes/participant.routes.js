import { Router } from 'express';
import multer from 'multer';
import {
  uploadFamilyExcel,
  listParticipants,
  getFamily,
  syncParticipants,
  clearParticipants,
  downloadTemplate,
} from '../controllers/participant.controller.js';
import { requireDate } from '../middleware/date.middleware.js';

const upload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 20 * 1024 * 1024 }, // 20 MB
  fileFilter: (req, file, cb) => {
    if (/\.xlsx$/i.test(file.originalname)) return cb(null, true);
    cb(Object.assign(new Error('Only .xlsx files are allowed'), { status: 400 }));
  },
});

const router = Router();

// Not tied to one date
router.get('/template', downloadTemplate);

// Need ?date=YYYY-MM-DD
router.get('/', requireDate, listParticipants);
router.get('/sync', requireDate, syncParticipants);
router.get('/:its/family', requireDate, getFamily);
router.post('/upload', requireDate, upload.single('file'), uploadFamilyExcel);
router.delete('/', requireDate, clearParticipants);

export default router;
