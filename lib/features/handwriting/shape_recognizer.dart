import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/models/models.dart';

/// Geometric shape recognition for hold-to-snap straight lines, arrows,
/// circles/ellipses, rectangles, and triangles.
class ShapeRecognizer {
  ShapeRecognizer._();

  /// Detects a first-class editable [VectorShapeModel] from raw freehand points
  /// for Draw & Hold snapping (~400ms stationary hold).
  ///
  /// Recognizes:
  /// - **Line / Arrow**: straightness ratio (`directDist / pathLength > 0.92`)
  ///   or long straight stem with V-tip arrowhead.
  /// - **Circle / Ellipse**: closed loop with low radial variance around centroid.
  /// - **Rectangle / Square**: closed loop with 4 dominant corners (~75°–105°).
  /// - **Triangle**: closed loop with 3 dominant corners.
  static VectorShapeModel? detectVectorShape(
    StrokeModel raw, {
    required String shapeId,
    bool forceArrow = false,
  }) {
    final pts = raw.points;
    if (pts.length < 4) return null;

    final start = pts.first.offset;
    final end = pts.last.offset;
    final pathLength = _polylineLength(pts);
    if (pathLength < 24) return null;

    final directDist = (end - start).distance;
    final straightness = directDist / pathLength;

    // 1. Straight Line / Arrow check (straightness ratio > 0.92)
    if (directDist > 20 && straightness > 0.92) {
      final snappedEnd = _snapAxisAngle(start, end);
      final box = Rect.fromPoints(start, snappedEnd);
      return VectorShapeModel(
        id: shapeId,
        type: forceArrow ? ShapeType.arrow : ShapeType.line,
        x: box.left,
        y: box.top,
        width: math.max(12.0, box.width),
        height: math.max(12.0, box.height),
        strokeColorValue: raw.colorValue,
        fillColorValue: raw.fillColorValue,
        strokeWidth: raw.width,
        lineStyle: raw.lineStyle,
        hasArrowhead: forceArrow,
        startOffset: start,
        endOffset: snappedEnd,
      );
    }

    // 2. Closed shape checks (circle, ellipse, triangle, rectangle)
    final bounds = raw.bounds;
    final diag = math.sqrt(
      bounds.width * bounds.width + bounds.height * bounds.height,
    );
    if (diag >= 32) {
      final isClosed = directDist <= math.max(36.0, diag * 0.28);
      if (isClosed) {
        final center = bounds.center;
        final rx = math.max(12.0, (bounds.width - raw.width * 2 - 8).abs() / 2);
        final ry = math.max(12.0, (bounds.height - raw.width * 2 - 8).abs() / 2);
        final radiiError = _ellipseFitError(pts, center, rx, ry);
        final corners = _detectCorners(pts, epsilon: math.max(12.0, diag * 0.07));

        if ((radiiError < 0.17 && corners.length >= 5) ||
            (radiiError < 0.11 && corners.length >= 4)) {
          final isNearCircle = (rx - ry).abs() / math.max(rx, ry) < 0.18;
          final finalRx = isNearCircle ? (rx + ry) / 2 : rx;
          final finalRy = isNearCircle ? (rx + ry) / 2 : ry;
          return VectorShapeModel(
            id: shapeId,
            type: isNearCircle ? ShapeType.circle : ShapeType.ellipse,
            x: center.dx - finalRx,
            y: center.dy - finalRy,
            width: finalRx * 2,
            height: finalRy * 2,
            strokeColorValue: raw.colorValue,
            fillColorValue: raw.fillColorValue,
            strokeWidth: raw.width,
            lineStyle: raw.lineStyle,
          );
        }

        if (corners.length == 3) {
          return VectorShapeModel(
            id: shapeId,
            type: ShapeType.triangle,
            x: center.dx - rx,
            y: center.dy - ry,
            width: rx * 2,
            height: ry * 2,
            strokeColorValue: raw.colorValue,
            fillColorValue: raw.fillColorValue,
            strokeWidth: raw.width,
            lineStyle: raw.lineStyle,
          );
        }

        if (corners.length == 4) {
          return VectorShapeModel(
            id: shapeId,
            type: ShapeType.rectangle,
            x: center.dx - rx,
            y: center.dy - ry,
            width: rx * 2,
            height: ry * 2,
            strokeColorValue: raw.colorValue,
            fillColorValue: raw.fillColorValue,
            strokeWidth: raw.width,
            lineStyle: raw.lineStyle,
          );
        }
      }
    }

    // 3. Arrow with V-tip drawn at the end
    if (pts.length >= 10) {
      final tipIndex = _farthestPointIndex(pts, start);
      if (tipIndex > pts.length * 0.55 && tipIndex < pts.length - 1) {
        final tip = pts[tipIndex].offset;
        final stemDist = (tip - start).distance;
        final stemDev = _maxPerpendicularDeviation(
          pts.sublist(0, tipIndex + 1),
          start,
          tip,
        );
        final headDist = (end - tip).distance;
        if (stemDist > 40 &&
            stemDev <= math.max(12.0, stemDist * 0.10) &&
            headDist >= 10 &&
            headDist <= stemDist * 0.45) {
          final snappedTip = _snapAxisAngle(start, tip);
          final box = Rect.fromPoints(start, snappedTip);
          return VectorShapeModel(
            id: shapeId,
            type: ShapeType.arrow,
            x: box.left,
            y: box.top,
            width: math.max(12.0, box.width),
            height: math.max(12.0, box.height),
            strokeColorValue: raw.colorValue,
            fillColorValue: raw.fillColorValue,
            strokeWidth: raw.width,
            lineStyle: raw.lineStyle,
            hasArrowhead: true,
            startOffset: start,
            endOffset: snappedTip,
          );
        }
      }
    }

    return null;
  }

