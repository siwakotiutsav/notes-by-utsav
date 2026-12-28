import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/models/models.dart';

/// Paints first-class editable [VectorShapeModel] objects cleanly with fill,
/// stroke color/width, solid/dashed/dotted line styles, arrowheads, and rotation.
class VectorShapesPainter extends CustomPainter {
  const VectorShapesPainter({
    required this.shapes,
    this.selectedShapeId,
  });

  final List<VectorShapeModel> shapes;
  final String? selectedShapeId;

  @override
  void paint(Canvas canvas, Size size) {
    for (final shape in shapes) {
      _paintShape(canvas, shape);
    }
  }

  void _paintShape(Canvas canvas, VectorShapeModel shape) {
    final rect = shape.rect;
    final center = rect.center;

    canvas.save();
    if (shape.rotation != 0.0) {
      canvas.translate(center.dx, center.dy);
      canvas.rotate(shape.rotation);
      canvas.translate(-center.dx, -center.dy);
    }

    final strokePaint = Paint()
      ..color = shape.strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = shape.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = shape.fillColor != null
        ? (Paint()
          ..color = shape.fillColor!
          ..style = PaintingStyle.fill)
        : null;

    if (shape.type == ShapeType.line || shape.type == ShapeType.arrow) {
      final a = shape.startOffset ?? rect.topLeft;
      final b = shape.endOffset ?? rect.bottomRight;
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
      _drawStyledPath(canvas, path, strokePaint, shape.lineStyle);

      if (shape.type == ShapeType.arrow || shape.hasArrowhead) {
        final angle = math.atan2(b.dy - a.dy, b.dx - a.dx);
        final headLen = ((b - a).distance * 0.16).clamp(12.0, 26.0);
        const wingAngle = 0.48;
        final left = Offset(
          b.dx - headLen * math.cos(angle - wingAngle),
          b.dy - headLen * math.sin(angle - wingAngle),
        );
        final right = Offset(
          b.dx - headLen * math.cos(angle + wingAngle),
          b.dy - headLen * math.sin(angle + wingAngle),
        );
        final headPath = Path()
          ..moveTo(left.dx, left.dy)
          ..lineTo(b.dx, b.dy)
          ..lineTo(right.dx, right.dy);
        canvas.drawPath(headPath, strokePaint);
      }
    } else if (shape.type == ShapeType.circle || shape.type == ShapeType.ellipse) {
      final path = Path()..addOval(rect);
      if (fillPaint != null) canvas.drawPath(path, fillPaint);
      _drawStyledPath(canvas, path, strokePaint, shape.lineStyle);
    } else if (shape.type == ShapeType.rectangle) {
      final path = Path()..addRect(rect);
      if (fillPaint != null) canvas.drawPath(path, fillPaint);
      _drawStyledPath(canvas, path, strokePaint, shape.lineStyle);
    } else if (shape.type == ShapeType.triangle) {
      final path = Path()
        ..moveTo(rect.center.dx, rect.top)
        ..lineTo(rect.bottomRight.dx, rect.bottomRight.dy)
        ..lineTo(rect.bottomLeft.dx, rect.bottomLeft.dy)
        ..close();
      if (fillPaint != null) canvas.drawPath(path, fillPaint);
      _drawStyledPath(canvas, path, strokePaint, shape.lineStyle);
    }

    canvas.restore();
  }

