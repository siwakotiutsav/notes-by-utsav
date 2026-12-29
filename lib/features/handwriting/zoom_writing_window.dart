import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';
import '../math_ocr/recognition_service.dart';
import 'canvas_widget.dart';
import 'paper_painter.dart';
import 'stroke_engine.dart';
import 'stroke_painter.dart';

/// Pure coordinate mapper, magnification controller & auto-advance engine for
/// the GoodNotes-style Zoom Writing Window. Uses the shared document coordinate
/// system so strokes written in the zoom window render identically on the page.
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
              (pageSize.width * 0.40).clamp(220.0, 360.0).toDouble(),
              116.0,
            );

  final Size pageSize;
  final double leftMargin;
  final double rightMargin;
  final double autoAdvanceZoneFraction;
  Rect region;

  /// Computes uniform magnification scale so the selected [region] fills the
  /// zoom writing window cleanly without aspect distortion.
  double computeScale(Size windowSize) {
    if (windowSize.isEmpty || region.isEmpty) return 1.0;
    final sx = windowSize.width / region.width;
    final sy = windowSize.height / region.height;
    return math.min(sx, sy).clamp(1.0, 6.0);
  }

  /// Computes centering offset inside [windowSize] so the magnified region is
  /// accurately aligned with the viewport.
  Offset computeWindowOrigin(Size windowSize) {
    final s = computeScale(windowSize);
    final drawnW = region.width * s;
    final drawnH = region.height * s;
    return Offset(
      (windowSize.width - drawnW) * 0.5,
      (windowSize.height - drawnH) * 0.5,
    );
  }

  /// Maps a stylus point in Zoom Window coordinates into exact Document/Page coordinates.
  Offset windowToPage(Offset windowPoint, Size windowSize) {
    final s = computeScale(windowSize);
    final origin = computeWindowOrigin(windowSize);
    return Offset(
      region.left + (windowPoint.dx - origin.dx) / s,
      region.top + (windowPoint.dy - origin.dy) / s,
    );
  }

  /// Resizes the magnified target region around its center to match a desired
  /// magnification factor (`1.5x`–`4.5x`) relative to [windowSize].
  Rect applyMagnification(double targetMagnification, Size windowSize) {
    final mag = targetMagnification.clamp(1.5, 4.5);
    final refW = windowSize.width > 120 ? windowSize.width : 820.0;
    final refH = windowSize.height > 80 ? windowSize.height : 220.0;
    final desiredW = (refW / mag).clamp(140.0, pageSize.width - leftMargin).toDouble();
    final desiredH = (refH / mag).clamp(68.0, pageSize.height * 0.45).toDouble();
    final center = region.center;
    setRegion(Rect.fromCenter(center: center, width: desiredW, height: desiredH));
    return region;
  }

  /// Resets the magnified region to a comfortable default writing strip on the page.
  Rect resetRegion({double magnification = 2.5, Size windowSize = const Size(820, 220)}) {
    final mag = magnification.clamp(1.5, 4.5);
    final w = (windowSize.width / mag).clamp(160.0, pageSize.width - leftMargin).toDouble();
    final h = (windowSize.height / mag).clamp(76.0, pageSize.height * 0.35).toDouble();
    setRegion(Rect.fromLTWH(leftMargin, 96.0, w, h));
    return region;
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

/// Placement computed for a single word/phrase converted inside the Zoom Writing Window.
class ZoomPlacedWord {
  const ZoomPlacedWord({
    required this.text,
    required this.origin,
    required this.width,
    required this.height,
    required this.fontSize,
    required this.baselineY,
  });

  final String text;
  final Offset origin;
  final double width;
  final double height;
  final double fontSize;
  final double baselineY;
}

/// Pure, unit-testable cursor & word-wrapping controller for progressive
/// handwriting-to-text inside the Zoom Writing Window.
///
/// Places recognized words left-to-right on the page's typed text layer,
/// snaps baselines to ruled notebook lines (`fontSize = lineHeight * 0.65`),
/// and wraps cleanly to the next ruled line upon reaching the right margin.
class ZoomTextCursorController {
  ZoomTextCursorController({
    required this.paperType,
    required this.pageWidth,
    required this.pageHeight,
    this.leftMargin = 48.0,
    this.rightMargin = 36.0,
    double? initialX,
    double? initialY,
  }) {
    final metrics = HandwritingLineLayoutEngine.computeRuledLineMetrics(
      paperType,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
    );
    isLined = metrics.isLined;
    lineHeight = metrics.isLined ? metrics.lineHeight : 32.0;
    firstLineY = metrics.isLined ? metrics.firstLineY : 96.0;
    fontSize = metrics.isLined
        ? (metrics.lineHeight * 0.65).clamp(11.0, 28.0).toDouble()
        : 18.0;

    cursorX = (initialX ?? leftMargin).clamp(leftMargin, pageWidth - rightMargin);
    final rawY = initialY ?? (firstLineY + lineHeight * 2);
    if (isLined) {
      final lineIdx = math.max(0, ((rawY - firstLineY) / lineHeight).round());
      baselineY = firstLineY + lineIdx * lineHeight;
    } else {
      baselineY = rawY;
    }
  }

  final PaperType paperType;
  final double pageWidth;
  final double pageHeight;
  final double leftMargin;
  final double rightMargin;

  late final bool isLined;
  late final double lineHeight;
  late final double firstLineY;
  late final double fontSize;

  late double cursorX;
  late double baselineY;

  double get _spaceWidth => fontSize * 0.42;

  /// Places [rawText] at the active cursor, wrapping cleanly to the next ruled
  /// line if it would overflow [pageWidth] - [rightMargin], and advances [cursorX].
  ZoomPlacedWord placeWord(String rawText) {
    final text = rawText.trim();
    final estimatedW = math.max(fontSize * 1.4, text.length * fontSize * 0.56 + 12.0);
    final maxRight = pageWidth - rightMargin;

    if (cursorX > leftMargin && cursorX + estimatedW > maxRight) {
      newLine();
    }

    final placedX = cursorX;
    final textTopY = math.max(4.0, baselineY - fontSize * 1.12);
    final placed = ZoomPlacedWord(
      text: text,
      origin: Offset(placedX, textTopY),
      width: estimatedW.clamp(48.0, pageWidth - leftMargin - rightMargin),
      height: (fontSize * 1.85).clamp(28.0, 72.0),
      fontSize: fontSize,
      baselineY: baselineY,
    );

    cursorX += estimatedW + _spaceWidth;
    if (cursorX > maxRight) {
      newLine();
    }
    return placed;
  }

  void insertSpace() {
    cursorX += _spaceWidth * 1.6;
    if (cursorX > pageWidth - rightMargin) {
      newLine();
    }
  }

  void newLine() {
    cursorX = leftMargin;
    baselineY = math.min(pageHeight - 24.0, baselineY + lineHeight);
  }

  void jumpTo(Offset pagePoint) {
    cursorX = pagePoint.dx.clamp(leftMargin, pageWidth - rightMargin);
    if (isLined) {
      final lineIdx = math.max(0, ((pagePoint.dy - firstLineY) / lineHeight).round());
      baselineY = firstLineY + lineIdx * lineHeight;
    } else {
      baselineY = pagePoint.dy.clamp(32.0, pageHeight - 24.0);
    }
  }
}

/// GoodNotes-inspired docked Zoom Writing Window (v2.2.1).
///
/// Shares [sharedLiveStrokeNotifier] with the main page [HandwritingCanvasWidget]
/// so every S Pen movement draws simultaneously in REAL TIME on both the magnified
/// input window and the original notebook page above using identical vector coordinates.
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
    required this.magnification,
    required this.autoAdvanceEnabled,
    this.textModeEnabled = false,
    this.sharedLiveStrokeNotifier,
    required this.onRegionChanged,
    required this.onMagnificationChanged,
    required this.onAutoAdvanceChanged,
    this.onTextModeChanged,
    this.onConvertZoomStrokesToText,
    this.onInsertSpace,
    this.onInsertNewLine,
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
  final double magnification;
  final bool autoAdvanceEnabled;
  final bool textModeEnabled;
  final ValueNotifier<StrokeModel?>? sharedLiveStrokeNotifier;
  final ValueChanged<Rect> onRegionChanged;
  final ValueChanged<double> onMagnificationChanged;
  final ValueChanged<bool> onAutoAdvanceChanged;
  final ValueChanged<bool>? onTextModeChanged;
  final Future<void> Function(List<StrokeModel> pendingStrokes)?
      onConvertZoomStrokesToText;
  final VoidCallback? onInsertSpace;
  final VoidCallback? onInsertNewLine;
  final ValueChanged<StrokeModel> onStrokeCommitted;
  final ValueChanged<List<StrokeModel>> onStrokesErased;
  final VoidCallback onClose;

  @override
  State<ZoomWritingWindow> createState() => _ZoomWritingWindowState();
}

