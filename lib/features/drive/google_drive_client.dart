import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// Narrowest Google Drive scope for a visible user-owned folder:
/// Grants access ONLY to files & folders created by Notes by Utsav (`Notes by Utsav/`).
/// Cannot read, list, or modify any unrelated file in the user's Google Drive.
const String kGoogleDriveFileScope = 'https://www.googleapis.com/auth/drive.file';

class DriveAuthExpiredException implements Exception {
  const DriveAuthExpiredException(this.message);
  final String message;
  @override
  String toString() => message;
}

class DriveQuotaExceededException implements Exception {
  const DriveQuotaExceededException(this.message);
  final String message;
  @override
  String toString() => message;
}

class DriveNetworkException implements Exception {
  const DriveNetworkException(this.message);
  final String message;
  @override
  String toString() => message;
}

class DriveAccountProfile {
  const DriveAccountProfile({
    required this.id,
    required this.email,
    required this.displayName,
    this.photoUrl,
  });

  final String id;
  final String email;
  final String displayName;
  final String? photoUrl;
}

class DriveStorageQuota {
  const DriveStorageQuota({
    required this.usageBytes,
    required this.limitBytes,
  });

  final int usageBytes;
  final int limitBytes;

  int get availableBytes => limitBytes > usageBytes ? limitBytes - usageBytes : 0;

  double get usedGb => usageBytes / (1024 * 1024 * 1024);
  double get limitGb => limitBytes / (1024 * 1024 * 1024);
  double get availableGb => availableBytes / (1024 * 1024 * 1024);
}

class DriveFileMeta {
  const DriveFileMeta({
    required this.id,
    required this.name,
    this.mimeType = 'application/octet-stream',
    this.sizeBytes = 0,
    this.modifiedTime,
    this.appProperties = const {},
  });

  final String id;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final DateTime? modifiedTime;
  final Map<String, String> appProperties;

  factory DriveFileMeta.fromJson(Map<String, dynamic> json) {
    final propsRaw = json['appProperties'] as Map<String, dynamic>?;
    return DriveFileMeta(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      mimeType: json['mimeType']?.toString() ?? 'application/octet-stream',
      sizeBytes: int.tryParse(json['size']?.toString() ?? '0') ?? 0,
      modifiedTime: json['modifiedTime'] != null
          ? DateTime.tryParse(json['modifiedTime'].toString())
          : null,
      appProperties: propsRaw == null
          ? const {}
          : propsRaw.map((k, v) => MapEntry(k, v.toString())),
    );
  }
}

/// Abstract Google Drive transport implemented by [GoogleDriveRestClient] for
/// production Android devices and by an in-memory twin for automated multi-device tests.
abstract class GoogleDriveApiClient {
  DriveAccountProfile? get connectedAccount;

  Future<DriveAccountProfile?> restoreSessionSilently();
  Future<DriveAccountProfile?> connectGoogleAccount();
  Future<void> disconnectGoogleAccount();

  Future<DriveStorageQuota?> fetchStorageQuota();
  Future<String> ensureFolder(String name, {String? parentId});
  Future<List<DriveFileMeta>> listFiles(String folderId);
  Future<DriveFileMeta> uploadFile({
    required String folderId,
    required String name,
    required Uint8List bytes,
    required String mimeType,
    String? existingFileId,
    Map<String, String> appProperties = const {},
  });
  Future<Uint8List> downloadFileBytes(String fileId);
}

/// Official Google Drive REST API v3 client backed by Google Sign-In OAuth (`drive.file`).
/// Never hardcodes credentials, API keys, or OAuth tokens.
class GoogleDriveRestClient implements GoogleDriveApiClient {
  GoogleDriveRestClient({
    GoogleSignIn? googleSignIn,
    http.Client? httpClient,
  })  : _googleSignIn = googleSignIn ??
            GoogleSignIn(
              scopes: const ['email', 'profile', kGoogleDriveFileScope],
            ),
        _httpClient = httpClient;