  /// Builds a preview [StrokeModel] directly from a detected [VectorShapeModel]
  /// so Draw & Hold preview and committed vector shape always match identically.
  static StrokeModel buildPreviewStroke(
    VectorShapeModel shape,
    StrokeModel template,
  ) {
    final pressure =
        template.points.isNotEmpty ? template.points.first.pressure : 0.55;
    final rect = shape.rect;
    switch (shape.type) {
      case ShapeType.line:
        final a = shape.startOffset ?? rect.topLeft;
        final b = shape.endOffset ?? rect.bottomRight;
        return template.copyWith(
          shapeType: ShapeType.line,
          points: _sampleLine(a, b, pressure),
        );
      case ShapeType.arrow:
        final a = shape.startOffset ?? rect.topLeft;
        final b = shape.endOffset ?? rect.bottomRight;
        return template.copyWith(
          shapeType: ShapeType.arrow,
          points: buildArrowPoints(a, b),
        );
      case ShapeType.circle:
      case ShapeType.ellipse:
        return template.copyWith(
          shapeType: shape.type,
          points: _sampleEllipse(rect.center, rect.width / 2, rect.height / 2),
        );
      case ShapeType.rectangle:
        return template.copyWith(
          shapeType: ShapeType.rectangle,
          points: _samplePolygon([
            rect.topLeft,
            rect.topRight,
            rect.bottomRight,
            rect.bottomLeft,
            rect.topLeft,
          ]),
        );
      case ShapeType.triangle:
        return template.copyWith(
          shapeType: ShapeType.triangle,
          points: _samplePolygon([
            Offset(rect.center.dx, rect.top),
            rect.bottomRight,
            rect.bottomLeft,
            Offset(rect.center.dx, rect.top),
          ]),
        );
      case ShapeType.none:
        return template;
    }
  }

