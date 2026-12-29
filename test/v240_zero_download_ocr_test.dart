import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.4.0 — Backward-Compatible Note Migration', () {
    test('older saved note without textBoxes or lineHeight migrates cleanly', () {
      final legacyDbMap = <String, dynamic>{
        'id': 'legacy_pg_1',
        'notebook_id': 'nb_legacy',
        'owner_uid': 'local',
        'page_index': 0,
        'paper_type': 'wideRuled',
        'paper_color': 0xFFFCFBF7,
        'width': 794.0,
        'height': 1123.0,
        'strokes_json': '[]',
        'elements_json': '[]',
        'recognized_text': '',
        'is_bookmarked': 0,
        'updated_at': '2026-01-01T00:00:00.000Z',
        'version': 1,
        'checksum': '',
        // Intentionally omitting text_boxes_json, shapes_json, line_height, first_line_y
      };

      final page = PageModel.fromDbMap(legacyDbMap);
      expect(page.textBoxes, isEmpty);
      expect(page.shapes, isEmpty);
      expect(page.lineHeight, closeTo(40.0, 0.01));
      expect(page.firstLineY, greaterThan(0));

      // Blank page falls back to sensible default lineHeight/firstLineY.
      final blankMap = Map<String, dynamic>.from(legacyDbMap)
        ..['paper_type'] = 'blank';
      final blankPage = PageModel.fromDbMap(blankMap);
      expect(blankPage.textBoxes, isEmpty);
      expect(blankPage.lineHeight, equals(32.0));
      expect(blankPage.firstLineY, equals(64.0));
    });
  });

  group('v2.4.0 — Baseline Snapping Math to Nearest Ruled Line', () {
    test('snaps centerY to nearest ruled line and populates lineIndex', () {
      const firstLineY = 50.0;
      const lineHeight = 32.0;

      // centerY = 148 -> (148 - 50) / 32 = 3.0625 -> rounds to lineIndex 3 -> baseline 146.0
      final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: const Rect.fromLTRB(80, 134, 240, 162),
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
        overrideLineHeight: lineHeight,
        overrideFirstLineY: firstLineY,
      );

      expect(placement.isSnappedToLine, isTrue);
      expect(placement.lineIndex, equals(3));
      expect(placement.snappedBaselineY, closeTo(firstLineY + 3 * lineHeight, 0.001));
      expect(placement.fontSize, closeTo(lineHeight * 0.65, 0.001));
    });
  });

  group('v2.4.0 — Atomic Erase Handwriting + Insert Aligned TextBoxItem + Undo', () {
    testWidgets(
      'erases selected strokes, inserts line-aligned TextBoxItem, and Undo restores original strokes',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        List<StrokeModel> strokes = const [
          StrokeModel(
            id: 'ink_erase_me',
            penType: PenType.fountain,
            colorValue: 0xFF141721,
            width: 1.8,
            points: [
              StrokePoint(x: 90, y: 130, timestampMs: 100),
              StrokePoint(x: 210, y: 135, timestampMs: 140),
            ],
          ),
          StrokeModel(
            id: 'ink_keep_me',
            penType: PenType.fountain,
            colorValue: 0xFF141721,
            width: 1.8,
            points: [
              StrokePoint(x: 90, y: 310, timestampMs: 200),
              StrokePoint(x: 220, y: 315, timestampMs: 240),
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

        // Atomic erase ink_erase_me + insert aligned font TextBoxItem.
        final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
          strokeBounds: const Rect.fromLTRB(90, 125, 210, 140),
          paperType: PaperType.ruled,
          pageWidth: 794,
          pageHeight: 1123,
        );
        canvasKey.currentState!.applyTextBoxConversionWithUndo(
          removeStrokeIds: const {'ink_erase_me'},
          addedTextBoxes: [
            TextBoxItem(
              id: 'aligned_tb_1',
              text: 'Hello World',
              x: placement.origin.dx,
              y: placement.origin.dy,
              fontSize: placement.fontSize,
              color: 0xFF141721,
              isLineAligned: placement.isSnappedToLine,
              lineIndex: placement.lineIndex,
            ),
          ],
        );
        await tester.pump();

        expect(strokes.map((s) => s.id).toList(), equals(['ink_keep_me']));
        expect(textBoxes.length, 1);
        expect(textBoxes.first.text, 'Hello World');
        expect(textBoxes.first.isLineAligned, isTrue);
        expect(textBoxes.first.lineIndex, equals(placement.lineIndex));
        expect(find.text('Hello World'), findsOneWidget);

        // Single-tap Undo restores ink_erase_me and removes aligned_tb_1.
        canvasKey.currentState!.undo();
        await tester.pump(const Duration(milliseconds: 400));

        expect(
          strokes.map((s) => s.id).toList(),
          equals(['ink_erase_me', 'ink_keep_me']),
        );
        expect(textBoxes, isEmpty);
      },
    );
  });
}
