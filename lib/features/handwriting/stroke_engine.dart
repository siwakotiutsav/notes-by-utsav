import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';

/// Core vector stroke math: smoothing, interpolation, S Pen pressure/tilt width,
/// stroke & partial erasing, lasso selection, geometric transforms, and ruler snapping.
class StrokeEngine {
  StrokeEngine._();
  static const _uuid = Uuid();

  /// Applies configurable smoothing (0.0..1.0) while preserving endpoints.
  static List<StrokePoint> smoothPoints(
    List<StrokePoint> raw,
    double smoothing,
  ) {
    if (raw.length < 3 || smoothing <= 0.02) return raw;
    final weight = (smoothing * 0.55).clamp(0.0, 0.55);
    final result = <StrokePoint>[raw.first];
    for (int i = 1; i < raw.length - 1; i++) {
      final prev = raw[i - 1];
      final curr = raw[i];
      final next = raw[i + 1];
      final avgX = (prev.x + next.x) * 0.5;
      final avgY = (prev.y + next.y) * 0.5;
      final avgP = (prev.pressure + next.pressure) * 0.5;
      result.add(StrokePoint(
        x: curr.x * (1 - weight) + avgX * weight,
        y: curr.y * (1 - weight) + avgY * weight,
        pressure: curr.pressure * (1 - weight) + avgP * weight,
        tilt: curr.tilt,
        orientation: curr.orientation,
        timestampMs: curr.timestampMs,
      ));
    }
    result.add(raw.last);
    return result;
  }

  /// Computes effective stroke width at point [curr] accounting for pen type,
  /// Samsung S Pen pressure, stylus tilt, and writing velocity.
  static double computeSegmentWidth(
    StrokeModel stroke,
    StrokePoint prev,
    StrokePoint curr,
  ) {
    final base = stroke.width;
    final pressure = curr.pressure.clamp(0.05, 1.0);
    final resp = stroke.pressureResponse.clamp(0.0, 1.0);
    final dt = math.max(1, curr.timestampMs - prev.timestampMs);
    final dist = (curr.offset - prev.offset).distance;
    final velocity = (dist / dt).clamp(0.0, 4.0);

    switch (stroke.penType) {
      case PenType.ballpoint:
        return base * (0.85 + 0.30 * pressure * resp);
      case PenType.fountain:
        // Classic fountain pen: pressure widens, higher speed tapers smoothly.
        final speedFactor = (1.12 - velocity * 0.14).clamp(0.65, 1.15);
        final pressureFactor = 0.55 + pressure * (0.95 * resp + 0.25);
        final tiltFactor = 1.0 + (curr.tilt.abs().clamp(0.0, 1.2) * 0.18);
        return (base * pressureFactor * speedFactor * tiltFactor)
            .clamp(0.6, base * 2.3);
      case PenType.brush:
        final pressureFactor = 0.30 + math.pow(pressure, 0.85) * (1.5 * resp + 0.4);
        return (base * pressureFactor).clamp(0.8, base * 2.8);
      case PenType.pencil:
        // Tilting the S Pen shades wider like a graphite lead.
        final tiltShading = 1.0 + curr.tilt.abs().clamp(0.0, 1.3) * 0.65;
        return (base * (0.7 + 0.55 * pressure * resp) * tiltShading)
            .clamp(0.7, base * 2.6);
      case PenType.mechanicalPencil:
        return (base * (0.88 + 0.18 * pressure * resp)).clamp(0.5, base * 1.3);
      case PenType.highlighter:
        return base;
      case PenType.calligraphy:
        // Nib angle modulates thickness based on stroke direction vs orientation.
        final strokeAngle = math.atan2(curr.y - prev.y, curr.x - prev.x);
        final nibAngle = curr.orientation != 0 ? curr.orientation : (math.pi / 4);
        final angleFactor = math.sin(strokeAngle - nibAngle).abs().clamp(0.28, 1.0);
        return (base * angleFactor * (0.75 + 0.5 * pressure * resp))
            .clamp(0.7, base * 2.2);
      case PenType.custom:
        return (base * (0.65 + 0.85 * pressure * resp)).clamp(0.5, base * 2.5);
    }
  }