  /// Attempts to recognize a geometric shape from raw freehand points.
  /// Returns a cleaned [StrokeModel] with [ShapeType] set, or null if the
  /// stroke does not cleanly match a geometric primitive.
  static StrokeModel? recognize(
    StrokeModel raw, {
    bool allowLine = true,
    bool allowPolygonsAndCircles = true,
  }) {
    final pts = raw.points;
    if (pts.length < 4) return null;

    final start = pts.first.offset;
    final end = pts.last.offset;
    final pathLength = _polylineLength(pts);
    if (pathLength < 24) return null;

    final directDist = (end - start).distance;

    // 1. Straight line check (open path with low perpendicular deviation)
    if (allowLine && directDist > 20) {
      final maxDev = _maxPerpendicularDeviation(pts, start, end);
      if (maxDev <= math.max(10.0, directDist * 0.085) &&
          pathLength <= directDist * 1.18) {
        final snappedEnd = _snapAxisAngle(start, end);
        return raw.copyWith(
          shapeType: ShapeType.line,
          points: _sampleLine(start, snappedEnd, raw.points.first.pressure),
        );
      }
    }

    if (!allowPolygonsAndCircles) return null;

    // Bounding box metrics
    final bounds = raw.bounds;
    final diag = math.sqrt(
      bounds.width * bounds.width + bounds.height * bounds.height,
    );
    if (diag < 32) return null;

    // 2. Closed shape checks (circle, triangle, rectangle)
    final isClosed = directDist <= math.max(36.0, diag * 0.28);
    if (isClosed) {
      // Circle / Ellipse check: compare radial distance variance from centroid
      final center = bounds.center;
      final rx = (bounds.width - raw.width * 2 - 8).abs() / 2;
      final ry = (bounds.height - raw.width * 2 - 8).abs() / 2;
      if (rx > 12 && ry > 12) {
        final radiiError = _ellipseFitError(pts, center, rx, ry);
        final corners = _detectCorners(pts, epsilon: math.max(12.0, diag * 0.07));

        if ((radiiError < 0.17 && corners.length >= 5) ||
            (radiiError < 0.11 && corners.length >= 4)) {
          final isNearCircle = (rx - ry).abs() / math.max(rx, ry) < 0.18;
          final finalRx = isNearCircle ? (rx + ry) / 2 : rx;
          final finalRy = isNearCircle ? (rx + ry) / 2 : ry;
          return raw.copyWith(
            shapeType: ShapeType.circle,
            points: _sampleEllipse(center, finalRx, finalRy),
          );
        }

        // Triangle (3 distinct corners)
        if (corners.length == 3) {
          return raw.copyWith(
            shapeType: ShapeType.triangle,
            points: _samplePolygon([...corners, corners.first]),
          );
        }

        // Rectangle (4 corners or axis-aligned box fit)
        if (corners.length == 4) {
          final rect = Rect.fromCenter(
            center: center,
            width: rx * 2,
            height: ry * 2,
          );
          final rectPts = [
            rect.topLeft,
            rect.topRight,
            rect.bottomRight,
            rect.bottomLeft,
            rect.topLeft,
          ];
          return raw.copyWith(
            shapeType: ShapeType.rectangle,
            points: _samplePolygon(rectPts),
          );
        }
      }
    }

    // 3. Arrow check: long stem followed by a sharp turn near the tip
    if (pts.length >= 10) {
      final tipIndex = _farthestPointIndex(pts, start);
      if (tipIndex > pts.length * 0.55 && tipIndex < pts.length - 1) {
        final tip = pts[tipIndex].offset;
        final stemDist = (tip - start).distance;
        final stemDev = _maxPerpendicularDeviation(
          pts.sublist(0, tipIndex + 1),
          start,
          tip,
        );
        final headDist = (end - tip).distance;
        if (stemDist > 40 &&
            stemDev <= math.max(12.0, stemDist * 0.10) &&
            headDist >= 10 &&
            headDist <= stemDist * 0.45) {
          return raw.copyWith(
            shapeType: ShapeType.arrow,
            points: buildArrowPoints(start, tip),
          );
        }
      }
    }

    return null;
  }

  /// Creates an exact straight-line stroke between [a] and [b].
  static StrokeModel createLine(
    StrokeModel template,
    Offset a,
    Offset b, {
    bool snapAxes = false,
  }) {
    final end = snapAxes ? _snapAxisAngle(a, b) : b;
    return template.copyWith(
      shapeType: ShapeType.line,
      points: _sampleLine(a, end, 0.5),
    );
  }

  /// Creates an exact geometric shape inside [bounds].
  static StrokeModel createShape(
    StrokeModel template,
    ShapeType type,
    Offset start,
    Offset end,
  ) {
    final rect = Rect.fromPoints(start, end);
    switch (type) {
      case ShapeType.line:
        return template.copyWith(
          shapeType: ShapeType.line,
          points: _sampleLine(start, end, 0.5),
        );
      case ShapeType.arrow:
        return template.copyWith(
          shapeType: ShapeType.arrow,
          points: buildArrowPoints(start, end),
        );
      case ShapeType.circle:
      case ShapeType.ellipse:
        return template.copyWith(
          shapeType: type,
          points: _sampleEllipse(rect.center, rect.width / 2, rect.height / 2),
        );
      case ShapeType.rectangle:
        return template.copyWith(
          shapeType: ShapeType.rectangle,
          points: _samplePolygon([
            rect.topLeft,
            rect.topRight,
            rect.bottomRight,
            rect.bottomLeft,
            rect.topLeft,
          ]),
        );
      case ShapeType.triangle:
        return template.copyWith(
          shapeType: ShapeType.triangle,
          points: _samplePolygon([
            Offset(rect.center.dx, rect.top),
            rect.bottomRight,
            rect.bottomLeft,
            Offset(rect.center.dx, rect.top),
          ]),
        );
      case ShapeType.none:
        return template;
    }
  }

  static List<StrokePoint> buildArrowPoints(Offset start, Offset tip) {
    final angle = math.atan2(tip.dy - start.dy, tip.dx - start.dx);
    final headLen = ((tip - start).distance * 0.18).clamp(12.0, 26.0);
    const wingAngle = 0.48;
    final leftWing = Offset(
      tip.dx - headLen * math.cos(angle - wingAngle),
      tip.dy - headLen * math.sin(angle - wingAngle),
    );
    final rightWing = Offset(
      tip.dx - headLen * math.cos(angle + wingAngle),
      tip.dy - headLen * math.sin(angle + wingAngle),
    );
    return [
      StrokePoint(x: start.dx, y: start.dy, pressure: 0.55),
      StrokePoint(x: tip.dx, y: tip.dy, pressure: 0.55),
      StrokePoint(x: leftWing.dx, y: leftWing.dy, pressure: 0.55),
      StrokePoint(x: tip.dx, y: tip.dy, pressure: 0.55),
      StrokePoint(x: rightWing.dx, y: rightWing.dy, pressure: 0.55),
    ];
  }

