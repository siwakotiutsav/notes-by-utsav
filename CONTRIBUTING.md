# Contributing to Notes by Utsav

This is a personal, private repository owned by Utsav.

## Development Standards
1. Run `flutter analyze` with zero errors before pushing.
2. Run `flutter test` and ensure all automated tests pass.
3. Never commit secrets: no `.jks`/`.keystore` files, `key.properties`, `google-services.json`, `.env`, or personal `.nbu` backups.
4. Keep every feature offline-first: writing and autosaving must never block on internet access.
5. Maintain strict per-account (`owner_uid`) data isolation in both local SQLite queries and Firebase Security Rules.
