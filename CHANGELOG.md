# Changelog

All notable changes to **Notes by Utsav** are documented in this file.

## [3.2.2] - 2026-12-30

### Fixed
- **ML Kit Digital Ink Infinite Hang (`lib/features/math_ocr/recognition_service.dart`)**:
  - Fixed a silent hang on Android where `await recognizer.close()` waited forever because `google_mlkit_digital_ink_recognition` `0.13.0` omits `result.success(null)` in `DigitalInkRecognizer.java#closeDetector`.
  - Cached reusable `DigitalInkRecognizer` instances per `languageCode` (evicted asynchronously on model delete), added timeouts to `recognize()` and `isModelDownloaded()`, and logged model-check failures in debug mode.
- **Concurrent Handwriting Conversion Snapshot Safety (`lib/features/notebooks/notebook_editor_screen.dart`, `lib/features/handwriting/canvas_widget.dart`)**:
  - Re-read the latest `_pages` snapshot after `applyTextBoxConversionWithUndo()` across `Auto-Text`, `Lasso → Convert to Text`, and `Zoom Writing Window` so concurrent strokes written during recognition or preview are never overwritten.
  - Cleared `_selectToTextRectNotifier` / `_selectToTextStart` on conversion completion so no lingering dashed selection box remains.
- **Smart Shape Detection / Draw & Hold (`lib/features/handwriting/canvas_widget.dart`, `lib/features/handwriting/shape_recognizer.dart`, `lib/features/notebooks/notebook_editor_screen.dart`)**:
  - Removed the accidentally duplicated shape hit-test / deselect block from `_onPointerMove` that hijacked and cancelled active `Shape` / `Lasso` drags when passing over an existing vector shape.
  - Unified Draw & Hold snapping onto `ShapeRecognizer.detectVectorShape` + new `ShapeRecognizer.buildPreviewStroke` so mismatched thresholds between `detectVectorShape` and `recognize` can no longer silently drop valid snaps.
  - Improved circle/ellipse recognition when RDP yields 4 corners with low radial error (`< 0.11`) without affecting rectangles/squares.
  - Fixed `ShapeType.arrow` committed `endOffset` in the Shape tool to use the arrow tip (`points[1]`) instead of the right wing (`points.last`).
  - Wired `autoShapeHoldEnabled` in `NotebookEditorScreen` to `_liveSettings` instead of the stale initial `widget.settings` snapshot and cleared stale snap state on new pointer down / touch cancellation.

## [3.2.1] - 2026-12-29

### Fixed (Handwriting-to-Text Repair)
- **Android R8 / ProGuard ML Kit Keep Rules (`android/app/proguard-rules.pro`)**:
  - Kept `com.google.firebase.components.ComponentRegistrar` constructors (`public <init>()`), `com.google_mlkit_commons.**`, `com.google.android.datatransport.**`, JNI `native <methods>`, and generic/annotation attributes so ML Kit Digital Ink model discovery, download, and recognition work reliably in minified release APKs.
- **Google ML Kit Digital Ink Pipeline & Local Coordinate Normalization**:
  - Added `NormalizedRecognitionInk` (`buildNormalizedRecognitionInk`) translating strokes into a clean local `WritingArea` with strictly monotonically increasing integer millisecond timestamps and `DigitalInkRecognitionContext(preContext, writingArea)` — without altering stored page stroke geometry.
  - Added cached model availability checks, one-tap Digital Ink download prompt when missing (with Retry and explicit offline fallback option), and an injectable `HandwritingRecognitionBackend` seam for deterministic unit testing.
- **Mode A (Live Auto-Text) Ordering & Deduplication Safeguards**:
  - Added monotonic `generationId` invalidation on Undo/Redo, erasing, page switches, and toggling Auto-Text OFF so stale async recognition results can never overwrite newer writing, plus unchanged-stroke signature deduplication.
- **Mode B (Lasso → Convert to Text) Preview, Edit & Confirm**:
  - Added a preview/edit/confirm dialog showing recognized lines and alternate candidate chips before replacing selected handwriting, with Retry and guaranteed ink preservation on cancel or failure.
