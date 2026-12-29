import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter/material.dart';

/// Immutable transform state for [ZoomablePageViewport].
class ZoomTransformState {
  const ZoomTransformState({
    this.scale = 1.0,
    this.offset = Offset.zero,
  });

  final double scale;
  final Offset offset;

  Matrix4 toMatrix4() {
    final m = Matrix4.identity();
    m.translate(offset.dx, offset.dy);
    m.scale(scale, scale, 1.0);
    return m;
  }

  /// Converts a viewport-local screen point into content/page coordinates.
  Offset viewportToContent(Offset viewportPoint) {
    return Offset(
      (viewportPoint.dx - offset.dx) / scale,
      (viewportPoint.dy - offset.dy) / scale,
    );
  }

  /// Converts a content/page point into viewport-local screen coordinates.
  Offset contentToViewport(Offset contentPoint) {
    return Offset(
      contentPoint.dx * scale + offset.dx,
      contentPoint.dy * scale + offset.dy,
    );
  }
}

/// Pure, unit-testable math & state controller for smooth 25%–500% focal-point
/// pinch zooming, two-finger panning, fit-to-page reset, and double-tap zoom.
class ZoomViewportController extends ValueNotifier<ZoomTransformState> {
  ZoomViewportController({
    this.minScale = 0.25,
    this.maxScale = 5.0,
    ZoomTransformState initial = const ZoomTransformState(),
    bool isZoomLocked = false,
    double? lockedScale,
  })  : _isZoomLocked = isZoomLocked,
        _lockedScale = (lockedScale ?? initial.scale).clamp(minScale, maxScale),
        super(isZoomLocked
            ? ZoomTransformState(
                scale: (lockedScale ?? initial.scale).clamp(minScale, maxScale),
                offset: initial.offset,
              )
            : initial);

  /// Quick zoom preset factors (100%, 150%, 175%, 200%, 225%, 250%, 300%).
  static const List<double> zoomPresets = [1.0, 1.5, 1.75, 2.0, 2.25, 2.5, 3.0];

  final double minScale;
  final double maxScale;

  bool _isZoomLocked;
  double _lockedScale;

  bool get isZoomLocked => _isZoomLocked;
  double get lockedScale => _lockedScale;
  double get scale => value.scale;
  Offset get offset => value.offset;
  int get zoomPercent => (value.scale * 100).round();

  /// Locks or unlocks the zoom scale component while preserving panning.
  void setZoomLocked(bool locked, {double? scale}) {
    _isZoomLocked = locked;
    if (scale != null) {
      _lockedScale = scale.clamp(minScale, maxScale);
    } else if (locked) {
      _lockedScale = value.scale.clamp(minScale, maxScale);
    }
    if (locked && (value.scale - _lockedScale).abs() > 0.0001) {
      value = ZoomTransformState(scale: _lockedScale, offset: value.offset);
    } else {
      notifyListeners();
    }
  }

  /// Jumps immediately to a zoom preset (e.g., 1.0, 1.5, 2.0, 5.0).
  /// If zoom is currently locked, [_lockedScale] is updated to match.
  void setZoomPreset(
    double targetScale, {
    Offset? focalPoint,
    Size? viewportSize,
    Size? contentSize,
  }) {
    final nextScale = targetScale.clamp(minScale, maxScale);
    if (_isZoomLocked) {
      _lockedScale = nextScale;
    }
    final current = value;
    final anchor = focalPoint ??
        (viewportSize != null && !viewportSize.isEmpty
            ? Offset(viewportSize.width * 0.5, viewportSize.height * 0.5)
            : Offset.zero);
    final appliedRatio = nextScale / current.scale;
    final rawOffset = Offset(
      anchor.dx - (anchor.dx - current.offset.dx) * appliedRatio,
      anchor.dy - (anchor.dy - current.offset.dy) * appliedRatio,
    );
    value = ZoomTransformState(
      scale: nextScale,
      offset: _clampOffset(rawOffset, nextScale, viewportSize, contentSize),
    );
  }

