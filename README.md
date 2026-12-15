# Medical Screening (Umoor Sehhat)

MERN stack app: **M**ongoDB · **E**xpress · **R**eact · **N**ode.js

```
medical-screening/
├── backend/      Express + Mongoose API  (http://localhost:5000)
├── frontend/     React (Vite) UI         (http://localhost:5173)
└── flutter app/  Flutter mobile app (Android/iOS) with an offline copy of participants
```

## Setup

Requires Node.js and a running MongoDB. Hosting online (Atlas + Render + Vercel): see [DEPLOY.md](DEPLOY.md).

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

## Users and roles

Users are managed by the **super admin** on the website, under **Users**. The super admin creates each
user, chooses the username and password, and gives the user one of three roles:

| Role     | Where it signs in     | What it can do                                                     |
| -------- | --------------------- | ------------------------------------------------------------------ |
| Admin    | Website (and the app) | The setup page: mode, tables, tests, Excel uploads                 |
| Scanner  | Android app           | Download the day's people and tables, and send scans               |
| Reporter | Website (read-only)   | View the data; cannot change anything (reports page not built yet) |

The super admin can also do everything an admin can. There is exactly one super admin (the database
enforces this). It can't be deleted and its role can't be changed.

- **First start:** the backend creates the super admin from `SUPERADMIN_USERNAME` (default `superadmin`)
  and `SUPERADMIN_PASSWORD` in `backend/.env`. These are used only that first time. After that, the
  super admin changes its own password on the Users page, like any other user's.
- **Forgot the super admin password:** on the server, in `backend/`, run `npm run reset-superadmin` (prints
  a new random password) or `npm run reset-superadmin -- "new-password"`.
- **Usernames:** 3-32 characters (lowercase letters, digits, `.` `-` `_`) and unique. Sign-in ignores
  capitals. Passwords: at least 8 characters. A full name is optional.
- **Signing out:** setting a new password, changing a user's role, or deleting the user signs that user out on
  all their devices. "Sign out everywhere" does the same without other changes, for example when a phone is
  lost. The super admin's own browser stays signed in.
- Both the website and the app send `Authorization: Bearer <token>`. The token is created at sign-in. The
  server stores only its SHA-256 hash, and it expires after `SESSION_DAYS` (default 30) days without use,
  so a phone stays signed in through an offline screening day.
- If the token is refused, the app asks the user to sign in again. Scans made meanwhile wait on the phone
  and are sent after the sign-in.
- After 10 wrong passwords for one username from the same address, sign-in for it is blocked for 15 minutes.
- Who may call which endpoint is set in one place: `RULES` in `backend/src/middleware/auth.middleware.js`.
  Any endpoint not listed there is admin-only; `/api/users` is super-admin-only.

| Method | Endpoint                    | Who         | Description                                                        |
| ------ | --------------------------- | ----------- | ------------------------------------------------------------------ |
| POST   | `/api/auth/login`           | anyone      | `{ username, password, client: "web"/"app" }` → `{ token, user }`  |
| GET    | `/api/auth/me`              | signed in   | The signed-in user                                                 |
| POST   | `/api/auth/logout`          | signed in   | Ends this device's session                                         |
| GET    | `/api/users`                | super admin | All users, with last sign-in and devices signed in                 |
| POST   | `/api/users`                | super admin | `{ username, name?, role, password }` → 201; 409 if the name is taken |
| PATCH  | `/api/users/:id`            | super admin | `{ username?, name?, role? }`; a role change signs the user out    |
| PUT    | `/api/users/:id/password`   | super admin | `{ password }`; signs the user out on their devices                |
| POST   | `/api/users/:id/logout-all` | super admin | Signs the user out on every device                                 |
| DELETE | `/api/users/:id`            | super admin | Deletes the user and ends their sessions                           |

Errors: `401 { code: "AUTH_REQUIRED" }` means sign in (again); `403 { code: "FORBIDDEN" }` means the
user's role isn't allowed to do that.

## API

Every endpoint below needs a signed-in account, except `/api/health`.

Data is organised **by screening date**: each date has its own mode, tables, tests and people, so a new
date starts empty. Endpoints marked * need `?date=YYYY-MM-DD`.