- **Editable Text Completeness, PDF Export & Diagnostics**:
  - Added `page.textBoxes` rendering to `PdfDocumentService.exportNotebookToPdfBytes` so converted handwritten text exports cleanly to PDF.
  - Added Copy and Resize (`A-` / `A+`) buttons to the selected `TextBoxItem` toolbar, guarded mathematical expressions from spellcheck alteration, and added a privacy-safe **Settings → Diagnostics** log (`RecognitionDiagnosticsStore`).

## [3.2.0] - 2026-12-29

### Added & Improved
- **Live Handwriting-to-Text Toggle ("Auto-Text" Mode)**:
  - Replaced the manual Select-to-Text toolbar toggle with a persisted **`Auto-Text`** (`T`) toggle button right in the main editor toolbar (defaults OFF for normal ink writing).
  - When **Auto-Text** is ON, strokes for the current word buffer seamlessly in `AutoTextWordBuffer` with a **650ms pause debounce timer** (reset on every `onPointerDown` / `onPointerMove`).
  - **Zero dropped words while converting:** Snapshots and clears `_pendingWordStrokes` *before* awaiting recognition so writing the next word immediately flows into a fresh buffer without interrupting or losing strokes.
  - Runs the single-word Hybrid Recognition Engine (ML Kit Digital Ink primary + bundled Latin OCR fallback with `debugPrint` diagnostics and SnackBar error feedback), atomically erases only that word's ink strokes, inserts a line-aligned `TextBoxItem` in the user's selected bundled offline font (`Inter` / `PatrickHand` / `JetBrainsMono`), and supports single-tap **Undo** back to the original ink.
- **Race-Free Concurrent Autosave**:
  - Updated canvas `onChanged` / `onShapesChanged` / `onTextBoxesChanged` callbacks to merge against the latest `_pages[index]` snapshot so concurrent word conversion and live writing never overwrite each other.

## [3.1.1] - 2026-12-29

### Fixed & Stabilized
- **Removed Custom S Pen Hover Dot / Ring**: Removed the custom Flutter `PointerHoverEvent` overlay, `MouseRegion`, and `_StylusHoverRingPainter` from the canvas so Samsung Galaxy Tab S10 FE's native Wacom EMR Air View cursor handles hovering cleanly with zero duplicate cursor artifacts.
- **Locked `PageCoordinateSpace` Alignment**: Added `PageCoordinateSpace` (`pageWidth`, `pageHeight`, `lineHeight`, `firstLineY`, `isLined`) as the single source of truth shared between the page template, `HandwritingRecognitionService`, and `HandwritingCanvasWidget`, locking converted `TextBoxItem` placement to exact `lineBounds.left` and ruled-line `snappedY` inside the same zoom/pan transform.
- **Stabilized Hybrid OCR & Diagnostics**: Added debug-mode diagnostic logs (`debugPrint` for stroke count, point count, bounds, active engine, and output/error) and guaranteed explicit SnackBar feedback with original ink preserved on empty/error recognition results across both Select-to-Text and Zoom Writing Window.
- **Safe Offline Font Fallback**: Added `BundledConversionFonts.sanitize()` so missing, empty, or invalid `fontFamily` values in `TextBoxItem` or `AppSettings` always resolve cleanly to the bundled `'Inter'` font.

## [3.1.0] - 2026-12-29

### Added & Improved
- **Hybrid Handwriting-to-Text Engine (Digital Ink Primary + Bundled OCR Fallback)**:
  - Uses ML Kit Digital Ink (`en`) with strictly monotonic millisecond timestamps whenever the ~20 MB offline model is downloaded in **Settings → Handwriting Recognition (Offline Model)** (`Not Downloaded` / `Downloading...` / `Ready Offline`, with `isWifiRequired: false`, Delete, and Re-download).
  - Automatically falls back to the bundled Android Latin ML Kit Text Recognizer (`com.google.mlkit:text-recognition:16.0.1`) per clustered line over a 2× off-screen clean PNG (normalized 4–6px solid-black ink on pure white, zero grid lines) when Digital Ink is not downloaded.
  - Added a fast 0 MB offline English spellcheck pass (`OfflineOcrSpellchecker`) fixing common 1-character OCR slips (`rn` → `m`, `cl` → `d`, `0` → `o`, `1` → `l`, `vv` → `w`) while preserving pure numbers and capitalization.
