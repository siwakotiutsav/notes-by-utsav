import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v3.1.1 — Monotonic Timestamp Normalization', () {
    test('synthesizes strictly increasing ms for zero, duplicate, and decreasing timestamps', () {
      const s1 = StrokeModel(
        id: 'ts_1',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 10, y: 80, timestampMs: 0),
          StrokePoint(x: 25, y: 80, timestampMs: 0),
          StrokePoint(x: 40, y: 80, timestampMs: 50),
          StrokePoint(x: 55, y: 80, timestampMs: 50),
          StrokePoint(x: 70, y: 80, timestampMs: 20), // decreasing!
        ],
      );
      const s2 = StrokeModel(
        id: 'ts_2',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 90, y: 80, timestampMs: 10), // < s1's last timestamp
          StrokePoint(x: 110, y: 80, timestampMs: 10),
        ],
      );

      final normalized =
          HandwritingLineLayoutEngine.normalizeMonotonicTimestamps([s1, s2]);
      expect(normalized.length, 2);
      int prev = 0;
      for (final stroke in normalized) {
        for (final pt in stroke) {
          expect(pt.timestampMs, greaterThan(prev));
          prev = pt.timestampMs;
        }
      }
    });
  });

  group('v3.1.1 — PageCoordinateSpace Per-Line Clustering & Baseline Snapping', () {
    test('places converted line at exact lineBounds.left and snappedY from PageCoordinateSpace', () {
      final page = PageModel(
        id: 'pg_coord',
        notebookId: 'nb_coord',
        ownerUid: 'local',
        pageIndex: 0,
        paperType: PaperType.ruled,
        width: 794,
        height: 1123,
        lineHeight: 32.0,
        firstLineY: 48.0,
        updatedAt: DateTime.utc(2026, 12, 29),
      );
      final space = page.coordinateSpace;
      expect(space.isLined, isTrue);
      expect(space.lineHeight, 32.0);
      expect(space.firstLineY, 48.0);

      const line1Word1 = StrokeModel(
        id: 'w1',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 72, y: 136, timestampMs: 10),
          StrokePoint(x: 130, y: 152, timestampMs: 20),
        ],
      );
      const line1Word2 = StrokeModel(
        id: 'w2',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 155, y: 138, timestampMs: 30),
          StrokePoint(x: 220, y: 150, timestampMs: 40),
        ],
      );
      const line2Word = StrokeModel(
        id: 'w3',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 84, y: 202, timestampMs: 50),
          StrokePoint(x: 190, y: 214, timestampMs: 60),
        ],
      );

      final clusters = HandwritingLineLayoutEngine.clusterStrokesIntoLines(
        [line2Word, line1Word2, line1Word1],
        templateLineHeight: space.lineHeight,
      );
      expect(clusters.length, 2);
      expect(clusters[0].strokes.map((s) => s.id).toList(), ['w1', 'w2']);
      expect(clusters[1].strokes.map((s) => s.id).toList(), ['w3']);

      final p1 = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: clusters[0].bounds,
        paperType: page.paperType,
        pageWidth: space.pageWidth,
        pageHeight: space.pageHeight,
        overrideLineHeight: space.lineHeight,
        overrideFirstLineY: space.firstLineY,
      );
      // origin.dx matches exact clusters[0].bounds.left (lineBounds.left),
      // centerY == 144 -> (144 - 48) / 32 = 3.0 -> snappedY = 144
      expect(p1.origin.dx, closeTo(clusters[0].bounds.left, 0.001));
      expect(p1.lineIndex, equals(3));
      expect(p1.snappedBaselineY, closeTo(48.0 + 3 * 32.0, 0.001));
      expect(p1.fontSize, closeTo((32.0 * 0.65).clamp(12.0, 36.0), 0.001));
    });
  });

  group('v3.1.1 — Atomic Erase + Insert TextBoxItem + Undo Restoration', () {
    testWidgets(
      'atomically removes strokes, inserts TextBoxItem, and restores ink on Undo',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        List<StrokeModel> strokes = const [
          StrokeModel(
            id: 'ink_1',
            penType: PenType.fountain,
            colorValue: 0xFF0F172A,
            width: 1.8,
            points: [
              StrokePoint(x: 72, y: 140, timestampMs: 10),
              StrokePoint(x: 180, y: 144, timestampMs: 30),
            ],
          ),
        ];
        List<TextBoxItem> textBoxes = const [];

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
                  textBoxes: textBoxes,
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
                  onChanged: (nextStrokes, _) =>
                      setLocal(() => strokes = nextStrokes),
                  onTextBoxesChanged: (nextBoxes) =>
                      setLocal(() => textBoxes = nextBoxes),
                ),
              ),
            ),
          ),
        );

        canvasKey.currentState!.applyTextBoxConversionWithUndo(
          removeStrokeIds: const {'ink_1'},
          addedTextBoxes: const [
            TextBoxItem(
              id: 'tb_stable',
              text: 'Stabilized Text',
              x: 72,
              y: 120,
              fontSize: 20.8,
              fontFamily: BundledConversionFonts.inter,
              isLineAligned: true,
              lineIndex: 3,
            ),
          ],
        );
        await tester.pump();

        expect(strokes, isEmpty);
        expect(textBoxes.length, 1);
        expect(find.text('Stabilized Text'), findsOneWidget);

        canvasKey.currentState!.undo();
        await tester.pump(const Duration(milliseconds: 400));

        expect(strokes.map((s) => s.id).toList(), equals(['ink_1']));
        expect(textBoxes, isEmpty);
      },
    );
  });

  group('v3.1.1 — Bundled Font Family Safe Fallback', () {
    test('defaults missing, empty, or invalid fontFamily to bundled Inter', () {
      expect(BundledConversionFonts.sanitize(null), 'Inter');
      expect(BundledConversionFonts.sanitize(''), 'Inter');
      expect(BundledConversionFonts.sanitize('NonExistentFont'), 'Inter');
      expect(BundledConversionFonts.sanitize('PatrickHand'), 'PatrickHand');
      expect(BundledConversionFonts.sanitize('JetBrainsMono'), 'JetBrainsMono');

      final fromMissing = TextBoxItem.fromJson(const {
        'id': 'tb_f1',
        'text': 'Hello',
        'x': 10.0,
        'y': 20.0,
      });
      expect(fromMissing.fontFamily, 'Inter');

      final fromInvalid = TextBoxItem.fromJson(const {
        'id': 'tb_f2',
        'text': 'World',
        'x': 10.0,
        'y': 20.0,
        'fontFamily': 'ComicSansBroken',
      });
      expect(fromInvalid.fontFamily, 'Inter');

      final copiedInvalid = fromMissing.copyWith(fontFamily: 'UnknownFont');
      expect(copiedInvalid.fontFamily, 'Inter');

      final settingsInvalid = AppSettings.fromJson(const {
        'defaultConversionFont': 'MissingFont',
      });
      expect(settingsInvalid.defaultConversionFont, 'Inter');
    });
  });
}
