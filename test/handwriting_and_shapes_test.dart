import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/shape_recognizer.dart';
import 'package:notes_by_utsav/features/handwriting/stroke_engine.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';

void main() {
  test('CanvasHistoryManager supports deep Undo and Redo', () {
    final history = CanvasHistoryManager();
    const s1 = StrokeModel(
      id: 's1',
      penType: PenType.ballpoint,
      colorValue: 0xFF111111,
      width: 2.5,
      points: [StrokePoint(x: 0, y: 0), StrokePoint(x: 20, y: 20)],
    );
    const s2 = StrokeModel(
      id: 's2',
      penType: PenType.fountain,
      colorValue: 0xFF4E68F5,
      width: 3.0,
      points: [StrokePoint(x: 30, y: 30), StrokePoint(x: 80, y: 80)],
    );

    history.record(const [], const []);
    history.record([s1], const []);

    final undo1 = history.undo([s1, s2], const []);
    expect(undo1!.strokes.length, 1);
    expect(undo1.strokes.first.id, 's1');

    final undo2 = history.undo(undo1.strokes, const []);
    expect(undo2!.strokes, isEmpty);

    final redo1 = history.redo(undo2.strokes, const []);
    expect(redo1!.strokes.length, 1);
    expect(redo1.strokes.first.id, 's1');
  });

  test('Partial eraser splits a vector stroke into two editable vector strokes', () {
    final pts = List.generate(
      21,
      (i) => StrokePoint(x: i * 10.0, y: 50.0, pressure: 0.6),
    );
    final stroke = StrokeModel(
      id: 'line_1',
      penType: PenType.ballpoint,
      colorValue: 0xFF000000,
      width: 3.0,
      points: pts,
    );

    final pieces = StrokeEngine.partialEraseStroke(stroke, const Offset(100, 50), 14);
    expect(pieces.length, 2);
    expect(pieces.first.points.last.x, lessThan(90));
    expect(pieces.last.points.first.x, greaterThan(110));
  });

  test('Lasso selection identifies enclosed strokes and transforms them accurately', () {
    const inside = StrokeModel(
      id: 'in',
      penType: PenType.ballpoint,
      colorValue: 0xFF000000,
      width: 2.5,
      points: [StrokePoint(x: 50, y: 50), StrokePoint(x: 60, y: 60)],
    );
    const outside = StrokeModel(
      id: 'out',
      penType: PenType.ballpoint,
      colorValue: 0xFF000000,
      width: 2.5,
      points: [StrokePoint(x: 300, y: 300), StrokePoint(x: 320, y: 320)],
    );
    final lasso = const [
      Offset(20, 20),
      Offset(120, 20),
      Offset(120, 120),
      Offset(20, 120),
    ];

    final selected = StrokeEngine.selectStrokesInLasso([inside, outside], lasso);
    expect(selected, {'in'});

    final moved = StrokeEngine.translateStroke(inside, 25, -10);
    expect(moved.points.first.x, 75);
    expect(moved.points.first.y, 40);
  });

  test('ShapeRecognizer detects straight lines and circles cleanly', () {
    final lineStroke = StrokeModel(
      id: 'raw_line',
      penType: PenType.ballpoint,
      colorValue: 0xFF000000,
      width: 2.0,
      points: List.generate(
        12,
        (i) => StrokePoint(x: 20 + i * 15.0, y: 100 + (i % 2) * 1.5),
      ),
    );
    final snappedLine = ShapeRecognizer.recognize(lineStroke);
    expect(snappedLine, isNotNull);
    expect(snappedLine!.shapeType, ShapeType.line);

    final circleStroke = StrokeModel(
      id: 'raw_circle',
      penType: PenType.ballpoint,
      colorValue: 0xFF000000,
      width: 2.0,
      points: List.generate(36, (i) {
        final a = (i / 35) * 2 * math.pi;
        return StrokePoint(x: 200 + 60 * math.cos(a), y: 200 + 60 * math.sin(a));
      }),
    );
    final snappedCircle = ShapeRecognizer.recognize(circleStroke);
    expect(snappedCircle, isNotNull);
    expect(snappedCircle!.shapeType, ShapeType.circle);
  });

  test('Ruler snapping projects near points onto ruler axis & LaTeX normalizer works', () {
    final snapped = StrokeEngine.snapToRuler(
      const Offset(120, 108),
      rulerCenter: const Offset(100, 100),
      angleRadians: 0,
    );
    expect(snapped.dy, closeTo(100, 0.01));
    expect(snapped.dx, closeTo(120, 0.01));

    final latex = HandwritingRecognitionService.normalizeTextToLatex(
      'a/b + sqrt(x) <= pi',
    );
    expect(latex, contains(r'\frac{a}{b}'));
    expect(latex, contains(r'\sqrt{x}'));
    expect(latex, contains(r'\leq'));
    expect(latex, contains(r'\pi'));
  });
}