- **"Beautify Ink" (Pure-Dart 0 MB Smoothing & Baseline Leveling)**:
  - Added a **"Beautify Ink"** action right next to **"Convert to Text"** in the Lasso / Selection bar.
  - Applies adaptive jitter smoothing, Catmull-Rom spline refinement, gentle baseline auto-leveling (within ±12°), and normalized entry/exit taper while keeping strokes 100% editable vector ink with single-tap **Undo**.
- **Read-Only / View Mode Lock**:
  - Added a compact **Read-Only** lock toggle in the editor toolbar to browse old notes and PDFs with pinch-to-zoom and panning without accidentally marking or editing strokes, shapes, or text boxes.
- **Verified `.nbu` Backup Integrity**:
  - Confirmed full `.nbu` archive export, SHA-256 verification, and restore preserve `textBoxes` (including `fontFamily`, `lineIndex`, `alternates`), `shapes`, `lineHeight`, and `firstLineY`.

## [3.0.0] - 2026-12-29

### Added & Upgraded
- **Pure White & Deep Charcoal Theme System (inspired by `siwakotiutsav.com.np`)**:
  - Unified Material 3 **Light Mode** (`#FFFFFF` canvas, `#F8FAFC` slate surfaces, `#E2E8F0` borders, `#0F172A` primary text, `#1D4ED8`/`#2563EB` royal indigo accent) and **Dark Mode** (`#0B1120` deep charcoal background, `#111827` elevated surfaces, `#1E293B` borders, `#F8FAFC` text, `#60A5FA`/`#3B82F6` accessible blue accent).
  - Added a one-tap **Light / Dark Theme Toggle** directly in the editor toolbar (persisted across restarts) alongside Settings.
- **Zero-Download Bundled Offline Handwriting-to-Text**:
  - Removed optional Digital Ink model download prompts and unused `google_mlkit_digital_ink_recognition` dependency; all handwriting-to-text now runs immediately out of the box via the **bundled** Android Latin ML Kit Text Recognizer (`com.google.mlkit:text-recognition:16.0.1`) over a clean 2x off-screen PNG (crisp black strokes on pure white background, zero template grid lines).
  - Works across **Select-to-Text**, **Lasso**, and **Zoom Writing Window** (`Ink` vs. `Text` live progressive mode) with explicit SnackBar error feedback and atomic 1-tap **Undo**.
- **Bundled Crisp Offline Fonts (`Inter`, `Patrick Hand`, `JetBrains Mono`)**:
  - Bundled all 3 open-source `.ttf` fonts locally in `assets/fonts/` for guaranteed offline rendering.
  - Added `TextBoxItem.fontFamily`, a **Default Converted Text Font** selector in **Settings**, and an inline **Font Switch** button on every selected `TextBoxItem` (plus keyboard editing, free dragging, Re-snap to Line, and Delete).
- **Verified In-App Updater & Performance Polish**:
  - Verified `SemanticVersion` parsing (`v`-prefix & `+build` stripping), public repo HTTP 403 rate-limit messaging, `REQUEST_INSTALL_PACKAGES`, and scoped `FileProvider` (`file_paths.xml`).
  - Confirmed `RepaintBoundary` isolation for static paper backgrounds, committed strokes, and vector shapes, plus clean resource disposal.

## [2.4.0] - 2026-12-29

### Added & Fixed
- **Zero-Download Bundled Offline Text Recognition (Hybrid Engine)**:
  - Bundled Android Latin ML Kit Text Recognition (`com.google.mlkit:text-recognition:16.0.1`) directly inside the APK so **"Convert to Text"** works immediately on first launch with **zero extra downloads**.
  - Renders only the selected strokes onto a clean 2x off-screen PNG (crisp black strokes, uniform padding, pure white background, no template lines behind the ink) and extracts full `TextBlock` / `TextLine` words.
  - Automatically prefers the optional stroke-based ML Kit Digital Ink (`en`) Pro engine when downloaded in Settings, falling back seamlessly to the bundled zero-download engine with zero errors.
- **Removed Individual Character Selection Boxes**:
  - Selecting handwriting now renders a single clean unified selection region instead of drawing small boxes around every individual stroke/character.
