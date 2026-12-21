import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';
import 'canvas_widget.dart';
import 'paper_painter.dart';
import 'stroke_engine.dart';
import 'stroke_painter.dart';

/// Pure coordinate mapper & auto-advance region controller for the
/// GoodNotes-style Zoom Writing Window. Fully unit-testable.
class ZoomWritingRegionController {
  ZoomWritingRegionController({
    required this.pageSize,
    Rect? initialRegion,
    this.leftMargin = 48.0,
    this.rightMargin = 32.0,
    this.autoAdvanceZoneFraction = 0.22,
  }) : region = initialRegion ??
            Rect.fromLTWH(
              48.0,
              96.0,
              (pageSize.width * 0.42).clamp(220.0, 360.0),
              116.0,
            );

  final Size pageSize;
  final double leftMargin;
  final double rightMargin;
  final double autoAdvanceZoneFraction;
  Rect region;

  /// Computes uniform magnification scale so the selected [region] fills the
  /// zoom writing window cleanly without distortion.
  double computeScale(Size windowSize) {
    if (windowSize.isEmpty || region.isEmpty) return 1.0;
    final sx = windowSize.width / region.width;
    final sy = windowSize.height / region.height;
    return math.min(sx, sy).clamp(1.0, 6.0);
  }

  /// Computes centering offset inside [windowSize] so the magnified region is
  /// perfectly aligned with the viewport.
  Offset computeWindowOrigin(Size windowSize) {
    final s = computeScale(windowSize);
    final drawnW = region.width * s;
    final drawnH = region.height * s;
    return Offset(
      (windowSize.width - drawnW) * 0.5,
      (windowSize.height - drawnH) * 0.5,
    );
  }

  /// Maps a stylus point in Zoom Window coordinates into exact Page coordinates.
  Offset windowToPage(Offset windowPoint, Size windowSize) {
    final s = computeScale(windowSize);
    final origin = computeWindowOrigin(windowSize);
    return Offset(
      region.left + (windowPoint.dx - origin.dx) / s,
      region.top + (windowPoint.dy - origin.dy) / s,
    );
  }

  /// Returns true if [pagePoint] lies inside the rightmost auto-advance margin.
  bool isInAutoAdvanceZone(Offset pagePoint) {
    final thresholdX = region.right - region.width * autoAdvanceZoneFraction;
    return pagePoint.dx >= thresholdX &&
        pagePoint.dx <= region.right + 16 &&
        pagePoint.dy >= region.top - 16 &&
        pagePoint.dy <= region.bottom + 16;
  }

  /// Advances the writing box horizontally with 32% overlap context on the left;
  /// wraps cleanly to the next line at [leftMargin] upon reaching the right edge.
  Rect advanceHorizontally() {
    final stepX = region.width * 0.68;
    final maxLeft = math.max(leftMargin, pageSize.width - rightMargin - region.width);
    if (region.left + 8 < maxLeft) {
      final nextLeft = math.min(maxLeft, region.left + stepX);
      region = Rect.fromLTWH(nextLeft, region.top, region.width, region.height);
    } else {
      region = moveToNextLine();
    }
    return region;
  }

  /// Moves the writing box backward horizontally.
  Rect stepBackHorizontally() {
    final stepX = region.width * 0.68;
    final nextLeft = math.max(leftMargin, region.left - stepX);
    region = Rect.fromLTWH(nextLeft, region.top, region.width, region.height);
    return region;
  }

  /// Carriage-returns to the left margin one writing row below.
  Rect moveToNextLine({double? customLineStep}) {
    final stepY = customLineStep ?? (region.height * 0.62);
    final maxTop = math.max(0.0, pageSize.height - region.height - 16);
    final nextTop = math.min(maxTop, region.top + stepY);
    region = Rect.fromLTWH(leftMargin, nextTop, region.width, region.height);
    return region;
  }

