import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/backup/backup_service.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/ink_beautifier.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('v3.1.0 — Hybrid Engine Selection & Offline Spellcheck', () {
    test('prefers Digital Ink when downloaded and falls back to bundled Latin OCR otherwise', () {
      expect(
        HandwritingRecognitionService.selectActiveEngine(
          isDigitalInkModelDownloaded: true,
        ),
        equals(ActiveRecognitionEngine.digitalInk),
      );
      expect(
        HandwritingRecognitionService.selectActiveEngine(
          isDigitalInkModelDownloaded: false,
        ),
        equals(ActiveRecognitionEngine.bundledLatinOcr),
      );
    });

    test('OfflineOcrSpellchecker fixes common 1-char OCR slips while preserving numbers', () {
      expect(
        OfflineOcrSpellchecker.normalizeText('rn0rning c1ass 2026'),
        equals('rn0rning c1ass 2026'), // multi-slip stays untouched safely
      );
      expect(
        OfflineOcrSpellchecker.normalizeText('rnorning clata Hell0 2026'),
        equals('morning data Hello 2026'),
      );
    });
  });

  group('v3.1.0 — Timestamps, Per-Line Clustering & Baseline Snapping', () {
    test('normalizes monotonic ms, clusters lines, and snaps baseline accurately', () {
      const s1 = StrokeModel(
        id: 'l1',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 40, y: 110, timestampMs: 0),
          StrokePoint(x: 120, y: 112, timestampMs: 0),
        ],
      );
      const s2 = StrokeModel(
        id: 'l2',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 40, y: 210, timestampMs: 0),
          StrokePoint(x: 120, y: 212, timestampMs: 0),
        ],
      );

      final norm = HandwritingLineLayoutEngine.normalizeMonotonicTimestamps([s1, s2]);
      expect(norm[0][1].timestampMs, greaterThan(norm[0][0].timestampMs));
      expect(norm[1][0].timestampMs, greaterThan(norm[0][1].timestampMs));

      final clusters = HandwritingLineLayoutEngine.clusterStrokesIntoLines(
        [s2, s1],
        templateLineHeight: 32.0,
      );
      expect(clusters.length, 2);
      expect(clusters.first.strokes.first.id, 'l1');

      final snapped = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: const Rect.fromLTRB(40, 100, 180, 128),
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
        overrideLineHeight: 32.0,
        overrideFirstLineY: 48.0,
      );
      // centerY = 114 -> (114 - 48) / 32 = 2.0625 -> lineIndex 2 -> baseline 112
      expect(snapped.lineIndex, 2);
      expect(snapped.snappedBaselineY, closeTo(112.0, 0.01));
    });
  });

  group('v3.1.0 — Pure-Dart Beautify Ink & Undo Restoration', () {
    test('InkBeautifier smooths jitter, preserves bounds, and levels slight baseline tilt', () {
      const jittery = StrokeModel(
        id: 'j1',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 2.0,
        points: [
          StrokePoint(x: 50, y: 100, pressure: 0.6, timestampMs: 10),
          StrokePoint(x: 70, y: 106, pressure: 0.6, timestampMs: 20),
          StrokePoint(x: 90, y: 98, pressure: 0.6, timestampMs: 30),
          StrokePoint(x: 110, y: 105, pressure: 0.6, timestampMs: 40),
          StrokePoint(x: 130, y: 100, pressure: 0.6, timestampMs: 50),
        ],
      );

      final beautified = InkBeautifier.beautifyStrokes([jittery]);
      expect(beautified.length, 1);
      expect(beautified.first.id, 'j1');
      // Endpoints stay anchored and bounding box stays within original region.
      expect(beautified.first.points.first.x, closeTo(50, 1.0));
      expect(beautified.first.points.last.x, closeTo(130, 1.0));
      expect(beautified.first.bounds.width, closeTo(jittery.bounds.width, 4.0));
      // Entry/exit taper normalized.
      expect(beautified.first.points.first.pressure, lessThan(0.6));
      expect(beautified.first.points.last.pressure, lessThan(0.6));
    });

    testWidgets(
      'beautifySelectedStrokes smooths strokes on canvas and Undo restores exact originals; Read-Only blocks drawing',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        const originalStroke = StrokeModel(
          id: 'raw_1',
          penType: PenType.fountain,
          colorValue: 0xFF0F172A,
          width: 1.8,
          points: [
            StrokePoint(x: 60, y: 140, pressure: 0.7, timestampMs: 10),
            StrokePoint(x: 90, y: 148, pressure: 0.7, timestampMs: 20),
            StrokePoint(x: 120, y: 136, pressure: 0.7, timestampMs: 30),
            StrokePoint(x: 150, y: 142, pressure: 0.7, timestampMs: 40),
          ],
        );
        List<StrokeModel> strokes = const [originalStroke];
        bool readOnly = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setLocal) => HandwritingCanvasWidget(
                  key: canvasKey,
                  width: 794,
                  height: 1123,
                  paperType: PaperType.ruled,
                  paperColor: Colors.white,
                  strokes: strokes,
                  elements: const [],
                  activeTool: CanvasTool.pen,
                  penType: PenType.fountain,
                  penColor: const Color(0xFF0F172A),
                  penThickness: 1.8,
                  penOpacity: 1.0,
                  pressureResponse: 0.7,
                  smoothing: 0.45,
                  palmRejectionStylusOnly: true,
                  autoShapeHoldEnabled: false,
                  selectedShapeType: ShapeType.none,
                  lineStyle: StrokeLineStyle.solid,
                  readOnly: readOnly,
                  onChanged: (next, _) => setLocal(() => strokes = next),
                ),
              ),
            ),
          ),
        );

        // Beautify selected stroke -> points refined -> Undo restores exact 4 original points.
        canvasKey.currentState!.beautifySelectedStrokes(overrideIds: const {'raw_1'});
        await tester.pump();
        expect(strokes.first.points.length, greaterThan(originalStroke.points.length));

        canvasKey.currentState!.undo();
        await tester.pump();
        expect(strokes.first.points.length, equals(originalStroke.points.length));
        expect(strokes.first.points[1].y, equals(148.0));

        // Enable Read-Only mode -> S Pen drag must create 0 new strokes.
        readOnly = true;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HandwritingCanvasWidget(
                key: canvasKey,
                width: 794,
                height: 1123,
                paperType: PaperType.ruled,
                paperColor: Colors.white,
                strokes: strokes,
                elements: const [],
                activeTool: CanvasTool.pen,
                penType: PenType.fountain,
                penColor: const Color(0xFF0F172A),
                penThickness: 1.8,
                penOpacity: 1.0,
                pressureResponse: 0.7,
                smoothing: 0.45,
                palmRejectionStylusOnly: true,
                autoShapeHoldEnabled: false,
                selectedShapeType: ShapeType.none,
                lineStyle: StrokeLineStyle.solid,
                readOnly: true,
                onChanged: (next, _) => strokes = next,
              ),
            ),
          ),
        );

        final stylus = await tester.startGesture(
          const Offset(200, 200),
          kind: PointerDeviceKind.stylus,
          pointer: 99,
        );
        await stylus.moveTo(const Offset(320, 220));
        await stylus.up();
        await tester.pump();
        expect(strokes.length, equals(1));
      },
    );
  });

  group('v3.1.0 — .nbu Backup & Restore Round-Trip with textBoxes & Vector Metadata', () {
    test('preserves textBoxes, shapes, lineHeight, and firstLineY through .nbu export & restore', () async {
      final tmpDir = await Directory.systemTemp.createTemp('nbu_v310_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final srcDb = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: '${tmpDir.path}/src.db',
      );
      final dstDb = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: '${tmpDir.path}/dst.db',
      );
      addTearDown(() async {
        await srcDb.close();
        await dstDb.close();
      });

      final now = DateTime.utc(2026, 12, 29, 18, 0);
      final nb = NotebookModel(
        id: 'nb_backup_310',
        title: 'Vector Notes',
        ownerUid: AppDatabase.localOwnerUid,
        createdAt: now,
        updatedAt: now,
      );
      final pg = PageModel(
        id: 'pg_backup_310',
        notebookId: nb.id,
        ownerUid: AppDatabase.localOwnerUid,
        pageIndex: 0,
        paperType: PaperType.wideRuled,
        updatedAt: now,
        shapes: const [
          VectorShapeModel(
            id: 'sh_1',
            type: ShapeType.rectangle,
            x: 40,
            y: 40,
            width: 120,
            height: 80,
          ),
        ],
        textBoxes: const [
          TextBoxItem(
            id: 'tb_backup_1',
            text: 'Linear Algebra',
            x: 48,
            y: 120,
            fontSize: 26.0,
            fontFamily: BundledConversionFonts.patrickHand,
            color: 0xFF0F172A,
            alternates: ['Linear Algebra', 'Linear Algebras'],
            isLineAligned: true,
            lineIndex: 3,
          ),
        ],
      );

      await srcDb.upsertNotebook(nb);
      await srcDb.upsertPage(pg);

      final srcBackup = BackupRestoreService(db: srcDb);
      final record = await srcBackup.createFullBackup(
        ownerUid: AppDatabase.localOwnerUid,
        customOutputDirectory: tmpDir.path,
      );

      final validation = await srcBackup.validateBackupFile(record.filePath);
      expect(validation.isValid, isTrue);
      expect(validation.notebookCount, equals(1));

      final dstBackup = BackupRestoreService(db: dstDb);
      await dstBackup.restoreBackup(
        filePath: record.filePath,
        targetOwnerUid: AppDatabase.localOwnerUid,
        assetsBaseDir: tmpDir.path,
      );

      final restoredPages = await dstDb.getPagesForNotebook(
        nb.id,
        AppDatabase.localOwnerUid,
      );
      expect(restoredPages.length, 1);
      final restored = restoredPages.first;
      expect(restored.lineHeight, closeTo(40.0, 0.01));
      expect(restored.firstLineY, greaterThan(0));
      expect(restored.shapes.length, 1);
      expect(restored.textBoxes.length, 1);
      expect(restored.textBoxes.first.text, 'Linear Algebra');
      expect(restored.textBoxes.first.fontFamily, BundledConversionFonts.patrickHand);
      expect(restored.textBoxes.first.lineIndex, 3);
      expect(
        restored.textBoxes.first.alternates,
        equals(['Linear Algebra', 'Linear Algebras']),
      );
    });
  });
}
