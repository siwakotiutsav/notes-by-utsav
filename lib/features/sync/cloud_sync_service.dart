import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../../core/models/models.dart';
import '../../firebase_options.dart';

class SyncSummary {
  const SyncSummary({
    required this.uploaded,
    required this.downloaded,
    required this.conflictsDetected,
    required this.succeeded,
    required this.message,
  });

  final int uploaded;
  final int downloaded;
  final int conflictsDetected;
  final bool succeeded;
  final String message;
}

/// Abstract remote cloud transport implemented by [FirestoreCloudSyncTransport]
/// for production and by an in-memory twin for automated multi-device tests.
abstract class CloudSyncTransport {
  Future<List<Map<String, dynamic>>> fetchCollection(
      String uid, String collection);
  Future<void> putDocument(
      String uid, String collection, String docId, Map<String, dynamic> data);
  Future<String?> uploadBinaryFile(
      String uid, String remoteRelativePath, File localFile);
  Future<File?> downloadBinaryFile(
      String uid, String remoteRelativePath, String destinationPath);
  Future<void> deleteUserCloudData(String uid);
}

class FirestoreCloudSyncTransport implements CloudSyncTransport {
  FirebaseFirestore get _fs => FirebaseFirestore.instance;
  FirebaseStorage get _storage => FirebaseStorage.instance;

  CollectionReference<Map<String, dynamic>> _col(String uid, String name) {
    return _fs.collection('users').doc(uid).collection(name);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchCollection(
    String uid,
    String collection,
  ) async {
    final snap = await _col(uid, collection).get();
    return snap.docs.map((d) => {...d.data(), 'id': d.id}).toList();
  }

  @override
  Future<void> putDocument(
    String uid,
    String collection,
    String docId,
    Map<String, dynamic> data,
  ) async {
    await _col(uid, collection).doc(docId).set(data, SetOptions(merge: true));
  }

  @override
  Future<String?> uploadBinaryFile(
    String uid,
    String remoteRelativePath,
    File localFile,
  ) async {
    if (!localFile.existsSync()) return null;
    final ref = _storage.ref('users/$uid/$remoteRelativePath');
    await ref.putFile(localFile);
    return ref.fullPath;
  }

  @override
  Future<File?> downloadBinaryFile(
    String uid,
    String remoteRelativePath,
    String destinationPath,
  ) async {
    final ref = _storage.ref('users/$uid/$remoteRelativePath');
    final tempPath = '$destinationPath.part';
    final tempFile = File(tempPath);
    if (!tempFile.parent.existsSync()) {
      await tempFile.parent.create(recursive: true);
    }
    await ref.writeToFile(tempFile);
    // Atomic rename prevents incomplete downloads from corrupting local assets.
    return tempFile.rename(destinationPath);
  }

  @override
  Future<void> deleteUserCloudData(String uid) async {
    for (final colName in const [
      'folders',
      'notebooks',
      'pages',
      'templates',
      'planners',
      'whiteboards',
      'audio',
      'sync_meta',
    ]) {
      final docs = await _col(uid, colName).get();
      for (final d in docs.docs) {
        await d.reference.delete();
      }
    }
  }
}

/// Local-first cross-device cloud synchronization engine.
///
/// Guarantees:
/// - Never uploads without explicit user consent and Google authentication.
/// - Detects concurrent edits across devices via version + checksum comparison.
/// - Never silently overwrites conflicting notebooks; records both revisions
///   in `sync_conflicts` for safe user resolution.
/// - Supports offline editing, automatic retry on reconnect, and binary asset sync.
class CloudSyncController extends ChangeNotifier {
  CloudSyncController({
    required this.db,
    CloudSyncTransport? transport,
  }) : _transport = transport ?? FirestoreCloudSyncTransport();

  static const _uuid = Uuid();
  final AppDatabase db;
  final CloudSyncTransport _transport;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  bool isSyncing = false;
  bool isOnline = true;
  double progress = 0.0;
  int pendingUploadCount = 0;
  DateTime? lastSuccessfulSync;
  String statusMessage = 'Local-first ready';
  int _retryAttempt = 0;

