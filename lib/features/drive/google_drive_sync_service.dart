import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import '../../core/models/models.dart';
import '../backup/backup_service.dart';
import 'google_drive_client.dart';

/// Exact cloud synchronization status states displayed in the unobtrusive UI badge.
/// Never displays [synced] until Google Drive confirms upload completion.
enum CloudSyncBadgeState {
  savedLocally('Saved locally'),
  syncing('Syncing'),
  synced('Synced'),
  offline('Offline'),
  syncFailed('Sync failed'),
  conflictDetected('Conflict detected');

  const CloudSyncBadgeState(this.label);
  final String label;
}

class DriveSyncResult {
  const DriveSyncResult({
    required this.succeeded,
    required this.uploaded,
    required this.downloaded,
    required this.conflicts,
    required this.badgeState,
    required this.message,
  });

  final bool succeeded;
  final int uploaded;
  final int downloaded;
  final int conflicts;
  final CloudSyncBadgeState badgeState;
  final String message;
}

/// Local-first Google Drive Automatic Synchronization & Backup Controller.
///
/// Key Guarantees:
/// - All notes save locally to SQLite immediately; writing NEVER blocks on network.
/// - Uploads only modified notebooks & referenced PDFs/images/audio into the user's
///   personal `Notes by Utsav/` folder using minimal `drive.file` OAuth scope.
/// - Never uploads built-in bundled templates (only custom templates & user notes).
/// - Debounces edits (4s settled window) so rapid S Pen strokes never spam Drive API.
/// - Detects concurrent multi-device conflicts via version + SHA-256 checksum and
///   preserves both revisions cleanly without silent overwrites.
/// - Supports full backup upload and verified `.nbu` restore from Google Drive.
class GoogleDriveSyncController extends ChangeNotifier {
  GoogleDriveSyncController({
    required this.db,
    required this.backupService,
    GoogleDriveApiClient? client,
    this.settleDuration = const Duration(seconds: 4),
  }) : _client = client ?? GoogleDriveRestClient();

  static const _uuid = Uuid();
  static const String rootFolderName = 'Notes by Utsav';
  static const String notebooksFolderName = 'Notebooks';
  static const String assetsFolderName = 'Assets';
  static const String backupsFolderName = 'Backups';

  final AppDatabase db;
  final BackupRestoreService backupService;
  final GoogleDriveApiClient _client;
  final Duration settleDuration;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _settleTimer;
  String? _pendingOwnerUid;
  bool Function()? _syncEnabledProvider;
  String Function()? _activeOwnerProvider;

  CloudSyncBadgeState _badgeState = CloudSyncBadgeState.savedLocally;
  bool _isSyncing = false;
  bool _isOnline = true;
  double _progress = 0.0;
  int _pendingCount = 0;
  DateTime? _lastSuccessfulSync;
  String _statusDetail = 'Saved locally on device';
  DriveStorageQuota? _quota;

  DriveAccountProfile? get connectedAccount => _client.connectedAccount;
  bool get isConnected => _client.connectedAccount != null;
  CloudSyncBadgeState get badgeState => _badgeState;
  bool get isSyncing => _isSyncing;
  bool get isOnline => _isOnline;
  double get progress => _progress;
  int get pendingCount => _pendingCount;
  DateTime? get lastSuccessfulSync => _lastSuccessfulSync;
  String get statusDetail => _statusDetail;
  DriveStorageQuota? get storageQuota => _quota;

  Future<void> initialize({
    required String Function() activeOwnerProvider,
    required bool Function() syncEnabledProvider,
  }) async {
    _activeOwnerProvider = activeOwnerProvider;
    _syncEnabledProvider = syncEnabledProvider;

    await _client.restoreSessionSilently();
    if (isConnected) {
      try {
        _quota = await _client.fetchStorageQuota();
      } catch (_) {}
    }
    await refreshPendingCount(activeOwnerProvider());

    _connSub?.cancel();
    _connSub = Connectivity().onConnectivityChanged.listen((results) async {
      final online = results.any((r) => r != ConnectivityResult.none);
      final wasOffline = !_isOnline;
      _isOnline = online;
      if (!online) {
        _badgeState = CloudSyncBadgeState.offline;
        _statusDetail = 'Offline — notes continue saving locally';
        notifyListeners();
        return;
      }
      if (wasOffline && online && isConnected && (_syncEnabledProvider?.call() ?? false)) {
        await syncNow(ownerUid: _activeOwnerProvider?.call() ?? AppDatabase.localOwnerUid);
      }
    });
    notifyListeners();
  }

