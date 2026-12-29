import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_writing_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.2.1 — Zoom Writing Window Live Progressive Text Cursor', () {
    test('places words left-to-right on ruled lines and wraps cleanly at right margin', () {
      final cursor = ZoomTextCursorController(
        paperType: PaperType.ruled,
        pageWidth: 420,
        pageHeight: 800,
        leftMargin: 48,
        rightMargin: 36,
      );

      expect(cursor.isLined, isTrue);
      expect(cursor.fontSize, closeTo(cursor.lineHeight * 0.65, 0.01));

      final w1 = cursor.placeWord('Hello');
      final w2 = cursor.placeWord('world');

      // Second word advances horizontally on the same ruled baseline.
      expect(w2.origin.dx, greaterThan(w1.origin.dx));
      expect(w2.baselineY, equals(w1.baselineY));

      // Keep appending words until the cursor wraps to the next ruled line.
      final initialBaseline = w1.baselineY;
      ZoomPlacedWord last = w2;
      for (int i = 0; i < 8; i++) {
        last = cursor.placeWord('notebook');
        if (last.baselineY > initialBaseline) break;
      }

      expect(last.baselineY, closeTo(initialBaseline + cursor.lineHeight, 0.01));
      expect(last.origin.dx, equals(48.0));

      // Manual newLine() advances to the following ruled line at leftMargin.
      final beforeNewLine = cursor.baselineY;
      cursor.newLine();
      expect(cursor.cursorX, equals(48.0));
      expect(cursor.baselineY, closeTo(beforeNewLine + cursor.lineHeight, 0.01));

      // insertSpace() advances cursorX on the current line.
      final beforeSpace = cursor.cursorX;
      cursor.insertSpace();
      expect(cursor.cursorX, greaterThan(beforeSpace));
    });
  });

  group('v2.2.1 — Select-to-Text Screen Region Filtering & Undo', () {
    test('selectStrokesInRect captures only strokes inside the drawn region', () {
      const insideStroke = StrokeModel(
        id: 'stroke_inside',
        penType: PenType.fountain,
        colorValue: 0xFF141721,
        width: 1.8,
        points: [
          StrokePoint(x: 120, y: 140, timestampMs: 1000),
          StrokePoint(x: 160, y: 145, timestampMs: 1020),
          StrokePoint(x: 200, y: 140, timestampMs: 1040),
        ],
      );
      const outsideStroke = StrokeModel(
        id: 'stroke_outside',
        penType: PenType.fountain,
        colorValue: 0xFF141721,
        width: 1.8,
        points: [
          StrokePoint(x: 480, y: 520, timestampMs: 2000),
          StrokePoint(x: 540, y: 525, timestampMs: 2020),
        ],
      );

      final picked = HandwritingCanvasWidget.selectStrokesInRect(
        [insideStroke, outsideStroke],
        const Rect.fromLTRB(100, 110, 240, 190),
      );

      expect(picked.map((s) => s.id).toList(), equals(['stroke_inside']));
    });

    testWidgets(
      'Select-to-Text region drag captures only enclosed strokes and Undo restores ink',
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
            colorValue: 0xFF141721,
            width: 1.8,
            points: [
              StrokePoint(x: 120, y: 130, timestampMs: 1000),
              StrokePoint(x: 190, y: 132, timestampMs: 1030),
            ],
          ),
          StrokeModel(
            id: 'ink_2',
            penType: PenType.fountain,
            colorValue: 0xFF141721,
            width: 1.8,
            points: [
              StrokePoint(x: 520, y: 480, timestampMs: 2000),
              StrokePoint(x: 610, y: 485, timestampMs: 2030),
            ],
          ),
        ];
        List<PageElementModel> elements = const [];
        List<StrokeModel>? capturedSelection;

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
                  elements: elements,
                  activeTool: CanvasTool.selectToText,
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
                  onChanged: (nextStrokes, nextElements) => setLocal(() {
                    strokes = nextStrokes;
                    elements = nextElements;
                  }),
                  onConvertSelectionToText: (selected) {
                    capturedSelection = selected;
                    canvasKey.currentState!.applyHandwritingConversionWithUndo(
                      removeStrokeIds: selected.map((s) => s.id).toSet(),
                      addedElements: const [
                        PageElementModel(
                          id: 'typed_1',
                          type: PageElementType.textBox,
                          x: 120,
                          y: 110,
                          width: 140,
                          height: 40,
                          text: 'Hello',
                          fontSize: 20.8,
                          alternateCandidates: ['Hello', 'Hallo', 'Hella'],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );

        // Drag a dashed selection box around ink_1 only (leaving ink_2 outside).
        final drag = await tester.startGesture(
          const Offset(90, 100),
          kind: PointerDeviceKind.stylus,
          pointer: 10,
        );
        await drag.moveTo(const Offset(230, 170));
        await tester.pump();
        await drag.up();
        await tester.pump();

        // Floating "Convert to Text" button should appear.
        final convertBtn = find.byKey(const ValueKey('select_to_text_convert_btn'));
        expect(convertBtn, findsOneWidget);

        await tester.tap(convertBtn);
        await tester.pump();

        // Only ink_1 was captured and replaced by real font text; ink_2 remains untouched.
        expect(capturedSelection?.map((s) => s.id).toList(), equals(['ink_1']));
        expect(strokes.map((s) => s.id).toList(), equals(['ink_2']));
        expect(elements.length, 1);
        expect(elements.first.type, PageElementType.textBox);
        expect(elements.first.text, 'Hello');
        expect(elements.first.alternateCandidates, equals(['Hello', 'Hallo', 'Hella']));

        // One-tap Undo restores ink_1 and removes the generated typed text.
        canvasKey.currentState!.undo();
        await tester.pump();

        expect(strokes.map((s) => s.id).toList(), equals(['ink_1', 'ink_2']));
        expect(elements, isEmpty);
      },
    );
  });

  group('v2.2.1 — Persistence & Model Serialization', () {
    test('AppSettings persists zoomWritingTextMode and PageElementModel persists alternateCandidates', () {
      const settings = AppSettings(zoomWritingTextMode: true);
      final restoredSettings = AppSettings.fromJson(settings.toJson());
      expect(restoredSettings.zoomWritingTextMode, isTrue);

      const element = PageElementModel(
        id: 'el_1',
        type: PageElementType.textBox,
        x: 48,
        y: 120,
        width: 180,
        height: 44,
        text: 'Meeting notes',
        fontSize: 20.0,
        alternateCandidates: ['Meeting notes', 'Melting notes', 'Meeting votes'],
      );
      final restoredElement = PageElementModel.fromJson(element.toJson());
      expect(
        restoredElement.alternateCandidates,
        equals(['Meeting notes', 'Melting notes', 'Meeting votes']),
      );
    });
  });
}