- **Backward-Compatible Page Coordinate Model (SQLite Schema v5)**:
  - Added `lineIndex` to `TextBoxItem` and template-derived `lineHeight` & `firstLineY` to `PageModel`.
  - Older saved notes lacking `textBoxes`, `lineHeight`, or `firstLineY` migrate automatically on load (`textBoxes: []`, inferred `lineHeight` / `firstLineY` from the page template).
- **Atomic Erase Handwriting + Insert Aligned Font Text**:
  - Snaps each converted line's baseline to the nearest ruled line (`firstLineY + ((centerY - firstLineY) / lineHeight).round() * lineHeight`, `fontSize = lineHeight * 0.65`), erases the selected ink strokes, renders crisp font `TextBoxItem`s above the page background, and supports free drag, double-tap edit, and 1-tap **Undo** restoration.

## [2.3.0] - 2026-12-29

### Added
- **Offline AI Model Management in Settings (Google ML Kit Digital Ink)**:
  - Added a dedicated **"Handwriting Recognition (Offline Model)"** card in **Settings** showing live status for the English (`en`) model: **Download English Model (~20 MB)** (`isWifiRequired: false`), active progress indicator preventing duplicate taps, green **`Ready for offline use`** badge when installed, **Re-download** / **Delete** controls, and explicit error SnackBars (never failing silently).
- **True Font Text Layer (`TextBoxItem`, SQLite Schema v4)**:
  - Added first-class `TextBoxItem` (`id`, `text`, `x`, `y`, `fontSize`, `color`, `alternates`, `isLineAligned`) persisted in `PageModel.textBoxes` (`text_boxes_json`) across SQLite, Wi-Fi sync, and SAF folder sync.
  - Rendered crisp font text above the page template and strokes so converted handwriting is always sharp at `100%–300%` zoom and never hidden behind backgrounds.
  - **Auto-Align + Free Move/Edit/Swap**: Converted lines snap automatically to ruled lines (`fontSize = lineHeight * 0.65`) and can then be tapped to select, dragged freely anywhere on the page, double-tapped to edit with the keyboard, swapped with top 2–3 ML Kit alternate candidate chips, **Re-snapped to Line**, or deleted with full **Undo** support.
- **Unified Conversion Flows**:
  - Both **Zoom Writing Window** (live progressive `Ink` vs. `Text` mode with ~700ms pause + Space/Enter/Advance triggers) and **Select-to-Text** (`Ink→Text` dashed region box) now write directly into the persistent `TextBoxItem` layer with single-tap **Undo** restoring original ink strokes cleanly.

## [2.2.1] - 2026-12-29

### Added
- **Zoom Writing Window → Live Progressive Convert-to-Text**:
  - Added an `Ink` / `Text` mode toggle directly inside the Zoom Writing Window toolbar (persisted across sessions).
  - In `Text` mode, S Pen strokes are captured with strictly monotonic millisecond timestamps and converted offline via ML Kit Digital Ink after a ~700ms pause (or on **Space**, **Enter**, or **Advance Forward**).
  - Recognized words are inserted progressively into the page's editable typed text layer (real font text, not raw ink), sized proportionally to the active template's `lineHeight` (`fontSize = lineHeight * 0.65`), snapped to ruled-line baselines, and wrapped cleanly to the next ruled line at the right margin.
  - Clears converted strokes from the zoom window automatically, shows a dismissible **Alternatives** quick-fix chip bar with the top 2–3 ML Kit candidates, and supports 1-tap **Undo**.
- **Select-to-Text Screen Region Toggle (`Ink→Text`)**:
  - Added a dedicated `Ink→Text` toggle button in the main editor toolbar to draw a dashed selection box over any handwritten area on the page.
  - Captures only ink strokes inside the selected region and shows a floating **"Convert to Text" / "Cancel"** bar right at the selection.
  - Clusters selected strokes into lines, converts each line offline with ML Kit Digital Ink, replaces the handwritten strokes with editable, line-aligned font text boxes, stores the top 2–3 alternate candidates on each text box for 1-tap swapping or manual keyboard editing, and restores original ink in one tap via **Undo**.

## [2.2.0] - 2026-12-29