  /// Stroke eraser: returns true if [eraserPos] within [radius] touches [stroke].
  static bool strokeIntersectsPoint(
    StrokeModel stroke,
    Offset eraserPos,
    double radius,
  ) {
    final inflated = stroke.bounds.inflate(radius);
    if (!inflated.contains(eraserPos)) return false;
    final pts = stroke.points;
    if (pts.isEmpty) return false;
    if (pts.length == 1) {
      return (pts.first.offset - eraserPos).distance <= radius + stroke.width / 2;
    }
    final threshold = radius + stroke.width * 0.5;
    for (int i = 1; i < pts.length; i++) {
      if (_distToSegment(eraserPos, pts[i - 1].offset, pts[i].offset) <=
          threshold) {
        return true;
      }
    }
    return false;
  }

  /// Partial eraser: splits [stroke] by removing points inside [eraserPos]/[radius],
  /// returning 0, 1, or multiple valid editable vector strokes.
  static List<StrokeModel> partialEraseStroke(
    StrokeModel stroke,
    Offset eraserPos,
    double radius,
  ) {
    if (!strokeIntersectsPoint(stroke, eraserPos, radius)) return [stroke];
    final threshold = radius + stroke.width * 0.45;
    final segments = <List<StrokePoint>>[];
    var current = <StrokePoint>[];

    for (final p in stroke.points) {
      if ((p.offset - eraserPos).distance <= threshold) {
        if (current.length >= 2) {
          segments.add(current);
        }
        current = <StrokePoint>[];
      } else {
        current.add(p);
      }
    }
    if (current.length >= 2) {
      segments.add(current);
    }
    return segments
        .map((pts) => stroke.copyWith(
              id: _uuid.v4(),
              shapeType: ShapeType.none,
              points: pts,
            ))
        .toList();
  }

  /// Ray-casting point-in-polygon check for lasso selection.
  static bool pointInPolygon(Offset point, List<Offset> polygon) {
    if (polygon.length < 3) return false;
    bool inside = false;
    for (int i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final xi = polygon[i].dx;
      final yi = polygon[i].dy;
      final xj = polygon[j].dx;
      final yj = polygon[j].dy;
      final intersect = ((yi > point.dy) != (yj > point.dy)) &&
          (point.dx < (xj - xi) * (point.dy - yi) / ((yj - yi) + 1e-9) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  /// Returns IDs of all strokes whose points fall inside [lassoPolygon].
  static Set<String> selectStrokesInLasso(
    List<StrokeModel> strokes,
    List<Offset> lassoPolygon,
  ) {
    if (lassoPolygon.length < 3) return {};
    final selected = <String>{};
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      int hits = 0;
      for (final p in s.points) {
        if (pointInPolygon(p.offset, lassoPolygon)) {
          hits++;
          if (hits >= math.max(1, (s.points.length * 0.25).ceil())) {
            selected.add(s.id);
            break;
          }
        }
      }
    }
    return selected;
  }

  /// Translates [stroke] by ([dx], [dy]).
  static StrokeModel translateStroke(StrokeModel stroke, double dx, double dy) {
    return stroke.copyWith(
      points: stroke.points.map((p) => p.translate(dx, dy)).toList(),
    );
  }

  /// Scales & rotates [stroke] around [pivot].
  static StrokeModel transformStroke(
    StrokeModel stroke, {
    required Offset pivot,
    double scale = 1.0,
    double angleRadians = 0.0,
  }) {
    final cosA = math.cos(angleRadians);
    final sinA = math.sin(angleRadians);
    return stroke.copyWith(
      width: (stroke.width * scale).clamp(0.6, 60.0),
      points: stroke.points.map((p) {
        final rx = (p.x - pivot.dx) * scale;
        final ry = (p.y - pivot.dy) * scale;
        return StrokePoint(
          x: pivot.dx + rx * cosA - ry * sinA,
          y: pivot.dy + rx * sinA + ry * cosA,
          pressure: p.pressure,
          tilt: p.tilt,
          orientation: p.orientation,
          timestampMs: p.timestampMs,
        );
      }).toList(),
    );
  }

  /// Projects a point onto an infinite ruler line through [rulerCenter] at
  /// [angleRadians] if within [snapThreshold].
  static Offset snapToRuler(
    Offset point, {
    required Offset rulerCenter,
    required double angleRadians,
    double snapThreshold = 22.0,
  }) {
    final dir = Offset(math.cos(angleRadians), math.sin(angleRadians));
    final rel = point - rulerCenter;
    final projLen = rel.dx * dir.dx + rel.dy * dir.dy;
    final proj = Offset(
      rulerCenter.dx + dir.dx * projLen,
      rulerCenter.dy + dir.dy * projLen,
    );
    if ((point - proj).distance <= snapThreshold) {
      return proj;
    }
    return point;
  }

  static double _distToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - proj).distance;
  }
}

