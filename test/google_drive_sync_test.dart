import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/backup/backup_service.dart';
import 'package:notes_by_utsav/features/drive/google_drive_client.dart';
import 'package:notes_by_utsav/features/drive/google_drive_sync_service.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// In-memory Google Drive REST API v3 simulator for automated multi-device,
/// offline, conflict, quota, auth-expiry, and interrupted-download tests.
class _SimulatedGoogleDriveClient implements GoogleDriveApiClient {
  DriveAccountProfile? _account;
  bool simulateOffline = false;
  bool simulateAuthExpired = false;
  bool simulateQuotaExceeded = false;
  bool corruptNextDownload = false;

  int _idCounter = 1;
  final Map<String, String> _folderIds = {};
  final Map<String, Map<String, DriveFileMeta>> _folderFiles = {};
  final Map<String, Uint8List> _fileBytes = {};

  void _checkFaults({bool isUpload = false}) {
    if (simulateAuthExpired) {
      throw const DriveAuthExpiredException('OAuth token expired (HTTP 401).');
    }
    if (simulateOffline) {
      throw const DriveNetworkException('Device is offline.');
    }
    if (isUpload && simulateQuotaExceeded) {
      throw const DriveQuotaExceededException('Google Drive storage quota exceeded.');
    }
  }

  @override
  DriveAccountProfile? get connectedAccount => _account;

  @override
  Future<DriveAccountProfile?> restoreSessionSilently() async => _account;

  @override
  Future<DriveAccountProfile?> connectGoogleAccount() async {
    _account = const DriveAccountProfile(
      id: 'google_user_1',
      email: 'user@example.com',
      displayName: 'Test User',
    );
    return _account;
  }

  @override
  Future<void> disconnectGoogleAccount() async {
    _account = null;
  }

  @override
  Future<DriveStorageQuota?> fetchStorageQuota() async {
    _checkFaults();
    return const DriveStorageQuota(
      usageBytes: 2 * 1024 * 1024 * 1024,
      limitBytes: 15 * 1024 * 1024 * 1024,
    );
  }

  @override
  Future<String> ensureFolder(String name, {String? parentId}) async {
    _checkFaults();
    final key = '${parentId ?? 'root'}/$name';
    return _folderIds.putIfAbsent(key, () {
      final id = 'folder_${_idCounter++}';
      _folderFiles[id] = {};
      return id;
    });
  }

  @override
  Future<List<DriveFileMeta>> listFiles(String folderId) async {
    _checkFaults();
    return (_folderFiles[folderId]?.values ?? const []).toList();
  }

  @override
  Future<DriveFileMeta> uploadFile({
    required String folderId,
    required String name,
    required Uint8List bytes,
    required String mimeType,
    String? existingFileId,
    Map<String, String> appProperties = const {},
  }) async {
    _checkFaults(isUpload: true);
    final id = existingFileId ?? 'file_${_idCounter++}';
    final meta = DriveFileMeta(
      id: id,
      name: name,
      mimeType: mimeType,
      sizeBytes: bytes.length,
      modifiedTime: DateTime.now(),
      appProperties: Map<String, String>.from(appProperties),
    );
    _folderFiles.putIfAbsent(folderId, () => {});
    _folderFiles[folderId]![id] = meta;
    _fileBytes[id] = Uint8List.fromList(bytes);
    return meta;
  }

  @override
  Future<Uint8List> downloadFileBytes(String fileId) async {
    _checkFaults();
    final raw = _fileBytes[fileId];
    if (raw == null) throw const DriveNetworkException('File not found on Drive');
    if (corruptNextDownload) {
      corruptNextDownload = false;
      return Uint8List.fromList(raw.sublist(0, raw.length ~/ 2));
    }
    return Uint8List.fromList(raw);
  }
}