### Fixed
- **Offline ML Kit Handwriting-to-Text (`google_mlkit_digital_ink_recognition`)**:
  - Added strict monotonic integer millisecond timestamp normalization (`HandwritingLineLayoutEngine.normalizeMonotonicTimestamps`) so duplicate, zero, or out-of-order stylus timestamps never cause ML Kit to reject or misread strokes.
  - Added explicit offline/failure error handling and Retry support in the `en` model download dialog (never failing silently), expanded R8/ProGuard keep rules for ML Kit plugin classes, and added debug-build diagnostic logs.

### Added & Improved
- **Eraser Tool Vector Object Selection & Deletion**: Tap any vector shape with the Eraser to select it (showing its 8 resize handles, rotation handle, and Shape Style Bar); swipe/scrub across a shape with the Eraser to delete it in a single stroke with full **Undo** support; tap empty space to deselect.
- **Smallest Default Pen Size**: Initial pen thickness now defaults to the smallest preset (`1.8`, index `0`) on fresh installs and when no saved preference exists.
- **Updated Zoom Dropdown Presets**: Quick zoom selector now offers exact presets `100%`, `150%`, `175%`, `200%`, `225%`, `250%`, and `300%` (updating `lockedScale` when Lock Zoom is ON while keeping manual 2-finger pinch-to-zoom free when unlocked).
- **S Pen Hover Preview Ring (Wacom EMR)**: Lightweight `PointerHoverEvent` cursor ring scaled to active pen or eraser width that hides immediately on pointer exit or touch down.
- **3-Slot Favorites Pen Tray**: Tap any of the 3 quick-swap slots to activate its tool, color, and width; long-press any slot to save the active pen configuration (persisted across restarts).
- **Collapsible Minimal Toolbar Mode**: Collapse secondary toolbars into a sleek minimal floating bar (expand, undo/redo, active pen/eraser indicator, zoom lock), persisted across sessions.
- **Quick Page Strip / Thumbnail Drawer**: Miniature page previews with stroke counts, one-tap page jumping, drag-and-drop reordering, and one-tap duplicate & confirmed delete buttons.

## [2.1.0] - 2026-12-28

### Added
- **Local Wi-Fi Auto-Sync + "Sync Now" (Zero Cloud / Zero Login)**:
  - Local mDNS/Zeroconf discovery (`bonsoir`, `_notesbyutsav._tcp`) and embedded `shelf` + `shelf_router` HTTP delta-sync server (`/pair`, `/manifest`, `/notes/<id>`).
  - One-time **4-digit pairing PIN** with persisted trusted peer shared secrets (unpaired devices on public/campus Wi-Fi are rejected with `401 Unauthorized`).
  - Last-write-wins delta sync by `updatedAt` timestamp with checksum duplicate prevention and tombstone delete propagation, automatic background sync on peer discovery (`Auto-Sync on Wi-Fi`, default ON), manual **Sync Now** button, and live paired/nearby device management in **Settings → Local Wi-Fi Sync**.
- **Offline Handwriting-to-Text + Auto-Align to Notebook Lines**:
  - On-device ML Kit Digital Ink recognition (`en` model manager with one-tap download progress dialog) using actual S Pen stroke coordinates and timestamps.
  - Line clustering by vertical midpoint `y` (left-to-right within each line), ruled-line baseline snapping (`fontSize = lineHeight * 0.65`), both **Lasso → Convert to Text** and **Page Menu → Convert Page to Text**, dismissible **Quick-Fix Alternatives** chip bar for top ML Kit candidates, and 1-tap **Undo** back to original ink strokes.
- **Smart Shape & Object Detection (Draw & Hold → Editable Vector Objects)**:
  - ~400ms stationary stylus **Draw & Hold** detection recognizing straight lines, arrows, circles, ellipses, rectangles, and triangles into first-class `VectorShapeModel` objects stored in a dedicated `shapes_json` layer (SQLite schema v3, synced via Wi-Fi & SAF).
  - Interactive selection with **8 resize handles**, **rotation handle**, interior drag-to-move, floating **Shape Style Bar** (stroke color, fill color/transparent, stroke width, solid/dashed, duplicate, z-order, delete), and a brief **"Undo shape"** toast restoring the exact original ink stroke.

