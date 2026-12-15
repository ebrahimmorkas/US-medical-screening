# Hosting: database on MongoDB Atlas, backend on Render, website on Vercel

```
 Phones (app) ─┐
               ├──► Render: backend  https://<name>.onrender.com/api  ──► MongoDB Atlas
 Website ──────┘        ▲
 (Vercel: https://<name>.vercel.app)  calls the backend directly
```

Do the steps in this order: each one needs an address from the one before.
Render and Vercel deploy from the GitHub repository, so the code must be pushed to GitHub first
(`.env` is git-ignored and must never be pushed: secrets go into each host's settings instead).

## 1. Database: MongoDB Atlas

1. Sign up at https://www.mongodb.com/cloud/atlas and create a **cluster**. Region: **Mumbai (ap-south-1)**.
   The free tier is fine for trying it out; for screening days choose a paid tier (backups, more capacity).
2. **Database Access** → Add a database user, e.g. `screening-api`, with a long generated password and the role
   *Read and write to any database*.
3. **Network Access** → Add IP address. Render's plans without static outbound IPs need
   `0.0.0.0/0` (allow from anywhere; the strong password is then the protection). If your Render plan has static
   outbound IPs, add only those instead.
4. **Connect** → Drivers → copy the connection string and put the user, password and database name in it:
   `mongodb+srv://screening-api:<password>@<cluster>.mongodb.net/medical_screening?retryWrites=true&w=majority`

## 2. Backend: Render

1. Sign up at https://render.com and connect your GitHub account.
2. **New → Web Service** → choose the repository.
   - **Root Directory:** `backend`
   - **Runtime:** Node · **Build Command:** `npm install` · **Start Command:** `npm start`
   - **Region:** Singapore (closest to India)
   - **Instance type:** the free one sleeps after ~15 minutes without requests and then needs about a minute to
     wake up. Use a paid instance for screening days.
   - **Health Check Path:** `/api/health`
3. **Environment variables:**

   | Key | Value |
   | --- | --- |
   | `NODE_ENV` | `production` |
   | `MONGODB_URI` | the Atlas connection string from step 1 |
   | `CLIENT_ORIGIN` | the Vercel address from step 3 (fill in after step 3, e.g. `https://medical-screening.vercel.app`) |
   | `TRUST_PROXY` | `1` |
   | `SUPERADMIN_USERNAME` | `superadmin` |
   | `SUPERADMIN_PASSWORD` | a long new password (used only on the very first start) |
   | `SESSION_DAYS` | `30` |
   | `SCREENING_TIMEZONE` | optional, default `Asia/Kolkata`: a Wi-Fi machine's reading goes to the screening date of the day it arrives, in this time zone |

   Don't set `PORT`: Render sets it.
4. Deploy. Check `https://<name>.onrender.com/api/health` shows `{"status":"ok", ...}`.

## 3. Website: Vercel

1. Sign up at https://vercel.com and import the same GitHub repository.
2. **Root Directory:** `frontend` · Framework preset: **Vite** (build `npm run build`, output `dist`).
3. **Environment variable:** `VITE_API_URL` = `https://<name>.onrender.com` (no `/api`, no trailing `/`).
4. Deploy, and note the address (e.g. `https://medical-screening.vercel.app`).
5. Back in Render: set `CLIENT_ORIGIN` to exactly that address (several, comma-separated, e.g. a custom domain
   too) and redeploy. Without this the website shows "Cannot reach the server" (the browser blocks it).
   Vercel *preview* deployments have other addresses and are not allowed unless added here.

## 4. First sign-in

1. Open the Vercel address and sign in as `superadmin` with the password from step 2.
2. **Users** page: change the super admin's password, then create the admins, scanners and reporters.
3. In Render, you may now remove `SUPERADMIN_PASSWORD` (it is not used again).

## 5. Mobile app

Build the app with the hosted backend built in:

```bash
cd "flutter app"
flutter build apk --release --dart-define=SERVER_URL=https://<name>.onrender.com
```

(`--debug` instead of `--release` while testing.) A phone that already has the app keeps the address it had:
change it with the server icon / "Change" on the sign-in screen.

## Updating later

Push to GitHub: Render and Vercel deploy the new version automatically. Phones need the new APK only when the
app itself changed.
