# Changelog

All notable changes to **Notes by Utsav** are documented in this file.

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
