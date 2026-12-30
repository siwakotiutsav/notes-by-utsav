import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';
import '../math_ocr/latex_math_view.dart';
import '../math_ocr/recognition_service.dart';
import 'auto_text_buffer.dart';
import 'ink_beautifier.dart';
import 'paper_painter.dart';
import 'shape_recognizer.dart';
import 'stroke_engine.dart';
import 'stroke_painter.dart';
import 'vector_shape_layer.dart';

enum CanvasTool {
  pen,
  strokeEraser,
  partialEraser,
  lasso,
  selectToText,
  shape,
  textBox,
  stickyNote,
  pan,
}

/// Interactive S Pen optimized handwriting & annotation canvas.
///
/// v1.1 Performance & Gesture Architecture:
/// - Active S Pen stroke updates flow through a dedicated [ValueNotifier] so
///   pointer-move frames NEVER invoke `setState` on the page widget tree.
/// - Committed vector strokes remain isolated inside a cached [RepaintBoundary].
/// - Supports [cancelActiveTouchStroke] so multitouch pinch-to-zoom gestures
///   never leave accidental ink dots on the page.
/// - Supports an optional interactive GoodNotes-style zoom lens box overlay.
class HandwritingCanvasWidget extends StatefulWidget {
  const HandwritingCanvasWidget({
    super.key,
    required this.width,
    required this.height,
    required this.paperType,
    required this.paperColor,
    required this.strokes,
    required this.elements,
    this.shapes = const [],
    this.textBoxes = const [],
    required this.activeTool,
    required this.penType,
    required this.penColor,
    required this.penThickness,
    required this.penOpacity,
    required this.pressureResponse,
    required this.smoothing,
    required this.palmRejectionStylusOnly,
    required this.autoShapeHoldEnabled,
    required this.selectedShapeType,
    required this.lineStyle,
    this.shapeFillColor,
    this.templateId,
    this.accentColor = const Color(0xFF4E68F5),
    this.backgroundWidget,
    this.showRuler = false,
    this.snapToGrid = false,
    this.readOnly = false,
    this.autoTextMode = false,
    this.coordinateSpace,
    this.isMultitouchNavigating = false,
    this.zoomLensRect,
    this.onZoomLensChanged,
    this.sharedLiveStrokeNotifier,
    required this.onChanged,
    this.onShapesChanged,
    this.onTextBoxesChanged,
    this.onEditTextBox,
    this.onAutoTextWordReady,
    this.onShapeSnapped,
    this.onConvertSelectionToText,
    this.onConvertSelectionToMath,
    this.onOpenInternalLink,
    this.onEditElement,
  });

  final double width;
  final double height;
  final PaperType paperType;
  final Color paperColor;
  final List<StrokeModel> strokes;
  final List<PageElementModel> elements;
  final List<VectorShapeModel> shapes;
  final List<TextBoxItem> textBoxes;
  final CanvasTool activeTool;
  final PenType penType;
  final Color penColor;
  final double penThickness;
  final double penOpacity;
  final double pressureResponse;
  final double smoothing;
  final bool palmRejectionStylusOnly;
  final bool autoShapeHoldEnabled;
  final ShapeType selectedShapeType;
  final StrokeLineStyle lineStyle;
  final Color? shapeFillColor;
  final String? templateId;
  final Color accentColor;
  final Widget? backgroundWidget;
  final bool showRuler;
  final bool snapToGrid;
  final bool readOnly;
  final bool autoTextMode;
  final PageCoordinateSpace? coordinateSpace;
  final bool isMultitouchNavigating;
  final Rect? zoomLensRect;
  final ValueChanged<Rect>? onZoomLensChanged;
  final ValueNotifier<StrokeModel?>? sharedLiveStrokeNotifier;
  final void Function(List<StrokeModel> strokes, List<PageElementModel> elements)
      onChanged;
  final ValueChanged<List<VectorShapeModel>>? onShapesChanged;
  final ValueChanged<List<TextBoxItem>>? onTextBoxesChanged;
  final ValueChanged<TextBoxItem>? onEditTextBox;
  final void Function(List<StrokeModel> wordStrokes, int generationId)?
      onAutoTextWordReady;
  final void Function(StrokeModel originalInk, VectorShapeModel snappedShape)?
      onShapeSnapped;
  final void Function(List<StrokeModel> selectedStrokes)?
      onConvertSelectionToText;
  final void Function(List<StrokeModel> selectedStrokes)?
      onConvertSelectionToMath;
  final void Function(String notebookId, int pageIndex)? onOpenInternalLink;
  final void Function(PageElementModel element)? onEditElement;

  /// Pure, unit-testable helper capturing every stroke whose bounding box
  /// overlaps or whose midpoint lies inside [region].
  static Set<String> selectStrokesInRect(
    List<StrokeModel> strokes,
    Rect region,
  ) {
    final normalized = Rect.fromLTRB(
      math.min(region.left, region.right),
      math.min(region.top, region.bottom),
      math.max(region.left, region.right),
      math.max(region.top, region.bottom),
    );
    if (normalized.width < 4 && normalized.height < 4) return const {};
    final ids = <String>{};
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      final b = s.bounds;
      if (normalized.contains(b.center) || normalized.overlaps(b)) {
        ids.add(s.id);
      }
    }
    return ids;
  }

  @override
  State<HandwritingCanvasWidget> createState() =>
      HandwritingCanvasWidgetState();
}

class HandwritingCanvasWidgetState extends State<HandwritingCanvasWidget> {
  static const _uuid = Uuid();
  final CanvasHistoryManager _history = CanvasHistoryManager();

  late List<StrokeModel> _strokes;
  late List<PageElementModel> _elements;
  late List<VectorShapeModel> _shapes;
  late List<TextBoxItem> _textBoxes;
  String? _selectedShapeId;
  String? _selectedTextBoxId;
  bool _textBoxDragSnapshotRecorded = false;
  StrokeModel? _preSnapOriginalStroke;
  VectorShapeModel? _pendingSnappedShape;

  // Low-latency ValueNotifiers avoid rebuilding the widget tree during stylus move.
  final ValueNotifier<StrokeModel?> _activeStrokeNotifier = ValueNotifier(null);
  final ValueNotifier<List<Offset>> _lassoPointsNotifier = ValueNotifier(const []);
  final ValueNotifier<Rect?> _selectToTextRectNotifier = ValueNotifier(null);
  Offset? _selectToTextStart;
  Rect? _confirmedSelectToTextRect;

  // Eraser tap-to-select vs. swipe-to-delete state for vector objects
  Offset? _eraserDownPos;
  bool _eraserMoved = false;
  bool _eraserSnapshotRecorded = false;
  VectorShapeModel? _eraserHitShapeOnDown;

  // Strict pointer-ID routing maps for Wacom EMR stylus vs finger touch.
  final Map<int, Offset> _activeStylusPointers = {};
  final Map<int, Offset> _activeTouchPointers = {};

  int? _activePointerId;
  PointerDeviceKind? _activePointerKind;
  bool _invertedEraserActive = false;

  // Hold-to-snap timer
  Timer? _holdTimer;
  Offset? _lastMovePos;
  Offset? _shapeStart;

  // Live Auto-Text 650ms debounced word buffer
  late final AutoTextWordBuffer _autoTextBuffer;

  // Lasso state & clipboard
  Set<String> _selectedStrokeIds = {};
  Offset? _dragSelectionStart;
  static List<StrokeModel> _clipboardStrokes = [];

  // Interactive ruler state
  Offset _rulerCenter = const Offset(390, 320);
  double _rulerAngle = 0.0;

  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;
  Set<String> get selectedStrokeIds => _selectedStrokeIds;

