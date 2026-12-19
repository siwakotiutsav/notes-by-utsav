import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/models/models.dart';
import 'stroke_engine.dart';

/// Renders committed and active vector strokes with full S Pen pressure, tilt,
/// pen-type dynamics, dashed/dotted styles, shape fills, and lasso highlights.
class StrokeLayerPainter extends CustomPainter {
  const StrokeLayerPainter({
    required this.strokes,
    this.activeStroke,
    this.selectedStrokeIds = const {},
    this.lassoPolygon = const [],
    this.selectionBounds,
  });

  final List<StrokeModel> strokes;
  final StrokeModel? activeStroke;
  final Set<String> selectedStrokeIds;
  final List<Offset> lassoPolygon;
  final Rect? selectionBounds;

  @override
  void paint(Canvas canvas, Size size) {
    // Draw highlighters first so ink stays crisp on top.
    for (final s in strokes) {
      if (s.penType == PenType.highlighter) {
        _drawStroke(canvas, s, isSelected: selectedStrokeIds.contains(s.id));
      }
    }
    for (final s in strokes) {
      if (s.penType != PenType.highlighter) {
        _drawStroke(canvas, s, isSelected: selectedStrokeIds.contains(s.id));
      }
    }
    if (activeStroke != null) {
      _drawStroke(canvas, activeStroke!, isSelected: false);
    }

    // Lasso polygon
    if (lassoPolygon.length >= 2) {
      final path = Path()..moveTo(lassoPolygon.first.dx, lassoPolygon.first.dy);
      for (int i = 1; i < lassoPolygon.length; i++) {
        path.lineTo(lassoPolygon[i].dx, lassoPolygon[i].dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF4E68F5).withValues(alpha: 0.10)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF4E68F5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }

    // Selection bounding box
    if (selectionBounds != null && !selectionBounds!.isEmpty) {
      final r = selectionBounds!.inflate(8);
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(8)),
        Paint()
          ..color = const Color(0xFF4E68F5).withValues(alpha: 0.08)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(8)),
        Paint()
          ..color = const Color(0xFF4E68F5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      // Corner handles
      final handlePaint = Paint()..color = const Color(0xFF4E68F5);
      for (final corner in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
        canvas.drawCircle(corner, 5, handlePaint);
      }
    }
  }

  void _drawStroke(
    Canvas canvas,
    StrokeModel stroke, {
    required bool isSelected,
  }) {
    final pts = stroke.points;
    if (pts.isEmpty) return;

    // Optional fill for closed geometric shapes
    if (stroke.fillColorValue != null &&
        (stroke.shapeType == ShapeType.circle ||
            stroke.shapeType == ShapeType.rectangle ||
            stroke.shapeType == ShapeType.triangle)) {
      final fillPath = Path()..moveTo(pts.first.x, pts.first.y);
      for (int i = 1; i < pts.length; i++) {
        fillPath.lineTo(pts[i].x, pts[i].y);
      }
      fillPath.close();
      canvas.drawPath(
        fillPath,
        Paint()
          ..color = Color(stroke.fillColorValue!)
          ..style = PaintingStyle.fill,
      );
    }

    final baseColor = stroke.color;
    final paint = Paint()
      ..color = baseColor
      ..style = PaintingStyle.stroke
      ..strokeCap = stroke.penType == PenType.highlighter
          ? StrokeCap.square
          : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    if (stroke.penType == PenType.highlighter) {
      paint.blendMode = BlendMode.multiply;
    }

    if (pts.length == 1) {
      canvas.drawCircle(
        pts.first.offset,
        stroke.width * 0.5,
        Paint()..color = baseColor,
      );
      return;
    }

    // Dashed or dotted style (used for geometric lines/diagrams)
    if (stroke.lineStyle != StrokeLineStyle.solid) {
      _drawStyledPolyline(canvas, stroke, paint);
      return;
    }

    // Geometric shape or highlighter uses a clean single path
    if (stroke.shapeType != ShapeType.none ||
        stroke.penType == PenType.highlighter) {
      final path = Path()..moveTo(pts.first.x, pts.first.y);
      for (int i = 1; i < pts.length; i++) {
        path.lineTo(pts[i].x, pts[i].y);
      }
      paint.strokeWidth = stroke.width;
      canvas.drawPath(path, paint);
    } else {
      // Variable-width organic ink segments with quadratic midpoint smoothing
      for (int i = 1; i < pts.length; i++) {
        final prev = pts[i - 1];
        final curr = pts[i];
        paint.strokeWidth = StrokeEngine.computeSegmentWidth(stroke, prev, curr);

        if (stroke.penType == PenType.pencil) {
          // Subtle graphite alpha texture modulation
          final grain = (0.72 + ((i * 37) % 28) / 100.0) * stroke.opacity;
          paint.color = Color(stroke.colorValue).withValues(alpha: grain.clamp(0.2, 1.0));
        }

        if (i < pts.length - 1) {
          final next = pts[i + 1];
          final mid1 = Offset((prev.x + curr.x) * 0.5, (prev.y + curr.y) * 0.5);
          final mid2 = Offset((curr.x + next.x) * 0.5, (curr.y + next.y) * 0.5);
          final segPath = Path()
            ..moveTo(i == 1 ? prev.x : mid1.dx, i == 1 ? prev.y : mid1.dy)
            ..quadraticBezierTo(curr.x, curr.y, mid2.dx, mid2.dy);
          canvas.drawPath(segPath, paint);
        } else {
          final mid = Offset((prev.x + curr.x) * 0.5, (prev.y + curr.y) * 0.5);
          canvas.drawLine(mid, curr.offset, paint);
        }
      }
    }

    if (isSelected) {
      canvas.drawRect(
        stroke.bounds,
        Paint()
          ..color = const Color(0xFF4E68F5).withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
    }
  }

  void _drawStyledPolyline(Canvas canvas, StrokeModel stroke, Paint paint) {
    final pts = stroke.points;
    paint.strokeWidth = stroke.width;
    final dashLen =
        stroke.lineStyle == StrokeLineStyle.dashed ? stroke.width * 3.5 : 1.0;
    final gapLen = stroke.width * 2.6;

    double carry = 0;
    bool draw = true;
    for (int i = 1; i < pts.length; i++) {
      final a = pts[i - 1].offset;
      final b = pts[i].offset;
      final segVec = b - a;
      final segLen = segVec.distance;
      if (segLen == 0) continue;
      final dir = segVec / segLen;
      double pos = 0;
      while (pos < segLen) {
        final target = draw ? dashLen : gapLen;
        final step = math.min(target - carry, segLen - pos);
        final p1 = a + dir * pos;
        final p2 = a + dir * (pos + step);
        if (draw) {
          canvas.drawLine(p1, p2, paint);
        }
        pos += step;
        carry += step;
        if (carry >= target - 1e-3) {
          carry = 0;
          draw = !draw;
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant StrokeLayerPainter oldDelegate) {
    return oldDelegate.strokes != strokes ||
        oldDelegate.activeStroke != activeStroke ||
        oldDelegate.selectedStrokeIds != selectedStrokeIds ||
        oldDelegate.lassoPolygon != lassoPolygon ||
        oldDelegate.selectionBounds != selectionBounds;
  }
}
