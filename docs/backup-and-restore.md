# Backup & Restoration Guide (`.nbu` Format)

Cloud synchronization keeps devices aligned in real time, whereas **Backup & Restoration** protects you against accidental deletions, sync mistakes, or switching to a brand-new tablet.

## Portable `.nbu` Archive Specification
A `.nbu` file is a standard ZIP archive containing:
- `manifest.json` — App identifier, format version (`1`), timestamp, notebook/page/planner/whiteboard/asset counts, and `librarySha256` checksum.
- `library.json` — Complete JSON export of folders, notebooks, vector stroke pages, custom templates, planner entries, whiteboards, and audio metadata.
- `assets/pdfs/{notebookId}.pdf` — Original preserved PDF files.
- `assets/audio/{recordingId}.m4a` — Page-attached audio notes.

## Safety Guarantees
1. Every new backup is written to a temporary `.nbu.tmp` file and validated (ZIP integrity + SHA-256 digest) **before** committing.
2. Existing verified backups are never overwritten or deleted by an unverified backup.
3. Before restoring, Notes by Utsav validates the `.nbu` archive's SHA-256 digest and rejects corrupted files safely.

## Migrating to a New Android Tablet
1. On Device A: Open **Settings → Cloud Sync & Automatic Backup → Export All Notes (.nbu)** and save/transfer the `.nbu` file.
2. On Device B: Install `notes-by-utsav-v1.0.0.apk`, open **Settings → Restore Backup (.nbu)**, and select the `.nbu` file.
3. All notebooks, vector handwriting strokes, planners, whiteboards, templates, and PDFs are restored intact.
