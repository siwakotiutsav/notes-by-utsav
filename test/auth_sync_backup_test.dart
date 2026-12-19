import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/auth/auth_service.dart';
import 'package:notes_by_utsav/features/backup/backup_service.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:notes_by_utsav/features/sync/cloud_sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// In-memory cloud transport simulating Firebase Firestore + Cloud Storage across two tablets.
class _SimulatedCloudTransport implements CloudSyncTransport {
  final Map<String, Map<String, Map<String, Map<String, dynamic>>>> _store = {};
  bool simulateOffline = false;

  @override
  Future<List<Map<String, dynamic>>> fetchCollection(
      String uid, String collection) async {
    if (simulateOffline) throw const SocketException('Offline');
    final col = _store[uid]?[collection] ?? const {};
    return col.values.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  @override
  Future<void> putDocument(String uid, String collection, String docId,
      Map<String, dynamic> data) async {
    if (simulateOffline) throw const SocketException('Offline');
    _store.putIfAbsent(uid, () => {});
    _store[uid]!.putIfAbsent(collection, () => {});
    _store[uid]![collection]![docId] = Map<String, dynamic>.from(data);
  }

  @override
  Future<String?> uploadBinaryFile(
      String uid, String remoteRelativePath, File localFile) async {
    if (simulateOffline) throw const SocketException('Offline');
    return 'users/$uid/$remoteRelativePath';
  }

  @override
  Future<File?> downloadBinaryFile(
      String uid, String remoteRelativePath, String destinationPath) async {
    if (simulateOffline) throw const SocketException('Offline');
    return null;
  }

  @override
  Future<void> deleteUserCloudData(String uid) async {
    _store.remove(uid);
  }
}

class _FakeAuthGateway implements AuthGateway {
  final _ctrl = StreamController<AuthAccount?>.broadcast();
  AuthAccount? _current;

  @override
  Stream<AuthAccount?> authStateChanges() => _ctrl.stream;

  @override
  AuthAccount? currentAccount() => _current;

  @override
  Future<AuthAccount?> signInWithGoogle({bool forceAccountChooser = false}) async {
    _current = forceAccountChooser
        ? const AuthAccount(
            uid: 'uid_account_2',
            email: 'utsav.work@example.com',
            displayName: 'Utsav Work',
          )
        : const AuthAccount(
            uid: 'uid_utsav_1',
            email: 'utsav@example.com',
            displayName: 'Utsav',
          );
    _ctrl.add(_current);
    return _current;
  }

  @override
  Future<void> signOut() async {
    _current = null;
    _ctrl.add(null);
  }

  @override
  Future<void> deleteAccount() async {
    _current = null;
    _ctrl.add(null);
  }

