import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';

/// Local-first SQLite database with strict per-account (`owner_uid`) data
/// isolation, soft-delete trash recovery, version snapshots, and safe migrations.
class AppDatabase {
  AppDatabase({DatabaseFactory? factory, String? customPath})
      : _factory = factory ?? databaseFactory,
        _customPath = customPath;

  static const int currentSchemaVersion = 5;
  static const String localOwnerUid = 'local';
  static const _uuid = Uuid();

  final DatabaseFactory _factory;
  final String? _customPath;
  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    final dbPath = _customPath ??
        p.join(await _factory.getDatabasesPath(), 'notes_by_utsav.db');
    _db = await _factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: currentSchemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    return _db!;
  }

  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.transaction((txn) async {
      await _createSchemaV1(txn);
      if (version >= 2) {
        await _migrateV1ToV2(txn);
      }
      if (version >= 3) {
        await _migrateV2ToV3(txn);
      }
      if (version >= 4) {
        await _migrateV3ToV4(txn);
      }
      if (version >= 5) {
        await _migrateV4ToV5(txn);
      }
    });
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    await db.transaction((txn) async {
      if (oldVersion < 2 && newVersion >= 2) {
        await _migrateV1ToV2(txn);
      }
      if (oldVersion < 3 && newVersion >= 3) {
        await _migrateV2ToV3(txn);
      }
      if (oldVersion < 4 && newVersion >= 4) {
        await _migrateV3ToV4(txn);
      }
      if (oldVersion < 5 && newVersion >= 5) {
        await _migrateV4ToV5(txn);
      }
    });
  }

  static Future<void> _migrateV2ToV3(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(pages)');
    final hasShapes = cols.any((c) => c['name'] == 'shapes_json');
    if (!hasShapes) {
      await db.execute(
        "ALTER TABLE pages ADD COLUMN shapes_json TEXT NOT NULL DEFAULT '[]'",
      );
    }
  }

  static Future<void> _migrateV3ToV4(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(pages)');
    final hasTextBoxes = cols.any((c) => c['name'] == 'text_boxes_json');
    if (!hasTextBoxes) {
      await db.execute(
        "ALTER TABLE pages ADD COLUMN text_boxes_json TEXT NOT NULL DEFAULT '[]'",
      );
    }
  }

  static Future<void> _migrateV4ToV5(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(pages)');
    if (!cols.any((c) => c['name'] == 'line_height')) {
      await db.execute(
        'ALTER TABLE pages ADD COLUMN line_height REAL NOT NULL DEFAULT 32',
      );
    }
    if (!cols.any((c) => c['name'] == 'first_line_y')) {
      await db.execute(
        'ALTER TABLE pages ADD COLUMN first_line_y REAL NOT NULL DEFAULT 64',
      );
    }
  }

  static Future<void> _createSchemaV1(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS folders (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        owner_uid TEXT NOT NULL,
        parent_id TEXT,
        color_value INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS notebooks (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        owner_uid TEXT NOT NULL,
        folder_id TEXT,
        cover_id TEXT NOT NULL,
        cover_color_value INTEGER NOT NULL,
        custom_cover_path TEXT,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        is_quick_note INTEGER NOT NULL DEFAULT 0,
        is_pdf_document INTEGER NOT NULL DEFAULT 0,
        source_pdf_path TEXT,
        tags_json TEXT NOT NULL DEFAULT '[]',
        page_size TEXT NOT NULL DEFAULT 'a4',
        orientation TEXT NOT NULL DEFAULT 'portrait',
        default_paper_type TEXT NOT NULL DEFAULT 'ruled',
        default_paper_color INTEGER NOT NULL,
        default_template_id TEXT,
        page_count INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        checksum TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS pages (
        id TEXT PRIMARY KEY,
        notebook_id TEXT NOT NULL,
        owner_uid TEXT NOT NULL,
        page_index INTEGER NOT NULL,
        paper_type TEXT NOT NULL,
        paper_color INTEGER NOT NULL,
        template_id TEXT,
        custom_background_path TEXT,
        pdf_page_index INTEGER,
        rotation_degrees INTEGER NOT NULL DEFAULT 0,
        width REAL NOT NULL DEFAULT 794,
        height REAL NOT NULL DEFAULT 1123,
        strokes_json TEXT NOT NULL DEFAULT '[]',
        elements_json TEXT NOT NULL DEFAULT '[]',
        recognized_text TEXT NOT NULL DEFAULT '',
        is_bookmarked INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        checksum TEXT NOT NULL DEFAULT '',
        FOREIGN KEY (notebook_id) REFERENCES notebooks(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS templates (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        description TEXT NOT NULL,
        paper_type TEXT NOT NULL,
        paper_color INTEGER NOT NULL,
        accent_color INTEGER NOT NULL,
        orientation TEXT NOT NULL,
        is_custom INTEGER NOT NULL DEFAULT 1,
        custom_pdf_path TEXT,
        owner_uid TEXT NOT NULL,
        sections_json TEXT NOT NULL DEFAULT '[]'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS planner_entries (
        id TEXT PRIMARY KEY,
        owner_uid TEXT NOT NULL,
        kind TEXT NOT NULL,
        date_key TEXT NOT NULL,
        title TEXT NOT NULL,
        data_json TEXT NOT NULL DEFAULT '{}',
        strokes_json TEXT NOT NULL DEFAULT '[]',
        updated_at TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        checksum TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS whiteboards (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        owner_uid TEXT NOT NULL,
        background_type TEXT NOT NULL DEFAULT 'dotGrid',
        background_color INTEGER NOT NULL,
        strokes_json TEXT NOT NULL DEFAULT '[]',
        elements_json TEXT NOT NULL DEFAULT '[]',
        is_favorite INTEGER NOT NULL DEFAULT 0,
        tags_json TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'pending',
        checksum TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS audio_recordings (
        id TEXT PRIMARY KEY,
        notebook_id TEXT NOT NULL,
        page_id TEXT NOT NULL,
        owner_uid TEXT NOT NULL,
        title TEXT NOT NULL,
        file_path TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        markers_json TEXT NOT NULL DEFAULT '[]',
        sync_status TEXT NOT NULL DEFAULT 'pending'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_conflicts (
        id TEXT PRIMARY KEY,
        owner_uid TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        title TEXT NOT NULL,
        local_json TEXT NOT NULL,
        remote_json TEXT NOT NULL,
        local_updated_at TEXT NOT NULL,
        remote_updated_at TEXT NOT NULL,
        detected_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS backup_history (
        id TEXT PRIMARY KEY,
        owner_uid TEXT NOT NULL,
        file_path TEXT NOT NULL,
        cloud_path TEXT,
        created_at TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        notebook_count INTEGER NOT NULL,
        sha256_checksum TEXT NOT NULL,
        is_verified INTEGER NOT NULL DEFAULT 1
      )
    ''');
  }

  /// V2 migration adds notebook version history snapshots, search indices, and
  /// PDF extracted-text caching without altering any existing user records.
  static Future<void> _migrateV1ToV2(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS notebook_versions (
        id TEXT PRIMARY KEY,
        notebook_id TEXT NOT NULL,
        owner_uid TEXT NOT NULL,
        version INTEGER NOT NULL,
        snapshot_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        reason TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS pdf_text_cache (
        notebook_id TEXT NOT NULL,
        page_index INTEGER NOT NULL,
        owner_uid TEXT NOT NULL,
        extracted_text TEXT NOT NULL,
        PRIMARY KEY (notebook_id, page_index)
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notebooks_owner ON notebooks(owner_uid, deleted_at, updated_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pages_notebook ON pages(notebook_id, page_index)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_planners_owner_date ON planner_entries(owner_uid, kind, date_key)',
    );
  }

  // -------------------- FOLDERS --------------------

  Future<List<FolderModel>> getFolders(
    String ownerUid, {
    bool includeDeleted = false,
  }) async {
    final db = await database;
    final rows = await db.query(
      'folders',
      where: includeDeleted
          ? 'owner_uid = ?'
          : 'owner_uid = ? AND deleted_at IS NULL',
      whereArgs: [ownerUid],
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(FolderModel.fromDbMap).toList();
  }

  Future<void> upsertFolder(FolderModel folder) async {
    final db = await database;
    await db.insert(
      'folders',
      folder.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> softDeleteFolder(String id, String ownerUid) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      'folders',
      {'deleted_at': now, 'updated_at': now, 'sync_status': 'pending'},
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
    );
  }

  // -------------------- NOTEBOOKS --------------------

  Future<List<NotebookModel>> getNotebooks(
    String ownerUid, {
    bool includeDeleted = false,
    bool deletedOnly = false,
  }) async {
    final db = await database;
    String where = 'owner_uid = ?';
    if (deletedOnly) {
      where += ' AND deleted_at IS NOT NULL';
    } else if (!includeDeleted) {
      where += ' AND deleted_at IS NULL';
    }
    final rows = await db.query(
      'notebooks',
      where: where,
      whereArgs: [ownerUid],
      orderBy: 'updated_at DESC',
    );
    return rows.map(NotebookModel.fromDbMap).toList();
  }

  Future<NotebookModel?> getNotebookById(String id, String ownerUid) async {
    final db = await database;
    final rows = await db.query(
      'notebooks',
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return NotebookModel.fromDbMap(rows.first);
  }

  Future<void> upsertNotebook(NotebookModel notebook) async {
    final db = await database;
    final withChecksum = notebook.copyWith(
      checksum: notebook.computeContentChecksum(),
    );
    final map = withChecksum.toDbMap();
    // Use UPDATE-then-INSERT instead of ConflictAlgorithm.replace because
    // SQLite REPLACE deletes the parent row first, which triggers ON DELETE CASCADE
    // on child `pages` rows.
    final updated = await db.update(
      'notebooks',
      map,
      where: 'id = ?',
      whereArgs: [notebook.id],
    );
    if (updated == 0) {
      await db.insert('notebooks', map);
    }
  }

  Future<void> softDeleteNotebook(String id, String ownerUid) async {
    final existing = await getNotebookById(id, ownerUid);
    if (existing == null) return;
    final now = DateTime.now();
    final updated = existing.copyWith(
      deletedAt: now,
      updatedAt: now,
      version: existing.version + 1,
      syncStatus: SyncStatus.pending,
    );
    await upsertNotebook(updated);
  }

  Future<void> restoreNotebook(String id, String ownerUid) async {
    final existing = await getNotebookById(id, ownerUid);
    if (existing == null) return;
    final now = DateTime.now();
    final updated = existing.copyWith(
      clearDeletedAt: true,
      updatedAt: now,
      version: existing.version + 1,
      syncStatus: SyncStatus.pending,
    );
    await upsertNotebook(updated);
  }

  Future<void> permanentlyDeleteNotebook(String id, String ownerUid) async {
    final db = await database;
    await db.delete(
      'notebooks',
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
    );
  }

  // -------------------- PAGES --------------------

  Future<List<PageModel>> getPagesForNotebook(
    String notebookId,
    String ownerUid,
  ) async {
    final db = await database;
    final rows = await db.query(
      'pages',
      where: 'notebook_id = ? AND owner_uid = ?',
      whereArgs: [notebookId, ownerUid],
      orderBy: 'page_index ASC',
    );
    return rows.map(PageModel.fromDbMap).toList();
  }

  Future<void> upsertPage(PageModel page) async {
    final db = await database;
    final withChecksum = page.copyWith(
      checksum: page.computeContentChecksum(),
    );
    await db.insert(
      'pages',
      withChecksum.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deletePage(String pageId, String ownerUid) async {
    final db = await database;
    await db.delete(
      'pages',
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [pageId, ownerUid],
    );
  }

  // -------------------- VERSION HISTORY --------------------

  Future<void> saveNotebookVersionSnapshot(
    NotebookModel notebook,
    List<PageModel> pages, {
    String reason = 'Manual Snapshot',
  }) async {
    final db = await database;
    final payload = jsonEncode({
      'notebook': notebook.toDbMap(),
      'pages': pages.map((e) => e.toDbMap()).toList(),
    });
    final snap = NotebookVersionSnapshot(
      id: _uuid.v4(),
      notebookId: notebook.id,
      ownerUid: notebook.ownerUid,
      version: notebook.version,
      snapshotJson: payload,
      createdAt: DateTime.now(),
      reason: reason,
    );
    await db.insert(
      'notebook_versions',
      snap.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    // Retain up to 25 snapshots per notebook to keep storage healthy.
    final rows = await db.query(
      'notebook_versions',
      columns: ['id'],
      where: 'notebook_id = ? AND owner_uid = ?',
      whereArgs: [notebook.id, notebook.ownerUid],
      orderBy: 'created_at DESC',
    );
    if (rows.length > 25) {
      final toRemove = rows.sublist(25).map((r) => r['id'] as String).toList();
      for (final oldId in toRemove) {
        await db.delete('notebook_versions', where: 'id = ?', whereArgs: [oldId]);
      }
    }
  }

  Future<List<NotebookVersionSnapshot>> getNotebookVersions(
    String notebookId,
    String ownerUid,
  ) async {
    final db = await database;
    final rows = await db.query(
      'notebook_versions',
      where: 'notebook_id = ? AND owner_uid = ?',
      whereArgs: [notebookId, ownerUid],
      orderBy: 'created_at DESC',
    );
    return rows.map(NotebookVersionSnapshot.fromDbMap).toList();
  }

  // -------------------- CUSTOM TEMPLATES --------------------

  Future<List<TemplateModel>> getCustomTemplates(String ownerUid) async {
    final db = await database;
    final rows = await db.query(
      'templates',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(TemplateModel.fromDbMap).toList();
  }

  Future<void> upsertTemplate(TemplateModel template) async {
    final db = await database;
    await db.insert(
      'templates',
      template.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTemplate(String id, String ownerUid) async {
    final db = await database;
    await db.delete(
      'templates',
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
    );
  }

  // -------------------- PLANNERS --------------------

  Future<PlannerEntryModel?> getPlannerEntry(
    String ownerUid,
    PlannerKind kind,
    String dateKey,
  ) async {
    final db = await database;
    final rows = await db.query(
      'planner_entries',
      where: 'owner_uid = ? AND kind = ? AND date_key = ?',
      whereArgs: [ownerUid, kind.name, dateKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return PlannerEntryModel.fromDbMap(rows.first);
  }

  Future<List<PlannerEntryModel>> getAllPlannerEntries(String ownerUid) async {
    final db = await database;
    final rows = await db.query(
      'planner_entries',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'updated_at DESC',
    );
    return rows.map(PlannerEntryModel.fromDbMap).toList();
  }

  Future<void> upsertPlannerEntry(PlannerEntryModel entry) async {
    final db = await database;
    final withChecksum = entry.copyWith(
      checksum: entry.computeContentChecksum(),
    );
    await db.insert(
      'planner_entries',
      withChecksum.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // -------------------- WHITEBOARDS --------------------

  Future<List<WhiteboardModel>> getWhiteboards(
    String ownerUid, {
    bool includeDeleted = false,
  }) async {
    final db = await database;
    final rows = await db.query(
      'whiteboards',
      where: includeDeleted
          ? 'owner_uid = ?'
          : 'owner_uid = ? AND deleted_at IS NULL',
      whereArgs: [ownerUid],
      orderBy: 'updated_at DESC',
    );
    return rows.map(WhiteboardModel.fromDbMap).toList();
  }

  Future<void> upsertWhiteboard(WhiteboardModel board) async {
    final db = await database;
    final withChecksum = board.copyWith(
      checksum: board.computeContentChecksum(),
    );
    await db.insert(
      'whiteboards',
      withChecksum.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> softDeleteWhiteboard(String id, String ownerUid) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      'whiteboards',
      {'deleted_at': now, 'updated_at': now, 'sync_status': 'pending'},
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
    );
  }

  // -------------------- AUDIO RECORDINGS --------------------

  Future<List<AudioRecordingModel>> getAudioForPage(
    String pageId,
    String ownerUid,
  ) async {
    final db = await database;
    final rows = await db.query(
      'audio_recordings',
      where: 'page_id = ? AND owner_uid = ?',
      whereArgs: [pageId, ownerUid],
      orderBy: 'created_at DESC',
    );
    return rows.map(AudioRecordingModel.fromDbMap).toList();
  }

  Future<List<AudioRecordingModel>> getAllAudio(String ownerUid) async {
    final db = await database;
    final rows = await db.query(
      'audio_recordings',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'created_at DESC',
    );
    return rows.map(AudioRecordingModel.fromDbMap).toList();
  }

  Future<void> upsertAudioRecording(AudioRecordingModel rec) async {
    final db = await database;
    await db.insert(
      'audio_recordings',
      rec.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteAudioRecording(String id, String ownerUid) async {
    final db = await database;
    await db.delete(
      'audio_recordings',
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
    );
  }

  // -------------------- PDF TEXT CACHE --------------------

  Future<void> savePdfPageText(
    String notebookId,
    int pageIndex,
    String ownerUid,
    String text,
  ) async {
    final db = await database;
    await db.insert(
      'pdf_text_cache',
      {
        'notebook_id': notebookId,
        'page_index': pageIndex,
        'owner_uid': ownerUid,
        'extracted_text': text,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<int, String>> getPdfTextForNotebook(
    String notebookId,
    String ownerUid,
  ) async {
    final db = await database;
    final rows = await db.query(
      'pdf_text_cache',
      where: 'notebook_id = ? AND owner_uid = ?',
      whereArgs: [notebookId, ownerUid],
    );
    return {
      for (final r in rows) r['page_index'] as int: r['extracted_text'] as String,
    };
  }

  // -------------------- CONFLICTS & BACKUPS --------------------

  Future<List<SyncConflictModel>> getSyncConflicts(String ownerUid) async {
    final db = await database;
    final rows = await db.query(
      'sync_conflicts',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'detected_at DESC',
    );
    return rows.map(SyncConflictModel.fromDbMap).toList();
  }

  Future<void> upsertSyncConflict(SyncConflictModel conflict) async {
    final db = await database;
    await db.insert(
      'sync_conflicts',
      conflict.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSyncConflict(String id, String ownerUid) async {
    final db = await database;
    await db.delete(
      'sync_conflicts',
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
    );
  }

  Future<List<BackupRecordModel>> getBackupHistory(String ownerUid) async {
    final db = await database;
    final rows = await db.query(
      'backup_history',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'created_at DESC',
    );
    return rows.map(BackupRecordModel.fromDbMap).toList();
  }

  Future<void> upsertBackupRecord(BackupRecordModel record) async {
    final db = await database;
    await db.insert(
      'backup_history',
      record.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // -------------------- SEARCH --------------------

  Future<List<Map<String, dynamic>>> searchContent(
    String ownerUid,
    String query,
  ) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    final like = '%$q%';
    final db = await database;
    final results = <Map<String, dynamic>>[];

    final nbs = await db.query(
      'notebooks',
      where:
          'owner_uid = ? AND deleted_at IS NULL AND (title LIKE ? OR tags_json LIKE ?)',
      whereArgs: [ownerUid, like, like],
      orderBy: 'updated_at DESC',
    );
    for (final row in nbs) {
      results.add({
        'kind': 'notebook',
        'id': row['id'],
        'title': row['title'],
        'subtitle': (row['is_pdf_document'] as int? ?? 0) == 1
            ? 'PDF Document'
            : 'Notebook',
      });
    }

    final pages = await db.rawQuery('''
      SELECT p.id, p.notebook_id, p.page_index, p.recognized_text, p.elements_json, n.title AS notebook_title
      FROM pages p
      INNER JOIN notebooks n ON n.id = p.notebook_id
      WHERE p.owner_uid = ? AND n.deleted_at IS NULL
        AND (p.recognized_text LIKE ? OR p.elements_json LIKE ?)
      LIMIT 40
    ''', [ownerUid, like, like]);

    for (final row in pages) {
      results.add({
        'kind': 'page',
        'id': row['notebook_id'],
        'pageIndex': row['page_index'],
        'title': '${row['notebook_title']} — Page ${(row['page_index'] as int) + 1}',
        'subtitle': 'Matched handwriting or typed note',
      });
    }

    final pdfMatches = await db.rawQuery('''
      SELECT c.notebook_id, c.page_index, n.title AS notebook_title
      FROM pdf_text_cache c
      INNER JOIN notebooks n ON n.id = c.notebook_id
      WHERE c.owner_uid = ? AND n.deleted_at IS NULL AND c.extracted_text LIKE ?
      LIMIT 40
    ''', [ownerUid, like]);

    for (final row in pdfMatches) {
      results.add({
        'kind': 'pdf_page',
        'id': row['notebook_id'],
        'pageIndex': row['page_index'],
        'title': '${row['notebook_title']} — PDF Page ${(row['page_index'] as int) + 1}',
        'subtitle': 'Matched PDF text',
      });
    }

    final boards = await db.query(
      'whiteboards',
      where:
          'owner_uid = ? AND deleted_at IS NULL AND (title LIKE ? OR elements_json LIKE ?)',
      whereArgs: [ownerUid, like, like],
    );
    for (final row in boards) {
      results.add({
        'kind': 'whiteboard',
        'id': row['id'],
        'title': row['title'],
        'subtitle': 'Infinite Whiteboard',
      });
    }

    return results;
  }

  // -------------------- ACCOUNT MERGE & ISOLATION --------------------

  /// Merges offline ('local') records into a newly signed-in account ONLY when
  /// the user explicitly requests merging their local library into their cloud
  /// account. Never touches records belonging to any other Google account.
  Future<int> mergeLocalDataToAccount(String targetUid) async {
    if (targetUid == localOwnerUid || targetUid.isEmpty) return 0;
    final db = await database;
    int movedCount = 0;
    await db.transaction((txn) async {
      const tables = [
        'folders',
        'notebooks',
        'pages',
        'templates',
        'planner_entries',
        'whiteboards',
        'audio_recordings',
        'notebook_versions',
        'pdf_text_cache',
      ];
      for (final table in tables) {
        final hasSyncCol = const [
          'folders',
          'notebooks',
          'planner_entries',
          'whiteboards',
          'audio_recordings',
        ].contains(table);
        final updated = await txn.update(
          table,
          hasSyncCol
              ? {'owner_uid': targetUid, 'sync_status': 'pending'}
              : {'owner_uid': targetUid},
          where: 'owner_uid = ?',
          whereArgs: [localOwnerUid],
        );
        if (table == 'notebooks') movedCount += updated;
      }
    });
    return movedCount;
  }

  /// Counts local offline notebooks available for optional merge on Google login.
  Future<int> countLocalOfflineNotebooks() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM notebooks WHERE owner_uid = ? AND deleted_at IS NULL',
      [localOwnerUid],
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }

  /// Deletes all local records for a specific account (used on explicit account
  /// deletion confirmation; never called on routine sign-out).
  Future<void> deleteAllDataForAccount(String ownerUid) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final table in const [
        'pages',
        'notebooks',
        'folders',
        'templates',
        'planner_entries',
        'whiteboards',
        'audio_recordings',
        'sync_conflicts',
        'backup_history',
        'notebook_versions',
        'pdf_text_cache',
      ]) {
        await txn.delete(table, where: 'owner_uid = ?', whereArgs: [ownerUid]);
      }
    });
  }
}
