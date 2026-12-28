import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:bonsoir/bonsoir.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';
import '../../core/branding/app_branding.dart';
import '../../core/database/app_database.dart';
import '../../core/models/models.dart';

enum WifiSyncStatus {
  idle('Idle'),
  discovering('Discovering peers…'),
  syncing('Syncing over Wi-Fi…'),
  synced('Synced'),
  error('Sync Error');

  const WifiSyncStatus(this.label);
  final String label;
}

/// Manifest entry exchanged at `GET /manifest` for delta synchronization.
class WifiManifestEntry {
  const WifiManifestEntry({
    required this.id,
    required this.filename,
    required this.updatedAt,
    required this.checksum,
    this.isDeleted = false,
    this.version = 1,
  });

  final String id;
  final String filename;
  final DateTime updatedAt;
  final String checksum;
  final bool isDeleted;
  final int version;

  Map<String, dynamic> toJson() => {
        'id': id,
        'filename': filename,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'checksum': checksum,
        'isDeleted': isDeleted,
        'version': version,
      };

  factory WifiManifestEntry.fromJson(Map<String, dynamic> json) =>
      WifiManifestEntry(
        id: json['id'] as String? ?? '',
        filename: json['filename'] as String? ?? '',
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        checksum: json['checksum'] as String? ?? '',
        isDeleted: json['isDeleted'] as bool? ?? false,
        version: (json['version'] as num?)?.toInt() ?? 1,
      );
}

/// Deterministic delta plan computed between local and remote manifests.
class WifiSyncPlan {
  const WifiSyncPlan({
    required this.toPull,
    required this.toPush,
    required this.toDeleteLocal,
    required this.toDeleteRemote,
  });

  final List<String> toPull;
  final List<String> toPush;
  final List<String> toDeleteLocal;
  final List<String> toDeleteRemote;

  bool get isEmpty =>
      toPull.isEmpty &&
      toPush.isEmpty &&
      toDeleteLocal.isEmpty &&
      toDeleteRemote.isEmpty;
}

/// Pure, unit-testable delta comparison engine using last-write-wins by
/// `updatedAt` timestamp with tombstone propagation and duplicate prevention.
class WifiDeltaSyncEngine {
  WifiDeltaSyncEngine._();

  static WifiSyncPlan computePlan({
    required List<WifiManifestEntry> local,
    required List<WifiManifestEntry> remote,
  }) {
    final localMap = {for (final e in local) e.id: e};
    final remoteMap = {for (final e in remote) e.id: e};
    final allIds = <String>{...localMap.keys, ...remoteMap.keys};

    final toPull = <String>[];
    final toPush = <String>[];
    final toDeleteLocal = <String>[];
    final toDeleteRemote = <String>[];

    for (final id in allIds) {
      final l = localMap[id];
      final r = remoteMap[id];

      if (l == null && r != null) {
        if (!r.isDeleted) {
          toPull.add(id);
        }
        continue;
      }
      if (r == null && l != null) {
        if (!l.isDeleted) {
          toPush.add(id);
        }
        continue;
      }
      if (l == null || r == null) continue;

      // Identical checksum and deletion state -> already in sync (no duplicates).
      if (l.isDeleted == r.isDeleted &&
          l.checksum.isNotEmpty &&
          l.checksum == r.checksum) {
        continue;
      }

      final cmp = l.updatedAt.toUtc().compareTo(r.updatedAt.toUtc());
      if (cmp < 0) {
        // Remote is newer
        if (r.isDeleted) {
          if (!l.isDeleted) toDeleteLocal.add(id);
        } else {
          toPull.add(id);
        }
      } else if (cmp > 0) {
        // Local is newer
        if (l.isDeleted) {
          if (!r.isDeleted) toDeleteRemote.add(id);
        } else {
          toPush.add(id);
        }
      }
    }

    return WifiSyncPlan(
      toPull: toPull,
      toPush: toPush,
      toDeleteLocal: toDeleteLocal,
      toDeleteRemote: toDeleteRemote,
    );
  }
}