  /// Applies a pinch zoom and/or pan around [focalPoint] in viewport coordinates,
  /// keeping the content point beneath the user's fingers anchored accurately.
  ///
  /// When [isZoomLocked] is true, the scale stays frozen at [lockedScale] while
  /// panning continues to work smoothly.
  void applyPinchAndPan({
    required double scaleFactor,
    required Offset focalPoint,
    Offset panDelta = Offset.zero,
    Size? viewportSize,
    Size? contentSize,
  }) {
    final current = value;
    if (_isZoomLocked) {
      final frozenScale = _lockedScale;
      final nextOffset = _clampOffset(
        current.offset + panDelta,
        frozenScale,
        viewportSize,
        contentSize,
      );
      value = ZoomTransformState(scale: frozenScale, offset: nextOffset);
      return;
    }

    final nextScale = (current.scale * scaleFactor).clamp(minScale, maxScale);
    final appliedRatio = nextScale / current.scale;

    // Anchor zoom directly under the user's fingers:
    // contentPt = (focal - oldOffset) / oldScale
    // newOffset = focal - contentPt * newScale + panDelta
    final rawOffset = Offset(
      focalPoint.dx - (focalPoint.dx - current.offset.dx) * appliedRatio + panDelta.dx,
      focalPoint.dy - (focalPoint.dy - current.offset.dy) * appliedRatio + panDelta.dy,
    );

    value = ZoomTransformState(
      scale: nextScale,
      offset: _clampOffset(rawOffset, nextScale, viewportSize, contentSize),
    );
  }

  /// Pans the viewport without modifying zoom scale.
  void panBy(
    Offset delta, {
    Size? viewportSize,
    Size? contentSize,
  }) {
    final current = value;
    final nextOffset = _clampOffset(
      current.offset + delta,
      current.scale,
      viewportSize,
      contentSize,
    );
    value = ZoomTransformState(scale: current.scale, offset: nextOffset);
  }

  /// Computes a centered fit-to-page transform for [contentSize] inside [viewportSize].
  ZoomTransformState computeFitToPage(
    Size viewportSize,
    Size contentSize, {
    double padding = 24.0,
  }) {
    if (viewportSize.isEmpty || contentSize.isEmpty) {
      return const ZoomTransformState();
    }
    final availW = (viewportSize.width - padding * 2).clamp(100.0, double.infinity);
    final availH = (viewportSize.height - padding * 2).clamp(100.0, double.infinity);
    final scaleX = availW / contentSize.width;
    final scaleY = availH / contentSize.height;
    final fitScale = (scaleX < scaleY ? scaleX : scaleY).clamp(minScale, maxScale);
    final scaledW = contentSize.width * fitScale;
    final scaledH = contentSize.height * fitScale;
    final dx = (viewportSize.width - scaledW) * 0.5;
    final dy = (viewportSize.height - scaledH) * 0.5;
    return ZoomTransformState(
      scale: fitScale,
      offset: Offset(dx, dy < padding ? padding : dy),
    );
  }

  /// Computes target transform for double-tap zoom (toggles between fit-page and 2.25x).
  /// Respects [isZoomLocked] so accidental taps cannot rescale a locked page.
  ZoomTransformState computeDoubleTapTarget({
    required Offset focalPoint,
    required Size viewportSize,
    required Size contentSize,
    double zoomedScale = 2.25,
  }) {
    if (_isZoomLocked) return value;
    final fit = computeFitToPage(viewportSize, contentSize);
    if ((value.scale - fit.scale).abs() > 0.25 || value.scale >= zoomedScale * 0.9) {
      return fit;
    }
    final targetScale = zoomedScale.clamp(minScale, maxScale);
    final ratio = targetScale / value.scale;
    final raw = Offset(
      focalPoint.dx - (focalPoint.dx - value.offset.dx) * ratio,
      focalPoint.dy - (focalPoint.dy - value.offset.dy) * ratio,
    );
    return ZoomTransformState(
      scale: targetScale,
      offset: _clampOffset(raw, targetScale, viewportSize, contentSize),
    );
  }

