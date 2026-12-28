import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/shape_recognizer.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';
import 'package:notes_by_utsav/features/wifi_sync/wifi_sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

StrokeModel _strokeFromOffsets(String id, List<Offset> pts) {
  return StrokeModel(
    id: id,
    penType: PenType.ballpoint,
    colorValue: 0xFF1A2347,
    width: 2.5,
    points: [
      for (int i = 0; i < pts.length; i++)
        StrokePoint(x: pts[i].dx, y: pts[i].dy, timestampMs: (i + 1) * 10),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('v2.1.0 — Smart Shape Detector Geometry', () {
    test('detectVectorShape recognizes straight line, circle, ellipse, rectangle, and triangle', () {
      // 1. Straight line
      final lineStroke = _strokeFromOffsets(
        'line',
        List.generate(12, (i) => Offset(40.0 + i * 20.0, 100.0 + (i % 2) * 1.2)),
      );
      final lineShape = ShapeRecognizer.detectVectorShape(lineStroke, shapeId: 's_line');
      expect(lineShape, isNotNull);
      expect(lineShape!.type, ShapeType.line);

      // 2. Circle (rx == ry == 80)
      final circlePts = List.generate(37, (i) {
        final theta = (i / 36) * 2 * math.pi;
        return Offset(200 + 80 * math.cos(theta), 200 + 80 * math.sin(theta));
      });
      final circleShape = ShapeRecognizer.detectVectorShape(
        _strokeFromOffsets('circle', circlePts),
        shapeId: 's_circle',
      );
      expect(circleShape, isNotNull);
      expect(circleShape!.type, ShapeType.circle);

      // 3. Ellipse (rx = 120, ry = 55)
      final ellipsePts = List.generate(37, (i) {
        final theta = (i / 36) * 2 * math.pi;
        return Offset(300 + 120 * math.cos(theta), 300 + 55 * math.sin(theta));
      });
      final ellipseShape = ShapeRecognizer.detectVectorShape(
        _strokeFromOffsets('ellipse', ellipsePts),
        shapeId: 's_ellipse',
      );
      expect(ellipseShape, isNotNull);
      expect(ellipseShape!.type, ShapeType.ellipse);

      // 4. Rectangle (4 corners)
      final rectPts = [
        const Offset(50, 50),
        const Offset(250, 50),
        const Offset(250, 170),
        const Offset(50, 170),
        const Offset(52, 52),
      ];
      final rectShape = ShapeRecognizer.detectVectorShape(
        _strokeFromOffsets('rect', rectPts),
        shapeId: 's_rect',
      );
      expect(rectShape, isNotNull);
      expect(rectShape!.type, ShapeType.rectangle);

      // 5. Triangle (3 corners)
      final triPts = [
        const Offset(160, 40),
        const Offset(280, 220),
        const Offset(40, 220),
        const Offset(162, 42),
      ];
      final triShape = ShapeRecognizer.detectVectorShape(
        _strokeFromOffsets('tri', triPts),
        shapeId: 's_tri',
      );
      expect(triShape, isNotNull);
      expect(triShape!.type, ShapeType.triangle);
    });

    test('VectorShapeModel round-trips JSON and persists in SQLite schema v3', () async {
      final tmp = await Directory.systemTemp.createTemp('nbu_v210_shapes_');
      final db = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: p.join(tmp.path, 'shapes.db'),
      );

      final nb = NotebookModel(
        id: 'nb_shapes',
        title: 'Shapes Test',
        ownerUid: 'local',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await db.upsertNotebook(nb);

      const shape = VectorShapeModel(
        id: 'vec_1',
        type: ShapeType.rectangle,
        x: 80,
        y: 120,
        width: 180,
        height: 90,
        rotation: 0.25,
        strokeColorValue: 0xFF4E68F5,
        fillColorValue: 0x334E68F5,
        strokeWidth: 3.0,
        lineStyle: StrokeLineStyle.dashed,
      );

      final page = PageModel(
        id: 'pg_1',
        notebookId: nb.id,
        ownerUid: 'local',
        pageIndex: 0,
        updatedAt: DateTime.now(),
        shapes: const [shape],
      );
      await db.upsertPage(page);

      final loaded = await db.getPagesForNotebook(nb.id, 'local');
      expect(loaded.length, 1);
      expect(loaded.first.shapes.length, 1);
      expect(loaded.first.shapes.first.type, ShapeType.rectangle);
      expect(loaded.first.shapes.first.rotation, closeTo(0.25, 0.001));
      expect(loaded.first.shapes.first.lineStyle, StrokeLineStyle.dashed);

      await db.close();
      await tmp.delete(recursive: true);
    });
  });

  group('v2.1.0 — Handwriting Line Grouping & Ruled-Line Baseline Snapping', () {
    test('clusterStrokesIntoLines groups vertically by midpoint Y and orders left-to-right', () {
      final line1Right = _strokeFromOffsets(
        'l1_r',
        const [Offset(210, 100), Offset(260, 118)],
      );
      final line1Left = _strokeFromOffsets(
        'l1_l',
        const [Offset(60, 102), Offset(110, 116)],
      );
      final line2 = _strokeFromOffsets(
        'l2',
        const [Offset(70, 164), Offset(180, 180)],
      );

      final clusters = HandwritingLineLayoutEngine.clusterStrokesIntoLines(
        [line2, line1Right, line1Left],
        templateLineHeight: 32.0,
      );

      expect(clusters.length, 2);
      // Top-to-bottom line order
      expect(clusters[0].midY, lessThan(clusters[1].midY));
      // Left-to-right stroke order within line 1
      expect(clusters[0].strokes.map((s) => s.id).toList(), ['l1_l', 'l1_r']);
      expect(clusters[1].strokes.map((s) => s.id).toList(), ['l2']);
    });

    test('snapTextBlockToLine aligns baseline to nearest ruled line with fontSize = lineHeight * 0.65', () {
      final metrics = HandwritingLineLayoutEngine.computeRuledLineMetrics(
        PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(metrics.isLined, isTrue);
      expect(metrics.lineHeight, closeTo(32.0, 0.01));

      // Stroke sits near the 4th ruled line (firstLineY + 3 * 32)
      final targetLineY = metrics.firstLineY + 3 * metrics.lineHeight;
      final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: Rect.fromLTWH(80, targetLineY - 22, 180, 20),
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
      );

      expect(placement.isSnappedToLine, isTrue);
      expect(placement.fontSize, closeTo(32.0 * 0.65, 0.01));
      expect(placement.snappedBaselineY, closeTo(targetLineY, 0.01));
      expect(placement.origin.dx, closeTo(80, 0.01));

      // Blank page does not snap to ruled lines
      final blankPlacement = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: const Rect.fromLTWH(95, 210, 150, 28),
        paperType: PaperType.blank,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(blankPlacement.isSnappedToLine, isFalse);
      expect(blankPlacement.origin, const Offset(95, 210));
    });
  });

  group('v2.1.0 — Local Wi-Fi Delta Sync Manifest & Live PIN Pairing', () {
    test('WifiDeltaSyncEngine computes last-write-wins deltas and propagates tombstones', () {
      final t1 = DateTime.utc(2026, 12, 28, 10, 0, 0);
      final t2 = DateTime.utc(2026, 12, 28, 10, 5, 0);

      final local = [
        WifiManifestEntry(id: 'same', filename: 'note_same.nbu.json', updatedAt: t1, checksum: 'abc'),
        WifiManifestEntry(id: 'local_newer', filename: 'note_ln.nbu.json', updatedAt: t2, checksum: 'l2'),
        WifiManifestEntry(id: 'remote_newer', filename: 'note_rn.nbu.json', updatedAt: t1, checksum: 'r1'),
        WifiManifestEntry(id: 'deleted_remote', filename: 'note_dr.nbu.json', updatedAt: t1, checksum: 'dr1'),
        WifiManifestEntry(id: 'deleted_local', filename: 'note_dl.nbu.json', updatedAt: t2, checksum: 'dl2', isDeleted: true),
        WifiManifestEntry(id: 'only_local', filename: 'note_ol.nbu.json', updatedAt: t1, checksum: 'ol1'),
      ];

      final remote = [
        WifiManifestEntry(id: 'same', filename: 'note_same.nbu.json', updatedAt: t1, checksum: 'abc'),
        WifiManifestEntry(id: 'local_newer', filename: 'note_ln.nbu.json', updatedAt: t1, checksum: 'l1'),
        WifiManifestEntry(id: 'remote_newer', filename: 'note_rn.nbu.json', updatedAt: t2, checksum: 'r2'),
        WifiManifestEntry(id: 'deleted_remote', filename: 'note_dr.nbu.json', updatedAt: t2, checksum: 'dr2', isDeleted: true),
        WifiManifestEntry(id: 'deleted_local', filename: 'note_dl.nbu.json', updatedAt: t1, checksum: 'dl1'),
        WifiManifestEntry(id: 'only_remote', filename: 'note_or.nbu.json', updatedAt: t1, checksum: 'or1'),
      ];

      final plan = WifiDeltaSyncEngine.computePlan(local: local, remote: remote);
      expect(plan.toPull, unorderedEquals(['remote_newer', 'only_remote']));
      expect(plan.toPush, unorderedEquals(['local_newer', 'only_local']));
      expect(plan.toDeleteLocal, ['deleted_remote']);
      expect(plan.toDeleteRemote, ['deleted_local']);
    });

    test('Embedded shelf server rejects unpaired devices and syncs after 4-digit PIN pairing', () async {
      // Allow real localhost HTTP to our embedded shelf server in Flutter test environment.
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      SharedPreferences.setMockInitialValues({});
      final tmp = await Directory.systemTemp.createTemp('nbu_v210_wifi_');
      final dbA = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: p.join(tmp.path, 'dev_a.db'),
      );
      final dbB = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: p.join(tmp.path, 'dev_b.db'),
      );

      final nb = NotebookModel(
        id: 'wifi_nb_1',
        title: 'Synced Over Local Wi-Fi',
        ownerUid: 'local',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await dbA.upsertNotebook(nb);
      await dbA.upsertPage(PageModel(
        id: 'wifi_pg_1',
        notebookId: nb.id,
        ownerUid: 'local',
        pageIndex: 0,
        updatedAt: DateTime.now(),
      ));

      final ctrlA = WifiSyncController(db: dbA);
      await ctrlA.initialize(
        activeOwnerProvider: () => 'local',
        autoSyncEnabledProvider: () => true,
        customDeviceName: 'Tablet A',
      );

      final ctrlB = WifiSyncController(db: dbB);
      await ctrlB.initialize(
        activeOwnerProvider: () => 'local',
        autoSyncEnabledProvider: () => true,
        customDeviceName: 'Tablet B',
      );

      final peerA = DiscoveredWifiPeer(
        deviceId: ctrlA.deviceId,
        deviceName: 'Tablet A',
        host: '127.0.0.1',
        port: ctrlA.listeningPort!,
        appVersion: '2.1.0',
        schemaVersion: 3,
      );

      // Wrong PIN fails pairing
      final pin = ctrlA.generatePairingPin();
      expect(pin.length, 4);
      final badPair = await ctrlB.pairWithPeer(peerA, pin == '0000' ? '1111' : '0000');
      expect(badPair, isFalse);

      // Valid 4-digit PIN pairs and enables delta sync
      final goodPair = await ctrlB.pairWithPeer(peerA, pin);
      expect(goodPair, isTrue);

      final changes = await ctrlB.syncWithPeer(peerA);
      expect(changes, 1);

      final syncedNotebooks = await dbB.getNotebooks('local');
      expect(syncedNotebooks.length, 1);
      expect(syncedNotebooks.first.title, 'Synced Over Local Wi-Fi');

      await ctrlA.stop();
      await ctrlB.stop();
      ctrlA.dispose();
      ctrlB.dispose();
      await dbA.close();
      await dbB.close();
      await tmp.delete(recursive: true);
    });
  });
}
