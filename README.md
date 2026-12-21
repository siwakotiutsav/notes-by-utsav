# Notes by Utsav

**Notes by Utsav** (`com.utsav.notesbyutsav`) is a fast, local-first, GoodNotes-inspired Android tablet handwritten note-taking application built with Flutter and optimized for Samsung Galaxy tablets with S Pen support.

Zero subscriptions. Zero advertisements. Zero artificial limits. Full ownership of your notes and source code.

---

## Key Features

- **S Pen Optimized Handwriting Engine**: Native Android unbuffered `MotionEvent` dispatch, pressure sensitivity, stylus tilt, palm rejection (stylus-only mode), S Pen inverted eraser, **S Pen button double-press Pen ↔ Eraser toggle**, 8 pen types, favorite presets, stroke & partial erasers, deep undo/redo, and editable vector stroke storage.
- **Built-In Soft Keyboard Toggle (S Pen / Detachable Keyboard Lock)**: One-tap toolbar button to suppress the Android on-screen soft keyboard when detaching or folding back a Samsung Book Cover Keyboard, persisted across sessions while leaving S Pen handwriting unaffected.
- **Multitouch Pinch-to-Zoom & Real-Time Zoom Writing Window**: Smooth 25%–500% focal-point pinch zoom with simultaneous S Pen writing, plus a GoodNotes-style magnified writing dock synced in real time with the original page, remembered magnification (`1.5×`–`4.5×`), and automatic right-margin advancement.
- **Advanced Diagram & Shape Tools**: Hold-to-snap straight lines, automatic circle/rectangle/triangle/arrow recognition, dashed & dotted lines, shape fills, draggable/rotatable on-canvas ruler, grid snap, and lasso transforms.
- **40 Built-In Free Templates & Flagship Planner Suite**: Planning, Productivity, Academic, Creative, and Personal templates + Minimal/Detailed/Academic Weekly, Daily, Monthly, and Yearly planners with S Pen overlay.
- **PDF Reader & Annotation**: Import multipage PDFs (preserving originals), annotate with S Pen, search extracted PDF text offline, insert blank note pages between PDF pages, and export annotated PDFs.
- **Infinite Whiteboard, Audio Notes, Math/LaTeX & Optional AI**: Expansive zoom/pan whiteboard with PNG export, page-attached audio notes with timestamp markers, pure-Flutter LaTeX Equation Editor & ML Kit OCR, and an optional user-configured AI assistant (disabled by default; zero hardcoded keys).
- **Local-First Google Drive Sync & Verified `.nbu` Backups**: Sync directly to your personal `Notes by Utsav/` Google Drive folder (`drive.file` scope) with conflict protection, plus offline SHA-256 verified `.nbu` backup & restore archives.
- **In-App GitHub Releases Auto-Updater**: Checks GitHub Releases over HTTPS, verifies SHA-256 checksums and Android signing-certificate compatibility, and launches Android's system package installer safely without touching user data.

---

## Install on Android Tablet (APK)

1. Open the [**Releases**](https://github.com/siwakotiutsav/notes-by-utsav/releases) page on your Android / Samsung Galaxy tablet.
2. Download the latest `notes-by-utsav-vX.Y.Z.apk` (and optionally verify its `.sha256` checksum).
3. Tap the APK to install (enable **Allow from this source** when prompted).
4. Future releases can be installed directly inside the app via **Settings → App Updates**.

See [docs/android-installation.md](docs/android-installation.md) for detailed tablet & S Pen tips.

---

## Build From Source

Notes by Utsav compiles and runs **100% offline-first** without any Firebase or Google Cloud credentials.

```bash
git clone https://github.com/siwakotiutsav/notes-by-utsav.git
cd notes-by-utsav
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

### Optional Cloud & Signing Setup for Self-Hosters / Forks
- **Firebase (optional)**: Copy `android/app/google-services.example.json` as a reference and place your own Firebase Console `google-services.json` at `android/app/google-services.json` (git-ignored). See [docs/firebase-setup.md](docs/firebase-setup.md).
- **Google Drive Sync (optional)**: Register your Android OAuth client ID in Google Cloud Console. See [docs/google-drive-setup.md](docs/google-drive-setup.md).
- **Release Signing (optional)**: Copy `android/key.properties.example` to `android/key.properties` (git-ignored) and point it to your own `.jks` keystore.

---

## Documentation

- [Architecture Overview](docs/architecture.md)
- [Development Setup & Toolchain Notes](docs/setup.md)
- [Google Drive Automatic Sync & Backup Setup](docs/google-drive-setup.md)
- [Firebase & Google Sign-In Configuration](docs/firebase-setup.md)
- [Installing APK on Samsung Galaxy Tablets](docs/android-installation.md)
- [Auto-Updates & Versioned Releases](docs/updates-and-releases.md)
- [Backup & Restore Format (`.nbu`)](docs/backup-and-restore.md)
- [Features & Verification Status](docs/features.md)
- [Contributing Guidelines](CONTRIBUTING.md)
- [License](LICENSE) · [License Decision](docs/license-decision.md) · [Changelog](CHANGELOG.md)
