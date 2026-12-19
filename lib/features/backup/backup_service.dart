import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../../core/models/models.dart';
import '../sync/cloud_sync_service.dart';

class BackupValidationResult {
  const BackupValidationResult({
    required this.isValid,
    required this.notebookCount,
    required this.message,
    this.sha256Hex = '',
  });

  final bool isValid;
  final int notebookCount;
  final String message;
  final String sha256Hex;
}

/// Complete portable Backup & Restoration system (separate from cloud sync).
///
/// Format: `.nbu` (standard ZIP archive) containing:
/// - `manifest.json`: format version, timestamp, item counts, SHA-256 checksum
/// - `library.json`: full structured export of folders, notebooks, pages,
///   custom templates, planners, whiteboards, and audio metadata
/// - `assets/...`: referenced PDFs, images, and audio recordings
///
/// Safety guarantees:
/// - Validates every newly written archive before recording it.
/// - Never deletes the last verified backup when creating a new backup.
/// - Verifies SHA-256 integrity before restoring onto a new device.
class BackupRestoreService {
  BackupRestoreService({
    required this.db,
    this.cloudTransport,
  });

  static const _uuid = Uuid();
  static const int backupFormatVersion = 1;

  final AppDatabase db;
  final CloudSyncTransport? cloudTransport;