  void setTransform(ZoomTransformState next) {
    if (_isZoomLocked) {
      value = ZoomTransformState(scale: _lockedScale, offset: next.offset);
      return;
    }
    value = next;
  }

  void fitToPage(
    Size viewportSize,
    Size contentSize, {
    bool force = false,
  }) {
    final fit = computeFitToPage(viewportSize, contentSize);
    if (_isZoomLocked && !force) {
      final scaledW = contentSize.width * _lockedScale;
      final dx = (viewportSize.width - scaledW) * 0.5;
      value = ZoomTransformState(
        scale: _lockedScale,
        offset: _clampOffset(Offset(dx, 24.0), _lockedScale, viewportSize, contentSize),
      );
      return;
    }
    if (_isZoomLocked && force) {
      _lockedScale = fit.scale;
    }
    value = fit;
  }

  Offset _clampOffset(
    Offset raw,
    double scale,
    Size? viewportSize,
    Size? contentSize,
  ) {
    if (viewportSize == null || contentSize == null || viewportSize.isEmpty) {
      return raw;
    }
    final scaledW = contentSize.width * scale;
    final scaledH = contentSize.height * scale;
    const margin = 120.0;

    final double minX;
    final double maxX;
    if (scaledW + margin * 2 <= viewportSize.width) {
      final centered = (viewportSize.width - scaledW) * 0.5;
      minX = centered - 80;
      maxX = centered + 80;
    } else {
      minX = viewportSize.width - scaledW - margin;
      maxX = margin;
    }

    final double minY;
    final double maxY;
    if (scaledH + margin * 2 <= viewportSize.height) {
      final centered = (viewportSize.height - scaledH) * 0.5;
      minY = centered - 80;
      maxY = centered + 80;
    } else {
      minY = viewportSize.height - scaledH - margin;
      maxY = margin;
    }

    return Offset(
      raw.dx.clamp(minX, maxX),
      raw.dy.clamp(minY, maxY),
    );
  }
}

/// Professional GoodNotes-inspired multitouch viewport for Android tablets
/// (including Wacom EMR passive S Pen tablets like Samsung Galaxy Tab S10 FE).
///
/// Strict pointer-ID routing guarantees:
/// - **Stylus / S Pen (`stylus`, `invertedStylus`)**: Tracked in
///   [_activeStylusPointers]; ALWAYS routes directly to child canvas for
///   writing/erasing and NEVER pans or zooms the viewport.
/// - **Single-finger touch (`_activeTouchPointers.length == 1`)**: Does NOTHING
///   (no drawing, no panning) when [singleFingerPanEnabled] is false (default).
/// - **Two-finger touch (`_activeTouchPointers.length >= 2`)**: Computes the
///   midpoint delta and distance ratio directly from [_activeTouchPointers]:
///   - When unlocked: pans AND pinch-zooms smoothly between 25% and 500%.
///   - When locked (`controller.isZoomLocked`): pans ONLY; scale stays frozen
///     at `controller.lockedScale`.
class ZoomablePageViewport extends StatefulWidget {
  const ZoomablePageViewport({
    super.key,
    required this.controller,
    required this.contentSize,
    required this.child,
    this.singleFingerPanEnabled = false,
    this.autoFitOnFirstLayout = true,
    this.doubleTapZoomEnabled = false,
    this.onMultitouchGestureStart,
    this.onMultitouchGestureEnd,
    this.onPointerDebug,
  });

  final ZoomViewportController controller;
  final Size contentSize;
  final Widget child;
  final bool singleFingerPanEnabled;
  final bool autoFitOnFirstLayout;
  final bool doubleTapZoomEnabled;
  final VoidCallback? onMultitouchGestureStart;
  final VoidCallback? onMultitouchGestureEnd;
  final void Function(PointerDeviceKind kind, int pointer, int stylusCount, int touchCount)?
      onPointerDebug;

  @override
  State<ZoomablePageViewport> createState() => _ZoomablePageViewportState();
}

