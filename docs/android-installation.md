# Installing Notes by Utsav on a Samsung Galaxy Tablet

## Download the APK from GitHub Releases
1. On your Samsung Galaxy tablet, open Chrome or Samsung Internet.
2. Open the releases page: `https://github.com/siwakotiutsav/notes-by-utsav/releases`.
3. Download the latest `notes-by-utsav-vX.Y.Z.apk` (for example `notes-by-utsav-v1.2.0.apk`).

## Install the APK
1. Tap the downloaded `notes-by-utsav-v1.0.0.apk` in **My Files → Downloads**.
2. If prompted by Android, tap **Settings** and enable **Allow from this source** for your browser or My Files.
3. Tap **Install**.
4. Open **Notes by Utsav** from your app drawer.

## Signing Key Continuity for Future Updates
All release APKs from GitHub Actions are signed with the same persistent 2048-bit RSA keystore stored securely outside Git (`ANDROID_KEYSTORE_BASE64`). When you download future versions (e.g. `v1.1.0`), Android updates the app in-place without losing your local notes.

## Samsung S Pen Tips
- Go to **Settings → Writing & S Pen** inside the app and toggle **S Pen Palm Rejection (Stylus-Only Drawing)** to rest your hand comfortably on the tablet screen while writing.
- Use two fingers to pinch-zoom (up to 500%) or switch to the Pan tool.
- Hold the S Pen still at the end of a line, circle, rectangle, triangle, or arrow for ~0.5s to snap it into a clean geometric shape.
- Notes by Utsav supports Samsung Multi-Window split-screen and Samsung DeX (`android:resizeableActivity="true"`).
