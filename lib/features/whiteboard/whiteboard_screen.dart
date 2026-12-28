import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';
import '../handwriting/canvas_widget.dart';
import '../handwriting/stroke_painter.dart';
import '../handwriting/zoom_viewport.dart';

/// Infinite Whiteboard Canvas with unbounded panning/zooming, S Pen handwriting,
/// sticky notes, shapes, text boxes, element grouping, and visible/full export.
class WhiteboardScreen extends StatefulWidget {
  const WhiteboardScreen({
    super.key,
    required this.board,
    required this.settings,
    required this.onSave,
  });

  final WhiteboardModel board;
  final AppSettings settings;
  final Future<void> Function(WhiteboardModel updated) onSave;

  @override
  State<WhiteboardScreen> createState() => _WhiteboardScreenState();
}

class _WhiteboardScreenState extends State<WhiteboardScreen> {
  static const _uuid = Uuid();
  static const double _boardExtent = 6000;

  final GlobalKey<HandwritingCanvasWidgetState> _canvasKey = GlobalKey();
  final GlobalKey _repaintKey = GlobalKey();
  final ZoomViewportController _zoomController = ZoomViewportController(
    minScale: 0.25,
    maxScale: 5.0,
    initial: const ZoomTransformState(scale: 1.0, offset: Offset(-2400, -2500)),
  );

  late WhiteboardModel _board;
  CanvasTool _tool = CanvasTool.pen;
  final PenType _penType = PenType.fountain;
  Color _penColor = const Color(0xFF1A2347);
  final double _penThickness = 3.0;
  final ShapeType _shapeType = ShapeType.rectangle;
  bool _showRuler = false;

  @override
  void initState() {
    super.initState();
    _board = widget.board;
  }

  @override
  void dispose() {
    _zoomController.dispose();
    super.dispose();
  }

  Future<void> _persist() async {
    final updated = _board.copyWith(
      updatedAt: DateTime.now(),
      version: _board.version + 1,
      syncStatus: SyncStatus.pending,
    );
    _board = updated;
    await widget.onSave(updated);
  }

  void _addStickyNote() {
    final el = PageElementModel(
      id: _uuid.v4(),
      type: PageElementType.stickyNote,
      x: 2700 + (_board.elements.length * 24 % 240),
      y: 2700 + (_board.elements.length * 24 % 240),
      width: 210,
      height: 170,
      text: 'Brainstorm idea...',
      backgroundColorValue: 0xFFFFF3B0,
      colorValue: 0xFF141721,
    );
    setState(() {
      _board = _board.copyWith(elements: [..._board.elements, el]);
    });
    _persist();
  }

  Future<void> _exportVisibleArea() async {
    try {
      final boundary = _repaintKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;
      final dir = await getTemporaryDirectory();
      final outPath = p.join(
        dir.path,
        '${_board.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}_visible.png',
      );
      await File(outPath).writeAsBytes(byteData.buffer.asUint8List());
      if (!mounted) return;
      await Share.shareXFiles([XFile(outPath)], text: '${_board.title} (Visible Area)');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    }
  }

