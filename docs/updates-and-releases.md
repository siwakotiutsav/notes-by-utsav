# Auto-Updates & Versioned Releases Guide

## How In-App Updates Work
Notes by Utsav (`v1.1.0+`) includes a built-in, security-first GitHub Releases updater (`lib/features/updates/github_update_service.dart`):

1. **Launch Check**: On app launch (when enabled in **Settings → App Updates**), the app queries `https://api.github.com/repos/siwakotiutsav/notes-by-utsav/releases/latest` over HTTPS and compares semantic versions (`1.2.0 > 1.1.0`).
2. **Update Dialog**: Displays current version, available version, release notes, **Update Now**, and **Later** buttons.
3. **Verified Download & Integrity Check**:
   - Downloads the official `.apk` over HTTPS with live MB progress.
   - Downloads the companion `.apk.sha256` file and verifies the SHA-256 digest of the downloaded APK before proceeding.
4. **Native Android Signing Verification & System Installer**:
   - Uses `PackageManager.getPackageArchiveInfo` (`MainActivity.kt`) to verify that the APK package ID (`com.utsav.notesbyutsav`), version code (`>= installed`), and signing certificate SHA-256 match the installed app.
   - Checks `canRequestPackageInstalls()` and guides the user to Android's **Allow from this source** toggle if needed — never attempting silent installation.
   - Launches Android's official system package installer via scoped `FileProvider` (`cache/updates/`).
   - **Data Safety**: Updating in-place preserves all local SQLite notebooks, S Pen strokes, PDFs, audio notes, `.nbu` backups, and preferences.

## Note About Private GitHub Repositories
Because `siwakotiutsav/notes-by-utsav` is **private**:
- Unauthenticated requests to GitHub's Releases API return `404`.
- To enable automatic in-app update checks against your private repo without ever hardcoding secrets in the APK:
  1. Create a GitHub **Fine-Grained Personal Access Token** scoped ONLY to `notes-by-utsav` with **Contents: Read-only**.
  2. Open **Settings → App Updates → Configure Private Repo Token** on your tablet and paste the token (stored strictly in local tablet preferences).
- Alternatively, tap **Open GitHub Releases** to download directly in your signed-in tablet browser.

## Publishing a New Version (e.g. `v1.2.0`)
1. Bump `version:` in `pubspec.yaml` (e.g., `1.2.0+3`) and `UtsavBrand.appVersion` in `lib/core/branding/app_branding.dart`.
2. Add release notes to `CHANGELOG.md`.
3. Commit and push to `main`, then create and push the version tag:
   ```bash
   git tag -a v1.2.0 -m "Notes by Utsav v1.2.0"
   git push origin v1.2.0
   ```
4. GitHub Actions automatically runs `flutter analyze`, `flutter test`, builds the release-signed `notes-by-utsav-v1.2.0.apk` + `.sha256` using your encrypted signing secrets, and publishes GitHub Release `v1.2.0`!