## [2.0.0] - 2026-12-28

### Added
- **Welcome Screen & Persistent SAF Sync Folder Setup**:
  - Redesigned first-launch Welcome Screen with three clear storage/sync choices — **Google Drive**, **OneDrive**, and **Local / Synced Folder** — plus a **"Skip / Use Local Storage"** option so users can start writing immediately.
  - Native Android Storage Access Framework (`ACTION_OPEN_DOCUMENT_TREE` + `takePersistableUriPermission` via `androidx.documentfile`) persists folder write access across app restarts and automatically mirrors `.nbu.json` note files on create, edit, and delete.
  - Includes concise 2-step guidance for linking a local folder (e.g., `Documents/NotesSync`) via **FolderSync**, **Autosync**, or **Syncthing** when Google Drive / OneDrive doesn't appear directly in Android's folder picker.
  - Graceful `SafPermissionException` handling with a 1-tap **Re-pick Folder** prompt and full management inside **Settings → Sync Folder (Android SAF)**.
- **One-Finger Toggle: "Pan Only" vs. "Finger Draw" (Wacom EMR / Galaxy Tab S10 FE)**:
  - Persistent two-state toggle directly in the editor toolbar (`Pan Only` / `Finger Draw`) and in **Settings → Writing & S Pen**.
  - **Pan Only (Default ON)**: S Pen (`stylus` / `invertedStylus`) draws and erases normally; 1 finger smoothly pans the page (0 accidental ink); 2 fingers pan and pinch-to-zoom.
  - **Finger Draw (OFF)**: Both S Pen and 1-finger touch draw strokes normally while 2 fingers still pan and zoom.
  - Enforced via strict pointer-ID routing (`_activeStylusPointers` / `_activeTouchPointers`) with zero overlapping `InteractiveViewer` or 1-finger `GestureDetector` conflicts.
- **Simple Lock / Unlock Zoom Toggle**:
  - Tap the Lock Zoom button (`Icons.lock_open` / `Icons.lock`) next to the zoom percentage indicator to freeze the exact current zoom level (e.g., `185%`, `300%`).
  - While locked, 2-finger pinch cannot change scale while both 1-finger pan (in Pan Only mode) and 2-finger pan continue working normally. Persisted across sessions.

## [1.2.2] - 2026-12-28

### Fixed
- **Strict Pointer-ID S Pen Filtering & Two-Finger Pan/Zoom (Samsung Galaxy Tab S10 FE / Wacom EMR)**:
  - Maintained separate `_activeStylusPointers` and `_activeTouchPointers` maps keyed by `event.pointer` across `HandwritingCanvasWidget`, `ZoomablePageViewport`, and `ZoomWritingWindow`.
  - **Stylus (`PointerDeviceKind.stylus` / `invertedStylus`)**: Always draws or erases normally with zero viewport pan/zoom interference.
  - **1-Finger Touch (`_activeTouchPointers.length == 1`)**: Strictly ignored — creates **0 strokes** and produces **0 pan/zoom delta**.
  - **2-Finger Touch (`_activeTouchPointers.length >= 2`)**: Computes midpoint delta and finger-span ratio directly from `_activeTouchPointers` — pans and pinch-zooms (`25%`–`500%`) when unlocked, and pans only (scale frozen at `lockedScale`) when Lock Zoom is active.
  - Replaced `InteractiveViewer` in `WhiteboardScreen` with `ZoomablePageViewport` so no overlapping 1-finger touch pan/scale handler remains anywhere on the drawing canvas.
  - Fixed `ZoomablePageViewport` layout using full-size `Positioned` coordinates so pages taller/wider than the viewport never squash or clip stylus hit-testing.
  - Enabled strict S Pen-only palm rejection (`palmRejectionStylusOnly = true`) by default (with automatic one-time migration from `<= v1.2.1` settings) and added a 1-tap `S Pen` status/toggle button in the editor toolbar.
- **Toggleable Pointer Debug HUD**: Added **Show Pointer Debug HUD** in the editor menu (plus `debugPrint` in debug builds) displaying incoming `event.kind`, `event.pointer`, and active stylus/touch counts live on screen for hardware verification.

## [1.2.1] - 2026-12-27