  @override
  void initState() {
    super.initState();
    _strokes = List<StrokeModel>.from(widget.strokes);
    _elements = List<PageElementModel>.from(widget.elements);
    _shapes = List<VectorShapeModel>.from(widget.shapes);
    _textBoxes = List<TextBoxItem>.from(widget.textBoxes);
    _autoTextBuffer = AutoTextWordBuffer(
      debounceDuration: const Duration(milliseconds: 650),
      onWordReady: (wordStrokes, generationId) {
        widget.onAutoTextWordReady?.call(wordStrokes, generationId);
      },
    );
  }

  @override
  void didUpdateWidget(covariant HandwritingCanvasWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.strokes != widget.strokes) {
      _strokes = List<StrokeModel>.from(widget.strokes);
    }
    if (oldWidget.elements != widget.elements) {
      _elements = List<PageElementModel>.from(widget.elements);
    }
    if (oldWidget.shapes != widget.shapes) {
      _shapes = List<VectorShapeModel>.from(widget.shapes);
    }
    if (oldWidget.textBoxes != widget.textBoxes) {
      _textBoxes = List<TextBoxItem>.from(widget.textBoxes);
    }
    if (oldWidget.autoTextMode && !widget.autoTextMode) {
      _autoTextBuffer.clear();
    }
    if (!oldWidget.isMultitouchNavigating && widget.isMultitouchNavigating) {
      cancelActiveTouchStroke();
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _autoTextBuffer.dispose();
    _activeStrokeNotifier.dispose();
    _lassoPointsNotifier.dispose();
    _selectToTextRectNotifier.dispose();
    super.dispose();
  }

  /// Immediately aborts any in-flight finger touch stroke when a two-finger
  /// pinch/pan gesture starts, preventing stray ink dots while leaving active
  /// Samsung S Pen stylus strokes completely untouched!
  void cancelActiveTouchStroke() {
    if (_activePointerKind == PointerDeviceKind.touch) {
      _holdTimer?.cancel();
      _activePointerId = null;
      _activePointerKind = null;
      _shapeStart = null;
      _dragSelectionStart = null;
      _activeStrokeNotifier.value = null;
      _lassoPointsNotifier.value = const [];
    }
  }