class _ZoomablePageViewportState extends State<ZoomablePageViewport>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animCtrl;
  Animation<double>? _scaleAnim;
  Animation<Offset>? _offsetAnim;

  final Map<int, Offset> _activeStylusPointers = {};
  final Map<int, Offset> _activeTouchPointers = {};
  Offset? _prevFocal;
  double? _prevSpan;
  bool _inPinchGesture = false;

  // Finger double-tap detection (disabled by default for strict 2-finger touch nav)
  DateTime? _lastFingerTapTime;
  Offset? _lastFingerTapPos;
  Offset? _fingerDownPos;
  bool _fingerMovedTooFar = false;

  Size _viewportSize = Size.zero;
  bool _didInitialFit = false;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_onAnimationTick);
  }

  @override
  void dispose() {
    _animCtrl.removeListener(_onAnimationTick);
    _animCtrl.dispose();
    super.dispose();
  }

  void _onAnimationTick() {
    if (_scaleAnim == null || _offsetAnim == null) return;
    widget.controller.setTransform(ZoomTransformState(
      scale: _scaleAnim!.value,
      offset: _offsetAnim!.value,
    ));
  }

  void animateTo(ZoomTransformState target) {
    final current = widget.controller.value;
    _scaleAnim = Tween<double>(begin: current.scale, end: target.scale).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic),
    );
    _offsetAnim = Tween<Offset>(begin: current.offset, end: target.offset).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic),
    );
    _animCtrl.forward(from: 0.0);
  }

  bool _isStylus(PointerEvent event) {
    return event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
  }

  bool _isFingerTouch(PointerEvent event) {
    return event.kind == PointerDeviceKind.touch;
  }

  void _emitDebug(PointerEvent event) {
    if (kDebugMode) {
      debugPrint(
        '[NotesByUtsav/Viewport] onPointerDown kind=${event.kind.name} '
        'pointer=${event.pointer} stylus=${_activeStylusPointers.length} '
        'touch=${_activeTouchPointers.length}',
      );
    }
    widget.onPointerDebug?.call(
      event.kind,
      event.pointer,
      _activeStylusPointers.length,
      _activeTouchPointers.length,
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_isStylus(event)) {
      _activeStylusPointers[event.pointer] = event.localPosition;
      _emitDebug(event);
      return;
    }
    if (!_isFingerTouch(event)) {
      _emitDebug(event);
      return;
    }
    _animCtrl.stop();

    _activeTouchPointers[event.pointer] = event.localPosition;
    _emitDebug(event);

    if (_activeTouchPointers.length == 1) {
      _fingerDownPos = event.localPosition;
      _fingerMovedTooFar = false;
      _prevFocal = event.localPosition;
      _prevSpan = null;
    } else if (_activeTouchPointers.length >= 2) {
      // Immediately enter 2-finger pan/zoom and cancel any accidental touch mark.
      if (!_inPinchGesture) {
        _inPinchGesture = true;
        widget.onMultitouchGestureStart?.call();
      }
      _fingerMovedTooFar = true;
      _recomputePinchBaseline();
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_isStylus(event)) {
      if (_activeStylusPointers.containsKey(event.pointer)) {
        _activeStylusPointers[event.pointer] = event.localPosition;
      }
      return;
    }
    if (!_isFingerTouch(event)) return;
    if (!_activeTouchPointers.containsKey(event.pointer)) return;

    _activeTouchPointers[event.pointer] = event.localPosition;

    if (_activeTouchPointers.length >= 2) {
      final pts = _activeTouchPointers.values.toList(growable: false);
      final focal = (pts[0] + pts[1]) * 0.5;
      final span = (pts[0] - pts[1]).distance.clamp(10.0, double.infinity);

      if (_prevFocal != null && _prevSpan != null) {
        final scaleFactor = span / _prevSpan!;
        final panDelta = focal - _prevFocal!;
        widget.controller.applyPinchAndPan(
          scaleFactor: scaleFactor,
          focalPoint: focal,
          panDelta: panDelta,
          viewportSize: _viewportSize,
          contentSize: widget.contentSize,
        );
      }
      _prevFocal = focal;
      _prevSpan = span;
      return;
    }

    // Single finger tracking: when singleFingerPanEnabled is false (default),
    // 1-finger touch does NOTHING (no drawing, no panning).
    if (_fingerDownPos != null &&
        (event.localPosition - _fingerDownPos!).distance > 12.0) {
      _fingerMovedTooFar = true;
    }

    if (widget.singleFingerPanEnabled && _prevFocal != null) {
      final delta = event.localPosition - _prevFocal!;
      widget.controller.panBy(
        delta,
        viewportSize: _viewportSize,
        contentSize: widget.contentSize,
      );
      _prevFocal = event.localPosition;
    }
  }

  void _onPointerUpOrCancel(PointerEvent event) {
    if (_isStylus(event)) {
      _activeStylusPointers.remove(event.pointer);
      return;
    }
    if (!_isFingerTouch(event)) return;
    final wasSingleQuickTap =
        _activeTouchPointers.length == 1 && !_fingerMovedTooFar && !_inPinchGesture;

    _activeTouchPointers.remove(event.pointer);

    if (_activeTouchPointers.length >= 2) {
      _recomputePinchBaseline();
    } else if (_activeTouchPointers.length == 1) {
      _prevFocal = _activeTouchPointers.values.first;
      _prevSpan = null;
    } else {
      _prevFocal = null;
      _prevSpan = null;
      if (_inPinchGesture) {
        _inPinchGesture = false;
        widget.onMultitouchGestureEnd?.call();
      }
      if (wasSingleQuickTap && event is PointerUpEvent) {
        _handleFingerTap(event.localPosition);
      }
    }
  }

  void _handleFingerTap(Offset pos) {
    if (!widget.doubleTapZoomEnabled || widget.controller.isZoomLocked) return;
    final now = DateTime.now();
    if (_lastFingerTapTime != null &&
        _lastFingerTapPos != null &&
        now.difference(_lastFingerTapTime!).inMilliseconds < 310 &&
        (pos - _lastFingerTapPos!).distance < 36.0) {
      _lastFingerTapTime = null;
      _lastFingerTapPos = null;
      final target = widget.controller.computeDoubleTapTarget(
        focalPoint: pos,
        viewportSize: _viewportSize,
        contentSize: widget.contentSize,
      );
      animateTo(target);
    } else {
      _lastFingerTapTime = now;
      _lastFingerTapPos = pos;
    }
  }

  void _recomputePinchBaseline() {
    final pts = _activeTouchPointers.values.toList(growable: false);
    if (pts.length >= 2) {
      _prevFocal = (pts[0] + pts[1]) * 0.5;
      _prevSpan = (pts[0] - pts[1]).distance.clamp(10.0, double.infinity);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final nextSize = constraints.biggest;
        if (nextSize != _viewportSize && !nextSize.isEmpty) {
          _viewportSize = nextSize;
          if (widget.autoFitOnFirstLayout && !_didInitialFit) {
            _didInitialFit = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                widget.controller.fitToPage(_viewportSize, widget.contentSize);
              }
            });
          }
        }

        return ClipRect(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUpOrCancel,
            onPointerCancel: _onPointerUpOrCancel,
            // v1.3.0 layout fix: the page is laid out at its FULL content size
            // (tight Positioned constraints) instead of being clamped to the
            // viewport by loose constraints. Previously pages taller/wider than
            // the viewport were squashed (distorting templates) and the lower
            // part of the page could not receive S Pen input.
            child: SizedBox.expand(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    width: widget.contentSize.width,
                    height: widget.contentSize.height,
                    child: ValueListenableBuilder<ZoomTransformState>(
                      valueListenable: widget.controller,
                      builder: (context, state, child) {
                        return Transform(
                          transform: state.toMatrix4(),
                          child: child,
                        );
                      },
                      child: widget.child,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