| Method | Endpoint                      | Description                                           |
| ------ | ----------------------------- | ----------------------------------------------------- |
| GET    | `/api/health`                 | Health check                                          |
| GET    | `/api/dates`                  | Dates that have data (tables / people counts)         |
| GET    | `/api/screening`*              | Mode and tests for the date                           |
| PUT    | `/api/screening/mode`*         | Set mode `{ "tableMode": "assigned" }` or `"not_assigned"` |
| POST   | `/api/screening/tests`*        | Add a test `{ "name": "Blood Pressure", "kind": "bp" }`. `kind` = which machine gives its reading: `bp`, `rbs`, `weight` (weighing scale) or `other` (no machine); left out, it is guessed from the name. One test per machine. Optional `connection`: `bluetooth` (default; machine → reporter's phone) or `wifi` (machine → server directly) |
| PATCH  | `/api/screening/tests/:id`*    | Rename a test and/or change its machine or connection `{ "name": "BP", "kind": "bp", "connection": "wifi" }` |
| DELETE | `/api/screening/tests/:id`*    | Remove a test                                         |
| GET    | `/api/tables`*                 | List screening tables, each with `people` = how many are assigned to it |
| PUT    | `/api/tables`*                 | Set number of tables `{ "count": 5 }`                 |
| PATCH  | `/api/tables/:number`*         | Rename a table `{ "name": "BP Check" }`               |
| POST   | `/api/participants/upload`*    | Upload HOF + Family Members `.xlsx` (form field `file`) |
| GET    | `/api/participants`*           | List people (`?page=&limit=&search=&type=` hof or member) |
| GET    | `/api/participants/sync`*      | Everything the app keeps offline: table mode, tables with counts, all people with their table and `checkedIn` (`?version=` returns `upToDate: true` and no data if unchanged) |
| POST   | `/api/scans`                   | Saves from the app (queued, oldest first): `{ "scans": [{ clientId, screeningDate, deviceId, scannedIts, itsNumbers, tableNumber, scannedAt }] }`. Each result is `saved`, `duplicate` (same `clientId` already stored) or `rejected`; also returns the new table counts |
| GET    | `/api/scans`*                  | Saves received for the date (newest first) and how many people are checked in |
| GET    | `/api/tables/reporters`*      | Admin: reporter accounts and the table each has that date |
| PUT    | `/api/tables/:number/reporter`* | Admin: seat a reporter at a table `{ "userId": "..." }` (or `null`); moves them off another table |
| GET    | `/api/desk`*                   | Reporter: my table (or null), the day's `tests`, `pending` = people at my table still missing a machine reading (each person has `done` and `readings`), and all tables with who sits there |
| POST   | `/api/desk/claim`*             | Reporter: take a free table `{ "number": 3 }` (409 if taken, or if I already have one) |
| POST   | `/api/desk/release`*           | Reporter: leave a table I chose (not one the admin gave) |
| GET    | `/api/desk/person`*            | Reporter: one person's current table `?its=` (404 "ITS Not present") |
| POST   | `/api/readings`                | Reporter/admin: BP / RBS / weight machine readings from the app `{ "readings": [{ readingId, screeningDate, tableNumber, kind, values, takenAt, its, discarded, version, deviceId, source }] }`. A reading is stored once per `readingId`; a higher `version` replaces it (re-tagged or discarded), a same or older one is `stale`. Values (`bp`: systolic, diastolic, pulse in mmHg/bpm; `rbs`: glucose in mg/dL; `weight`: weight in kg, stored with 1 decimal) are range-checked (`rejected`) |
| GET    | `/api/readings`*               | Readings of the date, discarded ones left out (`?its=`, `?table=`, `?channel=bluetooth` or `wifi`, `?kind=`) |
| GET    | `/api/wifi-machines`           | Admin: the Wi-Fi machines (not tied to a date) |
| POST   | `/api/wifi-machines`           | Admin: add one `{ name, kind: "bp"/"rbs"/"weight", tableNumber? }` → 201 `{ machine, key }` (the key is shown only here) |
| PATCH  | `/api/wifi-machines/:id`       | Admin: `{ name?, kind?, tableNumber?, enabled? }`; a disabled machine's readings are refused |
| POST   | `/api/wifi-machines/:id/key`   | Admin: a new key `{ machine, key }`; the old key stops working |
| DELETE | `/api/wifi-machines/:id`       | Admin: delete it (its readings are kept) |
| GET    | `/api/machine`                 | **Machine key**, not a sign-in: the machine's name, kind, today's screening date and how today's test is connected |
| POST   | `/api/machine/readings`        | **Machine key**: a Wi-Fi machine's reading(s), see *Wi-Fi machines* below |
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
Everyone not saved yet is ticked (untick who is not present). When the date's mode is "Tables will be assigned",
**Choose table** lists the tables with their people counts (fewest marked), then **Save**.
Table names come with the download; counts are refreshed from the server when the list opens, because other
scanners save people too (offline, the counts on the device are shown with a warning).

**Saving works offline.** Save writes to an outbox in the device's SQLite and the screen is ready for the next
card at once. A background queue (`lib/data/save_queue.dart`) sends the outbox to `POST /api/scans` in order;
if the server can't be reached it keeps the saves (also across app restarts) and retries every few seconds,
up to every 30 s, and when the app comes back to the foreground. The top bar shows "All saved",
"Saving N", "Offline · N waiting" or "N failed" - tap it for details and **Send now**.
Each save has its own id, so one sent twice is stored once; a late save from a phone that was offline never
overrides a newer table assignment (the server compares the time Save was pressed).

**Reporters** sign in to the same app and get the reporter screen. Each reporter sits at one table per date:
the admin can give it on the Setup page (the app then opens straight on that table), otherwise the reporter
chooses a free table in the app (a table never has two reporters). The screen shows how many people are
pending at the table (everyone assigned to it, refreshed every 15 s) and an ITS search: *at your table*,
*not at this table - assigned to Table N* (**Move to my table**), or *not assigned to any table*, e.g. skipped
the scanner (**Assign to my table**). Moves go through the same offline save queue; the server only lets a
reporter send people to their own table.

**BP / RBS / weight readings.** At each table a doctor takes the readings and the machines (BP monitor, glucometer, weighing scale)
send them to the reporter's phone over Bluetooth. Searching an ITS that is at the reporter's table puts the
person in the table's **line** (also after Move / Assign; Undo takes them out again). The tagging rule
(`pairReadings` in `lib/models/reading.dart`), for each machine separately: **the n-th reading goes to the
n-th person in the line**. So the order of events doesn't matter: the reporter can search 1000 people while
the doctor is on a break and the readings that come later go to person 1, 2, 3...; or the doctor takes 1000
readings while the reporter is away (they wait, shown as "waiting for an ITS") and each searched person gets
the next one. BP, RBS and weight each follow their own count, so all end up on the same person.
The **Line** tab shows who the next reading of each machine goes to, readings waiting for an ITS, and every
person with their readings. Corrections: **Remove from the line** (someone left before their test: later
readings move to the next person) and tap a reading to **Discard** it (wrong reading, test done again: later
readings of that machine move one person earlier); both dialogs say how many readings change person.
Line and readings are stored on the phone first (never lost with the downloaded data) and sent with the same
background queue; each reading has a `version` that goes up whenever its person changes, so the server
always keeps the newest tag. A person is **done** (no longer pending) when every machine test of the day has
a reading for them.
**Bluetooth machines** (Android app; `lib/data/ble/`). The Bluetooth icon on the reporter screen opens
*Bluetooth machines*: **Find machines**, then **Add** the BP monitor / glucometer / weighing scale (Omron: hold its Bluetooth
button until "P" blinks; accept Android's pairing request). Added machines are remembered and reconnected
automatically; every reading they send is tagged to the line with no button to press. Uses the standard
Bluetooth Blood Pressure (0x1810 / 0x2A35) and Glucose (0x1808 / 0x2A18, records requested via 0x2A52)
services, and for scales Weight Scale (0x181D / 0x2A9D; kg or lb, shown in kg), or the weight inside Body Composition (0x181B / 0x2A9C) for scales without it; the machine's clock is set from the phone when it allows it (0x2A2B). Readings from the machine's
memory that are not from today are ignored, and each reading is used once even if the machine sends it again.
Library: `flutter_reactive_ble` (BSD). `flutter_blue_plus` was not used: its current license needs a paid
licence for for-profit use and sends build-time telemetry.
For testing without a machine: reporter menu ⋮ → **Machine simulator (testing)**.

**Wi-Fi machines** (no reporter's phone needed). On the Setup page, each machine test (BP / RBS / weight) is set to
**Bluetooth** (the flow above) or **Wi-Fi**, separately, e.g. BP on Wi-Fi and RBS on Bluetooth. A Wi-Fi machine
sends its readings straight to the server. For now they are only received and stored (`channel: "wifi"`,
`its: null`), not tagged to people. The phone ignores a Bluetooth reading of a test set to Wi-Fi. Wi-Fi tests
don't count toward a person being *done*.
- Add the machine under **Wi-Fi machines** on the Setup page (name, BP / RBS / weight, optional table). The
  key is shown once: put it in the machine (or the small Wi-Fi gateway in front of it). **New key**
  replaces a lost one; **Disable** refuses its readings. The card lists the date's Wi-Fi readings as they
  arrive (every 10 s).
- The machine sends `POST /api/machine/readings` with `Authorization: Bearer <key>` (or `X-Machine-Key: <key>`) and a
  JSON body (any Content-Type). The kind is the machine's own:
  `bp` `{ "systolic": 128, "diastolic": 84, "pulse": 72 }` · `rbs` `{ "glucose": 112, "unit": "mg/dL" }` (or
  `mmol/L`) · `weight` `{ "weight": 72.4, "unit": "kg" }` (or `lb`). Numbers may be text. Optional: `takenAt` (ISO
  time, or epoch seconds/ms), `id` (the machine's reading number: sent again, it is stored once), `screeningDate`.
  Several at once: `{ "readings": [ ... ] }`. Each result is `saved`, `duplicate` or `rejected` (with a message);
  a single rejected reading answers 400, and an unknown or disabled key 401.
- Without `screeningDate`, a reading goes to the day it arrives, in `SCREENING_TIMEZONE` (default `Asia/Kolkata`).
  One taken on another day (an old reading from the machine's memory) is rejected, like with Bluetooth.
- Testing without a machine: in `backend/`, `npm run wifi-sim -- <key> [count] [server]`.
On the admin Setup page, choose each test's machine (BP machine / RBS glucometer / Weighing scale / No machine); a test named e.g. "Weight" gets the scale automatically.
"Check for updates" sends the stored version, so an unchanged date costs one tiny request.
Set the server address with the server icon on the home screen (emulator: `http://10.0.2.2:<port>`,
phone: the PC's Wi-Fi IP, e.g. `http://192.168.1.10:<port>`).
