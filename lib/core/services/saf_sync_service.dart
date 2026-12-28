import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../database/app_database.dart';
import '../models/models.dart';
import 'settings_service.dart';

/// User-selected sync folder destination shown on the Welcome screen and in Settings.
enum SyncFolderProvider {
  googleDrive('Google Drive'),
  oneDrive('OneDrive'),
  localSynced('Local / Synced Folder');

  const SyncFolderProvider(this.label);
  final String label;

  static SyncFolderProvider? fromName(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final p in SyncFolderProvider.values) {
      if (p.name == name) return p;
    }
    return null;
  }
}

/// Thrown when Android's persisted SAF tree URI permission has been revoked or
/// the chosen directory is no longer writable.
class SafPermissionException implements Exception {
  const SafPermissionException(this.message);
  final String message;

  @override
  String toString() => 'SafPermissionException: $message';
}

/// Result returned when the user selects a directory via Android's
/// `ACTION_OPEN_DOCUMENT_TREE`.
class SafFolderGrant {
  const SafFolderGrant({
    required this.uri,
    required this.displayName,
  });

  final String uri;
  final String displayName;
}

/// Platform abstraction for Android Storage Access Framework (SAF) operations,
/// allowing both live Android tablet execution and automated unit/widget tests.
abstract class SafPlatformBridge {
  Future<SafFolderGrant?> pickSyncFolder();
  Future<bool> hasPersistedPermission(String treeUri);
  Future<void> writeNoteFile({
    required String treeUri,
    required String fileName,
    required String content,
  });
  Future<void> deleteNoteFile({
    required String treeUri,
    required String fileName,
  });
  Future<void> releaseSyncFolder(String treeUri);
}

class MethodChannelSafPlatformBridge implements SafPlatformBridge {
  const MethodChannelSafPlatformBridge();

  static const _channel = MethodChannel('com.utsav.notesbyutsav/saf_sync');

  @override
  Future<SafFolderGrant?> pickSyncFolder() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('pickSyncFolder');
      if (res == null) return null;
      final uri = res['uri']?.toString() ?? '';
      if (uri.isEmpty) return null;
      return SafFolderGrant(
        uri: uri,
        displayName: res['displayName']?.toString() ?? 'Sync Folder',
      );
    } on PlatformException catch (e) {
      if (e.code == 'SAF_PERMISSION_REVOKED') {
        throw SafPermissionException(e.message ?? 'Folder permission was revoked.');
      }
      rethrow;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> hasPersistedPermission(String treeUri) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'hasPersistedPermission',
        {'treeUri': treeUri},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> writeNoteFile({
    required String treeUri,
    required String fileName,
    required String content,
  }) async {
    try {
      await _channel.invokeMethod<bool>('writeNoteFile', {
        'treeUri': treeUri,
        'fileName': fileName,
        'content': content,
      });
    } on PlatformException catch (e) {
      if (e.code == 'SAF_PERMISSION_REVOKED') {
        throw SafPermissionException(
          e.message ?? 'Sync folder access was revoked. Please re-pick your folder.',
        );
      }
      rethrow;
    } on MissingPluginException {
      // Non-Android desktop/test environment: safely no-op.
    }
  }

  @override
  Future<void> deleteNoteFile({
    required String treeUri,
    required String fileName,
  }) async {
    try {
      await _channel.invokeMethod<bool>('deleteNoteFile', {
        'treeUri': treeUri,
        'fileName': fileName,
      });
    } on PlatformException catch (e) {
      if (e.code == 'SAF_PERMISSION_REVOKED') {
        throw SafPermissionException(
          e.message ?? 'Sync folder access was revoked. Please re-pick your folder.',
        );
      }
      rethrow;
    } on MissingPluginException {
      // Safely no-op outside Android.
    }
  }

  @override
  Future<void> releaseSyncFolder(String treeUri) async {
    try {
      await _channel.invokeMethod<bool>('releaseSyncFolder', {'treeUri': treeUri});
    } catch (_) {
      // Safely ignore.
    }
  }
}

/// Manages persistent Android SAF sync-folder mirroring for Notes by Utsav.
///
/// Whenever a notebook is created, edited, or deleted, a portable `.nbu.json`
/// mirror file is written to or removed from the user's persisted SAF folder
/// (e.g. `Documents/NotesSync` linked via FolderSync, Autosync, or Syncthing).
class SafSyncController extends ChangeNotifier {
  SafSyncController({
    required this.settingsController,
    SafPlatformBridge? bridge,
  }) : _bridge = bridge ?? const MethodChannelSafPlatformBridge();

  final SettingsController settingsController;
  final SafPlatformBridge _bridge;

  bool _isBusy = false;
  bool _permissionRevoked = false;
  String? _lastError;
  DateTime? _lastSyncedAt;