  void _drawStyledPath(
    Canvas canvas,
    Path path,
    Paint paint,
    StrokeLineStyle style,
  ) {
    if (style == StrokeLineStyle.solid) {
      canvas.drawPath(path, paint);
      return;
    }
    final dashLen = style == StrokeLineStyle.dashed ? 10.0 : 2.5;
    final gapLen = style == StrokeLineStyle.dashed ? 7.0 : 6.0;
    for (final metric in path.computeMetrics()) {
      double d = 0;
      while (d < metric.length) {
        final end = math.min(d + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(d, end), paint);
        d += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant VectorShapesPainter oldDelegate) {
    return oldDelegate.shapes != shapes ||
        oldDelegate.selectedShapeId != selectedShapeId;
  }
}

/// Interactive selection box with 8 resize handles, 1 rotation handle,
/// interior drag-to-move, and a floating Shape Style Bar.
class SelectedVectorShapeOverlay extends StatelessWidget {
  const SelectedVectorShapeOverlay({
    super.key,
    required this.shape,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.accentColor,
    required this.onUpdate,
    required this.onDuplicate,
    required this.onBringForward,
    required this.onSendBack,
    required this.onDelete,
    required this.onDeselect,
  });

  final VectorShapeModel shape;
  final double canvasWidth;
  final double canvasHeight;
  final Color accentColor;
  final ValueChanged<VectorShapeModel> onUpdate;
  final VoidCallback onDuplicate;
  final VoidCallback onBringForward;
  final VoidCallback onSendBack;
  final VoidCallback onDelete;
  final VoidCallback onDeselect;

  static const List<Color> _strokeColors = [
    Color(0xFF1A2347),
    Color(0xFF4E68F5),
    Color(0xFF2E7D6B),
    Color(0xFFC83E4D),
    Color(0xFFE2A44D),
    Color(0xFF7B4DA8),
  ];

  static const List<int?> _fillColors = [
    null,
    0x334E68F5,
    0x332E7D6B,
    0x33E2A44D,
    0x33C83E4D,
  ];

  void _translate(Offset delta) {
    final nextX = (shape.x + delta.dx)
        .clamp(0.0, math.max(0.0, canvasWidth - shape.width))
        .toDouble();
    final nextY = (shape.y + delta.dy)
        .clamp(0.0, math.max(0.0, canvasHeight - shape.height))
        .toDouble();
    final actualDx = nextX - shape.x;
    final actualDy = nextY - shape.y;
    onUpdate(shape.copyWith(
      x: nextX,
      y: nextY,
      startOffset: shape.startOffset?.translate(actualDx, actualDy),
      endOffset: shape.endOffset?.translate(actualDx, actualDy),
    ));
  }

  void _resize({
    double dxLeft = 0,
    double dyTop = 0,
    double dxRight = 0,
    double dyBottom = 0,
  }) {
    const minDim = 24.0;
    final oldRect = shape.rect;
    var left = oldRect.left + dxLeft;
    var top = oldRect.top + dyTop;
    var right = oldRect.right + dxRight;
    var bottom = oldRect.bottom + dyBottom;

    if (right - left < minDim) {
      if (dxLeft != 0) {
        left = right - minDim;
      } else {
        right = left + minDim;
      }
    }
    if (bottom - top < minDim) {
      if (dyTop != 0) {
        top = bottom - minDim;
      } else {
        bottom = top + minDim;
      }
    }

    final nextRect = Rect.fromLTRB(left, top, right, bottom);
    Offset? nextStart = shape.startOffset;
    Offset? nextEnd = shape.endOffset;
    if (nextStart != null && nextEnd != null && oldRect.width > 0 && oldRect.height > 0) {
      Offset remap(Offset p) {
        final nx = (p.dx - oldRect.left) / oldRect.width;
        final ny = (p.dy - oldRect.top) / oldRect.height;
        return Offset(
          nextRect.left + nx * nextRect.width,
          nextRect.top + ny * nextRect.height,
        );
      }
      nextStart = remap(nextStart);
      nextEnd = remap(nextEnd);
    }

    onUpdate(shape.copyWith(
      x: nextRect.left,
      y: nextRect.top,
      width: nextRect.width,
      height: nextRect.height,
      startOffset: nextStart,
      endOffset: nextEnd,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final rect = shape.rect;
    const handleSize = 14.0;
    const half = handleSize / 2;

    final styleBarTop = (rect.top > 76
            ? rect.top - 64
            : math.min(canvasHeight - 56, rect.bottom + 14))
        .toDouble();
    final styleBarLeft = rect.left
        .clamp(8.0, math.max(8.0, canvasWidth - 460))
        .toDouble();

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Selection bounding box + interior move + 8 resize handles + rotation handle
        Positioned(
          left: rect.left,
          top: rect.top,
          width: rect.width,
          height: rect.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Interior drag to move
              Positioned.fill(
                child: GestureDetector(
                  onPanUpdate: (d) => _translate(d.delta),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: accentColor, width: 1.5),
                      color: accentColor.withValues(alpha: 0.04),
                    ),
                  ),
                ),
              ),
              // Rotation stem + top rotation handle
              Positioned(
                left: rect.width / 2 - 11,
                top: -32,
                child: GestureDetector(
                  onPanUpdate: (d) {
                    onUpdate(shape.copyWith(
                      rotation: shape.rotation + d.delta.dx * 0.015,
                    ));
                  },
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: accentColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.8),
                    ),
                    child: const Icon(
                      Icons.rotate_right_rounded,
                      size: 13,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              // 8 Resize Handles (4 corners + 4 edge midpoints)
              _handle(left: -half, top: -half, onDrag: (d) => _resize(dxLeft: d.dx, dyTop: d.dy)),
              _handle(left: rect.width / 2 - half, top: -half, onDrag: (d) => _resize(dyTop: d.dy)),
              _handle(left: rect.width - half, top: -half, onDrag: (d) => _resize(dxRight: d.dx, dyTop: d.dy)),
              _handle(left: rect.width - half, top: rect.height / 2 - half, onDrag: (d) => _resize(dxRight: d.dx)),
              _handle(left: rect.width - half, top: rect.height - half, onDrag: (d) => _resize(dxRight: d.dx, dyBottom: d.dy)),
              _handle(left: rect.width / 2 - half, top: rect.height - half, onDrag: (d) => _resize(dyBottom: d.dy)),
              _handle(left: -half, top: rect.height - half, onDrag: (d) => _resize(dxLeft: d.dx, dyBottom: d.dy)),
              _handle(left: -half, top: rect.height / 2 - half, onDrag: (d) => _resize(dxLeft: d.dx)),
            ],
          ),
        ),

        // Floating Shape Style Bar
        Positioned(
          left: styleBarLeft,
          top: styleBarTop,
          child: Material(
            elevation: 8,
            borderRadius: BorderRadius.circular(14),
            color: Theme.of(context).colorScheme.surface,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Stroke color swatches
                  for (final c in _strokeColors)
                    GestureDetector(
                      onTap: () => onUpdate(shape.copyWith(strokeColorValue: c.toARGB32())),
                      child: Container(
                        width: 18,
                        height: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: shape.strokeColorValue == c.toARGB32()
                                ? accentColor
                                : Colors.white,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(width: 4),
                  // Fill color swatches (first is Transparent)
                  for (final f in _fillColors)
                    GestureDetector(
                      onTap: () => onUpdate(
                        f == null
                            ? shape.copyWith(clearFill: true)
                            : shape.copyWith(fillColorValue: f),
                      ),
                      child: Container(
                        width: 18,
                        height: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: f == null ? Colors.white : Color(f),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: shape.fillColorValue == f ? accentColor : Colors.grey,
                            width: 1.5,
                          ),
                        ),
                        child: f == null
                            ? const Icon(Icons.block, size: 11, color: Colors.redAccent)
                            : null,
                      ),
                    ),
                  IconButton(
                    tooltip: 'Thinner Stroke',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove, size: 16),
                    onPressed: () => onUpdate(shape.copyWith(
                      strokeWidth: (shape.strokeWidth - 0.8).clamp(1.0, 14.0),
                    )),
                  ),
                  IconButton(
                    tooltip: 'Thicker Stroke',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 16),
                    onPressed: () => onUpdate(shape.copyWith(
                      strokeWidth: (shape.strokeWidth + 0.8).clamp(1.0, 14.0),
                    )),
                  ),
                  IconButton(
                    tooltip: shape.lineStyle == StrokeLineStyle.dashed
                        ? 'Switch to Solid Line'
                        : 'Switch to Dashed Line',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      shape.lineStyle == StrokeLineStyle.dashed
                          ? Icons.horizontal_rule_rounded
                          : Icons.more_horiz_rounded,
                      size: 17,
                    ),
                    onPressed: () => onUpdate(shape.copyWith(
                      lineStyle: shape.lineStyle == StrokeLineStyle.dashed
                          ? StrokeLineStyle.solid
                          : StrokeLineStyle.dashed,
                    )),
                  ),
                  IconButton(
                    tooltip: 'Duplicate Shape',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    onPressed: onDuplicate,
                  ),
                  IconButton(
                    tooltip: 'Bring Forward',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.flip_to_front_rounded, size: 16),
                    onPressed: onBringForward,
                  ),
                  IconButton(
                    tooltip: 'Send Back',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.flip_to_back_rounded, size: 16),
                    onPressed: onSendBack,
                  ),
                  IconButton(
                    tooltip: 'Delete Shape',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline, size: 17, color: Colors.redAccent),
                    onPressed: onDelete,
                  ),
                  IconButton(
                    tooltip: 'Done',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.check_rounded, size: 17),
                    onPressed: onDeselect,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _handle({
    required double left,
    required double top,
    required ValueChanged<Offset> onDrag,
  }) {
    return Positioned(
      left: left,
      top: top,
      child: GestureDetector(
        onPanUpdate: (d) => onDrag(d.delta),
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: accentColor, width: 2),
          ),
        ),
      ),
    );
  }
}
