# Google Drive Automatic Synchronization & Backup Guide

**Notes by Utsav v1.1.1+** stores your notebooks directly in your own personal Google Drive account — no Firebase Cloud Storage or paid cloud subscription is required.

---

## Storage Architecture Decision: Visible Folder with Minimal `drive.file` Scope
We evaluated Google Drive's hidden `appDataFolder` versus a dedicated visible folder (`Notes by Utsav/`) with the narrow `https://www.googleapis.com/auth/drive.file` scope and selected **`drive.file` + visible `Notes by Utsav/` folder** because:
- **Minimal OAuth permissions**: `drive.file` grants Notes by Utsav access **only** to the files and folders it creates. It cannot read, list, or modify any other document in your Google Drive.
- **Safe recovery & ownership**: You can inspect, copy, or back up your `Notes by Utsav/` folder directly inside Google Drive at any time, and your notes remain recoverable even if you uninstall and reinstall the app.

### Folder Layout Inside Your Google Drive
- `Notes by Utsav/Notebooks/notebook_<id>.json` — Notebook metadata, pages, editable vector strokes, PDF annotations, and page elements (bundled built-in templates are never uploaded).
- `Notes by Utsav/Assets/` — Imported PDFs and attached page images (uploaded incrementally only when new).
- `Notes by Utsav/workspace_meta.json` — Folders, planners, whiteboards, and custom user templates.
- `Notes by Utsav/Backups/*.nbu` — Independent SHA-256 verified point-in-time `.nbu` backup archives.

---

## One-Time Google Cloud Console OAuth Configuration
Never commit private credentials or OAuth secrets to Git. To authorize Google Sign-In + Google Drive on Android:

1. Open [Google Cloud Console](https://console.cloud.google.com/) with your personal Google account.
2. Create (or select) a free project named `notes-by-utsav`.
3. Enable the **Google Drive API** (`APIs & Services → Library → Google Drive API → Enable`).
4. Configure **OAuth consent screen**:
   - User Type: **External** (Testing mode — add your own Gmail address under **Test users**, zero verification fees required for personal use!).
   - Scopes: add `.../auth/drive.file`, `email`, and `profile`.
5. Create an **Android OAuth 2.0 Client ID** (`APIs & Services → Credentials → Create Credentials → OAuth client ID → Android`):
   - **Package name**: `com.utsav.notesbyutsav`
   - **SHA-1 certificate fingerprint** (matches our persistent release signing key):
     `1C:B8:3A:63:84:8C:2D:7D:96:58:24:FE:58:67:B3:93:9D:96:BF:85`
6. On your Samsung tablet, open **Notes by Utsav → Settings → Cloud Backup & Sync → Connect Google Drive** and toggle **Automatic Google Drive Synchronization** on.

---

## Synchronization & Conflict Safety Guarantees
- **Local-First**: Every stroke saves locally to SQLite immediately (`Saved locally`).
- **Debounced Settled Uploads**: Edits settle for 4 seconds before uploading only modified notebooks, preventing lag and excessive Drive API requests.
- **Automatic Resume & Reconnect Sync**: Syncs automatically when the app resumes or internet connectivity returns.
- **Conflict Protection**: If two devices edit the same notebook concurrently, neither copy is overwritten; the status pill displays **Conflict detected** so you can choose **Keep Local**, **Use Drive**, or **Keep Both**.
- **Honest Status States**: The unobtrusive indicator shows `Saved locally`, `Syncing`, `Synced`, `Offline`, `Sync failed`, or `Conflict detected`, and only shows `Synced` after Google Drive confirms upload completion.