class _ZoomWritingWindowState extends State<ZoomWritingWindow> {
  static const _uuid = Uuid();

  late ZoomWritingRegionController _regionCtrl;
  ValueNotifier<StrokeModel?>? _ownedLiveStrokeNotifier;
  double _windowHeight = 256.0;
  Size _lastBoxSize = const Size(820, 210);
  int? _activePointerId;
  bool _invertedEraser = false;
  Timer? _autoAdvanceTimer;
  Timer? _textConvertTimer;
  final List<StrokeModel> _pendingTextStrokes = [];
  bool _convertingText = false;

  // Strict pointer-ID routing maps: stylus writes/erases, 1-finger touch does
  // nothing in stylus-only mode, 2-finger touch pans the magnified region.
  final Map<int, Offset> _activeStylusPointers = {};
  final Map<int, Offset> _activeTouchPointers = {};
  Offset? _prevTwoFingerFocal;

  ValueNotifier<StrokeModel?> get _liveNotifier =>
      widget.sharedLiveStrokeNotifier ??
      (_ownedLiveStrokeNotifier ??= ValueNotifier<StrokeModel?>(null));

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
    _textConvertTimer?.cancel();
    if (_liveNotifier.value != null) {
      _liveNotifier.value = null;
    }
    _ownedLiveStrokeNotifier?.dispose();
    super.dispose();
  }

  Future<void> _flushPendingTextStrokes() async {
    _textConvertTimer?.cancel();
    if (_pendingTextStrokes.isEmpty || _convertingText) return;
    final batch = List<StrokeModel>.from(_pendingTextStrokes);
    setState(() {
      _pendingTextStrokes.clear();
      _convertingText = true;
    });
    try {
      await widget.onConvertZoomStrokesToText?.call(batch);
    } finally {
      if (mounted) {
        setState(() => _convertingText = false);
      }
    }
  }

  bool _isStylus(PointerEvent event) {
    return event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
  }

  bool _isAllowedStylusOrDrawingInput(PointerEvent event) {
    if (_isStylus(event) || event.kind == PointerDeviceKind.mouse) {
      return true;
    }
    if (_activeTouchPointers.length >= 2) return false;
    return !widget.palmRejectionStylusOnly;
  }

  double _normalizePressure(PointerEvent event) {
    if (event.pressureMax <= event.pressureMin) return 0.55;
    final norm =
        (event.pressure - event.pressureMin) / (event.pressureMax - event.pressureMin);
    return norm <= 0.01 ? 0.55 : norm.clamp(0.05, 1.0);
  }

  void _handlePointerDown(PointerDownEvent event, Size boxSize) {
    if (_isStylus(event)) {
      _activeStylusPointers[event.pointer] = event.localPosition;
    } else if (event.kind == PointerDeviceKind.touch) {
      _activeTouchPointers[event.pointer] = event.localPosition;
      if (_activeTouchPointers.length >= 2) {
        // Cancel any stray finger mark and smoothly pan the magnified focus region!
        if (_activePointerId != null &&
            _activeTouchPointers.containsKey(_activePointerId)) {
          _activePointerId = null;
          _liveNotifier.value = null;
        }
        final pts = _activeTouchPointers.values.toList(growable: false);
        _prevTwoFingerFocal = (pts[0] + pts[1]) * 0.5;
        return;
      }
      if (widget.palmRejectionStylusOnly) {
        // 1-finger touch in stylus-only mode: do nothing.
        return;
      }
    }

    if (!_isAllowedStylusOrDrawingInput(event) || _activePointerId != null) return;
    // Never interrupt an active stroke with an earlier auto-advance or text-convert timer.
    _autoAdvanceTimer?.cancel();
    _textConvertTimer?.cancel();
    _activePointerId = event.pointer;
    _invertedEraser = event.kind == PointerDeviceKind.invertedStylus;

    final pagePt = _regionCtrl.windowToPage(event.localPosition, boxSize);

    if (_invertedEraser ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _eraseAt(pagePt);
      return;
    }

    _liveNotifier.value = StrokeModel(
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
    if (_isStylus(event)) {
      if (!_activeStylusPointers.containsKey(event.pointer)) return;
      _activeStylusPointers[event.pointer] = event.localPosition;
    } else if (event.kind == PointerDeviceKind.touch &&
        _activeTouchPointers.containsKey(event.pointer)) {
      _activeTouchPointers[event.pointer] = event.localPosition;
      if (_activeTouchPointers.length >= 2) {
        final pts = _activeTouchPointers.values.toList(growable: false);
        final focal = (pts[0] + pts[1]) * 0.5;
        if (_prevTwoFingerFocal != null) {
          final delta = focal - _prevTwoFingerFocal!;
          final scale = _regionCtrl.computeScale(boxSize);
          _regionCtrl.setRegion(_regionCtrl.region.shift(
            Offset(-delta.dx / scale, -delta.dy / scale),
          ));
          widget.onRegionChanged(_regionCtrl.region);
        }
        _prevTwoFingerFocal = focal;
        return;
      }
      if (widget.palmRejectionStylusOnly) {
        return;
      }
    }

    if (event.pointer != _activePointerId) return;
    final pagePt = _regionCtrl.windowToPage(event.localPosition, boxSize);

    if (_invertedEraser ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _eraseAt(pagePt);
      return;
    }

    final current = _liveNotifier.value;
    if (current == null) return;
    if (current.points.isNotEmpty &&
        (current.points.last.offset - pagePt).distance < 0.65) {
      return;
    }
    // Mutating _liveNotifier updates BOTH the Zoom Window AND the Original Page simultaneously!
    _liveNotifier.value = current.copyWith(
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
    if (_isStylus(event)) {
      _activeStylusPointers.remove(event.pointer);
    } else if (event.kind == PointerDeviceKind.touch) {
      _activeTouchPointers.remove(event.pointer);
      if (_activeTouchPointers.length < 2) {
        _prevTwoFingerFocal = null;
      }
      if (widget.palmRejectionStylusOnly) return;
    }

    if (event.pointer != _activePointerId) return;
    _activePointerId = null;

    if (_invertedEraser ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _invertedEraser = false;
      return;
    }

    final finished = _liveNotifier.value;
    _liveNotifier.value = null;
    if (finished == null || finished.points.isEmpty) return;

    final smoothed = finished.copyWith(
      points: StrokeEngine.smoothPoints(finished.points, widget.smoothing),
    );

    if (widget.textModeEnabled && widget.onConvertZoomStrokesToText != null) {
      // Text Mode: accumulate word/phrase strokes inside the zoom box and trigger
      // offline ML Kit conversion after a 700ms pause (clearing strokes on insert).
      setState(() => _pendingTextStrokes.add(smoothed));
      _textConvertTimer?.cancel();
      _textConvertTimer = Timer(const Duration(milliseconds: 700), () {
        if (mounted && _activePointerId == null) {
          _flushPendingTextStrokes();
        }
      });
      return;
    }

    widget.onStrokeCommitted(smoothed);

    // Only advance AFTER the stroke finishes cleanly and after a brief cursive pause.
    if (widget.autoAdvanceEnabled &&
        _regionCtrl.isInAutoAdvanceZone(smoothed.points.last.offset)) {
      _autoAdvanceTimer?.cancel();
      _autoAdvanceTimer = Timer(const Duration(milliseconds: 480), () {
        if (!mounted || _activePointerId != null) return;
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

  void _changeMagnification(double nextMag) {
    final clamped = nextMag.clamp(1.5, 4.5);
    widget.onMagnificationChanged(clamped);
    final updated = _regionCtrl.applyMagnification(clamped, _lastBoxSize);
    widget.onRegionChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final maxH = isLandscape ? 320.0 : 440.0;

    return Material(
      elevation: 12,
      color: scheme.surfaceContainerLowest,
      child: Container(
        height: _windowHeight.clamp(180.0, maxH),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: widget.accentColor, width: 2.2),
          ),
        ),
        child: Column(
          children: [
            // Draggable resize handle + full GoodNotes zoom controls bar
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (d) {
                setState(() {
                  _windowHeight = (_windowHeight - d.delta.dy).clamp(180.0, maxH);
                });
              },
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                color: scheme.surfaceContainerLow,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      Icon(Icons.drag_handle_rounded,
                          size: 18, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text(
                        'Zoom Writing',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                          color: widget.accentColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Adjustable magnification controls (remembered in settings!)
                      IconButton(
                        tooltip: 'Decrease Magnification',
                        icon: const Icon(Icons.remove_circle_outline, size: 18),
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            _changeMagnification(widget.magnification - 0.5),
                      ),
                      Text(
                        '${widget.magnification.toStringAsFixed(1)}×',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Increase Magnification',
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            _changeMagnification(widget.magnification + 0.5),
                      ),
                      IconButton(
                        tooltip: 'Reset Zoom Focus',
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          widget.onMagnificationChanged(2.5);
                          final reset = _regionCtrl.resetRegion(
                            magnification: 2.5,
                            windowSize: _lastBoxSize,
                          );
                          widget.onRegionChanged(reset);
                        },
                      ),
                      const SizedBox(width: 6),
                      // Ink vs. Text (Live Progressive Convert-to-Text) toggle
                      FilterChip(
                        key: const ValueKey('zoom_window_text_mode_toggle'),
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          widget.textModeEnabled
                              ? Icons.text_fields_rounded
                              : Icons.draw_outlined,
                          size: 15,
                        ),
                        label: Text(
                          widget.textModeEnabled ? 'Text' : 'Ink',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: widget.textModeEnabled,
                        onSelected: (enabled) {
                          if (!enabled && _pendingTextStrokes.isNotEmpty) {
                            _flushPendingTextStrokes();
                          }
                          widget.onTextModeChanged?.call(enabled);
                        },
                      ),
                      if (widget.textModeEnabled) ...[
                        IconButton(
                          tooltip: 'Convert & Insert Space',
                          icon: const Icon(Icons.space_bar_rounded, size: 19),
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            await _flushPendingTextStrokes();
                            widget.onInsertSpace?.call();
                          },
                        ),
                      ],
                      const SizedBox(width: 4),
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('Auto-Advance',
                            style: TextStyle(fontSize: 11)),
                        selected: widget.autoAdvanceEnabled,
                        onSelected: widget.onAutoAdvanceChanged,
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Advance Backward',
                        icon: const Icon(Icons.chevron_left_rounded, size: 20),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          final next = _regionCtrl.stepBackHorizontally();
                          widget.onRegionChanged(next);
                        },
                      ),
                      IconButton(
                        tooltip: 'Advance Forward',
                        icon: const Icon(Icons.chevron_right_rounded, size: 20),
                        visualDensity: VisualDensity.compact,
                        onPressed: () async {
                          if (widget.textModeEnabled) {
                            await _flushPendingTextStrokes();
                          }
                          final next = _regionCtrl.advanceHorizontally();
                          widget.onRegionChanged(next);
                        },
                      ),
                      IconButton(
                        tooltip: 'Next Line (Carriage Return)',
                        icon: const Icon(Icons.keyboard_return_rounded, size: 19),
                        visualDensity: VisualDensity.compact,
                        onPressed: () async {
                          if (widget.textModeEnabled) {
                            await _flushPendingTextStrokes();
                            widget.onInsertNewLine?.call();
                          }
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
            ),
            // Magnified Vector Writing Canvas synced in real time with main page
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final boxSize = constraints.biggest;
                  _lastBoxSize = boxSize;
                  final magScale = _regionCtrl.computeScale(boxSize);
                  final origin = _regionCtrl.computeWindowOrigin(boxSize);
                  final drawnW = _regionCtrl.region.width * magScale;
                  final advanceBandW =
                      drawnW * _regionCtrl.autoAdvanceZoneFraction;

                  return ClipRect(
                    child: Stack(
                      children: [
                        // Magnified paper + committed vector strokes + live active stroke
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: _liveNotifier,
                            builder: (_, __) => CustomPaint(
                              painter: _MagnifiedRegionPainter(
                                page: widget.page,
                                region: _regionCtrl.region,
                                scale: magScale,
                                origin: origin,
                                accentColor: widget.accentColor,
                                pendingTextStrokes: _pendingTextStrokes,
                                activeStroke: _liveNotifier.value,
                              ),
                            ),
                          ),
                        ),
                        // Right-side visual advancement region
                        Positioned(
                          right: (boxSize.width - origin.dx - drawnW)
                              .clamp(0.0, boxSize.width),
                          top: 0,
                          bottom: 0,
                          width: advanceBandW,
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                color: widget.accentColor.withValues(
                                  alpha: widget.autoAdvanceEnabled ? 0.09 : 0.03,
                                ),
                                border: Border(
                                  left: BorderSide(
                                    color: widget.accentColor.withValues(
                                      alpha: widget.autoAdvanceEnabled ? 0.42 : 0.18,
                                    ),
                                    width: 1.2,
                                  ),
                                ),
                              ),
                              alignment: Alignment.topRight,
                              padding: const EdgeInsets.all(6),
                              child: Text(
                                widget.autoAdvanceEnabled ? 'AUTO →' : 'MANUAL',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: widget.accentColor.withValues(alpha: 0.72),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // S Pen / Stylus input + 2-finger region pan listener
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
    this.pendingTextStrokes = const [],
    this.activeStroke,
  });

  final PageModel page;
  final Rect region;
  final double scale;
  final Offset origin;
  final Color accentColor;
  final List<StrokeModel> pendingTextStrokes;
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
    final visibleStrokes = [
      ...page.strokes.where((s) => s.bounds.overlaps(expanded)),
      ...pendingTextStrokes,
    ];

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
        oldDelegate.pendingTextStrokes.length != pendingTextStrokes.length ||
        oldDelegate.activeStroke != activeStroke;
  }
}