### Added & Improved
- **Strict S Pen Writing + One-Finger Panning**: In stylus-only / palm-rejection mode, `PointerDeviceKind.touch` never starts, extends, or ends a stroke — single-finger drags smoothly pan the page while `PointerDeviceKind.stylus` and `PointerDeviceKind.invertedStylus` write and erase without gesture-arena conflicts. Two-finger pinch-to-zoom remains active whenever zoom is unlocked.
- **Lock Zoom Toggle & Quick Zoom Presets**: Added a Lock Zoom toggle button (`Icons.lock` / `Icons.lock_open`) and quick zoom preset menu (`100%`, `150%`, `200%`, `500% (Max)`, plus `Fit Page`) directly in the editor toolbar next to the zoom percentage indicator. While locked, pinch gestures and double-taps cannot alter the scale factor while one-finger panning continues to work; selecting a preset updates both current scale and `lockedScale`. Both `isZoomLocked` and `lockedScale` persist across sessions.
- **Built-In Template & Planner Layout Fixes**: Standardized `PaperBackgroundPainter` onto a unified proportional page-coordinate system with safe outer margins, measured/centered labels with overflow ellipsis, aligned header bands, evenly distributed rows/columns, and dedicated structured layouts for all 40 built-in templates so every sheet scales cleanly across A4, A5, Letter, Legal, landscape spreads, thumbnail previews, and `100%`–`500%` zoom.

## [1.2.0] - 2026-12-21

### Added
- **Built-In Soft Keyboard Toggle (S Pen / Detachable Keyboard Lock)**:
  - One-tap toggle button (`KB Off` / keyboard icon) directly in the main note editor toolbar with clear visual status indicator.
  - Native Android `MainActivity` IME suppression (`com.utsav.notesbyutsav/keyboard`) enforcing `SOFT_INPUT_STATE_ALWAYS_HIDDEN`, `InputMethodManager.hideSoftInputFromWindow`, API 30+ `WindowInsetsController.hide(ime())`, and `onConfigurationChanged` guards so detaching or folding back a Samsung Book Cover Keyboard no longer pops up the on-screen soft keyboard over the canvas.
  - Flutter `SoftKeyboardController` combining `SystemChannels.textInput.invokeMethod('TextInput.hide')`, metric-change guards, `TextInputType.none` in text dialogs while suppressed, and local `SharedPreferences` persistence across sessions.
  - Also accessible in **Settings → Writing & S Pen → Suppress On-Screen Soft Keyboard (S Pen Lock)**.
- **Public Repository Readiness**:
  - Added safe setup templates (`android/app/google-services.example.json` and `android/key.properties.example`).
  - Strengthened `.gitignore` for APKs, AABs, SHA-256 artifacts, and variant Firebase config files.
  - Updated `README.md`, `CONTRIBUTING.md`, and `docs/updates-and-releases.md` for public GitHub Releases auto-updates and external contributors.

## [1.1.1] - 2026-12-20

### Added
- **Real-Time GoodNotes-Style Zoom Writing Sync**: Shared live vector stroke `ValueNotifier` synchronizes every S Pen point instantaneously between the magnified Zoom Writing Window and the original notebook page above in the exact same document coordinate space — zero duplicate strokes, zero lag.
- **Remembered Zoom Magnification & Enhanced Zoom Controls**: Adjustable magnification (`1.5×`–`4.5×`) persisted in user preferences, 2-finger panning inside the zoom window, reset zoom button, and configurable automatic vs. manual right-margin advancement.
- **Samsung S Pen Button Double-Press Shortcut**: Native Android `BUTTON_STYLUS_PRIMARY` & `KEYCODE_STYLUS_BUTTON_PRIMARY` double-press detection in `MainActivity.kt` with bounce filtering, toggling Pen ↔ Eraser while preserving exact pen type, color, thickness, opacity, pressure, and smoothing across Normal, Zoom Writing, and PDF annotation modes. Includes **Settings → Writing & S Pen → S Pen Double-Press Action**, honest hardware capability detection, and a 1-tap Pen/Eraser toolbar fallback button.
- **Local-First Google Drive Automatic Sync & Backup**: Direct Google Drive REST API v3 synchronization using minimal `drive.file` scope (`Notes by Utsav/` folder — no Firebase Cloud Storage required), debounced settled incremental uploads, app-resume & reconnect sync, storage quota readout, multi-device conflict detection/resolution, and SHA-256 verified `.nbu` Drive backup & restore.
- **6-State Cloud Status Indicator**: Clean unobtrusive badge displaying `Saved locally`, `Syncing`, `Synced`, `Offline`, `Sync failed`, or `Conflict detected`.