  Future<void> _exportEntireBoard() async {
    try {
      Rect? bounds;
      for (final s in _board.strokes) {
        bounds = bounds == null ? s.bounds : bounds.expandToInclude(s.bounds);
      }
      for (final e in _board.elements) {
        bounds = bounds == null ? e.rect : bounds.expandToInclude(e.rect);
      }
      bounds = (bounds ?? const Rect.fromLTWH(2500, 2500, 1000, 800)).inflate(60);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, bounds.width, bounds.height),
        Paint()..color = Color(_board.backgroundColorValue),
      );
      canvas.translate(-bounds.left, -bounds.top);
      StrokeLayerPainter(strokes: _board.strokes)
          .paint(canvas, Size(_boardExtent, _boardExtent));
      final picture = recorder.endRecording();
      final img = await picture.toImage(
        bounds.width.clamp(200, 4096).toInt(),
        bounds.height.clamp(200, 4096).toInt(),
      );
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final dir = await getTemporaryDirectory();
      final outPath = p.join(
        dir.path,
        '${_board.title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}_full_board.png',
      );
      await File(outPath).writeAsBytes(bytes.buffer.asUint8List());
      if (!mounted) return;
      await Share.shareXFiles([XFile(outPath)], text: '${_board.title} (Full Whiteboard)');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Full export failed: $e')),
        );
      }
    }
  }

  Future<void> _editElementDialog(PageElementModel el) async {
    final controller = TextEditingController(text: el.text);
    final updatedText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Element'),
        content: TextField(
          controller: controller,
          maxLines: 5,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Enter note or idea...'),
        ),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {
                _board = _board.copyWith(
                  elements: _board.elements.where((e) => e.id != el.id).toList(),
                );
              });
              _persist();
              Navigator.pop(ctx);
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (updatedText != null) {
      setState(() {
        _board = _board.copyWith(
          elements: _board.elements
              .map((e) => e.id == el.id ? e.copyWith(text: updatedText) : e)
              .toList(),
        );
      });
      await _persist();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_board.title),
        actions: [
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(Icons.undo_rounded),
            onPressed: () => _canvasKey.currentState?.undo(),
          ),
          IconButton(
            tooltip: 'Redo',
            icon: const Icon(Icons.redo_rounded),
            onPressed: () => _canvasKey.currentState?.redo(),
          ),
          IconButton(
            tooltip: 'Recenter Canvas',
            icon: const Icon(Icons.center_focus_strong_rounded),
            onPressed: () => _zoomController.setTransform(
              const ZoomTransformState(scale: 1.0, offset: Offset(-2400, -2500)),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Export Whiteboard',
            icon: const Icon(Icons.ios_share_rounded),
            onSelected: (v) {
              if (v == 'visible') _exportVisibleArea();
              if (v == 'full') _exportEntireBoard();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'visible', child: Text('Export Visible Area (PNG)')),
              PopupMenuItem(
                  value: 'full', child: Text('Export Entire Board (PNG)')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Compact Whiteboard Tool Ribbon
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _toolChip(CanvasTool.pen, Icons.draw_rounded, 'Write'),
                  _toolChip(CanvasTool.pan, Icons.pan_tool_outlined, 'Pan/Zoom'),
                  _toolChip(CanvasTool.lasso, Icons.gesture_rounded, 'Lasso'),
                  _toolChip(CanvasTool.shape, Icons.category_outlined, 'Shapes'),
                  _toolChip(CanvasTool.strokeEraser, Icons.auto_fix_off_rounded, 'Eraser'),
                  _toolChip(CanvasTool.textBox, Icons.text_fields_rounded, 'Text'),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.sticky_note_2_outlined, size: 16),
                    label: const Text('Sticky Note'),
                    onPressed: _addStickyNote,
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('Ruler'),
                    selected: _showRuler,
                    onSelected: (v) => setState(() => _showRuler = v),
                  ),
                  const SizedBox(width: 12),
                  for (final c in const [
                    Color(0xFF1A2347),
                    Color(0xFF4E68F5),
                    Color(0xFF2E7D6B),
                    Color(0xFFC83E4D),
                    Color(0xFFE2A44D),
                  ])
                    GestureDetector(
                      onTap: () => setState(() {
                        _penColor = c;
                        _tool = CanvasTool.pen;
                      }),
                      child: Container(
                        width: 24,
                        height: 24,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _penColor == c ? Colors.white : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: RepaintBoundary(
              key: _repaintKey,
              child: ZoomablePageViewport(
                controller: _zoomController,
                contentSize: const Size(_boardExtent, _boardExtent),
                singleFingerPanEnabled:
                    widget.settings.palmRejectionStylusOnly ||
                        _tool == CanvasTool.pan,
                autoFitOnFirstLayout: false,
                doubleTapZoomEnabled: false,
                onMultitouchGestureStart: () =>
                    _canvasKey.currentState?.cancelActiveTouchStroke(),
                child: HandwritingCanvasWidget(
                  key: _canvasKey,
                  width: _boardExtent,
                  height: _boardExtent,
                  paperType: _board.backgroundType,
                  paperColor: Color(_board.backgroundColorValue),
                  strokes: _board.strokes,
                  elements: _board.elements,
                  activeTool: _tool,
                  penType: _penType,
                  penColor: _penColor,
                  penThickness: _penThickness,
                  penOpacity: 1.0,
                  pressureResponse: widget.settings.pressureSensitivity,
                  smoothing: widget.settings.smoothing,
                  palmRejectionStylusOnly: widget.settings.palmRejectionStylusOnly,
                  autoShapeHoldEnabled: widget.settings.autoShapeHoldEnabled,
                  selectedShapeType: _shapeType,
                  lineStyle: StrokeLineStyle.solid,
                  showRuler: _showRuler,
                  accentColor: widget.settings.accent.color,
                  onEditElement: _editElementDialog,
                  onChanged: (strokes, elements) {
                    _board = _board.copyWith(strokes: strokes, elements: elements);
                    _persist();
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolChip(CanvasTool t, IconData icon, String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        avatar: Icon(icon, size: 16),
        label: Text(label),
        selected: _tool == t,
        onSelected: (_) => setState(() => _tool = t),
      ),
    );
  }
}