void main() {
  sqfliteFfiInit();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nbu_drive_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Google Drive full lifecycle: connect, upload, offline edit, reconnect, multi-device sync, conflict, quota, auth expiry & backup restore', () async {
    final driveCloud = _SimulatedGoogleDriveClient();

    // Device A (Samsung Galaxy Tablet)
    final dbA = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tempDir.path, 'tablet_a.db'),
    );
    final libA = LibraryController(db: dbA);
    await libA.setActiveOwner('local');
    final backupA = BackupRestoreService(db: dbA);
    final driveA = GoogleDriveSyncController(
      db: dbA,
      backupService: backupA,
      client: driveCloud,
    );

    // 1. Connect Google account & verify storage quota
    expect(await driveA.connectGoogleDrive(), isTrue);
    expect(driveA.connectedAccount!.email, 'user@example.com');
    expect(driveA.storageQuota!.availableGb, closeTo(13.0, 0.1));

    // 2. Create notebook with vector strokes & sync to Google Drive
    final nb = await libA.createNotebook(title: 'Relativity Lecture Notes');
    final pagesA = await libA.getPages(nb.id);
    await libA.savePage(
      nb,
      pagesA.first.copyWith(
        strokes: const [
          StrokeModel(
            id: 'spen_drive_1',
            penType: PenType.fountain,
            colorValue: 0xFF1A2347,
            width: 3.0,
            points: [StrokePoint(x: 20, y: 30), StrokePoint(x: 120, y: 90)],
          ),
        ],
      ),
    );

    final firstSync = await driveA.syncNow(
      ownerUid: 'local',
      customAssetsDir: p.join(tempDir.path, 'assets_a'),
    );
    expect(firstSync.succeeded, isTrue);
    expect(firstSync.uploaded, 1);
    expect(driveA.badgeState, CloudSyncBadgeState.synced);

    // 3. Offline editing never blocks or deletes local notes; reconnect syncs
    driveCloud.simulateOffline = true;
    await libA.refreshAll();
    await libA.updateNotebook(
      libA.notebooks.first.copyWith(title: 'Relativity Notes (Offline Edit)'),
    );
    final offlineRes = await driveA.syncNow(ownerUid: 'local');
    expect(offlineRes.succeeded, isFalse);
    expect((await dbA.getNotebooks('local')).length, 1);

    driveCloud.simulateOffline = false;
    final reconnectRes = await driveA.syncNow(ownerUid: 'local');
    expect(reconnectRes.succeeded, isTrue);
    expect(driveA.badgeState, CloudSyncBadgeState.synced);

    // 4. Device B connects same Google account -> receives notebook + vector strokes!
    final dbB = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tempDir.path, 'tablet_b.db'),
    );
    final libB = LibraryController(db: dbB);
    await libB.setActiveOwner('local');
    final driveB = GoogleDriveSyncController(
      db: dbB,
      backupService: BackupRestoreService(db: dbB),
      client: driveCloud,
    );
    final downRes = await driveB.syncNow(
      ownerUid: 'local',
      customAssetsDir: p.join(tempDir.path, 'assets_b'),
    );
    expect(downRes.succeeded, isTrue);
    expect(downRes.downloaded, 1);
    await libB.refreshAll();
    expect(libB.notebooks.first.title, 'Relativity Notes (Offline Edit)');
    final pagesB = await libB.getPages(nb.id);
    expect(pagesB.first.strokes.length, 1);

    // 5. Concurrent conflicting edits on Device A & Device B -> Conflict detected!
    await libB.updateNotebook(libB.notebooks.first.copyWith(title: 'Device B Revision'));
    await driveB.syncNow(ownerUid: 'local');

    final latestA = (await dbA.getNotebooks('local')).first;
    await libA.updateNotebook(latestA.copyWith(title: 'Device A Concurrent Revision'));
    final conflictRes = await driveA.syncNow(ownerUid: 'local');
    expect(conflictRes.conflicts, 1);
    expect(driveA.badgeState, CloudSyncBadgeState.conflictDetected);

    final conflicts = await dbA.getSyncConflicts('local');
    expect(conflicts.length, 1);
    await driveA.resolveConflict(conflicts.first, resolution: 'both');
    await libA.refreshAll();
    expect(libA.notebooks.length, 2);

    // 6. Insufficient Drive storage handled cleanly without deleting local notes
    driveCloud.simulateQuotaExceeded = true;
    await libA.createNotebook(title: 'Quota Test Notebook');
    final quotaRes = await driveA.syncNow(ownerUid: 'local');
    expect(quotaRes.succeeded, isFalse);
    expect(driveA.badgeState, CloudSyncBadgeState.syncFailed);
    expect(quotaRes.message.toLowerCase(), contains('quota'));
    expect((await dbA.getNotebooks('local')).length, 3);
    driveCloud.simulateQuotaExceeded = false;

    // 7. Authentication expiration handled cleanly without deleting local notes
    driveCloud.simulateAuthExpired = true;
    final authRes = await driveA.syncNow(ownerUid: 'local');
    expect(authRes.succeeded, isFalse);
    expect(driveA.badgeState, CloudSyncBadgeState.syncFailed);
    expect(authRes.message.toLowerCase(), contains('expired'));
    driveCloud.simulateAuthExpired = false;

    // 8. Backup upload to Google Drive & restore after fresh app reinstall!
    final backupRec = await driveA.createAndUploadDriveBackup(
      ownerUid: 'local',
      customLocalDir: p.join(tempDir.path, 'local_backups'),
    );
    expect(backupRec.cloudPath, isNotNull);

    final driveBackups = await driveA.listDriveBackups();
    expect(driveBackups.length, 1);

    // Simulate interrupted/corrupted backup download -> rejected safely!
    final dbReinstall = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tempDir.path, 'reinstalled.db'),
    );
    final driveReinstall = GoogleDriveSyncController(
      db: dbReinstall,
      backupService: BackupRestoreService(db: dbReinstall),
      client: driveCloud,
    );
    driveCloud.corruptNextDownload = true;
    await expectLater(
      driveReinstall.restoreDriveBackup(
        backupFile: driveBackups.first,
        targetOwnerUid: 'local',
        customTempDir: p.join(tempDir.path, 'restore_tmp'),
      ),
      throwsA(isA<DriveNetworkException>()),
    );

    // Clean backup restore succeeds completely!
    final restoredCount = await driveReinstall.restoreDriveBackup(
      backupFile: driveBackups.first,
      targetOwnerUid: 'local',
      customTempDir: p.join(tempDir.path, 'restore_tmp_ok'),
    );
    expect(restoredCount, 3);
    expect((await dbReinstall.getNotebooks('local')).length, 3);

    await dbA.close();
    await dbB.close();
    await dbReinstall.close();
    driveA.dispose();
    driveB.dispose();
    driveReinstall.dispose();
  });
}