  static Offset _snapAxisAngle(Offset start, Offset end) {
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final angleDeg = math.atan2(dy, dx) * 180 / math.pi;
    final nearest45 = (angleDeg / 45).round() * 45.0;
    if ((angleDeg - nearest45).abs() <= 6.5) {
      final len = math.sqrt(dx * dx + dy * dy);
      final rad = nearest45 * math.pi / 180;
      return Offset(
        start.dx + len * math.cos(rad),
        start.dy + len * math.sin(rad),
      );
    }
    return end;
  }

  static double _polylineLength(List<StrokePoint> pts) {
    double sum = 0;
    for (int i = 1; i < pts.length; i++) {
      sum += (pts[i].offset - pts[i - 1].offset).distance;
    }
    return sum;
  }

  static double _maxPerpendicularDeviation(
    List<StrokePoint> pts,
    Offset a,
    Offset b,
  ) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return 0;
    double maxD = 0;
    for (final p in pts) {
      final ap = p.offset - a;
      final cross = (ap.dx * ab.dy - ap.dy * ab.dx).abs();
      final d = cross / math.sqrt(lenSq);
      if (d > maxD) maxD = d;
    }
    return maxD;
  }

  static double _ellipseFitError(
    List<StrokePoint> pts,
    Offset center,
    double rx,
    double ry,
  ) {
    if (rx <= 0 || ry <= 0) return 1.0;
    double totalErr = 0;
    for (final p in pts) {
      final nx = (p.x - center.dx) / rx;
      final ny = (p.y - center.dy) / ry;
      final r = math.sqrt(nx * nx + ny * ny);
      totalErr += (r - 1.0).abs();
    }
    return totalErr / pts.length;
  }

  static int _farthestPointIndex(List<StrokePoint> pts, Offset origin) {
    int best = 0;
    double bestDist = -1;
    for (int i = 0; i < pts.length; i++) {
      final d = (pts[i].offset - origin).distance;
      if (d > bestDist) {
        bestDist = d;
        best = i;
      }
    }
    return best;
  }

  /// Ramer-Douglas-Peucker simplification to count polygon vertices.
  static List<Offset> _detectCorners(
    List<StrokePoint> pts, {
    required double epsilon,
  }) {
    final offsets = pts.map((e) => e.offset).toList();
    final simplified = _rdp(offsets, epsilon);
    if (simplified.length > 1 &&
        (simplified.first - simplified.last).distance < epsilon * 1.4) {
      simplified.removeLast();
    }
    return simplified;
  }

  static List<Offset> _rdp(List<Offset> points, double epsilon) {
    if (points.length < 3) return List<Offset>.from(points);
    double maxDist = 0;
    int index = 0;
    final end = points.length - 1;
    for (int i = 1; i < end; i++) {
      final d = _pointToSegmentDistance(points[i], points.first, points.last);
      if (d > maxDist) {
        maxDist = d;
        index = i;
      }
    }
    if (maxDist > epsilon) {
      final left = _rdp(points.sublist(0, index + 1), epsilon);
      final right = _rdp(points.sublist(index), epsilon);
      return [...left.sublist(0, left.length - 1), ...right];
    }
    return [points.first, points.last];
  }

  static double _pointToSegmentDistance(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - proj).distance;
  }

  static List<StrokePoint> _sampleLine(Offset a, Offset b, double pressure) {
    return [
      StrokePoint(x: a.dx, y: a.dy, pressure: pressure),
      StrokePoint(x: (a.dx + b.dx) / 2, y: (a.dy + b.dy) / 2, pressure: pressure),
      StrokePoint(x: b.dx, y: b.dy, pressure: pressure),
    ];
  }

  static List<StrokePoint> _sampleEllipse(Offset center, double rx, double ry) {
    const steps = 48;
    return List.generate(steps + 1, (i) {
      final theta = (i / steps) * 2 * math.pi;
      return StrokePoint(
        x: center.dx + rx * math.cos(theta),
        y: center.dy + ry * math.sin(theta),
        pressure: 0.55,
      );
    });
  }

  static List<StrokePoint> _samplePolygon(List<Offset> vertices) {
    return vertices
        .map((o) => StrokePoint(x: o.dx, y: o.dy, pressure: 0.55))
        .toList();
  }
}