  @override
  Future<void> refreshSession() async {}
}

void main() {
  sqfliteFfiInit();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nbu_sync_backup_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Google Auth lifecycle: sign in, switch account, sign out preserves local notes', () async {
    final gateway = _FakeAuthGateway();
    final auth = AuthController(gateway: gateway);
    await auth.initialize();
    expect(auth.isSignedIn, isFalse);

    final ok = await auth.signInWithGoogle();
    expect(ok, isTrue);
    expect(auth.activeOwnerUid, 'uid_utsav_1');

    // Switch account
    await auth.signInWithGoogle(switchAccount: true);
    expect(auth.activeOwnerUid, 'uid_account_2');

    // Sign out returns cleanly to offline mode
    await auth.signOut();
    expect(auth.isSignedIn, isFalse);
    expect(auth.activeOwnerUid, AppDatabase.localOwnerUid);
    auth.dispose();
  });

  test('Cross-device sync (Device A -> Cloud -> Device B), offline disconnect & conflict detection', () async {
    final cloud = _SimulatedCloudTransport();

    // Device A (Samsung Galaxy Tab S)
    final dbA = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tempDir.path, 'device_a.db'),
    );
    final libA = LibraryController(db: dbA);
    await libA.setActiveOwner('uid_utsav_1');
    final syncA = CloudSyncController(db: dbA, transport: cloud);

    // Device A creates notebook offline first
    cloud.simulateOffline = true;
    final nb = await libA.createNotebook(title: 'S Pen Physics Derivations');
    final offlineAttempt = await syncA.syncNow(
      ownerUid: 'uid_utsav_1',
      consentGranted: true,
      bypassFirebaseCheck: true,
    );
    expect(offlineAttempt.succeeded, isFalse);

    // Reconnect and sync Device A -> Cloud
    cloud.simulateOffline = false;
    final upRes = await syncA.syncNow(
      ownerUid: 'uid_utsav_1',
      consentGranted: true,
      bypassFirebaseCheck: true,
    );
    expect(upRes.succeeded, isTrue);
    expect(upRes.uploaded, greaterThanOrEqualTo(1));

    // Device B (Second Android Tablet) signs in and downloads library
    final dbB = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tempDir.path, 'device_b.db'),
    );
    final libB = LibraryController(db: dbB);
    await libB.setActiveOwner('uid_utsav_1');
    final syncB = CloudSyncController(db: dbB, transport: cloud);

    final downRes = await syncB.syncNow(
      ownerUid: 'uid_utsav_1',
      consentGranted: true,
      bypassFirebaseCheck: true,
    );
    expect(downRes.succeeded, isTrue);
    expect(downRes.downloaded, greaterThanOrEqualTo(1));
    await libB.refreshAll();
    expect(libB.notebooks.length, 1);
    expect(libB.notebooks.first.title, 'S Pen Physics Derivations');

    // Simulate concurrent conflicting edits on both devices!
    await libB.updateNotebook(libB.notebooks.first.copyWith(title: 'Edited on Device B'));
    await syncB.syncNow(
      ownerUid: 'uid_utsav_1',
      consentGranted: true,
      bypassFirebaseCheck: true,
    );

    // Device A edits same notebook without having pulled Device B's change
    await libA.updateNotebook(nb.copyWith(title: 'Edited Concurrently on Device A'));
    final conflictRes = await syncA.syncNow(
      ownerUid: 'uid_utsav_1',
      consentGranted: true,
      bypassFirebaseCheck: true,
    );
    expect(conflictRes.conflictsDetected, 1);
    final conflicts = await dbA.getSyncConflicts('uid_utsav_1');
    expect(conflicts.length, 1);

    // Resolve conflict with 'both' so zero handwriting is ever lost
    await syncA.resolveConflict(conflicts.first, resolution: 'both');
    await libA.refreshAll();
    expect(libA.notebooks.length, 2);

    await dbA.close();
    await dbB.close();
    syncA.dispose();
    syncB.dispose();
  });

  test('Full .nbu backup, SHA-256 tamper validation, and restoration on a new device', () async {
    final dbOrigin = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tempDir.path, 'origin.db'),
    );
    final libOrigin = LibraryController(db: dbOrigin);
    await libOrigin.setActiveOwner('uid_utsav_1');
    final nb = await libOrigin.createNotebook(title: 'Thesis Notes');
    final pages = await libOrigin.getPages(nb.id);
    await libOrigin.savePage(
      nb,
      pages.first.copyWith(
        recognizedText: 'General Relativity Tensor Notes',
        strokes: const [
          StrokeModel(
            id: 's_backup',
            penType: PenType.fountain,
            colorValue: 0xFF1A2347,
            width: 2.8,
            points: [StrokePoint(x: 15, y: 25), StrokePoint(x: 95, y: 120)],
          ),
        ],
      ),
    );

    final backupDir = p.join(tempDir.path, 'backups');
    final backupSvc = BackupRestoreService(db: dbOrigin);
    final record = await backupSvc.createFullBackup(
      ownerUid: 'uid_utsav_1',
      customOutputDirectory: backupDir,
    );
    expect(record.isVerified, isTrue);
    expect(File(record.filePath).existsSync(), isTrue);

    // Restore onto a completely fresh simulated Android tablet
    final dbNewDevice = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tempDir.path, 'new_tablet.db'),
    );
    final restoreSvc = BackupRestoreService(db: dbNewDevice);
    final restoredCount = await restoreSvc.restoreBackup(
      filePath: record.filePath,
      targetOwnerUid: 'uid_utsav_1',
      assetsBaseDir: p.join(tempDir.path, 'new_assets'),
    );
    expect(restoredCount, 1);

    final restoredNotebooks = await dbNewDevice.getNotebooks('uid_utsav_1');
    expect(restoredNotebooks.length, 1);
    expect(restoredNotebooks.first.title, 'Thesis Notes');
    final restoredPages =
        await dbNewDevice.getPagesForNotebook(nb.id, 'uid_utsav_1');
    expect(restoredPages.first.strokes.length, 1);
    expect(restoredPages.first.recognizedText, 'General Relativity Tensor Notes');

    // Verify corrupted backup is rejected safely
    final corruptFile = File(p.join(backupDir, 'corrupt.nbu'));
    await corruptFile.writeAsString('not-a-valid-zip');
    final badCheck = await restoreSvc.validateBackupFile(corruptFile.path);
    expect(badCheck.isValid, isFalse);

    await dbOrigin.close();
    await dbNewDevice.close();
  });

  test('Firebase Firestore & Storage security rules enforce strict owner isolation', () {
    final fsRules = File('firestore.rules').readAsStringSync();
    final stRules = File('storage.rules').readAsStringSync();

    expect(fsRules, contains('allow read, write: if false;'));
    expect(fsRules, contains('request.auth != null && request.auth.uid == userId'));
    expect(stRules, contains('allow read, write: if false;'));
    expect(stRules, contains('request.auth != null && request.auth.uid == userId'));
  });
}
