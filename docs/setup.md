# Development Environment Setup

## Host Machine Audit (Windows 11 ARM64)
During initial project creation on the Dell XPS 13 9345 (Qualcomm Snapdragon X Elite, Windows 11 ARM64):
- **OS / Architecture**: Windows 11 ARM64 (`Microsoft Windows NT 10.0.26300.0`)
- **Installed locally**: Git (`2.56.0`), GitHub CLI (`gh`), Java Runtime (`Eclipse Adoptium JRE 17`), `keytool`
- **Not installed locally**: Flutter SDK, Dart SDK, JDK `javac`, Android SDK, Node.js / Firebase CLI

## Reproducible Cloud Build Environment (GitHub Actions)
Because local Android compilation tooling is not installed on Windows ARM64, the canonical build, analysis, automated test, and signed release APK pipeline runs on **`ubuntu-latest`** via `.github/workflows/android-ci-release.yml`:
- Java 17 (Temurin)
- Flutter stable SDK (`subosito/flutter-action@v2`)
- `libsqlite3-dev` for `sqflite_common_ffi` unit tests
- Automated `flutter pub get` → `flutter analyze` → `flutter test` → release-signed `flutter build apk --release`

## Optional Local Setup on Windows 11 ARM64
If you wish to also run Flutter locally on Windows 11 ARM64 (via x64 emulation):
1. Install JDK 17 (Eclipse Temurin JDK 17) and set `JAVA_HOME`.
2. Install Android Studio / Android SDK Command-Line Tools (API 35, Build-Tools 35.0.0).
3. Install Flutter stable SDK and add `flutter\bin` to `PATH`.
4. Run `flutter doctor` to confirm readiness.
5. Run:
   ```powershell
   flutter pub get
   flutter analyze
   flutter test
   ```