  void setRegion(Rect next) {
    final w = next.width.clamp(140.0, pageSize.width).toDouble();
    final h = next.height.clamp(68.0, pageSize.height).toDouble();
    final l = next.left.clamp(0.0, math.max(0.0, pageSize.width - w)).toDouble();
    final t = next.top.clamp(0.0, math.max(0.0, pageSize.height - h)).toDouble();
    region = Rect.fromLTWH(l, t, w, h);
  }
}

/// GoodNotes-inspired docked Zoom Writing Window.
///
/// Renders a crisp vector-magnified slice of the current page with full S Pen
/// pressure, tilt, eraser support, resizable window height, horizontal stepping,
/// carriage return, and automatic advance when writing reaches the right margin.
class ZoomWritingWindow extends StatefulWidget {
  const ZoomWritingWindow({
    super.key,
    required this.page,
    required this.regionRect,
    required this.activeTool,
    required this.penType,
    required this.penColor,
    required this.penThickness,
    required this.penOpacity,
    required this.pressureResponse,
    required this.smoothing,
    required this.palmRejectionStylusOnly,
    required this.accentColor,
    required this.onRegionChanged,
    required this.onStrokeCommitted,
    required this.onStrokesErased,
    required this.onClose,
  });

  final PageModel page;
  final Rect regionRect;
  final CanvasTool activeTool;
  final PenType penType;
  final Color penColor;
  final double penThickness;
  final double penOpacity;
  final double pressureResponse;
  final double smoothing;
  final bool palmRejectionStylusOnly;
  final Color accentColor;
  final ValueChanged<Rect> onRegionChanged;
  final ValueChanged<StrokeModel> onStrokeCommitted;
  final ValueChanged<List<StrokeModel>> onStrokesErased;
  final VoidCallback onClose;

  @override
  State<ZoomWritingWindow> createState() => _ZoomWritingWindowState();
}

class _ZoomWritingWindowState extends State<ZoomWritingWindow> {
  static const _uuid = Uuid();

  late ZoomWritingRegionController _regionCtrl;
  final ValueNotifier<StrokeModel?> _activeStrokeNotifier = ValueNotifier(null);
  double _windowHeight = 250.0;
  bool _autoAdvanceEnabled = true;
  int? _activePointerId;
  bool _invertedEraser = false;
  Timer? _autoAdvanceTimer;

  @override
  void initState() {
    super.initState();
    _regionCtrl = ZoomWritingRegionController(
      pageSize: Size(widget.page.width, widget.page.height),
      initialRegion: widget.regionRect,
    );
  }

