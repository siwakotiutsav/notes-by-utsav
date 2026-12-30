import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/shape_recognizer.dart';

StrokeModel _strokeFromOffsets(String id, List<Offset> pts) {
  return StrokeModel(
    id: id,
    penType: PenType.fountain,
    colorValue: 0xFF0F172A,
    width: 2.2,
    points: [
      for (int i = 0; i < pts.length; i++)
        StrokePoint(x: pts[i].dx, y: pts[i].dy, timestampMs: (i + 1) * 10),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v3.2.2 — ShapeRecognizer unified preview & arrow/circle accuracy', () {
    test('detectVectorShape + buildPreviewStroke handle line, arrow, circle, ellipse, rectangle, and triangle', () {
      final lineStroke = _strokeFromOffsets(
        'line',
        List.generate(12, (i) => Offset(40.0 + i * 20.0, 100.0)),
      );
      final lineShape = ShapeRecognizer.detectVectorShape(lineStroke, shapeId: 's_line')!;
      expect(lineShape.type, ShapeType.line);
      expect(ShapeRecognizer.buildPreviewStroke(lineShape, lineStroke).shapeType, ShapeType.line);

      // Arrow with straight stem + V-tip
      final arrowPts = [
        for (int i = 0; i <= 10; i++) Offset(40.0 + i * 16.0, 120.0),
        const Offset(180, 102),
      ];
      final arrowStroke = _strokeFromOffsets('arrow', arrowPts);
      final arrowShape = ShapeRecognizer.detectVectorShape(arrowStroke, shapeId: 's_arrow')!;
      expect(arrowShape.type, ShapeType.arrow);
      expect(arrowShape.endOffset!.dx, closeTo(200.0, 1.0));
      final arrowPreview = ShapeRecognizer.buildPreviewStroke(arrowShape, arrowStroke);
      expect(arrowPreview.shapeType, ShapeType.arrow);
      expect(arrowPreview.points[1].offset.dx, closeTo(200.0, 1.0));

      // Small/medium circle (radius 48) with 24 points
      final circlePts = List.generate(25, (i) {
        final theta = (i / 24) * 2 * math.pi;
        return Offset(200 + 48 * math.cos(theta), 200 + 48 * math.sin(theta));
      });
      final circleStroke = _strokeFromOffsets('circle', circlePts);
      final circleShape = ShapeRecognizer.detectVectorShape(circleStroke, shapeId: 's_circle')!;
      expect(circleShape.type, ShapeType.circle);
      expect(ShapeRecognizer.buildPreviewStroke(circleShape, circleStroke).shapeType, ShapeType.circle);

      // Ellipse
      final ellipsePts = List.generate(25, (i) {
        final theta = (i / 24) * 2 * math.pi;
        return Offset(300 + 100 * math.cos(theta), 220 + 50 * math.sin(theta));
      });
      final ellipseStroke = _strokeFromOffsets('ellipse', ellipsePts);
      final ellipseShape = ShapeRecognizer.detectVectorShape(ellipseStroke, shapeId: 's_ellipse')!;
      expect(ellipseShape.type, ShapeType.ellipse);
      expect(ShapeRecognizer.buildPreviewStroke(ellipseShape, ellipseStroke).shapeType, ShapeType.ellipse);

      // Rectangle
      final rectPts = [
        const Offset(60, 60),
        const Offset(240, 60),
        const Offset(240, 160),
        const Offset(60, 160),
        const Offset(62, 62),
      ];
      final rectStroke = _strokeFromOffsets('rect', rectPts);
      final rectShape = ShapeRecognizer.detectVectorShape(rectStroke, shapeId: 's_rect')!;
      expect(rectShape.type, ShapeType.rectangle);
      expect(ShapeRecognizer.buildPreviewStroke(rectShape, rectStroke).shapeType, ShapeType.rectangle);

      // Triangle
      final triPts = [
        const Offset(160, 40),
        const Offset(260, 200),
        const Offset(60, 200),
        const Offset(162, 42),
      ];
      final triStroke = _strokeFromOffsets('tri', triPts);
      final triShape = ShapeRecognizer.detectVectorShape(triStroke, shapeId: 's_tri')!;
      expect(triShape.type, ShapeType.triangle);
      expect(ShapeRecognizer.buildPreviewStroke(triShape, triStroke).shapeType, ShapeType.triangle);
    });
  });

  group('v3.2.2 — Canvas Draw & Hold and Shape Tool regression fixes', () {
    testWidgets(
      'Draw & Hold snaps straight line to VectorShapeModel and reverts on Undo shape',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        List<StrokeModel> strokes = const [];
        List<VectorShapeModel> shapes = const [];
        StrokeModel? snappedOriginal;
        VectorShapeModel? snappedShape;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setLocal) => HandwritingCanvasWidget(
                  key: canvasKey,
                  width: 794,
                  height: 1123,
                  paperType: PaperType.blank,
                  paperColor: Colors.white,
                  strokes: strokes,
                  elements: const [],
                  shapes: shapes,
                  activeTool: CanvasTool.pen,
                  penType: PenType.fountain,
                  penColor: const Color(0xFF0F172A),
                  penThickness: 2.2,
                  penOpacity: 1.0,
                  pressureResponse: 0.7,
                  smoothing: 0.45,
                  palmRejectionStylusOnly: true,
                  autoShapeHoldEnabled: true,
                  selectedShapeType: ShapeType.none,
                  lineStyle: StrokeLineStyle.solid,
                  onChanged: (nextS, _) => setLocal(() => strokes = nextS),
                  onShapesChanged: (nextSh) => setLocal(() => shapes = nextSh),
                  onShapeSnapped: (orig, shape) {
                    snappedOriginal = orig;
                    snappedShape = shape;
                  },
                ),
              ),
            ),
          ),
        );

        final pen = await tester.startGesture(
          const Offset(80, 200),
          kind: PointerDeviceKind.stylus,
          pointer: 10,
        );
        for (int i = 1; i <= 8; i++) {
          await pen.moveTo(Offset(80.0 + i * 25.0, 200.0));
        }
        // Hold stationary for 450ms (> 400ms threshold) before lifting.
        await tester.pump(const Duration(milliseconds: 450));
        await pen.up();
        await tester.pump();

        expect(strokes, isEmpty);
        expect(shapes.length, 1);
        expect(shapes.first.type, ShapeType.line);
        expect(snappedShape, isNotNull);
        expect(snappedOriginal, isNotNull);

        canvasKey.currentState!.revertSnappedShapeToInk(
          snappedShape!.id,
          snappedOriginal!,
        );
        await tester.pump();
        expect(shapes, isEmpty);
        expect(strokes.length, 1);
      },
    );

    testWidgets(
      'Shape tool drag across existing shape creates new arrow with exact tip endOffset',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        List<VectorShapeModel> shapes = const [
          VectorShapeModel(
            id: 'existing_rect',
            type: ShapeType.rectangle,
            x: 160,
            y: 120,
            width: 140,
            height: 120,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setLocal) => HandwritingCanvasWidget(
                  width: 794,
                  height: 1123,
                  paperType: PaperType.blank,
                  paperColor: Colors.white,
                  strokes: const [],
                  elements: const [],
                  shapes: shapes,
                  activeTool: CanvasTool.shape,
                  penType: PenType.fountain,
                  penColor: const Color(0xFF0F172A),
                  penThickness: 2.2,
                  penOpacity: 1.0,
                  pressureResponse: 0.7,
                  smoothing: 0.45,
                  palmRejectionStylusOnly: true,
                  autoShapeHoldEnabled: true,
                  selectedShapeType: ShapeType.arrow,
                  lineStyle: StrokeLineStyle.solid,
                  onChanged: (_, __) {},
                  onShapesChanged: (nextSh) => setLocal(() => shapes = nextSh),
                ),
              ),
            ),
          ),
        );

        // Start outside existing_rect and drag RIGHT THROUGH it to (360, 180).
        final pen = await tester.startGesture(
          const Offset(80, 180),
          kind: PointerDeviceKind.stylus,
          pointer: 20,
        );
        await pen.moveTo(const Offset(220, 180));
        await pen.moveTo(const Offset(360, 180));
        await pen.up();
        await tester.pump();

        expect(shapes.length, 2);
        final created = shapes.last;
        expect(created.type, ShapeType.arrow);
        expect(created.startOffset, const Offset(80, 180));
        expect(created.endOffset, const Offset(360, 180));
      },
    );
  });
}