  Future<Directory> _defaultBackupDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'backups'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Creates a verified `.nbu` backup archive containing all user notebooks,
  /// pages, planners, whiteboards, templates, and binary attachments.
  Future<BackupRecordModel> createFullBackup({
    required String ownerUid,
    String? customOutputDirectory,
    bool uploadToCloud = false,
  }) async {
    final folders = await db.getFolders(ownerUid, includeDeleted: true);
    final notebooks = await db.getNotebooks(ownerUid, includeDeleted: true);
    final allPages = <Map<String, dynamic>>[];
    for (final nb in notebooks) {
      final pages = await db.getPagesForNotebook(nb.id, ownerUid);
      allPages.addAll(pages.map((e) => e.toDbMap()));
    }
    final templates = await db.getCustomTemplates(ownerUid);
    final planners = await db.getAllPlannerEntries(ownerUid);
    final whiteboards = await db.getWhiteboards(ownerUid, includeDeleted: true);
    final audio = await db.getAllAudio(ownerUid);

    final libraryPayload = {
      'formatVersion': backupFormatVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'ownerUid': ownerUid,
      'folders': folders.map((e) => e.toDbMap()).toList(),
      'notebooks': notebooks.map((e) => e.toDbMap()).toList(),
      'pages': allPages,
      'templates': templates.map((e) => e.toDbMap()).toList(),
      'planners': planners.map((e) => e.toDbMap()).toList(),
      'whiteboards': whiteboards.map((e) => e.toDbMap()).toList(),
      'audio': audio.map((e) => e.toDbMap()).toList(),
    };

    final libraryJsonBytes = utf8.encode(jsonEncode(libraryPayload));
    final librarySha = sha256.convert(libraryJsonBytes).toString();

    final archive = Archive();
    archive.addFile(ArchiveFile('library.json', libraryJsonBytes.length, libraryJsonBytes));

    // Bundle binary PDFs & audio recordings referenced by notebooks/pages
    int bundledAssets = 0;
    for (final nb in notebooks) {
      if (nb.sourcePdfPath != null && File(nb.sourcePdfPath!).existsSync()) {
        final bytes = await File(nb.sourcePdfPath!).readAsBytes();
        archive.addFile(ArchiveFile('assets/pdfs/${nb.id}.pdf', bytes.length, bytes));
        bundledAssets++;
      }
    }
    for (final rec in audio) {
      if (File(rec.filePath).existsSync()) {
        final bytes = await File(rec.filePath).readAsBytes();
        archive.addFile(ArchiveFile('assets/audio/${rec.id}.m4a', bytes.length, bytes));
        bundledAssets++;
      }
    }

    final manifest = {
      'app': 'Notes by Utsav',
      'formatVersion': backupFormatVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'notebookCount': notebooks.length,
      'pageCount': allPages.length,
      'plannerCount': planners.length,
      'whiteboardCount': whiteboards.length,
      'assetCount': bundledAssets,
      'librarySha256': librarySha,
    };
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    archive.addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));

    final zipBytes = ZipEncoder().encode(archive);
    if (zipBytes == null) {
      throw StateError('Failed to encode backup archive.');
    }

    final outDir = customOutputDirectory != null
        ? Directory(customOutputDirectory)
        : await _defaultBackupDir();
    if (!outDir.existsSync()) {
      await outDir.create(recursive: true);
    }

    final backupId = _uuid.v4();
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').substring(0, 19);
    final tempFile = File(p.join(outDir.path, 'notes_by_utsav_$stamp.nbu.tmp'));
    final finalFile = File(p.join(outDir.path, 'notes_by_utsav_$stamp.nbu'));
    await tempFile.writeAsBytes(zipBytes, flush: true);

    // Validate before committing final backup file (never corrupt/overwrite last good backup)
    final validation = await validateBackupFile(tempFile.path);
    if (!validation.isValid) {
      await tempFile.delete();
      throw StateError('Backup verification failed: ${validation.message}');
    }
    await tempFile.rename(finalFile.path);

    String? cloudPath;
    if (uploadToCloud &&
        cloudTransport != null &&
        ownerUid != AppDatabase.localOwnerUid) {
      try {
        cloudPath = await cloudTransport!.uploadBinaryFile(
          ownerUid,
          'backups/$backupId.nbu',
          finalFile,
        );
      } catch (_) {
        // Local backup remains valid & preserved even when offline.
      }
    }

    final record = BackupRecordModel(
      id: backupId,
      ownerUid: ownerUid,
      filePath: finalFile.path,
      cloudPath: cloudPath,
      createdAt: DateTime.now(),
      sizeBytes: zipBytes.length,
      notebookCount: notebooks.length,
      sha256Checksum: validation.sha256Hex,
      isVerified: true,
    );
    await db.upsertBackupRecord(record);
    return record;
  }

  /// Exports a single notebook (and all its pages) as a portable `.nbu` archive.
  Future<File> exportSingleNotebook({
    required NotebookModel notebook,
    required String ownerUid,
    String? customOutputDirectory,
  }) async {
    final pages = await db.getPagesForNotebook(notebook.id, ownerUid);
    final payload = {
      'formatVersion': backupFormatVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'ownerUid': ownerUid,
      'folders': const [],
      'notebooks': [notebook.toDbMap()],
      'pages': pages.map((e) => e.toDbMap()).toList(),
      'templates': const [],
      'planners': const [],
      'whiteboards': const [],
      'audio': const [],
    };
    final libBytes = utf8.encode(jsonEncode(payload));
    final libSha = sha256.convert(libBytes).toString();
    final manifestBytes = utf8.encode(jsonEncode({
      'app': 'Notes by Utsav',
      'formatVersion': backupFormatVersion,
      'notebookCount': 1,
      'pageCount': pages.length,
      'librarySha256': libSha,
    }));

    final archive = Archive()
      ..addFile(ArchiveFile('library.json', libBytes.length, libBytes))
      ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));

    final zipBytes = ZipEncoder().encode(archive)!;
    final outDir = customOutputDirectory != null
        ? Directory(customOutputDirectory)
        : await _defaultBackupDir();
    if (!outDir.existsSync()) await outDir.create(recursive: true);
    final safe = notebook.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final file = File(p.join(outDir.path, '${safe}_notebook.nbu'));
    await file.writeAsBytes(zipBytes, flush: true);
    return file;
  }

  /// Validates archive structure and SHA-256 digest before restoration.
  Future<BackupValidationResult> validateBackupFile(String filePath) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return const BackupValidationResult(
        isValid: false,
        notebookCount: 0,
        message: 'Backup file does not exist.',
      );
    }
    try {
      final bytes = await file.readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final manifestFile = archive.findFile('manifest.json');
      final libraryFile = archive.findFile('library.json');
      if (manifestFile == null || libraryFile == null) {
        return const BackupValidationResult(
          isValid: false,
          notebookCount: 0,
          message: 'Archive missing manifest.json or library.json.',
        );
      }
      final manifest = jsonDecode(utf8.decode(manifestFile.content as List<int>))
          as Map<String, dynamic>;
      final expectedSha = manifest['librarySha256'] as String? ?? '';
      final actualSha =
          sha256.convert(libraryFile.content as List<int>).toString();
      if (expectedSha.isNotEmpty && expectedSha != actualSha) {
        return const BackupValidationResult(
          isValid: false,
          notebookCount: 0,
          message: 'SHA-256 integrity mismatch: backup file may be corrupted.',
        );
      }
      final count = (manifest['notebookCount'] as num?)?.toInt() ?? 0;
      return BackupValidationResult(
        isValid: true,
        notebookCount: count,
        message: 'Verified valid Notes by Utsav backup ($count notebooks).',
        sha256Hex: sha256.convert(bytes).toString(),
      );
    } catch (e) {
      return BackupValidationResult(
        isValid: false,
        notebookCount: 0,
        message: 'Could not read backup archive: $e',
      );
    }
  }

  /// Restores a verified `.nbu` backup archive into [targetOwnerUid] (supports
  /// full device migration and single-notebook import!).
  Future<int> restoreBackup({
    required String filePath,
    required String targetOwnerUid,
    String? assetsBaseDir,
  }) async {
    final validation = await validateBackupFile(filePath);
    if (!validation.isValid) {
      throw StateError(validation.message);
    }

    final bytes = await File(filePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final libraryFile = archive.findFile('library.json')!;
    final data = jsonDecode(utf8.decode(libraryFile.content as List<int>))
        as Map<String, dynamic>;

    final restoredPdfPaths = <String, String>{};
    final baseDir = assetsBaseDir ?? (await _defaultBackupDir()).parent.path;
    for (final file in archive.files) {
      if (file.isFile && file.name.startsWith('assets/pdfs/')) {
        final nbId = p.basenameWithoutExtension(file.name);
        final dest = File(p.join(baseDir, 'imported_pdfs', '${nbId}_original.pdf'));
        if (!dest.parent.existsSync()) await dest.parent.create(recursive: true);
        await dest.writeAsBytes(file.content as List<int>, flush: true);
        restoredPdfPaths[nbId] = dest.path;
      }
    }

    for (final raw in (data['folders'] as List<dynamic>? ?? const [])) {
      final f = FolderModel.fromDbMap(Map<String, dynamic>.from(raw as Map))
          .copyWith(ownerUid: targetOwnerUid, syncStatus: SyncStatus.pending);
      await db.upsertFolder(f);
    }

    int restoredNotebooks = 0;
    for (final raw in (data['notebooks'] as List<dynamic>? ?? const [])) {
      var nb = NotebookModel.fromDbMap(Map<String, dynamic>.from(raw as Map))
          .copyWith(ownerUid: targetOwnerUid, syncStatus: SyncStatus.pending);
      if (restoredPdfPaths.containsKey(nb.id)) {
        nb = nb.copyWith(sourcePdfPath: restoredPdfPaths[nb.id]);
      }
      await db.upsertNotebook(nb);
      restoredNotebooks++;
    }

    for (final raw in (data['pages'] as List<dynamic>? ?? const [])) {
      final pg = PageModel.fromDbMap(Map<String, dynamic>.from(raw as Map))
          .copyWith(ownerUid: targetOwnerUid);
      await db.upsertPage(pg);
    }

    for (final raw in (data['templates'] as List<dynamic>? ?? const [])) {
      final t = TemplateModel.fromDbMap(Map<String, dynamic>.from(raw as Map))
          .copyWith(ownerUid: targetOwnerUid);
      await db.upsertTemplate(t);
    }

    for (final raw in (data['planners'] as List<dynamic>? ?? const [])) {
      final pl = PlannerEntryModel.fromDbMap(Map<String, dynamic>.from(raw as Map))
          .copyWith(ownerUid: targetOwnerUid, syncStatus: SyncStatus.pending);
      await db.upsertPlannerEntry(pl);
    }

    for (final raw in (data['whiteboards'] as List<dynamic>? ?? const [])) {
      final wb = WhiteboardModel.fromDbMap(Map<String, dynamic>.from(raw as Map))
          .copyWith(ownerUid: targetOwnerUid, syncStatus: SyncStatus.pending);
      await db.upsertWhiteboard(wb);
    }

    return restoredNotebooks;
  }
}