  void startConnectivityMonitoring({
    required String Function() activeUidProvider,
    required bool Function() autoSyncAllowedProvider,
  }) {
    _connSub?.cancel();
    _connSub = Connectivity().onConnectivityChanged.listen((results) async {
      final connected = results.any((r) => r != ConnectivityResult.none);
      isOnline = connected;
      notifyListeners();
      if (connected && autoSyncAllowedProvider()) {
        final uid = activeUidProvider();
        if (uid != AppDatabase.localOwnerUid) {
          await syncNow(ownerUid: uid, consentGranted: true);
        }
      }
    });
  }

  Future<void> refreshPendingCount(String ownerUid) async {
    final nbs = await db.getNotebooks(ownerUid, includeDeleted: true);
    final boards = await db.getWhiteboards(ownerUid, includeDeleted: true);
    final planners = await db.getAllPlannerEntries(ownerUid);
    pendingUploadCount =
        nbs.where((e) => e.syncStatus == SyncStatus.pending).length +
            boards.where((e) => e.syncStatus == SyncStatus.pending).length +
            planners.where((e) => e.syncStatus == SyncStatus.pending).length;
    notifyListeners();
  }

  /// Performs a full two-way sync cycle with checksum validation and conflict detection.
  Future<SyncSummary> syncNow({
    required String ownerUid,
    required bool consentGranted,
    bool bypassFirebaseCheck = false,
  }) async {
    if (ownerUid == AppDatabase.localOwnerUid) {
      return const SyncSummary(
        uploaded: 0,
        downloaded: 0,
        conflictsDetected: 0,
        succeeded: false,
        message: 'Sign in with Google to enable cross-device cloud sync.',
      );
    }
    if (!consentGranted) {
      return const SyncSummary(
        uploaded: 0,
        downloaded: 0,
        conflictsDetected: 0,
        succeeded: false,
        message: 'Cloud upload paused until you grant cloud sync consent.',
      );
    }
    if (!bypassFirebaseCheck && !FirebaseBootstrap.isConfigured) {
      statusMessage = 'Firebase not configured (working offline)';
      notifyListeners();
      return const SyncSummary(
        uploaded: 0,
        downloaded: 0,
        conflictsDetected: 0,
        succeeded: false,
        message:
            'Firebase project configuration (google-services.json) is required before syncing online.',
      );
    }
    if (isSyncing) {
      return const SyncSummary(
        uploaded: 0,
        downloaded: 0,
        conflictsDetected: 0,
        succeeded: false,
        message: 'Synchronization already in progress.',
      );
    }

    isSyncing = true;
    progress = 0.05;
    statusMessage = 'Synchronizing with cloud...';
    notifyListeners();

    int uploaded = 0;
    int downloaded = 0;
    int conflictsDetected = 0;

    try {
      // 1. Folders
      final localFolders = await db.getFolders(ownerUid, includeDeleted: true);
      final remoteFolders = await _transport.fetchCollection(ownerUid, 'folders');
      final remoteFolderMap = {for (final r in remoteFolders) r['id'] as String: r};

      for (final f in localFolders) {
        final rem = remoteFolderMap[f.id];
        if (rem == null || (f.version > (rem['version'] as int? ?? 0))) {
          await _transport.putDocument(ownerUid, 'folders', f.id, f.toDbMap());
          await db.upsertFolder(f.copyWith(syncStatus: SyncStatus.synced));
          uploaded++;
        }
      }
      for (final rem in remoteFolders) {
        final localExists = localFolders.any((f) => f.id == rem['id']);
        if (!localExists) {
          final folder = FolderModel.fromDbMap(rem).copyWith(
            ownerUid: ownerUid,
            syncStatus: SyncStatus.synced,
          );
          await db.upsertFolder(folder);
          downloaded++;
        }
      }
      progress = 0.25;
      notifyListeners();

      // 2. Notebooks & Pages (with strict conflict detection!)
      final localNotebooks = await db.getNotebooks(ownerUid, includeDeleted: true);
      final remoteNotebooks =
          await _transport.fetchCollection(ownerUid, 'notebooks');
      final localNbMap = {for (final n in localNotebooks) n.id: n};
      final remoteNbMap = {for (final r in remoteNotebooks) r['id'] as String: r};

      // Upload local changes or detect concurrent conflict
      for (final local in localNotebooks) {
        final remoteRaw = remoteNbMap[local.id];
        if (remoteRaw == null) {
          await _uploadNotebookAndPages(ownerUid, local);
          uploaded++;
          continue;
        }
        final remote = NotebookModel.fromDbMap(remoteRaw);
        final sameContent = local.checksum == remote.checksum;
        if (sameContent) {
          if (local.syncStatus != SyncStatus.synced) {
            await db.upsertNotebook(local.copyWith(syncStatus: SyncStatus.synced));
          }
          continue;
        }

        final localModified = local.syncStatus == SyncStatus.pending;
        final remoteNewerOrEqual = remote.version >= local.version;

        if (localModified && remoteNewerOrEqual && remote.checksum != local.checksum) {
          // Concurrent edit on two devices! Preserve BOTH without silent overwrite.
          await db.upsertSyncConflict(SyncConflictModel(
            id: _uuid.v4(),
            ownerUid: ownerUid,
            entityType: 'notebook',
            entityId: local.id,
            title: local.title,
            localJson: jsonEncode(local.toDbMap()),
            remoteJson: jsonEncode(remote.toDbMap()),
            localUpdatedAt: local.updatedAt,
            remoteUpdatedAt: remote.updatedAt,
            detectedAt: DateTime.now(),
          ));
          await db.upsertNotebook(local.copyWith(syncStatus: SyncStatus.conflict));
          conflictsDetected++;
        } else if (local.version > remote.version) {
          await _uploadNotebookAndPages(ownerUid, local);
          uploaded++;
        } else {
          await _downloadNotebookAndPages(ownerUid, remote);
          downloaded++;
        }
      }

      // Download notebooks that exist only in cloud (Device B new device flow)
      for (final remRaw in remoteNotebooks) {
        final id = remRaw['id'] as String;
        if (!localNbMap.containsKey(id)) {
          final remote = NotebookModel.fromDbMap(remRaw);
          await _downloadNotebookAndPages(ownerUid, remote);
          downloaded++;
        }
      }

      progress = 0.65;
      notifyListeners();

      // 3. Planners
      final localPlanners = await db.getAllPlannerEntries(ownerUid);
      final remotePlanners =
          await _transport.fetchCollection(ownerUid, 'planners');
      final localPlMap = {for (final p in localPlanners) p.id: p};
      final remotePlMap = {for (final r in remotePlanners) r['id'] as String: r};

      for (final pl in localPlanners) {
        final rem = remotePlMap[pl.id];
        if (rem == null || pl.version > (rem['version'] as int? ?? 0)) {
          await _transport.putDocument(ownerUid, 'planners', pl.id, pl.toDbMap());
          await db.upsertPlannerEntry(pl.copyWith(syncStatus: SyncStatus.synced));
          uploaded++;
        }
      }
      for (final rem in remotePlanners) {
        final id = rem['id'] as String;
        final remotePl = PlannerEntryModel.fromDbMap(rem).copyWith(
          ownerUid: ownerUid,
          syncStatus: SyncStatus.synced,
        );
        final local = localPlMap[id];
        if (local == null || remotePl.version > local.version) {
          await db.upsertPlannerEntry(remotePl);
          downloaded++;
        }
      }

      // 4. Whiteboards
      final localBoards = await db.getWhiteboards(ownerUid, includeDeleted: true);
      final remoteBoards =
          await _transport.fetchCollection(ownerUid, 'whiteboards');
      final localBoardMap = {for (final b in localBoards) b.id: b};
      final remoteBoardMap = {for (final r in remoteBoards) r['id'] as String: r};

      for (final b in localBoards) {
        final rem = remoteBoardMap[b.id];
        if (rem == null || b.version > (rem['version'] as int? ?? 0)) {
          await _transport.putDocument(ownerUid, 'whiteboards', b.id, b.toDbMap());
          await db.upsertWhiteboard(b.copyWith(syncStatus: SyncStatus.synced));
          uploaded++;
        }
      }
      for (final rem in remoteBoards) {
        final id = rem['id'] as String;
        final remoteBoard = WhiteboardModel.fromDbMap(rem).copyWith(
          ownerUid: ownerUid,
          syncStatus: SyncStatus.synced,
        );
        final local = localBoardMap[id];
        if (local == null || remoteBoard.version > local.version) {
          await db.upsertWhiteboard(remoteBoard);
          downloaded++;
        }
      }

      // 5. Custom Templates
      final localTemplates = await db.getCustomTemplates(ownerUid);
      final remoteTemplates =
          await _transport.fetchCollection(ownerUid, 'templates');
      for (final t in localTemplates) {
        await _transport.putDocument(ownerUid, 'templates', t.id, t.toDbMap());
      }
      for (final rem in remoteTemplates) {
        final t = TemplateModel.fromDbMap(rem).copyWith(ownerUid: ownerUid);
        await db.upsertTemplate(t);
      }

      progress = 1.0;
      lastSuccessfulSync = DateTime.now();
      _retryAttempt = 0;
      await refreshPendingCount(ownerUid);
      statusMessage = conflictsDetected > 0
          ? 'Synced with $conflictsDetected conflict(s) awaiting review'
          : 'Synced • ↑$uploaded ↓$downloaded';
      return SyncSummary(
        uploaded: uploaded,
        downloaded: downloaded,
        conflictsDetected: conflictsDetected,
        succeeded: true,
        message: statusMessage,
      );
    } catch (e) {
      _retryAttempt++;
      statusMessage = 'Sync paused (offline or network error; retry #$_retryAttempt)';
      return SyncSummary(
        uploaded: uploaded,
        downloaded: downloaded,
        conflictsDetected: conflictsDetected,
        succeeded: false,
        message: 'Sync failed: $e',
      );
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> _uploadNotebookAndPages(String uid, NotebookModel nb) async {
    final map = nb.toDbMap();
    if (nb.sourcePdfPath != null && File(nb.sourcePdfPath!).existsSync()) {
      final remotePdf = await _transport.uploadBinaryFile(
        uid,
        'pdfs/${nb.id}.pdf',
        File(nb.sourcePdfPath!),
      );
      if (remotePdf != null) map['remote_pdf_path'] = remotePdf;
    }
    await _transport.putDocument(uid, 'notebooks', nb.id, map);

    final pages = await db.getPagesForNotebook(nb.id, uid);
    for (final page in pages) {
      await _transport.putDocument(uid, 'pages', page.id, page.toDbMap());
    }
    await db.upsertNotebook(nb.copyWith(syncStatus: SyncStatus.synced));
  }

  Future<void> _downloadNotebookAndPages(
      String uid, NotebookModel remoteNb) async {
    var nbToSave = remoteNb.copyWith(
      ownerUid: uid,
      syncStatus: SyncStatus.synced,
    );
    // Download associated PDF safely via staged atomic file if referenced
    final remotePages = await _transport.fetchCollection(uid, 'pages');
    final nbPages = remotePages
        .where((p) => p['notebook_id'] == remoteNb.id)
        .map((m) => PageModel.fromDbMap(m).copyWith(ownerUid: uid))
        .toList();

    // Verify checksum integrity of downloaded pages before writing
    for (final pg in nbPages) {
      if (pg.checksum.isNotEmpty && pg.checksum != pg.computeContentChecksum()) {
        throw StateError('Integrity check failed for downloaded page ${pg.id}');
      }
    }

    if (remoteNb.isPdfDocument &&
        (remoteNb.sourcePdfPath == null ||
            !File(remoteNb.sourcePdfPath!).existsSync())) {
      try {
        final docs = await getApplicationDocumentsDirectory();
        final dest = p.join(docs.path, 'imported_pdfs', '${remoteNb.id}_original.pdf');
        final downloadedFile = await _transport.downloadBinaryFile(
          uid,
          'pdfs/${remoteNb.id}.pdf',
          dest,
        );
        if (downloadedFile != null) {
          nbToSave = nbToSave.copyWith(sourcePdfPath: downloadedFile.path);
        }
      } catch (_) {
        // Keep metadata even if PDF binary is unavailable offline.
      }
    }

    await db.upsertNotebook(nbToSave);
    for (final pg in nbPages) {
      await db.upsertPage(pg);
    }
  }

  /// Resolves a recorded sync conflict safely:
  /// - `'local'`: keeps local revision and bumps version for next upload
  /// - `'remote'`: adopts cloud revision
  /// - `'both'`: keeps cloud revision AND saves local revision as a separate copy
  Future<void> resolveConflict(
    SyncConflictModel conflict, {
    required String resolution,
  }) async {
    final localNb = NotebookModel.fromDbMap(
      Map<String, dynamic>.from(jsonDecode(conflict.localJson) as Map),
    );
    final remoteNb = NotebookModel.fromDbMap(
      Map<String, dynamic>.from(jsonDecode(conflict.remoteJson) as Map),
    );

    if (resolution == 'local') {
      final bumped = localNb.copyWith(
        version: (localNb.version > remoteNb.version
                ? localNb.version
                : remoteNb.version) +
            1,
        updatedAt: DateTime.now(),
        syncStatus: SyncStatus.pending,
      );
      await db.upsertNotebook(bumped);
    } else if (resolution == 'remote') {
      await db.upsertNotebook(remoteNb.copyWith(
        ownerUid: conflict.ownerUid,
        syncStatus: SyncStatus.synced,
      ));
    } else if (resolution == 'both') {
      await db.upsertNotebook(remoteNb.copyWith(
        ownerUid: conflict.ownerUid,
        syncStatus: SyncStatus.synced,
      ));
      final copyId = _uuid.v4();
      final localCopy = NotebookModel(
        id: copyId,
        title: '${localNb.title} (Local Conflict Copy)',
        ownerUid: conflict.ownerUid,
        folderId: localNb.folderId,
        coverId: localNb.coverId,
        coverColorValue: localNb.coverColorValue,
        tags: localNb.tags,
        pageSize: localNb.pageSize,
        orientation: localNb.orientation,
        defaultPaperType: localNb.defaultPaperType,
        defaultPaperColorValue: localNb.defaultPaperColorValue,
        pageCount: localNb.pageCount,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await db.upsertNotebook(localCopy);
      final pages = await db.getPagesForNotebook(localNb.id, conflict.ownerUid);
      for (final pg in pages) {
        await db.upsertPage(PageModel(
          id: _uuid.v4(),
          notebookId: copyId,
          ownerUid: conflict.ownerUid,
          pageIndex: pg.pageIndex,
          paperType: pg.paperType,
          paperColorValue: pg.paperColorValue,
          templateId: pg.templateId,
          width: pg.width,
          height: pg.height,
          strokes: pg.strokes,
          elements: pg.elements,
          recognizedText: pg.recognizedText,
          updatedAt: DateTime.now(),
        ));
      }
    }

    await db.deleteSyncConflict(conflict.id, conflict.ownerUid);
    notifyListeners();
  }

  Future<void> deleteAllCloudDataForAccount(String uid) async {
    if (uid == AppDatabase.localOwnerUid) return;
    await _transport.deleteUserCloudData(uid);
  }

  @override
  void dispose() {
    _connSub?.cancel();
    super.dispose();
  }
}
