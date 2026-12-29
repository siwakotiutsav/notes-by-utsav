import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;
import '../../core/models/models.dart';

/// Pure-Dart, 0 MB "Beautify Ink" geometry engine for Samsung S Pen handwriting.
///
/// Applies three fast passes while keeping strokes 100% editable vector ink:
/// 1. Jitter smoothing & Catmull-Rom spline refinement (preserving exact endpoints
///    and pressure dynamics).
/// 2. Auto-level baseline tilt (estimates slant angle across the selection and
///    gently rotates strokes toward horizontal when within ±12°).
/// 3. Normalized entry/exit stroke taper for crisp, deliberate penmanship.
class InkBeautifier {
  InkBeautifier._();

  static const double maxAutoLevelRadians = 0.21; // ~12 degrees

  /// Beautifies [strokes] and returns new editable [StrokeModel] instances
  /// with the same IDs and styles.
  static List<StrokeModel> beautifyStrokes(List<StrokeModel> strokes) {
    if (strokes.isEmpty) return strokes;

    // 1. Smooth jitter + Catmull-Rom spline + normalized taper per stroke.
    final smoothed = strokes.map(_beautifySingleStroke).toList();

    // 2. Estimate group baseline slant angle and auto-level if near-horizontal.
    final angle = estimateBaselineTiltRadians(smoothed);
    if (angle.abs() > 0.008 && angle.abs() <= maxAutoLevelRadians) {
      final groupBounds = _computeGroupBounds(smoothed);
      if (groupBounds != null) {
        final pivot = groupBounds.center;
        return smoothed
            .map((s) => _rotateStrokeAround(s, pivot, -angle))
            .toList();
      }
    }
    return smoothed;
  }

  /// Estimates the baseline slant angle (in radians) across [strokes] using
  /// ordinary least squares over each stroke's bottom-center anchor point.
  static double estimateBaselineTiltRadians(List<StrokeModel> strokes) {
    final anchors = <Offset>[];
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      final b = s.bounds;
      anchors.add(Offset(b.center.dx, b.bottom));
    }
    if (anchors.length < 2) return 0.0;

    double meanX = 0;
    double meanY = 0;
    for (final a in anchors) {
      meanX += a.dx;
      meanY += a.dy;
    }
    meanX /= anchors.length;
    meanY /= anchors.length;

    double num = 0;
    double den = 0;
    for (final a in anchors) {
      final dx = a.dx - meanX;
      num += dx * (a.dy - meanY);
      den += dx * dx;
    }
    if (den.abs() < 1e-3) return 0.0;
    return math.atan2(num, den);
  }

  static StrokeModel _beautifySingleStroke(StrokeModel stroke) {
    final pts = stroke.points;
    if (pts.length < 3) return stroke;

    // Pass 1: Light adaptive One-Euro-style exponential smoothing (preserves endpoints)
    final filtered = <StrokePoint>[pts.first];
    double fx = pts.first.x;
    double fy = pts.first.y;
    for (int i = 1; i < pts.length - 1; i++) {
      final p = pts[i];
      final dist = _hypot(p.x - fx, p.y - fy);
      // Higher alpha on fast segments to keep sharp corners; lower alpha on slow jitter
      final alpha = (0.38 + (dist / 24.0) * 0.42).clamp(0.38, 0.80).toDouble();
      fx = fx + alpha * (p.x - fx);
      fy = fy + alpha * (p.y - fy);
      filtered.add(StrokePoint(
        x: fx,
        y: fy,
        pressure: p.pressure,
        tilt: p.tilt,
        orientation: p.orientation,
        timestampMs: p.timestampMs,
      ));
    }
    filtered.add(pts.last);

    // Pass 2: Centripetal Catmull-Rom midpoint refinement for silky curves
    final refined = <StrokePoint>[filtered.first];
    for (int i = 0; i < filtered.length - 1; i++) {
      final p0 = filtered[i > 0 ? i - 1 : i];
      final p1 = filtered[i];
      final p2 = filtered[i + 1];
      final p3 = filtered[i + 2 < filtered.length ? i + 2 : i + 1];

      if (i > 0) {
        refined.add(p1);
      }

      final segLen = _hypot(p2.x - p1.x, p2.y - p1.y);
      if (segLen > 5.0) {
        const t = 0.5;
        final mx = _catmullRom(p0.x, p1.x, p2.x, p3.x, t);
        final my = _catmullRom(p0.y, p1.y, p2.y, p3.y, t);
        refined.add(StrokePoint(
          x: mx,
          y: my,
          pressure: (p1.pressure + p2.pressure) * 0.5,
          tilt: (p1.tilt + p2.tilt) * 0.5,
          orientation: p1.orientation,
          timestampMs: ((p1.timestampMs + p2.timestampMs) / 2).round(),
        ));
      }
    }
    refined.add(filtered.last);

    // Pass 3: Normalize entry/exit stroke taper for crisp deliberate finishes
    final tapered = <StrokePoint>[];
    final n = refined.length;
    for (int i = 0; i < n; i++) {
      final pt = refined[i];
      double p = pt.pressure;
      if (n >= 5) {
        if (i == 0) {
          p = (p * 0.68).clamp(0.18, 1.0).toDouble();
        } else if (i == 1) {
          p = (p * 0.86).clamp(0.22, 1.0).toDouble();
        } else if (i == n - 1) {
          p = (p * 0.62).clamp(0.15, 1.0).toDouble();
        } else if (i == n - 2) {
          p = (p * 0.84).clamp(0.20, 1.0).toDouble();
        }
      }
      tapered.add(StrokePoint(
        x: pt.x,
        y: pt.y,
        pressure: p,
        tilt: pt.tilt,
        orientation: pt.orientation,
        timestampMs: pt.timestampMs,
      ));
    }

    return stroke.copyWith(points: tapered);
  }

  static double _catmullRom(
    double p0,
    double p1,
    double p2,
    double p3,
    double t,
  ) {
    final t2 = t * t;
    final t3 = t2 * t;
    return 0.5 *
        ((2.0 * p1) +
            (-p0 + p2) * t +
            (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
            (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
  }

  static Rect? _computeGroupBounds(List<StrokeModel> strokes) {
    Rect? union;
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      union = union == null ? s.bounds : union.expandToInclude(s.bounds);
    }
    return union;
  }

  static StrokeModel _rotateStrokeAround(
    StrokeModel stroke,
    Offset pivot,
    double radians,
  ) {
    final cosA = math.cos(radians);
    final sinA = math.sin(radians);
    final rotated = stroke.points.map((pt) {
      final dx = pt.x - pivot.dx;
      final dy = pt.y - pivot.dy;
      return StrokePoint(
        x: pivot.dx + dx * cosA - dy * sinA,
        y: pivot.dy + dx * sinA + dy * cosA,
        pressure: pt.pressure,
        tilt: pt.tilt,
        orientation: pt.orientation,
        timestampMs: pt.timestampMs,
      );
    }).toList();
    return stroke.copyWith(points: rotated);
  }
}

double _hypot(double a, double b) => math.sqrt(a * a + b * b);