## [1.1.0] - 2026-12-20

### Added
- **Professional Multitouch Pinch-to-Zoom (`ZoomablePageViewport`)**: Smooth 25%–500% focal-point pinch zooming centered around fingers, two-finger panning while writing tools remain active, double-tap animated zoom (finger-only), 1-tap Fit-Page reset pill, and instant accidental-touch-stroke cancellation during zoom gestures.
- **GoodNotes-Style Zoom Writing Window (`ZoomWritingWindow`)**: Draggable & resizable target lens box on the page, resizable magnified writing dock, sub-pixel vector coordinate transfer with S Pen pressure/tilt/eraser, horizontal stepping, carriage return, and automatic right-margin auto-advance with line wrap.
- **Redesigned GoodNotes-Inspired Note Editor**: Streamlined distraction-free top toolbar with Pen/Pencil/Highlighter/Eraser/Lasso/Shapes/Text/Image/Ruler tools, 3 instant thickness dots, quick color swatches, favorite pens bar, animated show/hide toolbar toggle, and 1-tap page template switcher.
- **Continuous Vertical & Horizontal Page Modes**: Virtualized `ListView.builder` continuous vertical scrolling (tested with 150+ pages) and optional horizontal `PageView` swiping alongside single-page zoomable mode.
- **60 FPS Active-Stroke Performance**: Decoupled active stylus rendering onto `ValueNotifier` so stylus pointer-move frames never rebuild the widget tree, plus memory-bounded LRU PDF page raster caching.
- **Secure GitHub Releases Auto-Updater**: Automatic launch check & Settings updater with release notes dialog, HTTPS progress download, SHA-256 verification, native Android `PackageManager` signing-certificate compatibility check, and scoped `FileProvider` system APK installer flow.
- **Dynamic Versioned GitHub Actions Releases**: Workflow automatically derives app version & APK filename from `pubspec.yaml` for every `v*` tag release.

## [1.0.0] - 2026-12-18

### Added
- Original **Notes by Utsav** visual identity, "by Utsav" design token family, adaptive Android launcher icon, Material 3 light/dark/system themes, and 8 customizable accents.
- Local-first SQLite database (`AppDatabase`) with strict per-account (`owner_uid`) isolation, soft-delete Trash recovery, version snapshots, and v1→v2 migration pipeline.
- S Pen optimized vector handwriting engine with native Android unbuffered stylus `MotionEvent` dispatch, 8 pen types, favorite presets, stroke & partial erasers, lasso transforms, hold-to-snap geometric shapes, interactive ruler, and deep undo/redo.
- Complete tablet-first Home Dashboard with all 12 navigation sections, collapsible sidebar, global search, grid/list layouts, and multi-document tabs.
- All 40 built-in free templates across Planning, Productivity, Academic, Creative, and Personal categories, plus custom and custom-PDF templates.
- Flagship Weekly (Minimal, Detailed, Academic), Daily, Monthly, and Yearly planner suite with interactive checklists and S Pen handwriting overlay.
- Multipage PDF import, raster viewer, offline PDF text search, blank-page insertion, and annotated PDF export.
- On-device ML Kit handwriting/image OCR integration, LaTeX Equation Editor, scientific symbol palette, and physics formula bank.
- Infinite Whiteboard mode with sticky notes and visible/full board PNG export.
- Page-attached audio recording with explicit microphone consent and timestamp markers.
- Real Firebase Authentication (Google Sign-In), Firestore + Cloud Storage sync with conflict detection/resolution, and strict Firestore/Storage Security Rules.
- Portable SHA-256 verified `.nbu` backup and restoration system.
- Optional user-configured AI Assistant interface (disabled by default, zero hardcoded secrets).
- Automated test suite and GitHub Actions CI/CD release-signed APK workflow.
