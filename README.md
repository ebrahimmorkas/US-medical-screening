# Medical Screening (Umoor Sehhat)

MERN stack app: **M**ongoDB · **E**xpress · **R**eact · **N**ode.js

```
medical-screening/
├── backend/      Express + Mongoose API  (http://localhost:5000)
├── frontend/     React (Vite) UI         (http://localhost:5173)
└── flutter app/  Flutter mobile app (Android/iOS) with an offline copy of participants
```

## Setup

Requires Node.js and a running MongoDB.

```bash
cd backend
cp .env.example .env      # adjust MONGODB_URI if needed
npm install
npm run dev

cd ../frontend
npm install
npm run dev               # open http://localhost:5173
```

The frontend dev server proxies `/api/*` to the backend on port 5000.

## API

Data is organised **by screening date**: each date has its own mode, tables, tests and people, so a new
date starts empty. Endpoints marked * need `?date=YYYY-MM-DD`.

| Method | Endpoint                      | Description                                           |
| ------ | ----------------------------- | ----------------------------------------------------- |
| GET    | `/api/health`                 | Health check                                          |
| GET    | `/api/dates`                  | Dates that have data (tables / people counts)         |
| GET    | `/api/screening`*              | Mode and tests for the date                           |
| PUT    | `/api/screening/mode`*         | Set mode `{ "tableMode": "assigned" }` or `"not_assigned"` |
| POST   | `/api/screening/tests`*        | Add a test `{ "name": "Blood Pressure" }`              |
| PATCH  | `/api/screening/tests/:id`*    | Rename a test `{ "name": "BP" }`                        |
| DELETE | `/api/screening/tests/:id`*    | Remove a test                                         |
| GET    | `/api/tables`*                 | List screening tables                                 |
| PUT    | `/api/tables`*                 | Set number of tables `{ "count": 5 }`                 |
| PATCH  | `/api/tables/:number`*         | Rename a table `{ "name": "BP Check" }`               |
| POST   | `/api/participants/upload`*    | Upload HOF + Family Members `.xlsx` (form field `file`) |
| GET    | `/api/participants`*           | List people (`?page=&limit=&search=&type=` hof or member) |
| GET    | `/api/participants/sync`*      | All people for the date, compact (`?version=` returns `upToDate: true` and no data if unchanged) |
| GET    | `/api/participants/:its/family`* | HOF and all family members of a person              |
| GET    | `/api/participants/template`  | Download a sample Excel template                      |
| DELETE | `/api/participants`*           | Remove all people for that date                         |

### Excel format

One `.xlsx` file with two sheets, both with columns **Sr No. | Name | ITS Number | HOF ID | Photo**:

- **HOF**: one row per Head of Family. HOF ID = the family's HOF ID. It is usually the HOF's own ITS Number
  (used when the cell is empty), but it can be different. Each HOF needs a different HOF ID.
- **Family Members**: one row per family member. HOF ID = the HOF ID of their family (same value as the HOF's row).

ITS Number and HOF ID must be 8 digits. Every family member's HOF ID must belong to a HOF in the HOF sheet
(or uploaded earlier for the same date). A family = everyone with the same HOF ID. Photo is ignored for now. Re-uploading updates names/HOFs; nothing is
duplicated. Rows with problems are skipped and reported with sheet and row number.
Use the "Download Excel format" button in the app for a ready-made template.

## Flutter app (`flutter app/`)

Flutter SDK: `D:\flutter\src\flutter` · Android SDK: `D:\Android\Sdk` · JDK: Android Studio's `jbr`.

```bash
cd "flutter app"
flutter pub get
flutter run              # with a phone/emulator connected
flutter build apk        # build/app/outputs/flutter-apk/
flutter test
```

The app downloads every person for a screening date into SQLite on the device (`/api/participants/sync`,
each person as `{ its, name, isHof, hofId }`, where `hofId` is the family's HOF ID for everyone, HOF included)
and looks people up there, so it makes no API calls and works offline.

Screening screen: **NFC** tab (coming soon) and **Manual** tab (default). Manual: type the 8-digit ITS (or
capture the ITS card with the camera; OCR comes later in `lib/services/its_card_reader.dart`). An unknown ITS
shows "ITS Not present"; a known one shows the whole family (everyone with the same HOF ID) as checkboxes.
"Check for updates" sends the stored version, so an unchanged date costs one tiny request.
Set the server address with the server icon on the home screen (emulator: `http://10.0.2.2:<port>`,
phone: the PC's Wi-Fi IP, e.g. `http://192.168.1.10:<port>`).
