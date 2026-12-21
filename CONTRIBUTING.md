# Contributing to Notes by Utsav

Contributions, bug reports, and feature ideas are welcome!

## Getting Started
1. Fork the repository and create a feature branch from `main`.
2. Verify your Flutter toolchain (`Flutter 3.29.x` stable, Java 17, Android SDK 35).
3. Run:
   ```bash
   flutter pub get
   flutter analyze
   flutter test
   ```

## Contribution Standards
1. **Zero analyzer errors**: Run `flutter analyze --no-fatal-infos` and resolve all warnings and errors before opening a pull request.
2. **Automated tests required**: Add unit or widget tests under `test/` for new features and bug fixes, and verify `flutter test` passes completely.
3. **Never commit secrets**: Never commit `.jks`/`.keystore` files, `android/key.properties`, `android/app/google-services.json`, `.env`, API keys, OAuth tokens, or personal `.nbu` backups. Use `android/app/google-services.example.json` and `android/key.properties.example` as templates instead.
4. **Offline-first & data-safe**: Every note-taking and handwriting feature must work cleanly offline without blocking on network requests or silently overwriting conflicting revisions.
5. **Respect Android & S Pen ergonomics**: Avoid widget-tree rebuilds on every stylus pointer move, keep palm rejection intact, and preserve strict per-account (`owner_uid`) data isolation.

## Pull Request Checklist
- [ ] `flutter analyze` passes cleanly
- [ ] `flutter test` passes cleanly
- [ ] Documentation / `CHANGELOG.md` updated if user-facing behavior changed
- [ ] No credentials, keystores, or personal files included in the diff