  static const _driveApiBase = 'https://www.googleapis.com/drive/v3';
  static const _driveUploadBase = 'https://www.googleapis.com/upload/drive/v3';

  final GoogleSignIn _googleSignIn;
  final http.Client? _httpClient;
  GoogleSignInAccount? _googleAccount;

  @override
  DriveAccountProfile? get connectedAccount {
    final a = _googleAccount;
    if (a == null) return null;
    return DriveAccountProfile(
      id: a.id,
      email: a.email,
      displayName: a.displayName ?? a.email,
      photoUrl: a.photoUrl,
    );
  }

  @override
  Future<DriveAccountProfile?> restoreSessionSilently() async {
    try {
      _googleAccount = await _googleSignIn.signInSilently();
      return connectedAccount;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<DriveAccountProfile?> connectGoogleAccount() async {
    final account = await _googleSignIn.signIn();
    if (account == null) return null;
    final granted = await _googleSignIn.requestScopes([kGoogleDriveFileScope]);
    if (!granted) {
      throw const DriveAuthExpiredException(
        'Google Drive file permission was not granted. Connect again and allow Notes by Utsav to manage its own Drive folder.',
      );
    }
    _googleAccount = account;
    return connectedAccount;
  }

  @override
  Future<void> disconnectGoogleAccount() async {
    try {
      await _googleSignIn.signOut();
    } finally {
      _googleAccount = null;
    }
  }

  Future<Map<String, String>> _authHeaders({bool forceRefresh = false}) async {
    if (forceRefresh || _googleAccount == null) {
      _googleAccount = await _googleSignIn.signInSilently();
    }
    final acct = _googleAccount;
    if (acct == null) {
      throw const DriveAuthExpiredException(
        'Google Drive authorization expired. Reconnect your Google account in Settings → Cloud Backup & Sync.',
      );
    }
    return acct.authHeaders;
  }

  Future<http.Response> _sendAuthorized(
    Future<http.Response> Function(http.Client client, Map<String, String> headers)
        call,
  ) async {
    final client = _httpClient ?? http.Client();
    try {
      var headers = await _authHeaders();
      var resp = await call(client, headers).timeout(const Duration(seconds: 25));

      // Attempt one silent OAuth token refresh on HTTP 401 before failing.
      if (resp.statusCode == 401) {
        headers = await _authHeaders(forceRefresh: true);
        resp = await call(client, headers).timeout(const Duration(seconds: 25));
      }

      _throwOnHttpError(resp);
      return resp;
    } on SocketException catch (e) {
      throw DriveNetworkException('Offline or unreachable: ${e.message}');
    } on http.ClientException catch (e) {
      throw DriveNetworkException('Network error: ${e.message}');
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  void _throwOnHttpError(http.Response resp) {
    if (resp.statusCode >= 200 && resp.statusCode < 300) return;
    if (resp.statusCode == 401) {
      throw const DriveAuthExpiredException(
        'Google Drive session expired. Please reconnect your Google account.',
      );
    }
    final bodyLower = resp.body.toLowerCase();
    if (resp.statusCode == 403 &&
        (bodyLower.contains('storagequotaexceeded') ||
            bodyLower.contains('quota'))) {
      throw const DriveQuotaExceededException(
        'Google Drive storage is full. Free up Drive space and tap Sync Now — your local notes remain completely safe.',
      );
    }
    throw DriveNetworkException(
      'Google Drive API error (HTTP ${resp.statusCode}): ${resp.body}',
    );
  }

  @override
  Future<DriveStorageQuota?> fetchStorageQuota() async {
    final resp = await _sendAuthorized(
      (client, headers) => client.get(
        Uri.parse('$_driveApiBase/about?fields=storageQuota'),
        headers: headers,
      ),
    );
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final q = data['storageQuota'] as Map<String, dynamic>?;
    if (q == null) return null;
    return DriveStorageQuota(
      usageBytes: int.tryParse(q['usage']?.toString() ?? '0') ?? 0,
      limitBytes: int.tryParse(q['limit']?.toString() ?? '0') ?? 0,
    );
  }

  @override
  Future<String> ensureFolder(String name, {String? parentId}) async {
    final escaped = name.replaceAll("'", "\\'");
    final parentClause = parentId != null ? " and '$parentId' in parents" : '';
    final query =
        "name = '$escaped' and mimeType = 'application/vnd.google-apps.folder' and trashed = false$parentClause";

    final listResp = await _sendAuthorized(
      (client, headers) => client.get(
        Uri.parse(
          '$_driveApiBase/files?q=${Uri.encodeQueryComponent(query)}&fields=files(id,name)&spaces=drive',
        ),
        headers: headers,
      ),
    );
    final listJson = jsonDecode(listResp.body) as Map<String, dynamic>;
    final files = listJson['files'] as List<dynamic>? ?? const [];
    if (files.isNotEmpty) {
      return (files.first as Map<String, dynamic>)['id'].toString();
    }

    final metadata = <String, dynamic>{
      'name': name,
      'mimeType': 'application/vnd.google-apps.folder',
      if (parentId != null) 'parents': [parentId],
    };
    final createResp = await _sendAuthorized(
      (client, headers) => client.post(
        Uri.parse('$_driveApiBase/files?fields=id'),
        headers: {
          ...headers,
          'Content-Type': 'application/json; charset=UTF-8',
        },
        body: jsonEncode(metadata),
      ),
    );
    final created = jsonDecode(createResp.body) as Map<String, dynamic>;
    return created['id'].toString();
  }

  @override
  Future<List<DriveFileMeta>> listFiles(String folderId) async {
    final query = "'$folderId' in parents and trashed = false";
    final resp = await _sendAuthorized(
      (client, headers) => client.get(
        Uri.parse(
          '$_driveApiBase/files?q=${Uri.encodeQueryComponent(query)}&fields=files(id,name,mimeType,size,modifiedTime,appProperties)&pageSize=1000',
        ),
        headers: headers,
      ),
    );
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final raw = json['files'] as List<dynamic>? ?? const [];
    return raw
        .map((e) => DriveFileMeta.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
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
    const boundary = 'notes_by_utsav_drive_multipart_v111';
    final meta = <String, dynamic>{
      'name': name,
      if (existingFileId == null) 'parents': [folderId],
      if (appProperties.isNotEmpty) 'appProperties': appProperties,
    };

    final bodyBuilder = BytesBuilder();
    bodyBuilder.add(utf8.encode('--$boundary\r\n'));
    bodyBuilder.add(utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'));
    bodyBuilder.add(utf8.encode('${jsonEncode(meta)}\r\n'));
    bodyBuilder.add(utf8.encode('--$boundary\r\n'));
    bodyBuilder.add(utf8.encode('Content-Type: $mimeType\r\n\r\n'));
    bodyBuilder.add(bytes);
    bodyBuilder.add(utf8.encode('\r\n--$boundary--\r\n'));
    final payload = bodyBuilder.takeBytes();

    final uri = existingFileId == null
        ? Uri.parse(
            '$_driveUploadBase/files?uploadType=multipart&fields=id,name,mimeType,size,modifiedTime,appProperties')
        : Uri.parse(
            '$_driveUploadBase/files/$existingFileId?uploadType=multipart&fields=id,name,mimeType,size,modifiedTime,appProperties');

    final resp = await _sendAuthorized((client, headers) {
      final merged = {
        ...headers,
        'Content-Type': 'multipart/related; boundary=$boundary',
      };
      return existingFileId == null
          ? client.post(uri, headers: merged, body: payload)
          : client.patch(uri, headers: merged, body: payload);
    });

    return DriveFileMeta.fromJson(
      Map<String, dynamic>.from(jsonDecode(resp.body) as Map),
    );
  }

  @override
  Future<Uint8List> downloadFileBytes(String fileId) async {
    final resp = await _sendAuthorized(
      (client, headers) => client.get(
        Uri.parse('$_driveApiBase/files/$fileId?alt=media'),
        headers: headers,
      ),
    );
    return resp.bodyBytes;
  }
}
