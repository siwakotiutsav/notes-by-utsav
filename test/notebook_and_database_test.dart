import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory tempDir;
  late String dbPath;
  late AppDatabase db;
  late LibraryController library;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('notes_by_utsav_db_test_');
    dbPath = p.join(tempDir.path, 'test.db');
    db = AppDatabase(factory: databaseFactoryFfi, customPath: dbPath);
    library = LibraryController(db: db);
    await library.setActiveOwner('user_utsav');
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Notebook creation, soft deletion (Trash), restoration, and permanent delete', () async {
    final nb = await library.createNotebook(
      title: 'Quantum Mechanics',
      paperType: PaperType.graph,
      tags: const ['physics', 'grad'],
    );
    expect(library.notebooks.length, 1);
    expect(library.notebooks.first.title, 'Quantum Mechanics');

    // Move to Trash
    await library.moveNotebookToTrash(nb.id);
    expect(library.notebooks, isEmpty);
    expect(library.trashedNotebooks.length, 1);

    // Restore from Trash
    await library.restoreNotebookFromTrash(nb.id);
    expect(library.notebooks.length, 1);
    expect(library.trashedNotebooks, isEmpty);

    // Permanent delete
    await library.permanentlyDeleteNotebook(nb.id);
    expect(library.notebooks, isEmpty);
    expect(library.trashedNotebooks, isEmpty);
  });

  test('App restart persistence preserves notebooks, pages, and vector handwriting strokes', () async {
    final nb = await library.createNotebook(title: 'Electrodynamics');
    final pages = await library.getPages(nb.id);
    expect(pages.length, 1);

    const stroke = StrokeModel(
      id: 'stroke_1',
      penType: PenType.fountain,
      colorValue: 0xFF1A2347,
      width: 3.0,
      points: [
        StrokePoint(x: 10, y: 20, pressure: 0.6, tilt: 0.2, timestampMs: 100),
        StrokePoint(x: 50, y: 65, pressure: 0.85, tilt: 0.25, timestampMs: 120),
      ],
    );
    await library.savePage(nb, pages.first.copyWith(strokes: [stroke]));

    // Simulate app shutdown & cold restart
    await db.close();
    final reopenedDb = AppDatabase(factory: databaseFactoryFfi, customPath: dbPath);
    final reloadedNotebooks = await reopenedDb.getNotebooks('user_utsav');
    expect(reloadedNotebooks.length, 1);
    expect(reloadedNotebooks.first.title, 'Electrodynamics');

    final reloadedPages =
        await reopenedDb.getPagesForNotebook(nb.id, 'user_utsav');
    expect(reloadedPages.length, 1);
    expect(reloadedPages.first.strokes.length, 1);
    expect(reloadedPages.first.strokes.first.points.length, 2);
    expect(reloadedPages.first.strokes.first.points.last.pressure, 0.85);
    await reopenedDb.close();
  });

  test('Strict account isolation prevents Account B from seeing Account A notebooks', () async {
    await library.setActiveOwner('account_A');
    await library.createNotebook(title: 'Account A Secret Journal');
    expect(library.notebooks.length, 1);

    await library.setActiveOwner('account_B');
    expect(library.notebooks, isEmpty);
    await library.createNotebook(title: 'Account B Research');
    expect(library.notebooks.length, 1);
    expect(library.notebooks.first.title, 'Account B Research');

    // Switch back to Account A
    await library.setActiveOwner('account_A');
    expect(library.notebooks.length, 1);
    expect(library.notebooks.first.title, 'Account A Secret Journal');
  });

  test('Explicit local-to-cloud merge moves offline notebooks without touching other accounts', () async {
    await library.setActiveOwner(AppDatabase.localOwnerUid);
    await library.createNotebook(title: 'Offline Lecture Notes');
    expect(await db.countLocalOfflineNotebooks(), 1);

    await library.setActiveOwner('other_google_user');
    await library.createNotebook(title: 'Other User Notebook');

    final moved = await db.mergeLocalDataToAccount('utsav_google_uid');
    expect(moved, 1);
    expect(await db.countLocalOfflineNotebooks(), 0);

    final utsavNbs = await db.getNotebooks('utsav_google_uid');
    expect(utsavNbs.length, 1);
    expect(utsavNbs.first.title, 'Offline Lecture Notes');

    final otherNbs = await db.getNotebooks('other_google_user');
    expect(otherNbs.length, 1);
    expect(otherNbs.first.title, 'Other User Notebook');
  });

  test('Database migration v1 -> v2 preserves existing notebooks and adds v2 tables', () async {
    final migPath = p.join(tempDir.path, 'mig_v1.db');
    // Manually create a v1 database
    final rawV1 = await databaseFactoryFfi.openDatabase(
      migPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (rawDb, version) async {
          await rawDb.execute('''
            CREATE TABLE folders (
              id TEXT PRIMARY KEY, name TEXT NOT NULL, owner_uid TEXT NOT NULL,
              parent_id TEXT, color_value INTEGER NOT NULL, created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1,
              deleted_at TEXT, sync_status TEXT NOT NULL DEFAULT 'pending'
            )
          ''');
          await rawDb.execute('''
            CREATE TABLE notebooks (
              id TEXT PRIMARY KEY, title TEXT NOT NULL, owner_uid TEXT NOT NULL,
              folder_id TEXT, cover_id TEXT NOT NULL, cover_color_value INTEGER NOT NULL,
              custom_cover_path TEXT, is_favorite INTEGER NOT NULL DEFAULT 0,
              is_quick_note INTEGER NOT NULL DEFAULT 0, is_pdf_document INTEGER NOT NULL DEFAULT 0,
              source_pdf_path TEXT, tags_json TEXT NOT NULL DEFAULT '[]',
              page_size TEXT NOT NULL DEFAULT 'a4', orientation TEXT NOT NULL DEFAULT 'portrait',
              default_paper_type TEXT NOT NULL DEFAULT 'ruled',
              default_paper_color INTEGER NOT NULL, default_template_id TEXT,
              page_count INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1,
              deleted_at TEXT, sync_status TEXT NOT NULL DEFAULT 'pending',
              checksum TEXT NOT NULL DEFAULT ''
            )
          ''');
          await rawDb.execute('''
            CREATE TABLE pages (
              id TEXT PRIMARY KEY, notebook_id TEXT NOT NULL, owner_uid TEXT NOT NULL,
              page_index INTEGER NOT NULL, paper_type TEXT NOT NULL,
              paper_color INTEGER NOT NULL, template_id TEXT, custom_background_path TEXT,
              pdf_page_index INTEGER, rotation_degrees INTEGER NOT NULL DEFAULT 0,
              width REAL NOT NULL DEFAULT 794, height REAL NOT NULL DEFAULT 1123,
              strokes_json TEXT NOT NULL DEFAULT '[]', elements_json TEXT NOT NULL DEFAULT '[]',
              recognized_text TEXT NOT NULL DEFAULT '', is_bookmarked INTEGER NOT NULL DEFAULT 0,
              updated_at TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1,
              checksum TEXT NOT NULL DEFAULT ''
            )
          ''');
          await rawDb.execute('''
            CREATE TABLE planner_entries (
              id TEXT PRIMARY KEY, owner_uid TEXT NOT NULL, kind TEXT NOT NULL,
              date_key TEXT NOT NULL, title TEXT NOT NULL, data_json TEXT NOT NULL DEFAULT '{}',
              strokes_json TEXT NOT NULL DEFAULT '[]', updated_at TEXT NOT NULL,
              version INTEGER NOT NULL DEFAULT 1, sync_status TEXT NOT NULL DEFAULT 'pending',
              checksum TEXT NOT NULL DEFAULT ''
            )
          ''');
          await rawDb.insert('notebooks', {
            'id': 'legacy_nb_1',
            'title': 'V1 Legacy Notebook',
            'owner_uid': 'local',
            'cover_id': 'obsidian_grid',
            'cover_color_value': 0xFF151A30,
            'default_paper_color': 0xFFFCFBF7,
            'created_at': DateTime.now().toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          });
        },
      ),
    );
    await rawV1.close();

    // Open with AppDatabase (triggers v1 -> v2 upgrade)
    final upgraded = AppDatabase(factory: databaseFactoryFfi, customPath: migPath);
    final nbs = await upgraded.getNotebooks('local');
    expect(nbs.length, 1);
    expect(nbs.first.title, 'V1 Legacy Notebook');

    // Verify new v2 notebook_versions table works
    await upgraded.saveNotebookVersionSnapshot(nbs.first, const [], reason: 'Post-migration');
    final snaps = await upgraded.getNotebookVersions('legacy_nb_1', 'local');
    expect(snaps.length, 1);
    await upgraded.close();
  });
}