  /// Connects user's Google account with minimal `drive.file` scope.
  Future<bool> connectGoogleDrive() async {
    try {
      final acct = await _client.connectGoogleAccount();
      if (acct == null) return false;
      try {
        _quota = await _client.fetchStorageQuota();
      } catch (_) {}
      _statusDetail = 'Connected to ${acct.email}';
      notifyListeners();
      return true;
    } catch (e) {
      _badgeState = CloudSyncBadgeState.syncFailed;
      _statusDetail = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Disconnects Google Drive without deleting ANY local notes.
  Future<void> disconnectGoogleDrive() async {
    _settleTimer?.cancel();
    await _client.disconnectGoogleAccount();
    _quota = null;
    _badgeState = CloudSyncBadgeState.savedLocally;
    _statusDetail = 'Google Drive disconnected (all local notes preserved)';
    notifyListeners();
  }

  /// Called by local save paths whenever a notebook/page changes.
  /// Marks status as `Saved locally` immediately and debounces cloud upload so
  /// S Pen writing never triggers per-stroke API traffic.
  void scheduleSettledSync({
    required String ownerUid,
    required bool syncEnabled,
  }) {
    _pendingOwnerUid = ownerUid;
    if (!_isOnline) {
      _badgeState = CloudSyncBadgeState.offline;
      _statusDetail = 'Saved locally (queued for when online)';
      notifyListeners();
      return;
    }
    _badgeState = CloudSyncBadgeState.savedLocally;
    _statusDetail = syncEnabled && isConnected
        ? 'Saved locally • waiting to sync...'
        : 'Saved locally on device';
    notifyListeners();

    if (!syncEnabled || !isConnected) return;
    _settleTimer?.cancel();
    _settleTimer = Timer(settleDuration, () {
      final uid = _pendingOwnerUid ?? ownerUid;
      if (isConnected && (_syncEnabledProvider?.call() ?? syncEnabled)) {
        syncNow(ownerUid: uid);
      }
    });
  }

  /// Triggered on `AppLifecycleState.resumed` to pull/push updates cleanly.
  Future<void> onAppResumed() async {
    if (!isConnected || !(_syncEnabledProvider?.call() ?? false)) return;
    final uid = _activeOwnerProvider?.call() ?? AppDatabase.localOwnerUid;
    await syncNow(ownerUid: uid);
  }

  Future<void> refreshPendingCount(String ownerUid) async {
    final nbs = await db.getNotebooks(ownerUid, includeDeleted: true);
    final conflicts = await db.getSyncConflicts(ownerUid);
    _pendingCount = nbs.where((n) => n.syncStatus == SyncStatus.pending).length;
    if (conflicts.isNotEmpty) {
      _badgeState = CloudSyncBadgeState.conflictDetected;
      _statusDetail = '${conflicts.length} conflict(s) need review';
    }
    notifyListeners();
  }

  /// Full incremental two-way synchronization with Google Drive (`Notes by Utsav/`).
  Future<DriveSyncResult> syncNow({
    required String ownerUid,
    String? customAssetsDir,
  }) async {
    if (!isConnected) {
      _badgeState = CloudSyncBadgeState.savedLocally;
      _statusDetail = 'Connect Google Drive in Settings → Cloud Backup & Sync';
      notifyListeners();
      return const DriveSyncResult(
        succeeded: false,
        uploaded: 0,
        downloaded: 0,
        conflicts: 0,
        badgeState: CloudSyncBadgeState.savedLocally,
        message: 'Google Drive is not connected.',
      );
    }

    if (_isSyncing) {
      return const DriveSyncResult(
        succeeded: false,
        uploaded: 0,
        downloaded: 0,
        conflicts: 0,
        badgeState: CloudSyncBadgeState.syncing,
        message: 'Google Drive sync already in progress.',
      );
    }

    _isSyncing = true;
    _progress = 0.05;
    _badgeState = CloudSyncBadgeState.syncing;
    _statusDetail = 'Syncing with Google Drive...';
    notifyListeners();

    int uploaded = 0;
    int downloaded = 0;
    int conflictsDetected = 0;

    try {
      final rootId = await _client.ensureFolder(rootFolderName);
      final notebooksFolderId =
          await _client.ensureFolder(notebooksFolderName, parentId: rootId);
      final assetsFolderId =
          await _client.ensureFolder(assetsFolderName, parentId: rootId);

      // Refresh storage quota opportunistically
      try {
        _quota = await _client.fetchStorageQuota();
      } catch (_) {}

      final remoteNbFiles = await _client.listFiles(notebooksFolderId);
      final remoteAssetFiles = await _client.listFiles(assetsFolderId);
      final remoteNbMap = {for (final f in remoteNbFiles) f.name: f};
      final remoteAssetMap = {for (final f in remoteAssetFiles) f.name: f};

      final localNotebooks = await db.getNotebooks(ownerUid, includeDeleted: true);
      final localNbMap = {for (final n in localNotebooks) n.id: n};

      // 1. Sync folders, custom templates, planners & whiteboards metadata bundle
      await _syncWorkspaceMeta(
        ownerUid: ownerUid,
        rootFolderId: rootId,
      );
      _progress = 0.25;
      notifyListeners();

      // 2. Compare each local notebook against Google Drive (incremental + conflict-safe!)
      for (int i = 0; i < localNotebooks.length; i++) {
        final local = localNotebooks[i];
        final pages = await db.getPagesForNotebook(local.id, ownerUid);
        final bundleChecksum = _computeBundleChecksum(local, pages);
        final fileName = 'notebook_${local.id}.json';
        final remoteMeta = remoteNbMap[fileName];

        if (remoteMeta == null) {
          await _uploadNotebookBundle(
            ownerUid: ownerUid,
            notebook: local,
            pages: pages,
            bundleChecksum: bundleChecksum,
            notebooksFolderId: notebooksFolderId,
            assetsFolderId: assetsFolderId,
            remoteAssetMap: remoteAssetMap,
          );
          uploaded++;
        } else {
          final remoteChecksum = remoteMeta.appProperties['nbuChecksum'] ?? '';
          final remoteVersion =
              int.tryParse(remoteMeta.appProperties['nbuVersion'] ?? '0') ?? 0;

          if (remoteChecksum == bundleChecksum) {
            if (local.syncStatus != SyncStatus.synced) {
              await db.upsertNotebook(local.copyWith(syncStatus: SyncStatus.synced));
            }
          } else if (local.syncStatus == SyncStatus.pending &&
              remoteVersion >= local.version) {
            // Concurrent edit on two devices! Preserve BOTH revisions safely!
            final remoteBytes = await _client.downloadFileBytes(remoteMeta.id);
            final remoteBundle =
                jsonDecode(utf8.decode(remoteBytes)) as Map<String, dynamic>;
            final remoteNbMapJson =
                Map<String, dynamic>.from(remoteBundle['notebook'] as Map);
            final remoteNb = NotebookModel.fromDbMap(remoteNbMapJson);

            await db.upsertSyncConflict(SyncConflictModel(
              id: _uuid.v4(),
              ownerUid: ownerUid,
              entityType: 'notebook',
              entityId: local.id,
              title: local.title,
              localJson: jsonEncode(local.toDbMap()),
              remoteJson: jsonEncode(remoteNb.toDbMap()),
              localUpdatedAt: local.updatedAt,
              remoteUpdatedAt: remoteNb.updatedAt,
              detectedAt: DateTime.now(),
            ));
            await db.upsertNotebook(local.copyWith(syncStatus: SyncStatus.conflict));
            conflictsDetected++;
          } else if (local.version > remoteVersion) {
            await _uploadNotebookBundle(
              ownerUid: ownerUid,
              notebook: local,
              pages: pages,
              bundleChecksum: bundleChecksum,
              notebooksFolderId: notebooksFolderId,
              assetsFolderId: assetsFolderId,
              remoteAssetMap: remoteAssetMap,
              existingDriveFileId: remoteMeta.id,
            );
            uploaded++;
          } else {
            await _downloadNotebookBundle(
              ownerUid: ownerUid,
              remoteMeta: remoteMeta,
              remoteAssetMap: remoteAssetMap,
              customAssetsDir: customAssetsDir,
            );
            downloaded++;
          }
        }
        _progress = 0.25 + 0.5 * ((i + 1) / (localNotebooks.length + 1));
        notifyListeners();
      }

      // 3. Download notebooks that exist only on Google Drive (Multi-device & Reinstall!)
      for (final remoteMeta in remoteNbFiles) {
        if (!remoteMeta.name.startsWith('notebook_') ||
            !remoteMeta.name.endsWith('.json')) {
          continue;
        }
        final nbId = remoteMeta.name
            .substring('notebook_'.length, remoteMeta.name.length - '.json'.length);
        if (!localNbMap.containsKey(nbId)) {
          await _downloadNotebookBundle(
            ownerUid: ownerUid,
            remoteMeta: remoteMeta,
            remoteAssetMap: remoteAssetMap,
            customAssetsDir: customAssetsDir,
          );
          downloaded++;
        }
      }

      _progress = 1.0;
      _lastSuccessfulSync = DateTime.now();
      await refreshPendingCount(ownerUid);

      final remainingConflicts = await db.getSyncConflicts(ownerUid);
      if (conflictsDetected > 0 || remainingConflicts.isNotEmpty) {
        _badgeState = CloudSyncBadgeState.conflictDetected;
        _statusDetail =
            'Conflict detected (${remainingConflicts.length}) — review in Cloud Backup & Sync';
      } else {
        // Only mark Synced AFTER Drive confirmed all uploads cleanly!
        _badgeState = CloudSyncBadgeState.synced;
        _statusDetail = 'Synced to Google Drive • ↑$uploaded ↓$downloaded';
      }

      return DriveSyncResult(
        succeeded: true,
        uploaded: uploaded,
        downloaded: downloaded,
        conflicts: conflictsDetected,
        badgeState: _badgeState,
        message: _statusDetail,
      );
    } on DriveAuthExpiredException catch (e) {
      _badgeState = CloudSyncBadgeState.syncFailed;
      _statusDetail = e.message;
      return DriveSyncResult(
        succeeded: false,
        uploaded: uploaded,
        downloaded: downloaded,
        conflicts: conflictsDetected,
        badgeState: _badgeState,
        message: e.message,
      );
    } on DriveQuotaExceededException catch (e) {
      _badgeState = CloudSyncBadgeState.syncFailed;
      _statusDetail = e.message;
      return DriveSyncResult(
        succeeded: false,
        uploaded: uploaded,
        downloaded: downloaded,
        conflicts: conflictsDetected,
        badgeState: _badgeState,
        message: e.message,
      );
    } on DriveNetworkException catch (e) {
      _badgeState = _isOnline
          ? CloudSyncBadgeState.syncFailed
          : CloudSyncBadgeState.offline;
      _statusDetail = '${e.message} (local notes remain safe)';
      return DriveSyncResult(
        succeeded: false,
        uploaded: uploaded,
        downloaded: downloaded,
        conflicts: conflictsDetected,
        badgeState: _badgeState,
        message: _statusDetail,
      );
    } catch (e) {
      _badgeState = CloudSyncBadgeState.syncFailed;
      _statusDetail = 'Sync failed: $e (local notes remain safe)';
      return DriveSyncResult(
        succeeded: false,
        uploaded: uploaded,
        downloaded: downloaded,
        conflicts: conflictsDetected,
        badgeState: _badgeState,
        message: _statusDetail,
      );
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  String _computeBundleChecksum(NotebookModel nb, List<PageModel> pages) {
    return computeSha256(jsonEncode({
      'nb': nb.computeContentChecksum(),
      'pages': pages.map((e) => e.computeContentChecksum()).toList(),
    }));
  }

  Future<void> _uploadNotebookBundle({
    required String ownerUid,
    required NotebookModel notebook,
    required List<PageModel> pages,
    required String bundleChecksum,
    required String notebooksFolderId,
    required String assetsFolderId,
    required Map<String, DriveFileMeta> remoteAssetMap,
    String? existingDriveFileId,
  }) async {
    // Upload imported PDF if present and not yet on Drive
    String? pdfAssetName;
    if (notebook.sourcePdfPath != null && File(notebook.sourcePdfPath!).existsSync()) {
      pdfAssetName = 'pdf_${notebook.id}.pdf';
      if (!remoteAssetMap.containsKey(pdfAssetName)) {
        final pdfBytes = await File(notebook.sourcePdfPath!).readAsBytes();
        final uploadedPdf = await _client.uploadFile(
          folderId: assetsFolderId,
          name: pdfAssetName,
          bytes: pdfBytes,
          mimeType: 'application/pdf',
        );
        remoteAssetMap[pdfAssetName] = uploadedPdf;
      }
    }

    // Upload attached images referenced on pages
    final uploadedImageNames = <String, String>{};
    for (final page in pages) {
      for (final el in page.elements) {
        if (el.type == PageElementType.image &&
            el.imagePath != null &&
            File(el.imagePath!).existsSync()) {
          final imgName = 'img_${el.id}${p.extension(el.imagePath!)}';
          if (!remoteAssetMap.containsKey(imgName)) {
            final imgBytes = await File(el.imagePath!).readAsBytes();
            final uploadedImg = await _client.uploadFile(
              folderId: assetsFolderId,
              name: imgName,
              bytes: imgBytes,
              mimeType: 'image/png',
            );
            remoteAssetMap[imgName] = uploadedImg;
          }
          uploadedImageNames[el.id] = imgName;
        }
      }
    }

    final payload = {
      'formatVersion': 1,
      'bundleChecksum': bundleChecksum,
      'notebook': notebook.toDbMap(),
      'pages': pages.map((e) => e.toDbMap()).toList(),
      'pdfAssetName': pdfAssetName,
      'imageAssetNames': uploadedImageNames,
    };

    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    await _client.uploadFile(
      folderId: notebooksFolderId,
      name: 'notebook_${notebook.id}.json',
      bytes: bytes,
      mimeType: 'application/json',
      existingFileId: existingDriveFileId,
      appProperties: {
        'nbuVersion': '${notebook.version}',
        'nbuChecksum': bundleChecksum,
      },
    );

    await db.upsertNotebook(notebook.copyWith(syncStatus: SyncStatus.synced));
  }

  Future<void> _downloadNotebookBundle({
    required String ownerUid,
    required DriveFileMeta remoteMeta,
    required Map<String, DriveFileMeta> remoteAssetMap,
    String? customAssetsDir,
  }) async {
    final bytes = await _client.downloadFileBytes(remoteMeta.id);
    final bundle = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final nbMap = Map<String, dynamic>.from(bundle['notebook'] as Map);
    var nb = NotebookModel.fromDbMap(nbMap).copyWith(
      ownerUid: ownerUid,
      syncStatus: SyncStatus.synced,
    );

    final pagesRaw = bundle['pages'] as List<dynamic>? ?? const [];
    final pages = pagesRaw
        .map((e) => PageModel.fromDbMap(Map<String, dynamic>.from(e as Map))
            .copyWith(ownerUid: ownerUid))
        .toList();

    // Verify integrity of downloaded notebook bundle before writing to SQLite
    final expectedBundleSha = bundle['bundleChecksum']?.toString() ?? '';
    if (expectedBundleSha.isNotEmpty) {
      final actualSha = _computeBundleChecksum(nb, pages);
      if (actualSha != expectedBundleSha) {
        throw const DriveNetworkException(
          'Downloaded notebook failed SHA-256 integrity verification (interrupted transfer).',
        );
      }
    }

    // Download associated PDF asset atomically via .part temp file
    final pdfAssetName = bundle['pdfAssetName']?.toString();
    if (pdfAssetName != null && remoteAssetMap.containsKey(pdfAssetName)) {
      final baseDir =
          customAssetsDir ?? (await getApplicationDocumentsDirectory()).path;
      final dest = File(p.join(baseDir, 'imported_pdfs', '${nb.id}_original.pdf'));
      if (!dest.existsSync()) {
        final pdfBytes =
            await _client.downloadFileBytes(remoteAssetMap[pdfAssetName]!.id);
        await _writeAtomicFile(dest, pdfBytes);
      }
      nb = nb.copyWith(sourcePdfPath: dest.path);
    }

    // Download referenced page images atomically
    final imgNames = Map<String, dynamic>.from(
        (bundle['imageAssetNames'] as Map?) ?? const {});
    final localImgPaths = <String, String>{};
    if (imgNames.isNotEmpty) {
      final baseDir =
          customAssetsDir ?? (await getApplicationDocumentsDirectory()).path;
      for (final entry in imgNames.entries) {
        final assetName = entry.value.toString();
        final assetMeta = remoteAssetMap[assetName];
        if (assetMeta == null) continue;
        final dest = File(p.join(baseDir, 'synced_images', assetName));
        if (!dest.existsSync()) {
          final imgBytes = await _client.downloadFileBytes(assetMeta.id);
          await _writeAtomicFile(dest, imgBytes);
        }
        localImgPaths[entry.key] = dest.path;
      }
    }

    await db.upsertNotebook(nb);
    for (final pg in pages) {
      final patchedElements = pg.elements.map((el) {
        if (localImgPaths.containsKey(el.id)) {
          return el.copyWith(imagePath: localImgPaths[el.id]);
        }
        return el;
      }).toList();
      await db.upsertPage(pg.copyWith(elements: patchedElements));
    }
  }

  Future<void> _syncWorkspaceMeta({
    required String ownerUid,
    required String rootFolderId,
  }) async {
    final files = await _client.listFiles(rootFolderId);
    final existing =
        files.where((f) => f.name == 'workspace_meta.json').toList();

    final localFolders = await db.getFolders(ownerUid, includeDeleted: true);
    final localPlanners = await db.getAllPlannerEntries(ownerUid);
    final localBoards = await db.getWhiteboards(ownerUid, includeDeleted: true);
    // Only custom templates are synced — never upload built-in bundled templates!
    final localCustomTemplates = await db.getCustomTemplates(ownerUid);

    if (existing.isNotEmpty) {
      try {
        final bytes = await _client.downloadFileBytes(existing.first.id);
        final remote = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        for (final r in (remote['folders'] as List<dynamic>? ?? const [])) {
          final f = FolderModel.fromDbMap(Map<String, dynamic>.from(r as Map))
              .copyWith(ownerUid: ownerUid, syncStatus: SyncStatus.synced);
          if (!localFolders.any((lf) => lf.id == f.id && lf.version >= f.version)) {
            await db.upsertFolder(f);
          }
        }
        for (final r in (remote['planners'] as List<dynamic>? ?? const [])) {
          final pl =
              PlannerEntryModel.fromDbMap(Map<String, dynamic>.from(r as Map))
                  .copyWith(ownerUid: ownerUid, syncStatus: SyncStatus.synced);
          if (!localPlanners
              .any((lp) => lp.id == pl.id && lp.version >= pl.version)) {
            await db.upsertPlannerEntry(pl);
          }
        }
        for (final r in (remote['whiteboards'] as List<dynamic>? ?? const [])) {
          final wb =
              WhiteboardModel.fromDbMap(Map<String, dynamic>.from(r as Map))
                  .copyWith(ownerUid: ownerUid, syncStatus: SyncStatus.synced);
          if (!localBoards
              .any((lb) => lb.id == wb.id && lb.version >= wb.version)) {
            await db.upsertWhiteboard(wb);
          }
        }
        for (final r in (remote['customTemplates'] as List<dynamic>? ?? const [])) {
          final t = TemplateModel.fromDbMap(Map<String, dynamic>.from(r as Map))
              .copyWith(ownerUid: ownerUid);
          if (t.isCustom) {
            await db.upsertTemplate(t);
          }
        }
      } catch (_) {}
    }

    final mergedPayload = {
      'folders': (await db.getFolders(ownerUid, includeDeleted: true))
          .map((e) => e.toDbMap())
          .toList(),
      'planners': (await db.getAllPlannerEntries(ownerUid))
          .map((e) => e.toDbMap())
          .toList(),
      'whiteboards': (await db.getWhiteboards(ownerUid, includeDeleted: true))
          .map((e) => e.toDbMap())
          .toList(),
      'customTemplates': (await db.getCustomTemplates(ownerUid))
          .where((t) => t.isCustom)
          .map((e) => e.toDbMap())
          .toList(),
    };

    await _client.uploadFile(
      folderId: rootFolderId,
      name: 'workspace_meta.json',
      bytes: Uint8List.fromList(utf8.encode(jsonEncode(mergedPayload))),
      mimeType: 'application/json',
      existingFileId: existing.isNotEmpty ? existing.first.id : null,
    );
  }

  /// Creates a verified local `.nbu` backup AND uploads a copy to `Notes by Utsav/Backups/`.
  Future<BackupRecordModel> createAndUploadDriveBackup({
    required String ownerUid,
    String? customLocalDir,
  }) async {
    final localBackup = await backupService.createFullBackup(
      ownerUid: ownerUid,
      customOutputDirectory: customLocalDir,
    );
    if (!isConnected) return localBackup;

    final rootId = await _client.ensureFolder(rootFolderName);
    final backupsId = await _client.ensureFolder(backupsFolderName, parentId: rootId);
    final bytes = await File(localBackup.filePath).readAsBytes();
    final fileName = p.basename(localBackup.filePath);
    final uploaded = await _client.uploadFile(
      folderId: backupsId,
      name: fileName,
      bytes: bytes,
      mimeType: 'application/zip',
      appProperties: {
        'nbuBackupSha256': localBackup.sha256Checksum,
        'nbuNotebookCount': '${localBackup.notebookCount}',
      },
    );

    final updated = BackupRecordModel(
      id: localBackup.id,
      ownerUid: localBackup.ownerUid,
      filePath: localBackup.filePath,
      cloudPath: uploaded.id,
      createdAt: localBackup.createdAt,
      sizeBytes: localBackup.sizeBytes,
      notebookCount: localBackup.notebookCount,
      sha256Checksum: localBackup.sha256Checksum,
      isVerified: true,
    );
    await db.upsertBackupRecord(updated);
    return updated;
  }

  /// Lists available `.nbu` backup archives stored in Google Drive (`Notes by Utsav/Backups/`).
  Future<List<DriveFileMeta>> listDriveBackups() async {
    if (!isConnected) return const [];
    final rootId = await _client.ensureFolder(rootFolderName);
    final backupsId = await _client.ensureFolder(backupsFolderName, parentId: rootId);
    final files = await _client.listFiles(backupsId);
    final nbuFiles = files.where((f) => f.name.endsWith('.nbu')).toList();
    nbuFiles.sort((a, b) =>
        (b.modifiedTime ?? DateTime(2000)).compareTo(a.modifiedTime ?? DateTime(2000)));
    return nbuFiles;
  }

  /// Downloads a `.nbu` backup from Google Drive safely via a `.part` temp file,
  /// validates SHA-256 + ZIP integrity, and restores notebooks without blindly
  /// overwriting conflicting local notebooks.
  Future<int> restoreDriveBackup({
    required DriveFileMeta backupFile,
    required String targetOwnerUid,
    void Function(double progress, String message)? onProgress,
    String? customTempDir,
  }) async {
    onProgress?.call(0.15, 'Downloading ${backupFile.name} from Google Drive...');
    final bytes = await _client.downloadFileBytes(backupFile.id);

    onProgress?.call(0.55, 'Validating downloaded backup integrity...');
    final expectedSha = backupFile.appProperties['nbuBackupSha256'];
    if (expectedSha != null && expectedSha.isNotEmpty) {
      final actualSha = sha256.convert(bytes).toString();
      if (actualSha != expectedSha) {
        throw const DriveNetworkException(
          'Downloaded backup failed SHA-256 verification (interrupted download).',
        );
      }
    }

    final dirPath = customTempDir ?? (await getTemporaryDirectory()).path;
    final stagedFile = File(p.join(dirPath, backupFile.name));
    await _writeAtomicFile(stagedFile, bytes);

    final check = await backupService.validateBackupFile(stagedFile.path);
    if (!check.isValid) {
      if (stagedFile.existsSync()) await stagedFile.delete();
      throw DriveNetworkException('Invalid backup archive: ${check.message}');
    }

    onProgress?.call(0.80, 'Restoring verified notebooks...');
    final restored = await backupService.restoreBackup(
      filePath: stagedFile.path,
      targetOwnerUid: targetOwnerUid,
      assetsBaseDir: customTempDir,
    );
    onProgress?.call(1.0, 'Restored $restored notebook(s) cleanly.');
    return restored;
  }

  /// Safe conflict resolution for Google Drive sync conflicts.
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
      await db.upsertNotebook(localNb.copyWith(
        version: (localNb.version > remoteNb.version
                ? localNb.version
                : remoteNb.version) +
            1,
        updatedAt: DateTime.now(),
        syncStatus: SyncStatus.pending,
      ));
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
      await db.upsertNotebook(NotebookModel(
        id: copyId,
        title: '${localNb.title} (Local Copy)',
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
      ));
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
    await refreshPendingCount(conflict.ownerUid);
  }

  Future<void> _writeAtomicFile(File dest, Uint8List bytes) async {
    if (!dest.parent.existsSync()) {
      await dest.parent.create(recursive: true);
    }
    final part = File('${dest.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    if (dest.existsSync()) await dest.delete();
    await part.rename(dest.path);
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _connSub?.cancel();
    super.dispose();
  }
}