  bool get isBusy => _isBusy;
  bool get permissionRevoked => _permissionRevoked;
  String? get lastError => _lastError;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  String get folderUri => settingsController.settings.syncFolderUri;
  String get folderName => settingsController.settings.syncFolderName;
  SyncFolderProvider? get provider =>
      SyncFolderProvider.fromName(settingsController.settings.syncFolderProvider);
  bool get isConfigured => folderUri.isNotEmpty;

  static String fileNameForNotebook(String notebookId) {
    final safeId = notebookId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'note_$safeId.nbu.json';
  }

  /// Verifies that a previously persisted SAF tree URI is still writable.
  Future<bool> verifyPersistedAccess() async {
    if (!isConfigured) return false;
    final ok = await _bridge.hasPersistedPermission(folderUri);
    _permissionRevoked = !ok;
    if (!ok) {
      _lastError =
          'Sync folder permission expired or was revoked. Please re-pick your sync folder.';
    } else {
      _lastError = null;
    }
    notifyListeners();
    return ok;
  }

  /// Launches Android's `ACTION_OPEN_DOCUMENT_TREE` and persists the returned
  /// folder URI + display name + chosen provider across restarts.
  Future<SafFolderGrant?> pickSyncFolder(SyncFolderProvider chosenProvider) async {
    _isBusy = true;
    _lastError = null;
    notifyListeners();
    try {
      final grant = await _bridge.pickSyncFolder();
      if (grant == null) return null;
      await settingsController.update(
        settingsController.settings.copyWith(
          syncFolderUri: grant.uri,
          syncFolderName: grant.displayName,
          syncFolderProvider: chosenProvider.name,
        ),
      );
      _permissionRevoked = false;
      _lastError = null;
      return grant;
    } on SafPermissionException catch (e) {
      _permissionRevoked = true;
      _lastError = e.message;
      return null;
    } catch (e) {
      _lastError = 'Could not select sync folder: $e';
      return null;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Disconnects the persisted SAF sync folder and releases its URI grant.
  Future<void> disconnectFolder() async {
    final existing = folderUri;
    if (existing.isNotEmpty) {
      await _bridge.releaseSyncFolder(existing);
    }
    await settingsController.update(
      settingsController.settings.copyWith(
        syncFolderUri: '',
        syncFolderName: '',
        syncFolderProvider: '',
      ),
    );
    _permissionRevoked = false;
    _lastError = null;
    notifyListeners();
  }

  /// Mirrors a created or updated notebook (with its pages) to the SAF folder.
  Future<bool> mirrorNotebook(
    NotebookModel notebook,
    List<PageModel> pages,
  ) async {
    if (!isConfigured) return false;
    try {
      final payload = jsonEncode({
        'format': 'notes_by_utsav_saf_mirror_v1',
        'exportedAt': DateTime.now().toIso8601String(),
        'notebook': notebook.toDbMap(),
        'pages': pages.map((p) => p.toDbMap()).toList(),
      });
      await _bridge.writeNoteFile(
        treeUri: folderUri,
        fileName: fileNameForNotebook(notebook.id),
        content: payload,
      );
      _permissionRevoked = false;
      _lastError = null;
      _lastSyncedAt = DateTime.now();
      notifyListeners();
      return true;
    } on SafPermissionException catch (e) {
      _permissionRevoked = true;
      _lastError = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _lastError = 'Mirror write failed: $e';
      notifyListeners();
      return false;
    }
  }

  /// Deletes the mirrored file from the SAF folder when a notebook is deleted.
  Future<bool> deleteMirroredNotebook(String notebookId) async {
    if (!isConfigured) return false;
    try {
      await _bridge.deleteNoteFile(
        treeUri: folderUri,
        fileName: fileNameForNotebook(notebookId),
      );
      _permissionRevoked = false;
      _lastError = null;
      _lastSyncedAt = DateTime.now();
      notifyListeners();
      return true;
    } on SafPermissionException catch (e) {
      _permissionRevoked = true;
      _lastError = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _lastError = 'Mirror delete failed: $e';
      notifyListeners();
      return false;
    }
  }

  /// Mirrors all active notebooks for [ownerUid] into the persisted SAF folder.
  Future<int> syncAllNotebooks(AppDatabase db, String ownerUid) async {
    if (!isConfigured) return 0;
    _isBusy = true;
    notifyListeners();
    int synced = 0;
    try {
      final notebooks = await db.getNotebooks(ownerUid);
      for (final nb in notebooks) {
        final pages = await db.getPagesForNotebook(nb.id, ownerUid);
        final ok = await mirrorNotebook(nb, pages);
        if (ok) {
          synced++;
        } else if (_permissionRevoked) {
          break;
        }
      }
      return synced;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }
}