/// Snapshot of editable canvas content for deep Undo / Redo.
class CanvasSnapshot {
  const CanvasSnapshot({
    required this.strokes,
    required this.elements,
    this.shapes = const [],
    this.textBoxes = const [],
  });
  final List<StrokeModel> strokes;
  final List<PageElementModel> elements;
  final List<VectorShapeModel> shapes;
  final List<TextBoxItem> textBoxes;
}

class CanvasHistoryManager {
  CanvasHistoryManager({this.maxEntries = 80});

  final int maxEntries;
  final List<CanvasSnapshot> _undoStack = [];
  final List<CanvasSnapshot> _redoStack = [];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  void record(
    List<StrokeModel> strokes,
    List<PageElementModel> elements, [
    List<VectorShapeModel> shapes = const [],
    List<TextBoxItem> textBoxes = const [],
  ]) {
    _undoStack.add(CanvasSnapshot(
      strokes: List<StrokeModel>.from(strokes),
      elements: List<PageElementModel>.from(elements),
      shapes: List<VectorShapeModel>.from(shapes),
      textBoxes: List<TextBoxItem>.from(textBoxes),
    ));
    if (_undoStack.length > maxEntries) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  CanvasSnapshot? undo(
    List<StrokeModel> currentStrokes,
    List<PageElementModel> currentElements, [
    List<VectorShapeModel> currentShapes = const [],
    List<TextBoxItem> currentTextBoxes = const [],
  ]) {
    if (_undoStack.isEmpty) return null;
    _redoStack.add(CanvasSnapshot(
      strokes: List<StrokeModel>.from(currentStrokes),
      elements: List<PageElementModel>.from(currentElements),
      shapes: List<VectorShapeModel>.from(currentShapes),
      textBoxes: List<TextBoxItem>.from(currentTextBoxes),
    ));
    return _undoStack.removeLast();
  }

  CanvasSnapshot? redo(
    List<StrokeModel> currentStrokes,
    List<PageElementModel> currentElements, [
    List<VectorShapeModel> currentShapes = const [],
    List<TextBoxItem> currentTextBoxes = const [],
  ]) {
    if (_redoStack.isEmpty) return null;
    _undoStack.add(CanvasSnapshot(
      strokes: List<StrokeModel>.from(currentStrokes),
      elements: List<PageElementModel>.from(currentElements),
      shapes: List<VectorShapeModel>.from(currentShapes),
      textBoxes: List<TextBoxItem>.from(currentTextBoxes),
    ));
    return _redoStack.removeLast();
  }

  void clear() {
    _undoStack.clear();
    _redoStack.clear();
  }
}
