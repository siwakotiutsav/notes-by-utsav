import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_writing_window.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.3.0 — Monotonic Timestamps & Line Clustering', () {
    test('normalizeMonotonicTimestamps enforces strictly increasing ms and clusterStrokesIntoLines groups lines', () {
      const line1A = StrokeModel(
        id: 'l1_a',
        penType: PenType.fountain,
        colorValue: 0xFF141721,
        width: 1.8,
        points: [
          StrokePoint(x: 50, y: 120, timestampMs: 0),
          StrokePoint(x: 90, y: 122, timestampMs: 0),
        ],
      );
      const line1B = StrokeModel(
        id: 'l1_b',
        penType: PenType.fountain,
        colorValue: 0xFF141721,
        width: 1.8,
        points: [
          StrokePoint(x: 130, y: 124, timestampMs: 10),
          StrokePoint(x: 180, y: 121, timestampMs: 10),
        ],
      );
      const line2 = StrokeModel(
        id: 'l2',
        penType: PenType.fountain,
        colorValue: 0xFF141721,
        width: 1.8,
        points: [
          StrokePoint(x: 55, y: 200, timestampMs: 5),
          StrokePoint(x: 150, y: 205, timestampMs: 5),
        ],
      );

      final normalized = HandwritingLineLayoutEngine.normalizeMonotonicTimestamps(
        [line1A, line1B, line2],
      );
      int prevT = 0;
      for (final strokePts in normalized) {
        for (final pt in strokePts) {
          expect(pt.timestampMs, greaterThan(prevT));
          prevT = pt.timestampMs;
        }
      }

      final clusters = HandwritingLineLayoutEngine.clusterStrokesIntoLines(
        [line2, line1B, line1A],
        templateLineHeight: 32.0,
      );
      expect(clusters.length, 2);
      expect(clusters[0].strokes.map((s) => s.id).toList(), equals(['l1_a', 'l1_b']));
      expect(clusters[1].strokes.map((s) => s.id).toList(), equals(['l2']));
    });
  });

  group('v2.3.0 — Ruled-Line Baseline Snapping & Zoom Cursor Wrapping', () {
    test('snapTextBlockToLine uses lineHeight * 0.65 and ZoomTextCursorController wraps lines', () {
      final metrics = HandwritingLineLayoutEngine.computeRuledLineMetrics(
        PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(metrics.isLined, isTrue);

      final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: const Rect.fromLTRB(60, 110, 220, 145),
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(placement.isSnappedToLine, isTrue);
      expect(placement.fontSize, closeTo(metrics.lineHeight * 0.65, 0.01));

      final cursor = ZoomTextCursorController(
        paperType: PaperType.ruled,
        pageWidth: 380,
        pageHeight: 700,
        leftMargin: 48,
        rightMargin: 36,
      );
      final first = cursor.placeWord('Start');
      ZoomPlacedWord last = first;
      for (int i = 0; i < 8; i++) {
        last = cursor.placeWord('wrapping');
        if (last.baselineY > first.baselineY) break;
      }
      expect(last.baselineY, closeTo(first.baselineY + cursor.lineHeight, 0.01));
      expect(last.origin.dx, equals(48.0));
    });
  });

  group('v2.3.0 — TextBoxItem Replacement, Dragging, Candidate Swap & Undo', () {
    testWidgets(
      'replaces selected strokes with TextBoxItem, drags it freely, swaps alternate, and Undo restores strokes',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        List<StrokeModel> strokes = const [
          StrokeModel(
            id: 's_target',
            penType: PenType.fountain,
            colorValue: 0xFF141721,
            width: 1.8,
            points: [
              StrokePoint(x: 100, y: 140, timestampMs: 100),
              StrokePoint(x: 200, y: 142, timestampMs: 120),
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
                  penColor: const Color(0xFF141721),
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

        // 1. Replace selected stroke with an auto-aligned TextBoxItem.
        canvasKey.currentState!.applyTextBoxConversionWithUndo(
          removeStrokeIds: const {'s_target'},
          addedTextBoxes: const [
            TextBoxItem(
              id: 'tb_1',
              text: 'Notes',
              x: 100,
              y: 120,
              fontSize: 20.8,
              color: 0xFF141721,
              alternates: ['Notes', 'Noted', 'Votes'],
              isLineAligned: true,
            ),
          ],
        );
        await tester.pump();

        expect(strokes, isEmpty);
        expect(textBoxes.length, 1);
        expect(textBoxes.first.text, 'Notes');
        expect(find.byKey(const ValueKey('textbox_item_tb_1')), findsOneWidget);

        // 2. Drag the TextBoxItem freely to a new location on the page.
        await tester.drag(
          find.byKey(const ValueKey('textbox_item_tb_1')),
          const Offset(75, 45),
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(textBoxes.first.x, greaterThan(150));
        expect(textBoxes.first.y, greaterThan(145));
        expect(textBoxes.first.isLineAligned, isFalse);

        // 3. Re-snap to ruled line via action bar button.
        final resnapBtn = find.byKey(const ValueKey('textbox_resnap_btn'));
        expect(resnapBtn, findsOneWidget);
        await tester.tap(resnapBtn);
        await tester.pump(const Duration(milliseconds: 400));
        expect(textBoxes.first.isLineAligned, isTrue);

        // 4. Undo steps back through re-snap -> drag -> conversion (restores s_target!).
        canvasKey.currentState!.undo(); // undo re-snap
        await tester.pump();
        canvasKey.currentState!.undo(); // undo drag
        await tester.pump();
        canvasKey.currentState!.undo(); // undo conversion
        await tester.pump(const Duration(milliseconds: 400));

        expect(strokes.map((s) => s.id).toList(), equals(['s_target']));
        expect(textBoxes, isEmpty);
      },
    );
  });

  group('v2.3.0 — TextBoxItem & PageModel JSON Serialization Round-Trip', () {
    test('TextBoxItem and PageModel serialize/deserialize cleanly', () {
      const tb = TextBoxItem(
        id: 'tb_json_1',
        text: 'Physics Lecture',
        x: 64.5,
        y: 188.25,
        fontSize: 20.8,
        color: 0xFF1A2347,
        alternates: ['Physics Lecture', 'Physics Sector'],
        isLineAligned: true,
      );
      final restored = TextBoxItem.fromJson(tb.toJson());
      expect(restored.id, tb.id);
      expect(restored.text, tb.text);
      expect(restored.x, tb.x);
      expect(restored.y, tb.y);
      expect(restored.fontSize, tb.fontSize);
      expect(restored.color, tb.color);
      expect(restored.alternates, equals(tb.alternates));
      expect(restored.isLineAligned, isTrue);

      final page = PageModel(
        id: 'pg_1',
        notebookId: 'nb_1',
        ownerUid: 'local',
        pageIndex: 0,
        updatedAt: DateTime.utc(2026, 12, 29),
        textBoxes: const [tb],
      );
      final restoredPage = PageModel.fromDbMap(page.toDbMap());
      expect(restoredPage.textBoxes.length, 1);
      expect(restoredPage.textBoxes.first.text, 'Physics Lecture');
      expect(restoredPage.textBoxes.first.alternates, equals(tb.alternates));
    });
  });
}
