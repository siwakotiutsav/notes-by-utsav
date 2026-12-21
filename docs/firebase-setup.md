# Firebase & Google Sign-In Setup Guide

> **Important Status Note**: Notes by Utsav includes complete, real FlutterFire integration (`firebase_core`, `firebase_auth`, `google_sign_in`, `cloud_firestore`, `firebase_storage`) plus strict `firestore.rules` and `storage.rules`. Because Firebase Console project creation and OAuth consent require your personal Google Console login, complete the steps below once to activate live cloud sync on your account. Until then, the APK works 100% offline-first.

---

## Step 1: Create the Firebase Project (Free Spark Plan)
1. Open [Firebase Console](https://console.firebase.google.com/) signed in as your personal Google account.
2. Click **Add project** → Name it `notes-by-utsav` (Google Analytics is optional and can be disabled).
3. Keep the project on the **Spark (no-cost)** plan unless you later choose to upgrade.

## Step 2: Register the Android App & Release Signing Fingerprints
1. Click **Add app → Android**.
2. **Android package name**: `com.utsav.notesbyutsav`
3. **App nickname**: `Notes by Utsav`
4. Add the **Release Signing Certificate Fingerprints** (already generated and wired into GitHub Actions):
   - **SHA-1**: `1C:B8:3A:63:84:8C:2D:7D:96:58:24:FE:58:67:B3:93:9D:96:BF:85`
   - **SHA-256**: `80:C5:3C:28:A8:F4:EC:4C:E1:17:99:DC:B0:C6:E3:29:3C:B3:D9:3C:2E:F5:2B:7B:B3:3B:59:DD:F2:EC:22:7F`
5. Download `google-services.json` and place it at `android/app/google-services.json` for local builds (this path is git-ignored; see `android/app/google-services.example.json` for the expected structure). External contributors building their own fork should create their own Firebase project and signing keystore (`android/key.properties.example`).

## Step 3: Enable Firebase Services
1. **Authentication → Sign-in method**: Enable **Google** provider and set your support email.
2. **Firestore Database**: Create database in **Production mode** in your preferred region.
3. **Storage**: Enable Firebase Cloud Storage.

## Step 4: Deploy Strict Security Rules
Deploy the repository's strict per-user security rules (which deny all public access and isolate `users/{uid}`):
```bash
firebase login
firebase use notes-by-utsav
firebase deploy --only firestore:rules,firestore:indexes,storage
```
You can also paste the contents of `firestore.rules` and `storage.rules` directly into the Firebase Console Rules tabs.

## Step 5: Connect `google-services.json` to GitHub Actions (No Secrets in Git!)
Never commit `google-services.json` to Git. Instead, encode it as a GitHub Actions secret so CI bakes it into your signed APK automatically:
```powershell
$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes("path\to\google-services.json"))
gh secret set GOOGLE_SERVICES_JSON_BASE64 --repo siwakotiutsav/notes-by-utsav --body $b64
```
Then re-run the **Android CI & Release APK** workflow in GitHub Actions to produce a cloud-enabled `notes-by-utsav-v1.0.0.apk`!

## Firestore & Storage Data Layout
- Firestore: `users/{uid}/{folders|notebooks|pages|templates|planners|whiteboards|audio|sync_meta|backups}/{docId}`
- Cloud Storage: `users/{uid}/pdfs/{notebookId}.pdf`, `users/{uid}/backups/{backupId}.nbu`