  @override
  void didUpdateWidget(covariant ZoomWritingWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page.width != widget.page.width ||
        oldWidget.page.height != widget.page.height) {
      _regionCtrl = ZoomWritingRegionController(
        pageSize: Size(widget.page.width, widget.page.height),
        initialRegion: widget.regionRect,
      );
    } else if (oldWidget.regionRect != widget.regionRect) {
      _regionCtrl.setRegion(widget.regionRect);
    }
  }

  @override
  void dispose() {
    _autoAdvanceTimer?.cancel();
    _activeStrokeNotifier.dispose();
    super.dispose();
  }

  bool _isAllowedInput(PointerEvent event) {
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus ||
        event.kind == PointerDeviceKind.mouse) {
      return true;
    }
    return !widget.palmRejectionStylusOnly;
  }

  double _normalizePressure(PointerEvent event) {
    if (event.pressureMax <= event.pressureMin) return 0.55;
    final norm =
        (event.pressure - event.pressureMin) / (event.pressureMax - event.pressureMin);
    return norm <= 0.01 ? 0.55 : norm.clamp(0.05, 1.0);
  }

  void _handlePointerDown(PointerDownEvent event, Size boxSize) {
    if (!_isAllowedInput(event) || _activePointerId != null) return;
    _autoAdvanceTimer?.cancel();
    _activePointerId = event.pointer;
    _invertedEraser = event.kind == PointerDeviceKind.invertedStylus;

    final pagePt = _regionCtrl.windowToPage(event.localPosition, boxSize);

    if (_invertedEraser ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _eraseAt(pagePt);
      return;
    }

    _activeStrokeNotifier.value = StrokeModel(
      id: _uuid.v4(),
      penType: widget.penType,
      colorValue: widget.penColor.toARGB32(),
      width: widget.penThickness,
      opacity: widget.penType == PenType.highlighter
          ? math.min(0.45, widget.penOpacity)
          : widget.penOpacity,
      pressureResponse: widget.pressureResponse,
      smoothing: widget.smoothing,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      points: [
        StrokePoint(
          x: pagePt.dx,
          y: pagePt.dy,
          pressure: _normalizePressure(event),
          tilt: event.tilt,
          orientation: event.orientation,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ),
      ],
    );
  }

  void _handlePointerMove(PointerMoveEvent event, Size boxSize) {
    if (event.pointer != _activePointerId) return;
    final pagePt = _regionCtrl.windowToPage(event.localPosition, boxSize);

    if (_invertedEraser ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _eraseAt(pagePt);
      return;
    }

    final current = _activeStrokeNotifier.value;
    if (current == null) return;
    if (current.points.isNotEmpty &&
        (current.points.last.offset - pagePt).distance < 0.7) {
      return;
    }
    _activeStrokeNotifier.value = current.copyWith(
      points: [
        ...current.points,
        StrokePoint(
          x: pagePt.dx,
          y: pagePt.dy,
          pressure: _normalizePressure(event),
          tilt: event.tilt,
          orientation: event.orientation,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ),
      ],
    );
  }

  void _handlePointerUp(PointerEvent event) {
    if (event.pointer != _activePointerId) return;
    _activePointerId = null;

    if (_invertedEraser ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _invertedEraser = false;
      return;
    }

    final finished = _activeStrokeNotifier.value;
    _activeStrokeNotifier.value = null;
    if (finished == null || finished.points.isEmpty) return;

    final smoothed = finished.copyWith(
      points: StrokeEngine.smoothPoints(finished.points, widget.smoothing),
    );
    widget.onStrokeCommitted(smoothed);

    // Trigger smooth GoodNotes auto-advance when stroke enters the right margin!
    if (_autoAdvanceEnabled &&
        _regionCtrl.isInAutoAdvanceZone(smoothed.points.last.offset)) {
      _autoAdvanceTimer?.cancel();
      _autoAdvanceTimer = Timer(const Duration(milliseconds: 460), () {
        if (!mounted) return;
        final next = _regionCtrl.advanceHorizontally();
        widget.onRegionChanged(next);
      });
    }
  }

  void _eraseAt(Offset pagePt) {
    final radius = math.max(10.0, widget.penThickness * 2.2);
    if (widget.activeTool == CanvasTool.partialEraser) {
      final next = <StrokeModel>[];
      bool changed = false;
      for (final s in widget.page.strokes) {
        final pieces = StrokeEngine.partialEraseStroke(s, pagePt, radius);
        if (pieces.length != 1 || pieces.first.id != s.id) changed = true;
        next.addAll(pieces);
      }
      if (changed) widget.onStrokesErased(next);
    } else {
      final next = widget.page.strokes
          .where((s) => !StrokeEngine.strokeIntersectsPoint(s, pagePt, radius))
          .toList();
      if (next.length != widget.page.strokes.length) {
        widget.onStrokesErased(next);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 12,
      color: scheme.surfaceContainerLowest,
      child: Container(
        height: _windowHeight,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: widget.accentColor, width: 2.2),
          ),
        ),
        child: Column(
          children: [
            // Draggable resize handle + controls header
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (d) {
                setState(() {
                  _windowHeight = (_windowHeight - d.delta.dy).clamp(185.0, 440.0);
                });
              },
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                color: scheme.surfaceContainerLow,
                child: Row(
                  children: [
                    Icon(Icons.drag_handle_rounded,
                        size: 18, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(
                      'Zoom Writing',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: widget.accentColor,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: const Text('Auto-Advance', style: TextStyle(fontSize: 11)),
                      selected: _autoAdvanceEnabled,
                      onSelected: (v) => setState(() => _autoAdvanceEnabled = v),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Step Left',
                      icon: const Icon(Icons.chevron_left_rounded, size: 20),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final next = _regionCtrl.stepBackHorizontally();
                        widget.onRegionChanged(next);
                      },
                    ),
                    IconButton(
                      tooltip: 'Advance Right',
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final next = _regionCtrl.advanceHorizontally();
                        widget.onRegionChanged(next);
                      },
                    ),
                    IconButton(
                      tooltip: 'Next Line (Carriage Return)',
                      icon: const Icon(Icons.keyboard_return_rounded, size: 19),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final next = _regionCtrl.moveToNextLine();
                        widget.onRegionChanged(next);
                      },
                    ),
                    IconButton(
                      tooltip: 'Close Zoom Window',
                      icon: const Icon(Icons.close_rounded, size: 19),
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),
            ),
            // Magnified Vector Writing Canvas
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final boxSize = constraints.biggest;
                  final magScale = _regionCtrl.computeScale(boxSize);
                  final origin = _regionCtrl.computeWindowOrigin(boxSize);
                  final drawnW = _regionCtrl.region.width * magScale;
                  final advanceBandW =
                      drawnW * _regionCtrl.autoAdvanceZoneFraction;

                  return ClipRect(
                    child: Stack(
                      children: [
                        // Magnified paper + committed vector strokes
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: _activeStrokeNotifier,
                            builder: (_, __) => CustomPaint(
                              painter: _MagnifiedRegionPainter(
                                page: widget.page,
                                region: _regionCtrl.region,
                                scale: magScale,
                                origin: origin,
                                accentColor: widget.accentColor,
                                activeStroke: _activeStrokeNotifier.value,
                              ),
                            ),
                          ),
                        ),
                        // Right-side visual auto-advance zone indicator
                        if (_autoAdvanceEnabled)
                          Positioned(
                            right: (boxSize.width - origin.dx - drawnW)
                                .clamp(0.0, boxSize.width),
                            top: 0,
                            bottom: 0,
                            width: advanceBandW,
                            child: IgnorePointer(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: widget.accentColor.withValues(alpha: 0.08),
                                  border: Border(
                                    left: BorderSide(
                                      color: widget.accentColor.withValues(alpha: 0.35),
                                      width: 1.2,
                                    ),
                                  ),
                                ),
                                alignment: Alignment.topRight,
                                padding: const EdgeInsets.all(6),
                                child: Text(
                                  'AUTO →',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.7,
                                    color: widget.accentColor.withValues(alpha: 0.7),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        // S Pen / Stylus input listener
                        Positioned.fill(
                          child: Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: (e) => _handlePointerDown(e, boxSize),
                            onPointerMove: (e) => _handlePointerMove(e, boxSize),
                            onPointerUp: _handlePointerUp,
                            onPointerCancel: _handlePointerUp,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MagnifiedRegionPainter extends CustomPainter {
  const _MagnifiedRegionPainter({
    required this.page,
    required this.region,
    required this.scale,
    required this.origin,
    required this.accentColor,
    this.activeStroke,
  });

  final PageModel page;
  final Rect region;
  final double scale;
  final Offset origin;
  final Color accentColor;
  final StrokeModel? activeStroke;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..color = Color(page.paperColorValue),
    );

    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale, scale);
    canvas.translate(-region.left, -region.top);

    final pageSize = Size(page.width, page.height);
    PaperBackgroundPainter(
      paperType: page.paperType,
      paperColor: Color(page.paperColorValue),
      templateId: page.templateId,
      accentColor: accentColor,
    ).paint(canvas, pageSize);

    // Filter strokes to those intersecting the magnified region for 60fps performance
    final expanded = region.inflate(40);
    final visibleStrokes = page.strokes
        .where((s) => s.bounds.overlaps(expanded))
        .toList(growable: false);

    StrokeLayerPainter(
      strokes: visibleStrokes,
      activeStroke: activeStroke,
    ).paint(canvas, pageSize);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MagnifiedRegionPainter oldDelegate) {
    return oldDelegate.page != page ||
        oldDelegate.region != region ||
        oldDelegate.scale != scale ||
        oldDelegate.activeStroke != activeStroke;
  }
}
