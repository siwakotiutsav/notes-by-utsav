# Features & Honest Verification Matrix

| Area | Status | Notes / Limitations |
| --- | --- | --- |
| Tablet-First UI, Material 3, Light/Dark/System, 8 Accents | Implemented & CI Tested | Responsive sidebar + phone drawer + portrait/landscape |
| Original Branding & Adaptive Android Icon | Implemented & Packaged | Vector adaptive icon (API 26+) + PNG mipmaps (API 24–25) |
| S Pen Handwriting Engine (8 pens, pressure, tilt, palm rejection, unbuffered Android dispatch) | Implemented & Unit Tested | **Physical Samsung S Pen hardware was NOT tested** on this Windows build host; verified via unit tests & Android APK compilation. |
| 25%–500% Multitouch Pinch-to-Zoom & Simultaneous S Pen / Finger Routing | Implemented & Unit Tested | Focal-point zoom math, double-tap zoom, fit-page reset, and touch-stroke cancellation unit-tested. |
| GoodNotes-Style Zoom Writing Window (Real-Time Live Shared Strokes, Adjustable Remembered Magnification, Auto-Advance) | Implemented & Unit Tested | Live shared `ValueNotifier` document-coordinate sync, magnification persistence, eraser mapping, PDF export, and auto-advance unit-tested. |
| Samsung S Pen Button Double-Press (Pen ↔ Eraser Toggle) | Implemented & Unit Tested | Double-press timing debounce, exact pen property restoration, and unsupported fallback unit-tested. **Physical Samsung S Pen side-button & tablet hardware testing still requires verification on a physical Samsung Galaxy tablet.** |
| Built-In Soft Keyboard Toggle (S Pen / Detachable Keyboard Lock) | Implemented & Unit/Widget Tested | Persisted toggle, 1-tap toolbar button with `KB Off` visual indicator, `TextInput.hide` + native Android `InputMethodManager` & `onConfigurationChanged` guards verified via unit/widget tests & APK build. Physical Samsung Book Cover Keyboard detach testing requires tablet hardware. |
| Google Drive Local-First Auto-Sync & Verified Backup/Restore (`drive.file` scope) | Implemented & Unit Tested (Simulated Drive API) | Full upload, offline queue, reconnect, multi-device sync, conflict protection, quota-exceeded, auth-expiry, interrupted download, and backup restore unit-tested. **Live OAuth sign-in requires configuring your Android OAuth client ID in Google Cloud Console** (see `docs/google-drive-setup.md`). |
| Continuous Vertical Scrolling & Horizontal Page Navigation | Implemented & Unit Tested | Virtualized `ListView.builder` + 150-page notebook persistence test verified. |
| Secure GitHub Releases Auto-Updater (HTTPS, SHA-256, Native Android Signing Check & FileProvider Installer) | Implemented & Unit Tested | Semantic version compare, private-repo token handling, and SHA-256 verification unit-tested; native installer requires Android device runtime. |
| Stroke & Partial Eraser, Lasso Transforms, Undo/Redo | Implemented & Unit Tested | Move, scale, rotate, duplicate, copy/cut/paste, recolor, delete |
| Hold-to-Snap Shapes, Ruler, Grid Snap, Dashed/Dotted, Fills | Implemented & Unit Tested | Line, arrow, circle/ellipse, rectangle, triangle |
| Notebook Management, Nested Folders, Trash, Page Reorder/Copy | Implemented & Unit Tested | Soft delete + restore + version snapshots |
| 40 Built-in Free Templates + Custom & Custom-PDF Templates | Implemented & Unit Tested | All 5 categories verified (10+7+11+5+7 = 40) |
| Weekly (Minimal/Detailed/Academic), Daily, Monthly, Yearly Planners | Implemented & Unit Tested | Interactive checklists + habit grid + S Pen overlay |
| PDF Reader, S Pen Annotation, Offline PDF Text Search, Annotated PDF Export | Implemented & Unit Tested | Uses Apache-2.0 `pdf` + `printing` (native Android `PdfRenderer`) |
| Math Equation Editor, Scientific Symbols, Physics Formula Bank, ML Kit Digital Ink & Image OCR | Implemented & Partially Unit Tested | LaTeX normalizer & renderer unit-tested; ML Kit Digital Ink requires one-time Android on-device model download. Complex multi-line equations can be refined directly in the LaTeX editor. |
| Infinite Whiteboard & Visible/Full PNG Export | Implemented | Pan/zoom, sticky notes, shapes, handwriting |
| Audio Note-Taking with Timestamp Markers | Implemented | Explicit microphone permission requested only on tap |
| Google Sign-In & Firebase Firestore/Storage Cross-Device Sync | Implemented & Unit Tested (Simulated Transport) | Real FlutterFire code & security rules included. **Live Firebase Console binding (`google-services.json`) requires your Google Console setup** (see `docs/firebase-setup.md`). |
| Portable `.nbu` Backup & Restore + SHA-256 Verification | Implemented & Unit Tested | Validated end-to-end including tamper rejection & new-device restore |
| Optional Privacy-First AI Assistant | Implemented | Disabled by default; zero hardcoded keys; user-provided endpoint/key |
