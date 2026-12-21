# Notes by Utsav

**Notes by Utsav** (`com.utsav.notesbyutsav`) is a personal, full-ownership, tablet-first Android handwritten note-taking application crafted for Samsung Galaxy tablets with S Pen support.

Zero subscriptions. Zero advertisements. Zero artificial limits. Full ownership of source code, configuration, and data.

---

## Highlights

- **S Pen Optimized Handwriting Engine**: Unbuffered native Android `MotionEvent` dispatch, pressure sensitivity, stylus tilt, palm rejection (stylus-only mode), S Pen inverted eraser, Catmull-Rom/quadratic smoothing, 8 pen types, favorite pen presets, stroke & partial erasers, deep undo/redo, and editable vector stroke persistence.
- **Advanced Diagram & Shape Tools**: Hold-to-snap straight lines, automatic circle/rectangle/triangle/arrow recognition, dashed & dotted lines, shape fills, draggable & rotatable on-canvas ruler, grid snap, lasso selection (move, scale, rotate, copy, cut, paste, duplicate, recolor, delete).
- **40 Built-in Free Templates**: Full marketplace-style gallery across Planning (10), Productivity (7), Academic (11), Creative (5), and Personal (7) categories, plus custom & custom-PDF templates.
- **Flagship Planner Suite**: Minimal Weekly, Detailed Hourly Weekly, Academic Weekly (Lectures, Assignments, Exams, Research, Papers, Lab, Meetings, Personal), Daily, Monthly, and Yearly planners — all with interactive checklists and direct S Pen handwriting overlay.
- **PDF Reader & Annotation**: Import multipage PDFs (preserving originals), annotate with S Pen, highlight/underline/draw/type, rotate views, add blank note pages between PDF pages, search extracted PDF text offline, and export annotated PDFs.
- **Academic & Scientific Tools**: On-device ML Kit Digital Ink handwriting-to-text & image OCR, Equation-to-LaTeX normalizer, interactive LaTeX Equation Editor with scientific symbols and physics formula bank.
- **Infinite Whiteboard**: Expansive zoomable/pannable canvas with sticky notes, shapes, handwriting, and visible-area or full-board PNG export.
- **Audio Note-Taking**: Explicit-consent page-attached audio recordings with pause/resume, timestamp markers, and export.
- **Local-First Cloud Sync & Verified Backups**:
  - Offline-first SQLite database with strict per-account isolation and safe v1→v2 migrations.
  - Real Firebase Auth (Google Sign-In), Cloud Firestore, and Cloud Storage sync with version/checksum conflict detection (never silently overwrites).
  - Portable SHA-256-verified `.nbu` backup & device migration archives (separate from cloud sync).
- **Optional Privacy-First AI Assistant**: Disabled by default; zero hardcoded API keys; uses user-provided endpoint/key only on explicit request.

---

## Documentation

- [Architecture Overview](docs/architecture.md)
- [Development Setup & Windows ARM64 Notes](docs/setup.md)
- [Google Drive Automatic Sync & Backup Setup](docs/google-drive-setup.md)
- [Firebase & Google Sign-In Configuration](docs/firebase-setup.md)
- [Installing APK on Samsung Galaxy Tablets](docs/android-installation.md)
- [Auto-Updates & Versioned Releases](docs/updates-and-releases.md)
- [Backup & Restore Format (`.nbu`)](docs/backup-and-restore.md)
- [Features & Verification Status](docs/features.md)
- [License Decision](docs/license-decision.md)
- [Changelog](CHANGELOG.md)
