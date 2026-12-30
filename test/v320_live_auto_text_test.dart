import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/auto_text_buffer.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v3.2.0 — Debounced AutoTextWordBuffer Snapshot Behavior', () {
    test('snapshots and clears buffer before recognition so next-word strokes are never dropped', () async {
      final batches = <List<StrokeModel>>[];
      late AutoTextWordBuffer buffer;
      buffer = AutoTextWordBuffer(
        debounceDuration: const Duration(milliseconds: 60),
        onWordReady: (wordStrokes, _) {
          batches.add(wordStrokes);
          // Simulate user immediately starting the next word while batch 1 is recognizing!
          if (batches.length == 1) {
            expect(buffer.pendingStrokes, isEmpty);
            buffer.onPointerDown();
            buffer.addStrokeAndStartTimer(const StrokeModel(
              id: 'word2_s1',
              penType: PenType.fountain,
              colorValue: 0xFF0F172A,
              width: 1.8,
              points: [
                StrokePoint(x: 220, y: 140, timestampMs: 200),
                StrokePoint(x: 270, y: 142, timestampMs: 220),
              ],
            ));
          }
        },
      );

      // Draw 2 strokes for Word 1, resetting timer between strokes.
      buffer.onPointerDown();
      buffer.addStrokeAndStartTimer(const StrokeModel(
        id: 'word1_s1',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 60, y: 140, timestampMs: 10),
          StrokePoint(x: 90, y: 140, timestampMs: 20),
        ],
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      buffer.onPointerDown();
      buffer.onPointerMove();
      buffer.addStrokeAndStartTimer(const StrokeModel(
        id: 'word1_s2',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 100, y: 140, timestampMs: 40),
          StrokePoint(x: 140, y: 140, timestampMs: 50),
        ],
      ));

      // Wait for Word 1 debounce AND Word 2 debounce to fire.
      await Future<void>.delayed(const Duration(milliseconds: 180));

      expect(batches.length, equals(2));
      expect(batches[0].map((s) => s.id).toList(), equals(['word1_s1', 'word1_s2']));
      expect(batches[1].map((s) => s.id).toList(), equals(['word2_s1']));
      buffer.dispose();
    });
  });

  group('v3.2.0 — Monotonic Timestamps & Baseline Snapping Math', () {
    test('normalizes monotonic timestamps and computes exact wordBounds.left, snappedY, fontSize', () {
      const s = StrokeModel(
        id: 'w_s1',
        penType: PenType.fountain,
        colorValue: 0xFF0F172A,
        width: 1.8,
        points: [
          StrokePoint(x: 90, y: 136, timestampMs: 0),
          StrokePoint(x: 130, y: 144, timestampMs: 0),
          StrokePoint(x: 170, y: 152, timestampMs: 5),
          StrokePoint(x: 190, y: 148, timestampMs: 2),
        ],
      );
      final normalized =
          HandwritingLineLayoutEngine.normalizeMonotonicTimestamps([s]);
      int prev = 0;
      for (final pt in normalized.first) {
        expect(pt.timestampMs, greaterThan(prev));
        prev = pt.timestampMs;
      }

      // Ruled page snapping
      final ruled = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: const Rect.fromLTRB(90, 132, 190, 156),
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
        overrideLineHeight: 32.0,
        overrideFirstLineY: 48.0,
      );
      expect(ruled.origin.dx, closeTo(90.0, 0.001));
      expect(ruled.lineIndex, equals(3));
      expect(ruled.snappedBaselineY, closeTo(48.0 + 3 * 32.0, 0.001));
      expect(ruled.fontSize, closeTo((32.0 * 0.65).clamp(12.0, 36.0), 0.001));

      // Blank page uses wordBounds.top directly without line snapping
      final blank = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: const Rect.fromLTRB(90, 132, 190, 156),
        paperType: PaperType.blank,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(blank.isSnappedToLine, isFalse);
      expect(blank.origin.dx, closeTo(90.0, 0.001));
      expect(blank.origin.dy, closeTo(132.0, 0.001));
    });
  });

  group('v3.2.0 — Live Auto-Text Canvas Debounce, Atomic Swap & Undo', () {
    testWidgets(
      '650ms pause after S Pen word triggers atomic erase+insert TextBoxItem and Undo restores ink',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        List<StrokeModel> strokes = const [];
        List<TextBoxItem> textBoxes = const [];
        List<StrokeModel>? recognizedBatch;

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
                  autoShapeHoldEnabled: true,
                  selectedShapeType: ShapeType.none,
                  lineStyle: StrokeLineStyle.solid,
                  autoTextMode: true,
                  onChanged: (nextStrokes, _) =>
                      setLocal(() => strokes = nextStrokes),
                  onTextBoxesChanged: (nextBoxes) =>
                      setLocal(() => textBoxes = nextBoxes),
                  onAutoTextWordReady: (wordStrokes, _) {
                    recognizedBatch = wordStrokes;
                    canvasKey.currentState!.applyTextBoxConversionWithUndo(
                      removeStrokeIds: wordStrokes.map((s) => s.id).toSet(),
                      addedTextBoxes: const [
                        TextBoxItem(
                          id: 'auto_tb_1',
                          text: 'Hello',
                          x: 100,
                          y: 120,
                          fontSize: 20.8,
                          fontFamily: BundledConversionFonts.inter,
                          isLineAligned: true,
                          lineIndex: 3,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );

        // Write a stroke with the S Pen
        final pen = await tester.startGesture(
          const Offset(100, 140),
          kind: PointerDeviceKind.stylus,
          pointer: 1,
        );
        await pen.moveTo(const Offset(160, 142));
        await pen.up();
        await tester.pump();

        // Stroke renders immediately while waiting for the 650ms pause.
        expect(strokes.length, equals(1));
        expect(recognizedBatch, isNull);

        // Advance 700ms past the 650ms debounce timer -> auto-converts in-place!
        await tester.pump(const Duration(milliseconds: 700));

        expect(recognizedBatch?.length, equals(1));
        expect(strokes, isEmpty);
        expect(textBoxes.length, equals(1));
        expect(textBoxes.first.text, equals('Hello'));
        expect(find.text('Hello'), findsOneWidget);

        // One-tap Undo restores the handwritten stroke and removes "Hello".
        canvasKey.currentState!.undo();
        await tester.pump(const Duration(milliseconds: 400));

        expect(strokes.length, equals(1));
        expect(textBoxes, isEmpty);
      },
    );

    test('AppSettings persists autoTextMode and defaults to false', () {
      const defaults = AppSettings();
      expect(defaults.autoTextMode, isFalse);
      final restored = AppSettings.fromJson(
        defaults.copyWith(autoTextMode: true).toJson(),
      );
      expect(restored.autoTextMode, isTrue);
    });
  });
}
