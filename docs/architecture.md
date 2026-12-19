# Architecture — Notes by Utsav

## Core Design Principles
1. **Local-First Durability**: Every stroke, page element, planner update, and whiteboard edit commits immediately to local SQLite (`AppDatabase`) before any network activity.
2. **Low-Latency S Pen Rendering**:
   - Native Android `MainActivity.kt` calls `window.decorView.requestUnbufferedDispatch(ev)` on `TOOL_TYPE_STYLUS` / `TOOL_TYPE_ERASER` pointer-down events to bypass vsync motion batching on Samsung tablets.
   - Flutter canvas splits rendering into three isolated layers: cached `RepaintBoundary` paper/PDF background, cached `RepaintBoundary` committed vector strokes, and a lightweight active-stroke painter so stylus motion never repaints unrelated widgets.
3. **Strict Account Isolation**: Every table includes `owner_uid`. Offline mode uses `owner_uid = 'local'`; Google accounts use their Firebase Auth UID. Switching accounts never leaks data between accounts, and signing out never deletes local notes.
4. **Sync vs. Backup Separation**:
   - **Cloud Sync** (`CloudSyncController`) synchronizes live state across devices via Firestore + Cloud Storage with version + SHA-256 conflict detection (`sync_conflicts` table).
   - **Backup & Restore** (`BackupRestoreService`) produces immutable, SHA-256-verified `.nbu` ZIP archives for point-in-time recovery and device migration.

## Directory Layout
- `lib/core/branding/` — "by Utsav" design identity & original vector logo mark
- `lib/core/theme/` — Material 3 light/dark/system themes, 8 accent palettes, density presets
- `lib/core/models/` — Immutable vector stroke, page, notebook, template, planner, whiteboard, audio, sync, and backup models
- `lib/core/database/` — SQLite schema v1→v2 migrations, full-text search, version snapshots, account merge
- `lib/features/handwriting/` — S Pen stroke engine, shape recognizer, paper/template painter, interactive canvas
- `lib/features/notebooks/` — Library controller, covers, flagship notebook & PDF editor
- `lib/features/templates/` — 40 built-in free templates + custom template gallery
- `lib/features/planners/` — Minimal/Detailed/Academic Weekly, Daily, Monthly, Yearly planners
- `lib/features/pdf/` — PDF import, page rasterization, offline text extraction, annotated PDF export
- `lib/features/math_ocr/` — Pure-Flutter LaTeX math renderer, symbol/formula bank, on-device ML Kit OCR
- `lib/features/whiteboard/` — Infinite whiteboard & visible/full PNG export
- `lib/features/audio/` — Explicit-consent audio recording, playback, timestamp markers
- `lib/features/auth/` — Welcome screen & Google Sign-In / Firebase Auth controller
- `lib/features/sync/` — Firestore/Storage sync engine & conflict resolver
- `lib/features/backup/` — Portable `.nbu` archive creator, validator, and restorer
- `lib/features/ai/` — Optional user-configured AI assistant adapter
- `lib/features/settings/` — Complete preferences, storage, security, and privacy controls