  /// Adds an externally authored stroke (e.g., from the GoodNotes-style
  /// Zoom Writing Window) while preserving Undo/Redo history cleanly.
  void commitExternalStroke(StrokeModel stroke) {
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes = [..._strokes, stroke];
    });
    widget.onChanged(_strokes, _elements);
  }

  /// Replaces strokes externally (e.g., erasing inside the Zoom Writing Window).
  void replaceStrokesExternally(List<StrokeModel> nextStrokes) {
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes = List<StrokeModel>.from(nextStrokes);
    });
    widget.onChanged(_strokes, _elements);
  }

  /// Applies handwriting-to-text conversion while pushing a single Undo entry
  /// so the user can revert converted text back to the original ink in one tap.
  void applyHandwritingConversionWithUndo({
    required Set<String> removeStrokeIds,
    required List<PageElementModel> addedElements,
  }) {
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes = _strokes.where((s) => !removeStrokeIds.contains(s.id)).toList();
      _elements = [..._elements, ...addedElements];
      _selectedStrokeIds = {};
    });
    widget.onChanged(_strokes, _elements);
  }

  /// Replaces selected handwritten strokes with persistent, font-rendered
  /// [TextBoxItem]s in a single atomic Undo step (used by both Zoom Writing
  /// Window live conversion and Select-to-Text region conversion).
  void applyTextBoxConversionWithUndo({
    required Set<String> removeStrokeIds,
    required List<TextBoxItem> addedTextBoxes,
  }) {
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes = _strokes.where((s) => !removeStrokeIds.contains(s.id)).toList();
      _textBoxes = [..._textBoxes, ...addedTextBoxes];
      _selectedStrokeIds = {};
      _confirmedSelectToTextRect = null;
      _selectedTextBoxId =
          addedTextBoxes.isNotEmpty ? addedTextBoxes.last.id : null;
    });
    widget.onChanged(_strokes, _elements);
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  void _swapTextBoxAlternate(TextBoxItem tb, String replacement) {
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _textBoxes = _textBoxes
          .map((item) => item.id == tb.id ? item.copyWith(text: replacement) : item)
          .toList();
    });
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  void _resnapTextBoxToLine(TextBoxItem tb) {
    final approxBounds = Rect.fromLTWH(
      tb.x,
      tb.y,
      math.max(48.0, tb.text.length * tb.fontSize * 0.56),
      tb.fontSize * 1.12,
    );
    final snapped = HandwritingLineLayoutEngine.snapTextBlockToLine(
      strokeBounds: approxBounds,
      paperType: widget.paperType,
      pageWidth: widget.coordinateSpace?.pageWidth ?? widget.width,
      pageHeight: widget.coordinateSpace?.pageHeight ?? widget.height,
      defaultFontSize: tb.fontSize,
      overrideLineHeight:
          (widget.coordinateSpace?.isLined ?? false) ? widget.coordinateSpace!.lineHeight : null,
      overrideFirstLineY:
          (widget.coordinateSpace?.isLined ?? false) ? widget.coordinateSpace!.firstLineY : null,
    );
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _textBoxes = _textBoxes
          .map((item) => item.id == tb.id
              ? item.copyWith(
                  y: snapped.origin.dy.clamp(4.0, widget.height - 28.0).toDouble(),
                  fontSize: snapped.fontSize,
                  isLineAligned: snapped.isSnappedToLine,
                  lineIndex: snapped.lineIndex,
                )
              : item)
          .toList();
    });
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  void _cycleTextBoxFont(TextBoxItem tb) {
    final nextFont = BundledConversionFonts.nextFamily(tb.fontFamily);
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _textBoxes = _textBoxes
          .map((item) =>
              item.id == tb.id ? item.copyWith(fontFamily: nextFont) : item)
          .toList();
    });
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  void _resizeTextBox(TextBoxItem tb, double delta) {
    final nextSize = (tb.fontSize + delta).clamp(12.0, 40.0).toDouble();
    if (nextSize == tb.fontSize) return;
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _textBoxes = _textBoxes
          .map((item) =>
              item.id == tb.id ? item.copyWith(fontSize: nextSize) : item)
          .toList();
    });
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  void _deleteTextBox(String id) {
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _textBoxes = _textBoxes.where((t) => t.id != id).toList();
      if (_selectedTextBoxId == id) _selectedTextBoxId = null;
    });
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  /// Restores the exact original hand-drawn ink stroke when the user taps "Undo shape".
  void revertSnappedShapeToInk(String shapeId, StrokeModel originalInk) {
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _shapes = _shapes.where((s) => s.id != shapeId).toList();
      if (_selectedShapeId == shapeId) _selectedShapeId = null;
      _strokes = [..._strokes, originalInk];
    });
    widget.onShapesChanged?.call(_shapes);
    widget.onChanged(_strokes, _elements);
  }

  void _updateShape(VectorShapeModel updated) {
    setState(() {
      _shapes = _shapes.map((s) => s.id == updated.id ? updated : s).toList();
    });
    widget.onShapesChanged?.call(_shapes);
  }

  void _duplicateSelectedShape() {
    final idx = _shapes.indexWhere((s) => s.id == _selectedShapeId);
    if (idx < 0) return;
    final src = _shapes[idx];
    final copy = src.copyWith(
      id: _uuid.v4(),
      x: src.x + 24,
      y: src.y + 24,
      startOffset: src.startOffset?.translate(24, 24),
      endOffset: src.endOffset?.translate(24, 24),
    );
    setState(() {
      _shapes = [..._shapes, copy];
      _selectedShapeId = copy.id;
    });
    widget.onShapesChanged?.call(_shapes);
  }

  void _reorderSelectedShape(bool forward) {
    final idx = _shapes.indexWhere((s) => s.id == _selectedShapeId);
    if (idx < 0) return;
    final next = List<VectorShapeModel>.from(_shapes);
    final item = next.removeAt(idx);
    if (forward) {
      next.add(item);
    } else {
      next.insert(0, item);
    }
    setState(() => _shapes = next);
    widget.onShapesChanged?.call(_shapes);
  }

  void _deleteSelectedShape() {
    if (_selectedShapeId == null) return;
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _shapes = _shapes.where((s) => s.id != _selectedShapeId).toList();
      _selectedShapeId = null;
    });
    widget.onShapesChanged?.call(_shapes);
  }

  VectorShapeModel? _hitTestShape(Offset pos) {
    for (int i = _shapes.length - 1; i >= 0; i--) {
      if (_shapes[i].rect.inflate(10).contains(pos)) {
        return _shapes[i];
      }
    }
    return null;
  }

  String? get selectedShapeId => _selectedShapeId;
  String? get selectedTextBoxId => _selectedTextBoxId;
  bool isAutoTextGenerationValid(int generationId) =>
      _autoTextBuffer.isGenerationValid(generationId);
  void invalidateAutoTextInFlight() => _autoTextBuffer.invalidateInFlight();

  void undo() {
    _autoTextBuffer.invalidateInFlight();
    final prev = _history.undo(_strokes, _elements, _shapes, _textBoxes);
    if (prev == null) return;
    setState(() {
      _strokes = prev.strokes;
      _elements = prev.elements;
      _shapes = prev.shapes;
      _textBoxes = prev.textBoxes;
      _selectedStrokeIds = {};
      _selectedShapeId = null;
      _selectedTextBoxId = null;
    });
    widget.onChanged(_strokes, _elements);
    widget.onShapesChanged?.call(_shapes);
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  void redo() {
    _autoTextBuffer.invalidateInFlight();
    final next = _history.redo(_strokes, _elements, _shapes, _textBoxes);
    if (next == null) return;
    setState(() {
      _strokes = next.strokes;
      _elements = next.elements;
      _shapes = next.shapes;
      _textBoxes = next.textBoxes;
      _selectedStrokeIds = {};
      _selectedShapeId = null;
      _selectedTextBoxId = null;
    });
    widget.onChanged(_strokes, _elements);
    widget.onShapesChanged?.call(_shapes);
    widget.onTextBoxesChanged?.call(_textBoxes);
  }

  void clearSelection() {
    _lassoPointsNotifier.value = const [];
    _selectToTextRectNotifier.value = null;
    _selectToTextStart = null;
    setState(() {
      _selectedStrokeIds = {};
      _confirmedSelectToTextRect = null;
    });
  }

  void pasteClipboard() {
    if (_clipboardStrokes.isEmpty) return;
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    final pasted = _clipboardStrokes
        .map((s) => StrokeEngine.translateStroke(s, 28, 28)
            .copyWith(id: _uuid.v4()))
        .toList();
    setState(() {
      _strokes = [..._strokes, ...pasted];
      _selectedStrokeIds = pasted.map((e) => e.id).toSet();
    });
    widget.onChanged(_strokes, _elements);
  }

  void _copySelected({bool cut = false}) {
    final picked =
        _strokes.where((s) => _selectedStrokeIds.contains(s.id)).toList();
    if (picked.isEmpty) return;
    _clipboardStrokes = picked;
    if (cut) {
      _deleteSelected();
    }
  }

  void _duplicateSelected() {
    final picked =
        _strokes.where((s) => _selectedStrokeIds.contains(s.id)).toList();
    if (picked.isEmpty) return;
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    final copies = picked
        .map((s) => StrokeEngine.translateStroke(s, 24, 24)
            .copyWith(id: _uuid.v4()))
        .toList();
    setState(() {
      _strokes = [..._strokes, ...copies];
      _selectedStrokeIds = copies.map((e) => e.id).toSet();
    });
    widget.onChanged(_strokes, _elements);
  }

  void _deleteSelected() {
    if (_selectedStrokeIds.isEmpty) return;
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes =
          _strokes.where((s) => !_selectedStrokeIds.contains(s.id)).toList();
      _selectedStrokeIds = {};
    });
    widget.onChanged(_strokes, _elements);
  }

  void _transformSelected({double scale = 1.0, double angle = 0.0}) {
    final bounds = _computeSelectionBounds();
    if (bounds == null) return;
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes = _strokes.map((s) {
        if (!_selectedStrokeIds.contains(s.id)) return s;
        return StrokeEngine.transformStroke(
          s,
          pivot: bounds.center,
          scale: scale,
          angleRadians: angle,
        );
      }).toList();
    });
    widget.onChanged(_strokes, _elements);
  }

  void _recolorSelected(Color color) {
    if (_selectedStrokeIds.isEmpty) return;
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes = _strokes.map((s) {
        if (!_selectedStrokeIds.contains(s.id)) return s;
        return s.copyWith(colorValue: color.toARGB32());
      }).toList();
    });
    widget.onChanged(_strokes, _elements);
  }

  /// Applies pure-Dart "Beautify Ink" (Catmull-Rom smoothing, baseline leveling,
  /// and stroke taper normalization) to the currently selected strokes with full
  /// single-tap Undo support.
  void beautifySelectedStrokes({Set<String>? overrideIds}) {
    final targetIds = overrideIds ?? _selectedStrokeIds;
    if (targetIds.isEmpty) return;
    final picked = _strokes.where((s) => targetIds.contains(s.id)).toList();
    if (picked.isEmpty) return;
    final beautifiedList = InkBeautifier.beautifyStrokes(picked);
    final byId = {for (final s in beautifiedList) s.id: s};
    _history.record(_strokes, _elements, _shapes, _textBoxes);
    setState(() {
      _strokes = _strokes.map((s) => byId[s.id] ?? s).toList();
    });
    widget.onChanged(_strokes, _elements);
  }

  Rect? _computeSelectionBounds() {
    if (_selectedStrokeIds.isEmpty) return null;
    Rect? union;
    for (final s in _strokes) {
      if (_selectedStrokeIds.contains(s.id)) {
        union = union == null ? s.bounds : union.expandToInclude(s.bounds);
      }
    }
    return union;
  }

  bool _isStylus(PointerEvent event) {
    return event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
  }

  bool _isAllowedInput(PointerEvent event) {
    if (_isStylus(event) || event.kind == PointerDeviceKind.mouse) {
      return true;
    }
    if (event.kind == PointerDeviceKind.touch && widget.palmRejectionStylusOnly) {
      // Strict stylus-only mode: touch NEVER starts, extends, or ends a stroke.
      return false;
    }
    if (widget.isMultitouchNavigating) return false;
    return true;
  }

  double _normalizePressure(PointerEvent event) {
    if (event.pressureMax <= event.pressureMin) return 0.55;
    final norm =
        (event.pressure - event.pressureMin) / (event.pressureMax - event.pressureMin);
    if (norm <= 0.01) return 0.55;
    return norm.clamp(0.05, 1.0);
  }

  Offset _applySnapping(Offset raw) {
    var pt = raw;
    if (widget.showRuler) {
      pt = StrokeEngine.snapToRuler(
        pt,
        rulerCenter: _rulerCenter,
        angleRadians: _rulerAngle,
      );
    }
    if (widget.snapToGrid) {
      const grid = 24.0;
      pt = Offset(
        (pt.dx / grid).round() * grid,
        (pt.dy / grid).round() * grid,
      );
    }
    return pt;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (widget.readOnly) return;
    if (_selectedTextBoxId != null) {
      setState(() => _selectedTextBoxId = null);
    }
    if (kDebugMode) {
      debugPrint(
        '[NotesByUtsav/Canvas] onPointerDown kind=${event.kind.name} '
        'pointer=${event.pointer} stylusOnly=${widget.palmRejectionStylusOnly}',
      );
    }

    if (_isStylus(event)) {
      _activeStylusPointers[event.pointer] = event.localPosition;
    } else if (event.kind == PointerDeviceKind.touch) {
      _activeTouchPointers[event.pointer] = event.localPosition;
      // Strict stylus-only mode: touch NEVER starts a stroke.
      if (widget.palmRejectionStylusOnly) return;
    }

    // Allow S Pen writing even while Pan tool is selected for effortless GoodNotes flow!
    if (widget.activeTool == CanvasTool.pan && !_isStylus(event)) return;
    if (!_isAllowedInput(event)) return;

    // If a touch stroke is active and S Pen touches down, prioritize the S Pen.
    if (_activePointerId != null) {
      if (_isStylus(event) && _activePointerKind == PointerDeviceKind.touch) {
        cancelActiveTouchStroke();
      } else {
        return;
      }
    }

    _activePointerId = event.pointer;
    _activePointerKind = event.kind;
    final pos = event.localPosition;
    _invertedEraserActive = event.kind == PointerDeviceKind.invertedStylus;

    if (_invertedEraserActive ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _eraserDownPos = pos;
      _eraserMoved = false;
      _eraserSnapshotRecorded = false;
      _eraserHitShapeOnDown = _hitTestShape(pos);
      // If tapping on a vector shape, defer action until we know whether it's a tap (select) or scrub (delete).
      if (_eraserHitShapeOnDown == null) {
        _history.record(_strokes, _elements, _shapes, _textBoxes);
        _eraserSnapshotRecorded = true;
        _applyEraserAt(pos);
      }
      return;
    }

    // Tapping an existing vector shape in Lasso or Shape tool selects it for manipulation.
    if (widget.activeTool == CanvasTool.lasso ||
        widget.activeTool == CanvasTool.shape) {
      final hit = _hitTestShape(pos);
      if (hit != null) {
        setState(() {
          _selectedShapeId = hit.id;
          _selectedStrokeIds = {};
        });
        _activePointerId = null;
        _activePointerKind = null;
        return;
      }
    }
    if (_selectedShapeId != null) {
      setState(() => _selectedShapeId = null);
    }

    if (widget.activeTool == CanvasTool.selectToText) {
      _selectToTextStart = pos;
      _confirmedSelectToTextRect = null;
      _selectToTextRectNotifier.value = Rect.fromLTWH(pos.dx, pos.dy, 1, 1);
      setState(() => _selectedStrokeIds = {});
      return;
    }

    if (widget.activeTool == CanvasTool.lasso) {
      final selBounds = _computeSelectionBounds();
      if (selBounds != null && selBounds.inflate(12).contains(pos)) {
        _history.record(_strokes, _elements, _shapes, _textBoxes);
        _dragSelectionStart = pos;
      } else {
        setState(() {
          _selectedStrokeIds = {};
        });
        _lassoPointsNotifier.value = [pos];
      }
      return;
    }

    if (widget.activeTool == CanvasTool.textBox ||
        widget.activeTool == CanvasTool.stickyNote) {
      _history.record(_strokes, _elements, _shapes, _textBoxes);
      final isSticky = widget.activeTool == CanvasTool.stickyNote;
      final el = PageElementModel(
        id: _uuid.v4(),
        type: isSticky ? PageElementType.stickyNote : PageElementType.textBox,
        x: pos.dx.clamp(12, math.max(12, widget.width - 230)),
        y: pos.dy.clamp(12, math.max(12, widget.height - 130)),
        width: isSticky ? 200 : 250,
        height: isSticky ? 160 : 96,
        text: isSticky ? 'Sticky Note' : 'Tap to edit text...',
        backgroundColorValue: isSticky ? 0xFFFFF3B0 : 0x00000000,
        colorValue: 0xFF141721,
      );
      setState(() {
        _elements = [..._elements, el];
      });
      widget.onChanged(_strokes, _elements);
      widget.onEditElement?.call(el);
      _activePointerId = null;
      _activePointerKind = null;
      return;
    }

    if (widget.activeTool == CanvasTool.shape) {
      _shapeStart = _applySnapping(pos);
      final template = _createEmptyStroke();
      _activeStrokeNotifier.value = ShapeRecognizer.createShape(
        template,
        widget.selectedShapeType == ShapeType.none
            ? ShapeType.rectangle
            : widget.selectedShapeType,
        _shapeStart!,
        _shapeStart!,
      );
      return;
    }

    // Pen tool (zero widget-tree rebuild on pointer down/move!)
    if (widget.autoTextMode) {
      _autoTextBuffer.onPointerDown();
    }
    final snapped = _applySnapping(pos);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final stroke = _createEmptyStroke(
      initialPoints: [
        StrokePoint(
          x: snapped.dx,
          y: snapped.dy,
          pressure: _normalizePressure(event),
          tilt: event.tilt,
          orientation: event.orientation,
          timestampMs: nowMs,
        ),
      ],
    );
    _lastMovePos = snapped;
    _activeStrokeNotifier.value = stroke;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_isStylus(event)) {
      if (!_activeStylusPointers.containsKey(event.pointer)) return;
      _activeStylusPointers[event.pointer] = event.localPosition;
    } else if (event.kind == PointerDeviceKind.touch) {
      if (_activeTouchPointers.containsKey(event.pointer)) {
        _activeTouchPointers[event.pointer] = event.localPosition;
      }
      if (widget.palmRejectionStylusOnly) {
        cancelActiveTouchStroke();
        return;
      }
    }
    if (event.pointer != _activePointerId) return;
    if (widget.isMultitouchNavigating && _activePointerKind == PointerDeviceKind.touch) {
      cancelActiveTouchStroke();
      return;
    }
    final pos = event.localPosition;

    if (_invertedEraserActive ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      if (_eraserDownPos != null && (pos - _eraserDownPos!).distance > 8.0) {
        _eraserMoved = true;
      }
      if (_eraserMoved) {
        if (!_eraserSnapshotRecorded) {
          _history.record(_strokes, _elements, _shapes, _textBoxes);
          _eraserSnapshotRecorded = true;
        }
        // Scrubbing across a vector shape deletes it cleanly (with Undo!).
        final hitShape = _hitTestShape(pos);
        if (hitShape != null) {
          setState(() {
            _shapes = _shapes.where((s) => s.id != hitShape.id).toList();
            if (_selectedShapeId == hitShape.id) _selectedShapeId = null;
          });
          widget.onShapesChanged?.call(_shapes);
        }
        _applyEraserAt(pos);
      }
      return;
    }

    // Tapping an existing vector shape in Lasso or Shape tool selects it for manipulation.
    if (widget.activeTool == CanvasTool.lasso ||
        widget.activeTool == CanvasTool.shape) {
      final hit = _hitTestShape(pos);
      if (hit != null) {
        setState(() {
          _selectedShapeId = hit.id;
          _selectedStrokeIds = {};
        });
        _activePointerId = null;
        _activePointerKind = null;
        return;
      }
    }
    if (_selectedShapeId != null) {
      setState(() => _selectedShapeId = null);
    }

    if (widget.activeTool == CanvasTool.selectToText &&
        _selectToTextStart != null) {
      _selectToTextRectNotifier.value =
          Rect.fromPoints(_selectToTextStart!, pos);
      return;
    }

    if (widget.activeTool == CanvasTool.lasso) {
      if (_dragSelectionStart != null) {
        final delta = pos - _dragSelectionStart!;
        _dragSelectionStart = pos;
        setState(() {
          _strokes = _strokes.map((s) {
            if (!_selectedStrokeIds.contains(s.id)) return s;
            return StrokeEngine.translateStroke(s, delta.dx, delta.dy);
          }).toList();
        });
      } else {
        _lassoPointsNotifier.value = [..._lassoPointsNotifier.value, pos];
      }
      return;
    }

    final activeStroke = _activeStrokeNotifier.value;
    if (widget.activeTool == CanvasTool.shape &&
        _shapeStart != null &&
        activeStroke != null) {
      final snapped = _applySnapping(pos);
      _activeStrokeNotifier.value = ShapeRecognizer.createShape(
        activeStroke,
        widget.selectedShapeType == ShapeType.none
            ? ShapeType.rectangle
            : widget.selectedShapeType,
        _shapeStart!,
        snapped,
      );
      return;
    }

    if (activeStroke != null) {
      if (widget.autoTextMode) {
        _autoTextBuffer.onPointerMove();
      }
      final snapped = _applySnapping(pos);
      final pts = activeStroke.points;
      if (pts.isNotEmpty && (pts.last.offset - snapped).distance < 1.1) {
        return;
      }
      final updatedPts = [
        ...pts,
        StrokePoint(
          x: snapped.dx,
          y: snapped.dy,
          pressure: _normalizePressure(event),
          tilt: event.tilt,
          orientation: event.orientation,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ),
      ];
      _activeStrokeNotifier.value = activeStroke.copyWith(points: updatedPts);

      // Draw & Hold (~400ms stationary stylus hold) snaps to an editable VectorShapeModel
      // Disabled while Auto-Text mode is active so letters like 'o'/'l' convert cleanly.
      if (widget.autoShapeHoldEnabled && !widget.autoTextMode) {
        if (_lastMovePos == null || (snapped - _lastMovePos!).distance > 4.5) {
          _lastMovePos = snapped;
          _holdTimer?.cancel();
          _holdTimer =
              Timer(const Duration(milliseconds: 400), _trySnapActiveStroke);
        }
      }
    }
  }

  void _trySnapActiveStroke() {
    final active = _activeStrokeNotifier.value;
    if (active == null || active.shapeType != ShapeType.none) return;
    final vectorShape = ShapeRecognizer.detectVectorShape(
      active,
      shapeId: _uuid.v4(),
    );
    final previewStroke = ShapeRecognizer.recognize(active);
    if (vectorShape != null && previewStroke != null && mounted) {
      _preSnapOriginalStroke = active;
      _pendingSnappedShape = vectorShape;
      _activeStrokeNotifier.value = previewStroke;
    }
  }

  void _onPointerUp(PointerEvent event) {
    if (_isStylus(event)) {
      _activeStylusPointers.remove(event.pointer);
    } else if (event.kind == PointerDeviceKind.touch) {
      _activeTouchPointers.remove(event.pointer);
      if (widget.palmRejectionStylusOnly) {
        cancelActiveTouchStroke();
        return;
      }
    }
    if (event.pointer != _activePointerId) return;
    _holdTimer?.cancel();
    _activePointerId = null;
    _activePointerKind = null;

    if (_invertedEraserActive ||
        widget.activeTool == CanvasTool.strokeEraser ||
        widget.activeTool == CanvasTool.partialEraser) {
      _invertedEraserActive = false;
      if (!_eraserMoved) {
        if (_eraserHitShapeOnDown != null) {
          // Tap on a vector object with Eraser selects it for editing/styling/deletion!
          setState(() {
            _selectedShapeId = _eraserHitShapeOnDown!.id;
            _selectedStrokeIds = {};
          });
        } else if (_selectedShapeId != null) {
          // Tapping empty space deselects the currently selected object.
          setState(() => _selectedShapeId = null);
        }
      } else {
        widget.onChanged(_strokes, _elements);
      }
      _eraserDownPos = null;
      _eraserMoved = false;
      _eraserSnapshotRecorded = false;
      _eraserHitShapeOnDown = null;
      return;
    }

    if (widget.activeTool == CanvasTool.selectToText) {
      final box = _selectToTextRectNotifier.value;
      _selectToTextStart = null;
      if (box != null && (box.width > 8 || box.height > 8)) {
        final selected =
            HandwritingCanvasWidget.selectStrokesInRect(_strokes, box);
        setState(() {
          _selectedStrokeIds = selected;
          _confirmedSelectToTextRect = selected.isNotEmpty ? box : null;
        });
        if (selected.isEmpty) {
          _selectToTextRectNotifier.value = null;
        }
      } else {
        _selectToTextRectNotifier.value = null;
        setState(() {
          _selectedStrokeIds = {};
          _confirmedSelectToTextRect = null;
        });
      }
      return;
    }

    if (widget.activeTool == CanvasTool.lasso) {
      if (_dragSelectionStart != null) {
        _dragSelectionStart = null;
        widget.onChanged(_strokes, _elements);
      } else {
        final selected = StrokeEngine.selectStrokesInLasso(
          _strokes,
          _lassoPointsNotifier.value,
        );
        _lassoPointsNotifier.value = const [];
        setState(() {
          _selectedStrokeIds = selected;
        });
      }
      return;
    }

    final activeStroke = _activeStrokeNotifier.value;
    if (activeStroke != null) {
      _history.record(_strokes, _elements, _shapes, _textBoxes);
      final snappedObj = _pendingSnappedShape;
      final origInk = _preSnapOriginalStroke;
      _pendingSnappedShape = null;
      _preSnapOriginalStroke = null;

      // If Draw & Hold snapped to a first-class VectorShapeModel, store it in
      // the dedicated shapes layer (not flattened into raw ink strokes!).
      if (snappedObj != null && origInk != null) {
        _activeStrokeNotifier.value = null;
        _shapeStart = null;
        setState(() {
          _shapes = [..._shapes, snappedObj];
          _selectedShapeId = snappedObj.id;
        });
        widget.onShapesChanged?.call(_shapes);
        widget.onShapeSnapped?.call(origInk, snappedObj);
        return;
      }

      // If authored with the Shape Tool, also promote to editable VectorShapeModel.
      if (widget.activeTool == CanvasTool.shape &&
          activeStroke.shapeType != ShapeType.none &&
          _shapeStart != null) {
        final bounds = activeStroke.bounds;
        final shapeObj = VectorShapeModel(
          id: _uuid.v4(),
          type: activeStroke.shapeType,
          x: bounds.left,
          y: bounds.top,
          width: math.max(16.0, bounds.width),
          height: math.max(16.0, bounds.height),
          strokeColorValue: activeStroke.colorValue,
          fillColorValue: activeStroke.fillColorValue,
          strokeWidth: activeStroke.width,
          lineStyle: activeStroke.lineStyle,
          hasArrowhead: activeStroke.shapeType == ShapeType.arrow,
          startOffset: (activeStroke.shapeType == ShapeType.line ||
                  activeStroke.shapeType == ShapeType.arrow)
              ? activeStroke.points.first.offset
              : null,
          endOffset: (activeStroke.shapeType == ShapeType.line ||
                  activeStroke.shapeType == ShapeType.arrow)
              ? activeStroke.points.last.offset
              : null,
        );
        _activeStrokeNotifier.value = null;
        _shapeStart = null;
        setState(() {
          _shapes = [..._shapes, shapeObj];
          _selectedShapeId = shapeObj.id;
        });
        widget.onShapesChanged?.call(_shapes);
        return;
      }

      var finalized = activeStroke;
      if (finalized.shapeType == ShapeType.none) {
        finalized = finalized.copyWith(
          points: StrokeEngine.smoothPoints(finalized.points, widget.smoothing),
        );
      }
      _activeStrokeNotifier.value = null;
      _shapeStart = null;
      setState(() {
        _strokes = [..._strokes, finalized];
      });
      widget.onChanged(_strokes, _elements);
      if (widget.autoTextMode &&
          widget.activeTool == CanvasTool.pen &&
          finalized.penType != PenType.highlighter &&
          finalized.points.isNotEmpty) {
        _autoTextBuffer.addStrokeAndStartTimer(finalized);
      }
    }
  }

  void _applyEraserAt(Offset pos) {
    _autoTextBuffer.invalidateInFlight();
    final radius = math.max(12.0, widget.penThickness * 2.5);
    if (widget.activeTool == CanvasTool.partialEraser) {
      final next = <StrokeModel>[];
      bool changed = false;
      for (final s in _strokes) {
        final split = StrokeEngine.partialEraseStroke(s, pos, radius);
        if (split.length != 1 || split.first.id != s.id) {
          changed = true;
        }
        next.addAll(split);
      }
      if (changed) {
        setState(() => _strokes = next);
      }
    } else {
      final next = _strokes
          .where((s) => !StrokeEngine.strokeIntersectsPoint(s, pos, radius))
          .toList();
      if (next.length != _strokes.length) {
        setState(() => _strokes = next);
      }
    }
  }

  StrokeModel _createEmptyStroke({List<StrokePoint> initialPoints = const []}) {
    return StrokeModel(
      id: _uuid.v4(),
      penType: widget.penType,
      colorValue: widget.penColor.toARGB32(),
      width: widget.penThickness,
      opacity: widget.penType == PenType.highlighter
          ? math.min(0.45, widget.penOpacity)
          : widget.penOpacity,
      pressureResponse: widget.pressureResponse,
      smoothing: widget.smoothing,
      lineStyle: widget.lineStyle,
      fillColorValue: widget.shapeFillColor?.toARGB32(),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      points: initialPoints,
    );
  }

  @override
  Widget build(BuildContext context) {
    final selBounds = _computeSelectionBounds();
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 1. Paper / Template / PDF Background (cached RepaintBoundary)
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: PaperBackgroundPainter(
                  paperType: widget.paperType,
                  paperColor: widget.paperColor,
                  templateId: widget.templateId,
                  accentColor: widget.accentColor,
                ),
                child: widget.backgroundWidget,
              ),
            ),
          ),

          // 2. Interactive Page Elements (Rich Text, Sticky Notes, Images, Equations, Links)
          for (final el in _elements) _buildElementWidget(el),

          // 3. Committed Vector Strokes (cached RepaintBoundary)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: StrokeLayerPainter(
                    strokes: _strokes,
                    selectedStrokeIds: _selectedStrokeIds,
                    selectionBounds: selBounds,
                  ),
                ),
              ),
            ),
          ),

          // 3b. First-Class Editable Vector Shapes Layer
          if (_shapes.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: VectorShapesPainter(
                      shapes: _shapes,
                      selectedShapeId: _selectedShapeId,
                    ),
                  ),
                ),
              ),
            ),

          // 4. Ultra-Low-Latency Active Stroke Layer (native Wacom EMR Air View handles hovering)
          Positioned.fill(
            child: Listener(
              behavior: (widget.palmRejectionStylusOnly ||
                      widget.activeTool == CanvasTool.pan)
                  ? HitTestBehavior.translucent
                  : HitTestBehavior.opaque,
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerUp,
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  _activeStrokeNotifier,
                  _lassoPointsNotifier,
                  _selectToTextRectNotifier,
                  if (widget.sharedLiveStrokeNotifier != null)
                    widget.sharedLiveStrokeNotifier!,
                ]),
                builder: (_, __) => CustomPaint(
                  painter: StrokeLayerPainter(
                    strokes: const [],
                    activeStroke: _activeStrokeNotifier.value ??
                        widget.sharedLiveStrokeNotifier?.value,
                    lassoPolygon: _lassoPointsNotifier.value,
                  ),
                  foregroundPainter: _selectToTextRectNotifier.value != null
                      ? _DashedSelectionBoxPainter(
                          rect: _selectToTextRectNotifier.value!,
                          color: widget.accentColor,
                        )
                      : null,
                ),
              ),
            ),
          ),

          // 4b. True Font-Rendered Editable TextBox Layer (above template & strokes;
          // freely selectable, draggable, editable, candidate-swappable, and re-snappable)
          for (final tb in _textBoxes) _buildTextBoxItemWidget(tb),

          // 4c. Floating Quick Action Bar for the selected TextBoxItem
          if (_selectedTextBoxId != null &&
              _textBoxes.any((t) => t.id == _selectedTextBoxId))
            _buildSelectedTextBoxActionBar(
              _textBoxes.firstWhere((t) => t.id == _selectedTextBoxId),
            ),

          // 5. GoodNotes-style Zoom Writing Region Lens Box on Page
          if (widget.zoomLensRect != null)
            _buildZoomLensOverlay(widget.zoomLensRect!),

          // 6. Draggable & Rotatable On-Canvas Ruler
          if (widget.showRuler) _buildRulerOverlay(),

          // 7. Floating Action Bar (Select-to-Text quick chip OR full Lasso Bar)
          if (_confirmedSelectToTextRect != null && _selectedStrokeIds.isNotEmpty)
            Positioned(
              left: _confirmedSelectToTextRect!.left
                  .clamp(8.0, math.max(8.0, widget.width - 260))
                  .toDouble(),
              top: (_confirmedSelectToTextRect!.top - 48)
                  .clamp(8.0, math.max(8.0, widget.height - 52))
                  .toDouble(),
              child: Material(
                key: const ValueKey('select_to_text_action_bar'),
                elevation: 8,
                borderRadius: BorderRadius.circular(18),
                color: const Color(0xFF151A30),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('select_to_text_convert_btn'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        icon: const Icon(Icons.text_fields_rounded, size: 16),
                        label: const Text(
                          'Convert to Text',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                        onPressed: () {
                          final picked = _strokes
                              .where((s) => _selectedStrokeIds.contains(s.id))
                              .toList();
                          clearSelection();
                          widget.onConvertSelectionToText?.call(picked);
                        },
                      ),
                      const SizedBox(width: 4),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: Colors.white70,
                        ),
                        onPressed: clearSelection,
                        child: const Text('Cancel', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (selBounds != null && _selectedStrokeIds.isNotEmpty)
            Positioned(
              left: selBounds.left.clamp(8, math.max(8, widget.width - 360)),
              top: (selBounds.top - 54).clamp(8, math.max(8, widget.height - 56)),
              child: _buildLassoActionBar(),
            ),

          // 8. Selected Editable Vector Shape Overlay (8 resize handles + rotation + style bar)
          if (!widget.readOnly &&
              _selectedShapeId != null &&
              _shapes.any((s) => s.id == _selectedShapeId))
            SelectedVectorShapeOverlay(
              shape: _shapes.firstWhere((s) => s.id == _selectedShapeId),
              canvasWidth: widget.width,
              canvasHeight: widget.height,
              accentColor: widget.accentColor,
              onUpdate: _updateShape,
              onDuplicate: _duplicateSelectedShape,
              onBringForward: () => _reorderSelectedShape(true),
              onSendBack: () => _reorderSelectedShape(false),
              onDelete: _deleteSelectedShape,
              onDeselect: () => setState(() => _selectedShapeId = null),
            ),
        ],
      ),
    );
  }

  Widget _buildTextBoxItemWidget(TextBoxItem tb) {
    final isSelected = _selectedTextBoxId == tb.id;
    final ignoreForRegionSelect =
        widget.readOnly ||
        widget.activeTool == CanvasTool.selectToText ||
        widget.activeTool == CanvasTool.lasso;

    return Positioned(
      left: tb.x,
      top: tb.y,
      child: IgnorePointer(
        ignoring: ignoreForRegionSelect,
        child: GestureDetector(
          key: ValueKey('textbox_item_${tb.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _selectedTextBoxId = tb.id),
          onDoubleTap: () {
            setState(() => _selectedTextBoxId = tb.id);
            widget.onEditTextBox?.call(tb);
          },
          onPanStart: (_) {
            setState(() => _selectedTextBoxId = tb.id);
            if (!_textBoxDragSnapshotRecorded) {
              _history.record(_strokes, _elements, _shapes, _textBoxes);
              _textBoxDragSnapshotRecorded = true;
            }
          },
          onPanUpdate: (details) {
            setState(() {
              _textBoxes = _textBoxes.map((item) {
                if (item.id != tb.id) return item;
                return item.copyWith(
                  x: (item.x + details.delta.dx)
                      .clamp(4.0, math.max(4.0, widget.width - 36.0))
                      .toDouble(),
                  y: (item.y + details.delta.dy)
                      .clamp(4.0, math.max(4.0, widget.height - 28.0))
                      .toDouble(),
                  isLineAligned: false,
                );
              }).toList();
            });
          },
          onPanEnd: (_) {
            _textBoxDragSnapshotRecorded = false;
            widget.onTextBoxesChanged?.call(_textBoxes);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: isSelected
                  ? widget.accentColor.withValues(alpha: 0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: isSelected ? widget.accentColor : Colors.transparent,
                width: isSelected ? 1.4 : 0,
              ),
            ),
            child: Text(
              tb.text,
              style: TextStyle(
                fontFamily: BundledConversionFonts.sanitize(tb.fontFamily),
                fontSize: tb.fontSize,
                height: 1.15,
                color: tb.textColor,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedTextBoxActionBar(TextBoxItem tb) {
    final alts = tb.alternates
        .where((c) => c.trim().isNotEmpty && c.trim() != tb.text.trim())
        .take(3)
        .toList();
    final barTop = tb.y > 58
        ? (tb.y - 46).clamp(6.0, math.max(6.0, widget.height - 52)).toDouble()
        : (tb.y + tb.fontSize * 1.6 + 8)
            .clamp(6.0, math.max(6.0, widget.height - 52))
            .toDouble();
    final barLeft = tb.x
        .clamp(8.0, math.max(8.0, widget.width - 360.0))
        .toDouble();

    return Positioned(
      left: barLeft,
      top: barTop,
      child: Material(
        key: const ValueKey('textbox_action_bar'),
        elevation: 8,
        borderRadius: BorderRadius.circular(18),
        color: const Color(0xFF151A30),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final alt in alts) ...[
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  side: BorderSide.none,
                  label: Text(
                    alt,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  onPressed: () => _swapTextBoxAlternate(tb, alt),
                ),
                const SizedBox(width: 4),
              ],
              TextButton(
                key: const ValueKey('textbox_font_btn'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () => _cycleTextBoxFont(tb),
                child: Text(
                  BundledConversionFonts.shortLabel(tb.fontFamily),
                  style: TextStyle(
                    fontFamily: tb.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('textbox_smaller_btn'),
                tooltip: 'Smaller text',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.text_decrease_rounded,
                    size: 16, color: Colors.white),
                onPressed: () => _resizeTextBox(tb, -2.0),
              ),
              IconButton(
                key: const ValueKey('textbox_larger_btn'),
                tooltip: 'Larger text',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.text_increase_rounded,
                    size: 16, color: Colors.white),
                onPressed: () => _resizeTextBox(tb, 2.0),
              ),
              IconButton(
                key: const ValueKey('textbox_copy_btn'),
                tooltip: 'Copy text',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded,
                    size: 16, color: Colors.white),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: tb.text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      duration: Duration(seconds: 1),
                      content: Text('Copied text to clipboard'),
                    ),
                  );
                },
              ),
              IconButton(
                key: const ValueKey('textbox_edit_btn'),
                tooltip: 'Edit text',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined, size: 17, color: Colors.white),
                onPressed: () => widget.onEditTextBox?.call(tb),
              ),
              IconButton(
                key: const ValueKey('textbox_resnap_btn'),
                tooltip: 'Re-snap to ruled line',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.format_align_left_rounded,
                  size: 17,
                  color: tb.isLineAligned ? Colors.greenAccent : Colors.white,
                ),
                onPressed: () => _resnapTextBoxToLine(tb),
              ),
              IconButton(
                key: const ValueKey('textbox_delete_btn'),
                tooltip: 'Delete text box',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 17,
                  color: Colors.redAccent,
                ),
                onPressed: () => _deleteTextBox(tb.id),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildZoomLensOverlay(Rect rect) {
    return Positioned(
      left: rect.left,
      top: rect.top,
      width: rect.width,
      height: rect.height,
      child: GestureDetector(
        onPanUpdate: (d) {
          final nextLeft = (rect.left + d.delta.dx)
              .clamp(0.0, math.max(0.0, widget.width - rect.width))
              .toDouble();
          final nextTop = (rect.top + d.delta.dy)
              .clamp(0.0, math.max(0.0, widget.height - rect.height))
              .toDouble();
          widget.onZoomLensChanged?.call(
            Rect.fromLTWH(nextLeft, nextTop, rect.width, rect.height),
          );
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                color: widget.accentColor.withValues(alpha: 0.10),
                border: Border.all(color: widget.accentColor, width: 2.2),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            // Auto-advance margin preview stripe on right side of lens
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: rect.width * 0.22,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFE2A44D).withValues(alpha: 0.14),
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(5)),
                ),
              ),
            ),
            // Bottom-right resize handle
            Positioned(
              right: -10,
              bottom: -10,
              child: GestureDetector(
                onPanUpdate: (d) {
                  final nextW = (rect.width + d.delta.dx)
                      .clamp(140.0, widget.width - rect.left);
                  final nextH = (rect.height + d.delta.dy)
                      .clamp(68.0, widget.height - rect.top);
                  widget.onZoomLensChanged?.call(
                    Rect.fromLTWH(rect.left, rect.top, nextW, nextH),
                  );
                },
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: widget.accentColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: const Icon(
                    Icons.open_in_full_rounded,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildElementWidget(PageElementModel el) {
    final canInteract = !widget.readOnly &&
        (widget.activeTool == CanvasTool.pan ||
            widget.activeTool == CanvasTool.textBox ||
            widget.activeTool == CanvasTool.stickyNote);

    return Positioned(
      left: el.x,
      top: el.y,
      child: IgnorePointer(
        ignoring: !canInteract,
        child: GestureDetector(
          onPanUpdate: (details) {
            setState(() {
              _elements = _elements.map((item) {
                if (item.id != el.id) return item;
                return item.copyWith(
                  x: (item.x + details.delta.dx).clamp(0, widget.width - 40),
                  y: (item.y + details.delta.dy).clamp(0, widget.height - 40),
                );
              }).toList();
            });
          },
          onPanEnd: (_) => widget.onChanged(_strokes, _elements),
          onTap: () {
            if (el.type == PageElementType.internalLink &&
                el.targetNotebookId != null) {
              widget.onOpenInternalLink?.call(
                el.targetNotebookId!,
                el.targetPageIndex ?? 0,
              );
            } else {
              widget.onEditElement?.call(el);
            }
          },
          child: Transform.rotate(
            angle: el.rotation,
            child: Container(
              width: el.width,
              constraints: BoxConstraints(minHeight: el.height),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: el.backgroundColorValue != 0
                    ? Color(el.backgroundColorValue)
                    : (el.type == PageElementType.equation
                        ? Colors.white.withValues(alpha: 0.92)
                        : Colors.transparent),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: el.type == PageElementType.stickyNote
                      ? Colors.amber.shade700.withValues(alpha: 0.45)
                      : Colors.indigo.withValues(alpha: 0.28),
                ),
                boxShadow: el.type == PageElementType.stickyNote
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.12),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: _buildElementBody(el),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildElementBody(PageElementModel el) {
    switch (el.type) {
      case PageElementType.image:
        if (el.imagePath != null && File(el.imagePath!).existsSync()) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(File(el.imagePath!), fit: BoxFit.contain),
          );
        }
        return const Center(child: Icon(Icons.broken_image_outlined, size: 32));
      case PageElementType.equation:
        return Center(
          child: LatexMathView(
            latex: el.latex ?? el.text,
            fontSize: el.fontSize + 4,
            color: Color(el.colorValue),
          ),
        );
      case PageElementType.checklist:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < el.checklistItems.length; i++)
              InkWell(
                onTap: () {
                  final nextItems = List<ChecklistItem>.from(el.checklistItems);
                  nextItems[i] = nextItems[i].copyWith(
                    checked: !nextItems[i].checked,
                  );
                  setState(() {
                    _elements = _elements
                        .map((item) => item.id == el.id
                            ? item.copyWith(checklistItems: nextItems)
                            : item)
                        .toList();
                  });
                  widget.onChanged(_strokes, _elements);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        el.checklistItems[i].checked
                            ? Icons.check_box
                            : Icons.check_box_outline_blank,
                        size: 18,
                        color: widget.accentColor,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          el.checklistItems[i].text,
                          style: TextStyle(
                            fontSize: el.fontSize,
                            decoration: el.checklistItems[i].checked
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      case PageElementType.internalLink:
      case PageElementType.hyperlink:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              el.type == PageElementType.internalLink
                  ? Icons.link_rounded
                  : Icons.open_in_new_rounded,
              size: 16,
              color: widget.accentColor,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                el.text.isEmpty ? (el.url ?? 'Link') : el.text,
                style: TextStyle(
                  color: widget.accentColor,
                  fontSize: el.fontSize,
                  decoration: TextDecoration.underline,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      case PageElementType.textBox:
      case PageElementType.stickyNote:
        return Text(
          el.text,
          style: TextStyle(
            fontSize: el.fontSize,
            color: Color(el.colorValue),
            fontWeight: el.isBold ? FontWeight.bold : FontWeight.normal,
            fontStyle: el.isItalic ? FontStyle.italic : FontStyle.normal,
            decoration:
                el.isUnderline ? TextDecoration.underline : TextDecoration.none,
          ),
        );
    }
  }

  Widget _buildRulerOverlay() {
    final degrees = (_rulerAngle * 180 / math.pi) % 360;
    return Positioned(
      left: _rulerCenter.dx - 220,
      top: _rulerCenter.dy - 24,
      child: GestureDetector(
        onPanUpdate: (d) {
          setState(() {
            _rulerCenter += d.delta;
          });
        },
        child: Transform.rotate(
          angle: _rulerAngle,
          child: Container(
            width: 440,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFF151A30).withValues(alpha: 0.86),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2A44D), width: 1.5),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  tooltip: 'Rotate -15°',
                  icon: const Icon(Icons.rotate_left, color: Colors.white, size: 18),
                  onPressed: () =>
                      setState(() => _rulerAngle -= math.pi / 12),
                ),
                Text(
                  'RULER  ${degrees.toStringAsFixed(0)}°  •  Drag to move',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                  ),
                ),
                IconButton(
                  tooltip: 'Rotate +15°',
                  icon: const Icon(Icons.rotate_right, color: Colors.white, size: 18),
                  onPressed: () =>
                      setState(() => _rulerAngle += math.pi / 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLassoActionBar() {
    final selectedStrokes =
        _strokes.where((s) => _selectedStrokeIds.contains(s.id)).toList();
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(14),
      color: const Color(0xFF151A30),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _lassoBtn(Icons.copy_rounded, 'Copy', () => _copySelected()),
            _lassoBtn(Icons.content_cut_rounded, 'Cut',
                () => _copySelected(cut: true)),
            _lassoBtn(Icons.control_point_duplicate, 'Duplicate',
                _duplicateSelected),
            _lassoBtn(Icons.zoom_in_rounded, 'Scale Up',
                () => _transformSelected(scale: 1.15)),
            _lassoBtn(Icons.zoom_out_rounded, 'Scale Down',
                () => _transformSelected(scale: 0.87)),
            _lassoBtn(Icons.rotate_right_rounded, 'Rotate 15°',
                () => _transformSelected(angle: math.pi / 12)),
            _lassoBtn(Icons.palette_outlined, 'Recolor Indigo',
                () => _recolorSelected(widget.accentColor)),
            IconButton(
              key: const ValueKey('lasso_beautify_ink_btn'),
              tooltip: 'Beautify Ink',
              icon: const Icon(Icons.auto_fix_high_rounded,
                  size: 18, color: Colors.amberAccent),
              visualDensity: VisualDensity.compact,
              onPressed: beautifySelectedStrokes,
            ),
            if (widget.onConvertSelectionToText != null)
              _lassoBtn(Icons.text_fields_rounded, 'To Text',
                  () => widget.onConvertSelectionToText!(selectedStrokes)),
            if (widget.onConvertSelectionToMath != null)
              _lassoBtn(Icons.functions_rounded, 'To Math',
                  () => widget.onConvertSelectionToMath!(selectedStrokes)),
            _lassoBtn(Icons.delete_outline, 'Delete', _deleteSelected,
                color: Colors.redAccent),
          ],
        ),
      ),
    );
  }

  Widget _lassoBtn(
    IconData icon,
    String tooltip,
    VoidCallback onTap, {
    Color color = Colors.white,
  }) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 18, color: color),
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
    );
  }
}

/// Clean dashed bounding box drawn while using the Select-to-Text region tool.
class _DashedSelectionBoxPainter extends CustomPainter {
  const _DashedSelectionBoxPainter({
    required this.rect,
    required this.color,
  });

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      rect,
      Paint()
        ..color = color.withValues(alpha: 0.10)
        ..style = PaintingStyle.fill,
    );
    final borderPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    final path = Path()..addRect(rect);
    const dashLen = 8.0;
    const gapLen = 5.0;
    for (final metric in path.computeMetrics()) {
      double d = 0;
      while (d < metric.length) {
        final end = math.min(d + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(d, end), borderPaint);
        d += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedSelectionBoxPainter oldDelegate) {
    return oldDelegate.rect != rect || oldDelegate.color != color;
  }
}