/// Persisted trusted device paired via one-time 4-digit PIN.
class TrustedWifiPeer {
  const TrustedWifiPeer({
    required this.deviceId,
    required this.deviceName,
    required this.sharedSecret,
    required this.pairedAt,
  });

  final String deviceId;
  final String deviceName;
  final String sharedSecret;
  final DateTime pairedAt;

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'sharedSecret': sharedSecret,
        'pairedAt': pairedAt.toIso8601String(),
      };

  factory TrustedWifiPeer.fromJson(Map<String, dynamic> json) =>
      TrustedWifiPeer(
        deviceId: json['deviceId'] as String? ?? '',
        deviceName: json['deviceName'] as String? ?? 'Notes Device',
        sharedSecret: json['sharedSecret'] as String? ?? '',
        pairedAt: DateTime.tryParse(json['pairedAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// Live peer discovered over local Wi-Fi mDNS (`_notesbyutsav._tcp`).
class DiscoveredWifiPeer {
  const DiscoveredWifiPeer({
    required this.deviceId,
    required this.deviceName,
    required this.host,
    required this.port,
    required this.appVersion,
    required this.schemaVersion,
  });

  final String deviceId;
  final String deviceName;
  final String host;
  final int port;
  final String appVersion;
  final int schemaVersion;

  Uri uri(String path) => Uri(scheme: 'http', host: host, port: port, path: path);
}

/// Local Wi-Fi Auto-Sync controller using `bonsoir` mDNS (`_notesbyutsav._tcp`)
/// and an embedded `shelf` + `shelf_router` HTTP delta-sync server.
///
/// Zero cloud, zero login, and never serves note data to unpaired devices.
class WifiSyncController extends ChangeNotifier {
  WifiSyncController({
    required this.db,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  static const String serviceType = '_notesbyutsav._tcp';
  static const String _deviceIdKey = 'notes_by_utsav_wifi_device_id_v1';
  static const String _trustedPeersKey = 'notes_by_utsav_wifi_trusted_peers_v1';
  static const _uuid = Uuid();

  final AppDatabase db;
  final http.Client _http;

  String _deviceId = '';
  String _deviceName = 'Notes by Utsav Tablet';
  String Function() _activeOwnerProvider = () => AppDatabase.localOwnerUid;
  bool Function() _autoSyncEnabledProvider = () => true;
  Future<void> Function()? _onDataMerged;

  HttpServer? _server;
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _discoverySub;

  WifiSyncStatus _status = WifiSyncStatus.idle;
  DateTime? _lastSyncedAt;
  String? _lastError;
  String? _activePairingPin;
  DateTime? _pairingPinExpiresAt;
  bool _syncInFlight = false;
  bool _disposed = false;

  final Map<String, TrustedWifiPeer> _trustedPeers = {};
  final Map<String, DiscoveredWifiPeer> _discoveredPeers = {};

  String get deviceId => _deviceId;
  String get deviceName => _deviceName;
  int? get listeningPort => _server?.port;
  WifiSyncStatus get status => _status;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  String? get lastError => _lastError;
  String? get activePairingPin =>
      (_pairingPinExpiresAt != null && DateTime.now().isBefore(_pairingPinExpiresAt!))
          ? _activePairingPin
          : null;
  List<TrustedWifiPeer> get trustedPeers =>
      _trustedPeers.values.toList(growable: false);
  List<DiscoveredWifiPeer> get discoveredPeers =>
      _discoveredPeers.values.toList(growable: false);

  bool isPeerTrusted(String peerDeviceId) =>
      _trustedPeers.containsKey(peerDeviceId);

  Future<void> initialize({
    required String Function() activeOwnerProvider,
    required bool Function() autoSyncEnabledProvider,
    Future<void> Function()? onDataMerged,
    String? customDeviceName,
  }) async {
    _activeOwnerProvider = activeOwnerProvider;
    _autoSyncEnabledProvider = autoSyncEnabledProvider;
    _onDataMerged = onDataMerged;

    final prefs = await SharedPreferences.getInstance();
    _deviceId = prefs.getString(_deviceIdKey) ?? '';
    if (_deviceId.isEmpty) {
      _deviceId = _uuid.v4();
      await prefs.setString(_deviceIdKey, _deviceId);
    }
    _deviceName = customDeviceName ??
        (Platform.isAndroid ? 'Galaxy Tablet (${_deviceId.substring(0, 4)})' : 'Notes Device');

    final rawPeers = prefs.getString(_trustedPeersKey);
    if (rawPeers != null && rawPeers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPeers) as List<dynamic>;
        _trustedPeers.clear();
        for (final item in decoded) {
          final peer =
              TrustedWifiPeer.fromJson(Map<String, dynamic>.from(item as Map));
          if (peer.deviceId.isNotEmpty && peer.sharedSecret.isNotEmpty) {
            _trustedPeers[peer.deviceId] = peer;
          }
        }
      } catch (_) {}
    }

    await start();
  }

  /// Generates a one-time 4-digit pairing PIN valid for 5 minutes.
  String generatePairingPin() {
    final rng = Random.secure();
    final pin = (1000 + rng.nextInt(9000)).toString();
    _activePairingPin = pin;
    _pairingPinExpiresAt = DateTime.now().add(const Duration(minutes: 5));
    notifyListeners();
    return pin;
  }

  Future<void> _persistTrustedPeers() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _trustedPeersKey,
      jsonEncode(_trustedPeers.values.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> unpairPeer(String peerDeviceId) async {
    _trustedPeers.remove(peerDeviceId);
    await _persistTrustedPeers();
    notifyListeners();
  }

  /// Starts the embedded `shelf` HTTP server and mDNS broadcast + discovery.
  Future<void> start() async {
    if (_server != null) return;
    try {
      final router = _buildRouter();
      final handler = const shelf.Pipeline().addHandler(router.call);
      _server = await shelf_io.serve(handler, InternetAddress.anyIPv4, 0);

      if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isLinux) {
        await _startBonsoir(_server!.port);
      }
      _status = WifiSyncStatus.discovering;
      _lastError = null;
      notifyListeners();
    } catch (e) {
      _status = WifiSyncStatus.error;
      _lastError = 'Wi-Fi sync startup failed: $e';
      notifyListeners();
    }
  }

  /// Stops sockets and mDNS cleanly (called on app pause or dispose).
  Future<void> stop({bool notify = true}) async {
    await _discoverySub?.cancel();
    _discoverySub = null;
    try {
      await _discovery?.stop();
    } catch (_) {}
    _discovery = null;
    try {
      await _broadcast?.stop();
    } catch (_) {}
    _broadcast = null;
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    _discoveredPeers.clear();
    _status = WifiSyncStatus.idle;
    if (notify && !_disposed) {
      notifyListeners();
    }
  }

  Future<void> _startBonsoir(int port) async {
    try {
      final service = BonsoirService(
        name: _deviceName,
        type: serviceType,
        port: port,
        attributes: {
          'deviceId': _deviceId,
          'deviceName': _deviceName,
          'appVersion': UtsavBrand.appVersion,
          'schemaVersion': '${AppDatabase.currentSchemaVersion}',
        },
      );
      _broadcast = BonsoirBroadcast(service: service);
      await _broadcast!.ready;
      await _broadcast!.start();

      _discovery = BonsoirDiscovery(type: serviceType);
      await _discovery!.ready;
      _discoverySub = _discovery!.eventStream?.listen(_handleDiscoveryEvent);
      await _discovery!.start();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[WifiSync] mDNS unavailable in this environment: $e');
      }
    }
  }

  void _handleDiscoveryEvent(BonsoirDiscoveryEvent event) {
    final service = event.service;
    if (service == null) return;
    final attrs = service.attributes;
    final remoteId = attrs['deviceId'] ?? '';
    if (remoteId.isEmpty || remoteId == _deviceId) return;

    if (event.type == BonsoirDiscoveryEventType.discoveryServiceResolved) {
      final resolved = service as ResolvedBonsoirService;
      final host = resolved.host;
      if (host == null || host.isEmpty) return;
      final peer = DiscoveredWifiPeer(
        deviceId: remoteId,
        deviceName: attrs['deviceName'] ?? service.name,
        host: host,
        port: resolved.port,
        appVersion: attrs['appVersion'] ?? '2.1.0',
        schemaVersion: int.tryParse(attrs['schemaVersion'] ?? '3') ?? 3,
      );
      _discoveredPeers[remoteId] = peer;
      notifyListeners();

      // Quiet background delta sync automatically when a trusted peer appears.
      if (_trustedPeers.containsKey(remoteId) && _autoSyncEnabledProvider()) {
        unawaited(syncWithPeer(peer));
      }
    } else if (event.type == BonsoirDiscoveryEventType.discoveryServiceLost) {
      _discoveredPeers.remove(remoteId);
      notifyListeners();
    }
  }

  // ==================== AUTH & EMBEDDED SHELF SERVER ====================

  static String _computeAuthToken(String sharedSecret, String deviceId) {
    return Hmac(sha256, utf8.encode(sharedSecret))
        .convert(utf8.encode(deviceId))
        .toString();
  }

  bool _isAuthorizedRequest(shelf.Request req) {
    final peerId = req.headers['x-nbu-device-id'] ?? '';
    final token = req.headers['x-nbu-auth'] ?? '';
    final peer = _trustedPeers[peerId];
    if (peer == null) return false;
    return token == _computeAuthToken(peer.sharedSecret, peerId);
  }

  Router _buildRouter() {
    final r = Router();

    r.post('/pair', (shelf.Request req) async {
      final currentPin = activePairingPin;
      if (currentPin == null) {
        return shelf.Response.forbidden(
          jsonEncode({'error': 'Pairing mode is not active on this device.'}),
          headers: {'content-type': 'application/json'},
        );
      }
      final body = jsonDecode(await req.readAsString()) as Map<String, dynamic>;
      final pin = body['pin']?.toString().trim() ?? '';
      final remoteId = body['deviceId']?.toString() ?? '';
      final remoteName = body['deviceName']?.toString() ?? 'Notes Device';
      if (pin != currentPin || remoteId.isEmpty) {
        return shelf.Response.forbidden(
          jsonEncode({'error': 'Invalid 4-digit pairing PIN.'}),
          headers: {'content-type': 'application/json'},
        );
      }
      // Consume one-time PIN and issue a random 256-bit shared secret.
      _activePairingPin = null;
      _pairingPinExpiresAt = null;
      final rng = Random.secure();
      final secretBytes = List<int>.generate(32, (_) => rng.nextInt(256));
      final secret = base64UrlEncode(secretBytes);
      _trustedPeers[remoteId] = TrustedWifiPeer(
        deviceId: remoteId,
        deviceName: remoteName,
        sharedSecret: secret,
        pairedAt: DateTime.now(),
      );
      await _persistTrustedPeers();
      notifyListeners();

      return shelf.Response.ok(
        jsonEncode({
          'deviceId': _deviceId,
          'deviceName': _deviceName,
          'sharedSecret': secret,
        }),
        headers: {'content-type': 'application/json'},
      );
    });

    r.get('/manifest', (shelf.Request req) async {
      if (!_isAuthorizedRequest(req)) {
        return shelf.Response(
          401,
          body: jsonEncode({'error': 'Unpaired device — pairing PIN required.'}),
          headers: {'content-type': 'application/json'},
        );
      }
      final entries = await buildLocalManifest();
      return shelf.Response.ok(
        jsonEncode({'entries': entries.map((e) => e.toJson()).toList()}),
        headers: {'content-type': 'application/json'},
      );
    });

    r.get('/notes/<id>', (shelf.Request req, String id) async {
      if (!_isAuthorizedRequest(req)) {
        return shelf.Response(401, body: 'Unauthorized');
      }
      final owner = _activeOwnerProvider();
      final nb = await db.getNotebookById(id, owner);
      if (nb == null) {
        return shelf.Response.notFound(jsonEncode({'error': 'Note not found'}));
      }
      final pages = await db.getPagesForNotebook(id, owner);
      return shelf.Response.ok(
        jsonEncode({
          'notebook': nb.toDbMap(),
          'pages': pages.map((p) => p.toDbMap()).toList(),
        }),
        headers: {'content-type': 'application/json'},
      );
    });

    r.post('/notes/<id>', (shelf.Request req, String id) async {
      if (!_isAuthorizedRequest(req)) {
        return shelf.Response(401, body: 'Unauthorized');
      }
      final body = jsonDecode(await req.readAsString()) as Map<String, dynamic>;
      if (body['tombstone'] == true) {
        await db.softDeleteNotebook(id, _activeOwnerProvider());
        await _onDataMerged?.call();
        return shelf.Response.ok(jsonEncode({'status': 'deleted'}));
      }
      await _mergeIncomingNotebookPayload(body);
      await _onDataMerged?.call();
      return shelf.Response.ok(jsonEncode({'status': 'merged'}));
    });

    return r;
  }

  /// Builds local manifest including both active notebooks and trashed tombstones.
  Future<List<WifiManifestEntry>> buildLocalManifest() async {
    final owner = _activeOwnerProvider();
    final active = await db.getNotebooks(owner, deletedOnly: false);
    final trashed = await db.getNotebooks(owner, deletedOnly: true);
    final entries = <WifiManifestEntry>[];
    for (final nb in [...active, ...trashed]) {
      final pages = await db.getPagesForNotebook(nb.id, owner);
      final combinedChecksum = computeSha256(jsonEncode({
        'nb': nb.checksum,
        'pages': pages.map((p) => p.checksum).toList(),
        'deleted': nb.deletedAt != null,
      }));
      entries.add(WifiManifestEntry(
        id: nb.id,
        filename: 'note_${nb.id}.nbu.json',
        updatedAt: (nb.deletedAt ?? nb.updatedAt).toUtc(),
        checksum: combinedChecksum,
        isDeleted: nb.deletedAt != null,
        version: nb.version,
      ));
    }
    return entries;
  }

  Future<void> _mergeIncomingNotebookPayload(Map<String, dynamic> payload) async {
    final owner = _activeOwnerProvider();
    final nbMap = Map<String, dynamic>.from(payload['notebook'] as Map);
    nbMap['owner_uid'] = owner;
    final incomingNb = NotebookModel.fromDbMap(nbMap);
    final existing = await db.getNotebookById(incomingNb.id, owner);
    if (existing != null && existing.updatedAt.isAfter(incomingNb.updatedAt)) {
      return; // Last-write-wins: local is newer.
    }
    await db.upsertNotebook(incomingNb.copyWith(syncStatus: SyncStatus.synced));
    final pagesRaw = (payload['pages'] as List<dynamic>?) ?? const [];
    for (final pRaw in pagesRaw) {
      final pm = Map<String, dynamic>.from(pRaw as Map);
      pm['owner_uid'] = owner;
      await db.upsertPage(PageModel.fromDbMap(pm));
    }
  }

  // ==================== CLIENT PAIRING & DELTA SYNC ====================

  Future<bool> pairWithPeer(DiscoveredWifiPeer peer, String pin) async {
    try {
      final resp = await _http.post(
        peer.uri('/pair'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'pin': pin.trim(),
          'deviceId': _deviceId,
          'deviceName': _deviceName,
        }),
      );
      if (resp.statusCode != 200) {
        _lastError = 'Pairing failed: check the 4-digit PIN.';
        notifyListeners();
        return false;
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final secret = data['sharedSecret']?.toString() ?? '';
      if (secret.isEmpty) return false;
      _trustedPeers[peer.deviceId] = TrustedWifiPeer(
        deviceId: peer.deviceId,
        deviceName: data['deviceName']?.toString() ?? peer.deviceName,
        sharedSecret: secret,
        pairedAt: DateTime.now(),
      );
      await _persistTrustedPeers();
      _lastError = null;
      notifyListeners();
      return true;
    } catch (e) {
      _lastError = 'Could not reach ${peer.deviceName}: $e';
      notifyListeners();
      return false;
    }
  }

  /// Runs manual "Sync Now" across all currently discovered trusted peers.
  Future<int> syncNow() async {
    int syncedTotal = 0;
    for (final peer in discoveredPeers) {
      if (_trustedPeers.containsKey(peer.deviceId)) {
        syncedTotal += await syncWithPeer(peer);
      }
    }
    if (discoveredPeers.where((p) => _trustedPeers.containsKey(p.deviceId)).isEmpty) {
      _status = WifiSyncStatus.discovering;
      notifyListeners();
    }
    return syncedTotal;
  }

  Future<int> syncWithPeer(DiscoveredWifiPeer peer) async {
    final trust = _trustedPeers[peer.deviceId];
    if (trust == null || _syncInFlight) return 0;

    _syncInFlight = true;
    _status = WifiSyncStatus.syncing;
    _lastError = null;
    notifyListeners();

    int changes = 0;
    try {
      final headers = {
        'content-type': 'application/json',
        'x-nbu-device-id': _deviceId,
        'x-nbu-auth': _computeAuthToken(trust.sharedSecret, _deviceId),
      };

      final manifestResp = await _http.get(peer.uri('/manifest'), headers: headers);
      if (manifestResp.statusCode != 200) {
        throw Exception('Manifest rejected (${manifestResp.statusCode})');
      }
      final decoded = jsonDecode(manifestResp.body) as Map<String, dynamic>;
      final remoteEntries = ((decoded['entries'] as List<dynamic>?) ?? const [])
          .map((e) => WifiManifestEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final localEntries = await buildLocalManifest();

      final plan = WifiDeltaSyncEngine.computePlan(
        local: localEntries,
        remote: remoteEntries,
      );

      final owner = _activeOwnerProvider();

      // 1. Pull newer remote notes
      for (final id in plan.toPull) {
        final r = await _http.get(peer.uri('/notes/$id'), headers: headers);
        if (r.statusCode == 200) {
          await _mergeIncomingNotebookPayload(
            jsonDecode(r.body) as Map<String, dynamic>,
          );
          changes++;
        }
      }

      // 2. Apply remote tombstones locally
      for (final id in plan.toDeleteLocal) {
        await db.softDeleteNotebook(id, owner);
        changes++;
      }

      // 3. Push newer local notes
      for (final id in plan.toPush) {
        final nb = await db.getNotebookById(id, owner);
        if (nb == null) continue;
        final pages = await db.getPagesForNotebook(id, owner);
        final r = await _http.post(
          peer.uri('/notes/$id'),
          headers: headers,
          body: jsonEncode({
            'notebook': nb.toDbMap(),
            'pages': pages.map((p) => p.toDbMap()).toList(),
          }),
        );
        if (r.statusCode == 200) changes++;
      }

      // 4. Propagate local tombstones to remote
      for (final id in plan.toDeleteRemote) {
        final r = await _http.post(
          peer.uri('/notes/$id'),
          headers: headers,
          body: jsonEncode({'tombstone': true}),
        );
        if (r.statusCode == 200) changes++;
      }

      if (changes > 0) {
        await _onDataMerged?.call();
      }
      _lastSyncedAt = DateTime.now();
      _status = WifiSyncStatus.synced;
      return changes;
    } catch (e) {
      _status = WifiSyncStatus.error;
      _lastError = 'Wi-Fi sync error: $e';
      return changes;
    } finally {
      _syncInFlight = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop(notify: false));
    _http.close();
    super.dispose();
  }
}
