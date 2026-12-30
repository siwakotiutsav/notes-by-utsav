import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';
import '../../core/services/settings_service.dart';
import '../../core/services/soft_keyboard_service.dart';
import '../../core/services/stylus_platform_service.dart';
import '../ai/ai_assistant_service.dart';
import '../audio/audio_note_service.dart';
import '../drive/google_drive_sync_service.dart';
import '../handwriting/canvas_widget.dart';
import '../handwriting/paper_painter.dart';
import '../handwriting/zoom_viewport.dart';
import '../handwriting/zoom_writing_window.dart';
import '../math_ocr/latex_math_view.dart';
import '../math_ocr/recognition_service.dart';
import '../pdf/pdf_service.dart';
import '../templates/template_catalog.dart';
import 'notebook_repository.dart';

enum PageScrollDirection {
  singleZoomable('Zoom & Single Page'),
  continuousVertical('Continuous Vertical'),
  horizontalSwipe('Horizontal Pages');

  const PageScrollDirection(this.label);
  final String label;
}

/// GoodNotes-inspired Tablet-First Notebook & PDF Annotation Editor (v1.1).
///
/// Features:
/// - Smooth 25%–500% focal-point pinch-to-zoom & 2-finger pan (`ZoomablePageViewport`)
/// - Simultaneous Samsung S Pen writing & finger navigation with zero stray marks
/// - GoodNotes-style Zoom Writing Window with draggable/resizable lens & auto-advance
/// - Continuous vertical virtualized scrolling (handles 100s of pages cleanly) & horizontal paging
/// - Distraction-free GoodNotes-inspired top toolbar with hide/show & full-screen focus mode
/// - Quick pen/pencil/highlighter/eraser/lasso/shapes/text/image buttons, favorite pens,
///   3 instant thickness dots, quick color swatches, and 1-tap template switcher
/// - LRU-capped PDF page cache, audio notes, LaTeX math, OCR, version snapshots, PDF export
class NotebookEditorScreen extends StatefulWidget {
  const NotebookEditorScreen({
    super.key,
    required this.notebook,
    required this.library,
    required this.settings,
    required this.audioController,
    this.settingsController,
    this.softKeyboardController,
    this.driveSyncController,
    this.initialPageIndex = 0,
    required this.onSwitchNotebook,
  });

  final NotebookModel notebook;
  final LibraryController library;
  final AppSettings settings;
  final SettingsController? settingsController;
  final SoftKeyboardController? softKeyboardController;
  final GoogleDriveSyncController? driveSyncController;
  final AudioNoteController audioController;
  final int initialPageIndex;
  final void Function(NotebookModel target, {int pageIndex}) onSwitchNotebook;

  @override
  State<NotebookEditorScreen> createState() => _NotebookEditorScreenState();
}

class _NotebookEditorScreenState extends State<NotebookEditorScreen> {
  static const _uuid = Uuid();
  static const int _maxCachedPdfPages = 12;

  final GlobalKey<HandwritingCanvasWidgetState> _canvasKey = GlobalKey();
  final ZoomViewportController _zoomController = ZoomViewportController();
  late PageController _horizontalPageCtrl;
  final ScrollController _verticalScrollCtrl = ScrollController();

  late NotebookModel _notebook;
  List<PageModel> _pages = [];
  int _currentPageIndex = 0;
  bool _loading = true;
  bool _focusMode = false;
  bool _toolbarVisible = true;
  bool _showThumbnails = false;
  bool _showAudioPanel = false;
  bool _showRuler = false;
  bool _snapToGrid = false;
  bool _isMultitouchNavigating = false;
  PageScrollDirection _scrollMode = PageScrollDirection.singleZoomable;

  // GoodNotes-style Zoom Writing Window state (with shared real-time live stroke!)
  final ValueNotifier<StrokeModel?> _sharedLiveStrokeNotifier = ValueNotifier(null);
  bool _zoomWindowOpen = false;
  Rect _zoomLensRect = const Rect.fromLTWH(48, 96, 320, 116);
  late double _zoomWritingMagnification;
  late bool _zoomWritingAutoAdvance;
  late bool _zoomWritingTextMode;
  ZoomTextCursorController? _zoomTextCursor;
  Size _lastViewportSize = Size.zero;

  // Samsung S Pen double-press toggle state machine & native listener
  final StylusToolToggleController _stylusToggle = StylusToolToggleController();
  StreamSubscription<String>? _stylusSub;
  String? _stylusBannerText;
  Timer? _stylusBannerTimer;
  late bool _softKeyboardSuppressed;
  bool _showPointerDebug = false;
  String _lastPointerDebugText = 'Tap screen with S Pen or finger...';

  // Quick-Fix alternate candidates bar after offline ML Kit handwriting-to-text
  String? _quickFixElementId;
  List<String> _quickFixCandidates = const [];

  // Undo-snap toast state after Draw & Hold converts a stroke into a VectorShapeModel
  StrokeModel? _lastSnappedOriginalInk;
  String? _lastSnappedShapeId;
  Timer? _undoSnapTimer;

  // Read-Only / View Mode lock (browse notes & PDFs without accidental marks)
  bool _isReadOnlyMode = false;

  // Live Auto-Text mode (650ms pause after writing converts word in-place to font text)
  bool _autoTextMode = false;

  // Writing tool state
  CanvasTool _activeTool = CanvasTool.pen;
  late PenType _penType;
  Color _penColor = const Color(0xFF1A2347);
  late double _penThickness;
  double _penOpacity = 1.0;
  late double _pressureResponse;
  late double _smoothing;
  ShapeType _shapeType = ShapeType.rectangle;
  StrokeLineStyle _lineStyle = StrokeLineStyle.solid;
  Color? _shapeFillColor;

  // Memory-bounded LRU PDF raster cache
  final LinkedHashMap<int, Uint8List> _pdfPageCache = LinkedHashMap();
  List<AudioRecordingModel> _pageAudio = [];
  Timer? _autosaveTimer;
  String _saveIndicator = 'Saved';

  static const List<Color> _quickColors = [
    Color(0xFF141721),
    Color(0xFF1A2347),
    Color(0xFF4E68F5),
    Color(0xFF2E7D6B),
    Color(0xFFC83E4D),
    Color(0xFFE2A44D),
    Color(0xFF7B4DA8),
  ];

  static const List<double> _quickThicknesses = AppSettings.penThicknessPresets;

  PageModel? get _currentPage =>
      _pages.isNotEmpty && _currentPageIndex < _pages.length
          ? _pages[_currentPageIndex]
          : null;

  @override
  void initState() {
    super.initState();
    _notebook = widget.notebook;
    _penType = widget.settings.defaultPenType;
    _penThickness = widget.settings.defaultPenThickness;
    _pressureResponse = widget.settings.pressureSensitivity;
    _smoothing = widget.settings.smoothing;
    _zoomWritingMagnification = widget.settings.zoomWritingMagnification;
    _zoomWritingAutoAdvance = widget.settings.zoomWritingAutoAdvance;
    _zoomWritingTextMode = widget.settings.zoomWritingTextMode;
    _softKeyboardSuppressed = widget.softKeyboardController?.isSuppressed ??
        widget.settings.softKeyboardSuppressed;
    final initialSettings = widget.settingsController?.settings ?? widget.settings;
    _toolbarVisible = !initialSettings.toolbarCollapsed;
    _autoTextMode = initialSettings.autoTextMode;
    if (initialSettings.isZoomLocked) {
      _zoomController.setZoomLocked(
        true,
        scale: initialSettings.lockedScale,
      );
    }
    _currentPageIndex = widget.initialPageIndex;
    _horizontalPageCtrl = PageController(initialPage: _currentPageIndex);
    widget.library.registerOpenTab(_notebook.id);
    _stylusSub = StylusPlatformService.onStylusDoublePress.listen((_) {
      _handlePenEraserShortcut(fromHardwareButton: true);
    });
    if (_softKeyboardSuppressed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.softKeyboardController?.enforceSuppressionIfActive();
      });
    }
    _loadPages();
  }

  @override
  void didUpdateWidget(covariant NotebookEditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notebook.id != widget.notebook.id) {
      _notebook = widget.notebook;
      _currentPageIndex = widget.initialPageIndex;
      _horizontalPageCtrl.dispose();
      _horizontalPageCtrl = PageController(initialPage: _currentPageIndex);
      _pdfPageCache.clear();
      _loadPages();
    }
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _stylusBannerTimer?.cancel();
    _undoSnapTimer?.cancel();
    _stylusSub?.cancel();
    _sharedLiveStrokeNotifier.dispose();
    _zoomController.dispose();
    _horizontalPageCtrl.dispose();
    _verticalScrollCtrl.dispose();
    super.dispose();
  }

  void _handlePenEraserShortcut({required bool fromHardwareButton}) {
    final currentSettings = widget.settingsController?.settings ?? widget.settings;
    final action = fromHardwareButton
        ? currentSettings.sPenDoublePressAction
        : SPenDoublePressAction.togglePenEraser;
    final result = _stylusToggle.toggle(
      action: action,
      currentTool: _activeTool,
      currentPen: SavedPenState(
        penType: _penType,
        color: _penColor,
        thickness: _penThickness,
        opacity: _penOpacity,
        pressureResponse: _pressureResponse,
        smoothing: _smoothing,
      ),
    );
    if (!result.didSwitch || !mounted) return;
    setState(() {
      _activeTool = result.nextTool;
      if (result.restoredPen != null) {
        final p = result.restoredPen!;
        _penType = p.penType;
        _penColor = p.color;
        _penThickness = p.thickness;
        _penOpacity = p.opacity;
        _pressureResponse = p.pressureResponse;
        _smoothing = p.smoothing;
      }
      _stylusBannerText = fromHardwareButton
          ? 'S Pen Double-Press → ${result.label}'
          : 'Switched → ${result.label}';
    });
    _stylusBannerTimer?.cancel();
    _stylusBannerTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _stylusBannerText = null);
    });
  }

  Future<void> _toggleSoftKeyboardSuppression() async {
    final bool next;
    if (widget.softKeyboardController != null) {
      next = await widget.softKeyboardController!.toggle();
    } else {
      next = !_softKeyboardSuppressed;
      final sc = widget.settingsController;
      if (sc != null) {
        await sc.update(sc.settings.copyWith(softKeyboardSuppressed: next));
      }
    }
    if (!mounted) return;
    setState(() {
      _softKeyboardSuppressed = next;
      _stylusBannerText = next
          ? 'Soft Keyboard Suppressed (S Pen Lock)'
          : 'Soft Keyboard Allowed';
    });
    _stylusBannerTimer?.cancel();
    _stylusBannerTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _stylusBannerText = null);
    });
  }

  Future<void> _loadPages() async {
    setState(() => _loading = true);
    var pages = await widget.library.getPages(_notebook.id);
    if (pages.isEmpty) {
      final first = await widget.library.addPageToNotebook(_notebook);
      pages = [first];
    }
    _pages = pages;
    _currentPageIndex = _currentPageIndex.clamp(0, _pages.length - 1);
    final pg = _currentPage;
    if (pg != null) {
      _zoomLensRect = Rect.fromLTWH(
        48,
        96,
        (pg.width * 0.42).clamp(220.0, 360.0),
        116,
      );
      _zoomTextCursor = ZoomTextCursorController(
        paperType: pg.paperType,
        pageWidth: pg.width,
        pageHeight: pg.height,
        initialX: _zoomLensRect.left,
        initialY: _zoomLensRect.top + 48,
      );
    }
    await _loadCurrentPageResources();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadCurrentPageResources() async {
    final page = _currentPage;
    if (page == null) return;
    _pageAudio = await widget.library.db
        .getAudioForPage(page.id, widget.library.ownerUid);
    await _ensurePdfPageCached(page);
  }

  Future<void> _ensurePdfPageCached(PageModel page) async {
    final pdfIdx = page.pdfPageIndex;
    if (pdfIdx == null || _notebook.sourcePdfPath == null) return;
    if (_pdfPageCache.containsKey(pdfIdx)) {
      // Touch LRU entry
      final existing = _pdfPageCache.remove(pdfIdx)!;
      _pdfPageCache[pdfIdx] = existing;
      return;
    }
    final png = await PdfDocumentService.renderPdfPagePng(
      _notebook.sourcePdfPath!,
      pdfIdx,
    );
    if (png != null && mounted) {
      setState(() {
        _pdfPageCache[pdfIdx] = png;
        while (_pdfPageCache.length > _maxCachedPdfPages) {
          _pdfPageCache.remove(_pdfPageCache.keys.first);
        }
      });
    }
  }

  void _scheduleAutosave(PageModel updatedPage, {int? pageIndex}) {
    final idx = pageIndex ?? _currentPageIndex;
    if (idx < 0 || idx >= _pages.length) return;
    _pages[idx] = updatedPage;
    if (mounted) setState(() => _saveIndicator = 'Saving...');
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 350), () async {
      await widget.library.savePage(_notebook, updatedPage);
      final liveSettings = widget.settingsController?.settings ?? widget.settings;
      widget.driveSyncController?.scheduleSettledSync(
        ownerUid: widget.library.ownerUid,
        syncEnabled: liveSettings.googleDriveSyncEnabled,
      );
      if (mounted) {
        setState(() => _saveIndicator = 'Saved locally');
      }
    });
  }

  void _applyPreset(PenPreset preset) {
    setState(() {
      _activeTool = CanvasTool.pen;
      _penType = preset.penType;
      _penColor = preset.color;
      _penThickness = preset.thickness;
      _penOpacity = preset.opacity;
      _pressureResponse = preset.pressureResponse;
      _smoothing = preset.smoothing;
    });
  }

  void _selectPenType(PenType p) {
    setState(() {
      _activeTool = CanvasTool.pen;
      _penType = p;
      if (p == PenType.highlighter) {
        _penThickness = 18;
        _penOpacity = 0.36;
        if (_penColor == const Color(0xFF141721) ||
            _penColor == const Color(0xFF1A2347)) {
          _penColor = const Color(0xFFF7D154);
        }
      } else {
        if (_penThickness > 12) _penThickness = 2.8;
        _penOpacity = p == PenType.pencil ? 0.85 : 1.0;
      }
    });
  }

  void _resetZoomToFit() {
    final page = _currentPage;
    if (page == null || _lastViewportSize.isEmpty) return;
    _zoomController.fitToPage(
      _lastViewportSize,
      _displaySize(page),
      force: true,
    );
    if (_zoomController.isZoomLocked) {
      _persistZoomLockState(true, _zoomController.lockedScale);
    }
  }

  /// Current live settings (falls back to the snapshot passed at construction).
  AppSettings get _liveSettings =>
      widget.settingsController?.settings ?? widget.settings;

  /// True when only the S Pen draws and fingers pan / zoom the page.
  bool get _stylusOnly => _liveSettings.palmRejectionStylusOnly;

  /// On-screen footprint of a page, accounting for 90°/270° page rotation.
  Size _displaySize(PageModel pg) {
    final quarter = (pg.rotationDegrees ~/ 90) % 2;
    return quarter == 1 ? Size(pg.height, pg.width) : Size(pg.width, pg.height);
  }

  Future<void> _toggleFingerMode() async {
    final next = !_stylusOnly;
    final sc = widget.settingsController;
    if (sc != null) {
      await sc.update(sc.settings.copyWith(palmRejectionStylusOnly: next));
    }
    _canvasKey.currentState?.cancelActiveTouchStroke();
    if (!mounted) return;
    setState(() {});
    _showBriefBanner(
      next
          ? 'Pan Only ON — 1 finger pans, S Pen draws'
          : 'Finger Draw ON — 1 finger & S Pen both draw',
    );
  }

  void _handlePointerDebug(
    PointerDeviceKind kind,
    int pointer,
    int stylusCount,
    int touchCount,
  ) {
    if (!_showPointerDebug || !mounted) return;
    final lockTag = _zoomController.isZoomLocked
        ? 'LOCK ${_zoomController.zoomPercent}%'
        : '${_zoomController.zoomPercent}%';
    setState(() {
      _lastPointerDebugText =
          'kind=${kind.name}  ptr=$pointer  S:$stylusCount T:$touchCount  $lockTag';
    });
  }

  Future<void> _applyZoomPreset(double targetScale) async {
    final page = _currentPage;
    _zoomController.setZoomPreset(
      targetScale,
      viewportSize: _lastViewportSize.isEmpty ? null : _lastViewportSize,
      contentSize: page == null ? null : _displaySize(page),
    );
    if (_zoomController.isZoomLocked) {
      await _persistZoomLockState(true, _zoomController.lockedScale);
    }
    _showBriefBanner('Zoom set to ${(targetScale * 100).round()}%');
  }

  Future<void> _toggleZoomLock() async {
    final nextLocked = !_zoomController.isZoomLocked;
    final nextScale = _zoomController.scale;
    _zoomController.setZoomLocked(nextLocked, scale: nextScale);
    await _persistZoomLockState(nextLocked, _zoomController.lockedScale);
    _showBriefBanner(
      nextLocked
          ? 'Zoom Locked at ${(_zoomController.lockedScale * 100).round()}%'
          : 'Zoom Unlocked',
    );
  }

  Future<void> _persistZoomLockState(bool isLocked, double scale) async {
    final sc = widget.settingsController;
    if (sc != null) {
      await sc.update(
        sc.settings.copyWith(
          isZoomLocked: isLocked,
          lockedScale: scale.clamp(0.25, 5.0),
        ),
      );
    }
  }

  Future<void> _toggleToolbarCollapsed() async {
    final nextVisible = !_toolbarVisible;
    setState(() => _toolbarVisible = nextVisible);
    final sc = widget.settingsController;
    if (sc != null) {
      await sc.update(sc.settings.copyWith(toolbarCollapsed: !nextVisible));
    }
  }

  Future<void> _saveCurrentPenToFavoriteSlot(int slotIndex) async {
    final sc = widget.settingsController;
    final currentSlots = List<PenPreset>.from(_liveSettings.effectiveFavoritePens);
    if (slotIndex < 0 || slotIndex >= currentSlots.length) return;
    currentSlots[slotIndex] = PenPreset(
      id: 'fav_slot_${slotIndex + 1}',
      name: 'Slot ${slotIndex + 1}: ${_penType.label}',
      penType: _penType,
      colorValue: _penColor.toARGB32(),
      thickness: _penThickness,
      opacity: _penOpacity,
      pressureResponse: _pressureResponse,
      smoothing: _smoothing,
    );
    if (sc != null) {
      await sc.update(sc.settings.copyWith(favoritePens: currentSlots));
    }
    if (mounted) setState(() {});
    _showBriefBanner('Saved ${_penType.label} to Favorite Slot ${slotIndex + 1}');
  }

  void _showBriefBanner(String text) {
    if (!mounted) return;
    setState(() => _stylusBannerText = text);
    _stylusBannerTimer?.cancel();
    _stylusBannerTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _stylusBannerText = null);
    });
  }

  Future<void> _goToPage(int index) async {
    final target = index.clamp(0, _pages.length - 1);
    setState(() => _currentPageIndex = target);
    if (_scrollMode == PageScrollDirection.horizontalSwipe &&
        _horizontalPageCtrl.hasClients) {
      _horizontalPageCtrl.animateToPage(
        target,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    await _loadCurrentPageResources();
  }

  Future<void> _addImageToPage() async {
    final page = _currentPage;
    if (page == null) return;
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final el = PageElementModel(
      id: _uuid.v4(),
      type: PageElementType.image,
      x: 80,
      y: 120,
      width: 280,
      height: 220,
      imagePath: picked.path,
    );
    final updated = page.copyWith(elements: [...page.elements, el]);
    setState(() => _pages[_currentPageIndex] = updated);
    _scheduleAutosave(updated);
  }

  Future<void> _openQuickTemplateSwitcher() async {
    final page = _currentPage;
    if (page == null) return;
    final allTemplates = [
      ...widget.library.customTemplates,
      ...TemplateCatalog.builtInTemplates,
    ];
    final chosen = await showModalBottomSheet<TemplateModel>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        maxChildSize: 0.9,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
              child: Row(
                children: [
                  const Text(
                    'Switch Page Template',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openPaperSettingsDialog();
                    },
                    child: const Text('Paper & Color'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.78,
                ),
                itemCount: allTemplates.length,
                itemBuilder: (_, i) {
                  final t = allTemplates[i];
                  final active = page.templateId == t.id;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.pop(ctx, t),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: active
                              ? Theme.of(ctx).colorScheme.primary
                              : Theme.of(ctx).dividerColor,
                          width: active ? 2.4 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(10)),
                              child: CustomPaint(
                                size: Size.infinite,
                                painter: PaperBackgroundPainter(
                                  paperType: t.paperType,
                                  paperColor: Color(t.paperColorValue),
                                  templateId: t.id,
                                  accentColor: Color(t.accentColorValue),
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(6),
                            child: Text(
                              t.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen != null) {
      final updated = page.copyWith(
        paperType: chosen.paperType,
        paperColorValue: chosen.paperColorValue,
        templateId: chosen.id,
      );
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    }
  }

  Future<void> _openEquationEditor({String initialLatex = ''}) async {
    final page = _currentPage;
    if (page == null) return;
    final ctrl = TextEditingController(text: initialLatex);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Mathematics & Physics Equation Editor'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Center(
                      child: ctrl.text.trim().isEmpty
                          ? const Text('Live Equation Preview')
                          : LatexMathView(latex: ctrl.text, fontSize: 22),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    decoration: const InputDecoration(
                      labelText: 'LaTeX Expression',
                      hintText:
                          r'e.g. E = m c^2  or  \frac{-b \pm \sqrt{b^2-4ac}}{2a}',
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  const SizedBox(height: 12),
                  const Text('Scientific Symbols',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final sym in ScientificSymbols.categories)
                        ActionChip(
                          label: Text(sym['label']!),
                          onPressed: () {
                            ctrl.text = '${ctrl.text}${sym['latex']}';
                            setLocal(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Physics & Math Formula Bank',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final f in ScientificSymbols.physicsFormulas)
                        ActionChip(
                          label: Text(f['name']!,
                              style: const TextStyle(fontSize: 12)),
                          onPressed: () {
                            ctrl.text = f['latex']!;
                            setLocal(() {});
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Insert Equation'),
            ),
          ],
        ),
      ),
    );
    if (result != null && result.isNotEmpty) {
      final el = PageElementModel(
        id: _uuid.v4(),
        type: PageElementType.equation,
        x: 90,
        y: 160,
        width: 300,
        height: 76,
        text: result,
        latex: result,
        fontSize: 18,
      );
      final updated = page.copyWith(elements: [...page.elements, el]);
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    }
  }

  Future<void> _openElementEditor(PageElementModel el) async {
    final page = _currentPage;
    if (page == null) return;
    if (el.type == PageElementType.equation) {
      await _openEquationEditor(initialLatex: el.latex ?? el.text);
      return;
    }
    final textCtrl = TextEditingController(text: el.text);
    bool isBold = el.isBold;
    bool isItalic = el.isItalic;
    bool isUnderline = el.isUnderline;
    double fontSize = el.fontSize;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Edit Text Element'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (el.alternateCandidates.length > 1) ...[
                  const Text(
                    'Tap an alternative:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final cand in el.alternateCandidates)
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(cand),
                          onPressed: () {
                            setLocal(() => textCtrl.text = cand);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    FilterChip(
                      label: const Text('B',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      selected: isBold,
                      onSelected: (v) => setLocal(() => isBold = v),
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: const Text('I',
                          style: TextStyle(fontStyle: FontStyle.italic)),
                      selected: isItalic,
                      onSelected: (v) => setLocal(() => isItalic = v),
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: const Text('U',
                          style: TextStyle(decoration: TextDecoration.underline)),
                      selected: isUnderline,
                      onSelected: (v) => setLocal(() => isUnderline = v),
                    ),
                    const Spacer(),
                    Text('${fontSize.round()}pt'),
                    Slider(
                      value: fontSize,
                      min: 11,
                      max: 36,
                      onChanged: (v) => setLocal(() => fontSize = v),
                    ),
                  ],
                ),
                TextField(
                  controller: textCtrl,
                  maxLines: 5,
                  autofocus: !_softKeyboardSuppressed,
                  keyboardType: _softKeyboardSuppressed
                      ? TextInputType.none
                      : TextInputType.multiline,
                ),
                if (_softKeyboardSuppressed) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ActionChip(
                      avatar: const Icon(Icons.keyboard_outlined, size: 16),
                      label: const Text(
                        'Soft keyboard is suppressed — Tap to allow',
                        style: TextStyle(fontSize: 12),
                      ),
                      onPressed: () async {
                        await _toggleSoftKeyboardSuppression();
                        setLocal(() {});
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: const Text('Delete', style: TextStyle(color: Colors.red)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (action == 'delete') {
      final updated = page.copyWith(
        elements: page.elements.where((e) => e.id != el.id).toList(),
      );
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    } else if (action == 'save') {
      final updated = page.copyWith(
        elements: page.elements
            .map((e) => e.id == el.id
                ? e.copyWith(
                    text: textCtrl.text,
                    isBold: isBold,
                    isItalic: isItalic,
                    isUnderline: isUnderline,
                    fontSize: fontSize,
                  )
                : e)
            .toList(),
      );
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    }
  }

  Future<void> _insertChecklist() async {
    final page = _currentPage;
    if (page == null) return;
    final el = PageElementModel(
      id: _uuid.v4(),
      type: PageElementType.checklist,
      x: 64,
      y: 120,
      width: 280,
      height: 110,
      checklistItems: const [
        ChecklistItem(text: 'Key concept review'),
        ChecklistItem(text: 'Practice derivation'),
        ChecklistItem(text: 'Export summary'),
      ],
    );
    final updated = page.copyWith(elements: [...page.elements, el]);
    setState(() => _pages[_currentPageIndex] = updated);
    _scheduleAutosave(updated);
  }

  Future<void> _insertInternalLink() async {
    final page = _currentPage;
    if (page == null) return;
    final others = widget.library.notebooks;
    if (others.isEmpty) return;
    final chosen = await showDialog<NotebookModel>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Link to Notebook'),
        children: [
          for (final nb in others)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, nb),
              child: ListTile(
                leading: const Icon(Icons.book_outlined),
                title: Text(nb.title),
                subtitle: Text('${nb.pageCount} pages'),
              ),
            ),
        ],
      ),
    );
    if (chosen != null) {
      final el = PageElementModel(
        id: _uuid.v4(),
        type: PageElementType.internalLink,
        x: 72,
        y: 140,
        width: 240,
        height: 46,
        text: 'Open: ${chosen.title}',
        targetNotebookId: chosen.id,
        targetPageIndex: 0,
      );
      final updated = page.copyWith(elements: [...page.elements, el]);
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    }
  }

  Future<bool> _promptDownloadDigitalInkModelDialog() async {
    final already =
        await HandwritingRecognitionService.isLanguageModelDownloaded();
    if (already) return true;
    if (!mounted) return false;
    bool downloading = false;
    bool downloaded = false;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Offline Handwriting Model (English)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'ML Kit Digital Ink Recognition uses a ~20 MB on-device English '
                'model for accurate S Pen handwriting conversion. Once downloaded, '
                'it works 100% offline.',
              ),
              if (downloading) ...[
                const SizedBox(height: 14),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text('Downloading English Digital Ink model…'),
              ],
              if (errorMsg != null) ...[
                const SizedBox(height: 12),
                Text(
                  errorMsg!,
                  style: TextStyle(
                    color: Theme.of(ctx).colorScheme.error,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: downloading ? null : () => Navigator.pop(ctx),
              child: const Text('Use Offline Fallback'),
            ),
            FilledButton(
              onPressed: downloading
                  ? null
                  : () async {
                      setLocal(() {
                        downloading = true;
                        errorMsg = null;
                      });
                      final res = await HandwritingRecognitionService
                          .downloadLanguageModel();
                      if (res.success && ctx.mounted) {
                        downloaded = true;
                        Navigator.pop(ctx);
                      } else if (ctx.mounted) {
                        setLocal(() {
                          downloading = false;
                          errorMsg = res.errorMessage ??
                              'Download failed. Check internet connection and retry.';
                        });
                      }
                    },
              child: Text(errorMsg != null ? 'Retry Download' : 'Download (~20 MB)'),
            ),
          ],
        ),
      ),
    );
    return downloaded;
  }

  Future<void> _toggleAutoTextMode() async {
    final next = !_autoTextMode;
    if (next) {
      final hasModel =
          await HandwritingRecognitionService.isLanguageModelDownloaded();
      if (!hasModel && mounted) {
        await _promptDownloadDigitalInkModelDialog();
      }
      if (!mounted) return;
    } else {
      _canvasKey.currentState?.invalidateAutoTextInFlight();
    }
    setState(() {
      _autoTextMode = next;
      if (next) {
        _activeTool = CanvasTool.pen;
        if (_penType == PenType.highlighter) {
          _penType = PenType.fountain;
        }
      }
    });
    final sc = widget.settingsController;
    if (sc != null) {
      sc.update(sc.settings.copyWith(autoTextMode: next));
    }
    _showBriefBanner(
      next
          ? 'Auto-Text ON — write a word and pause briefly to convert'
          : 'Auto-Text OFF — normal handwriting ink mode',
    );
  }

  Future<void> _handleAutoTextWord(
    List<StrokeModel> wordStrokes,
    int generationId,
  ) async {
    final page = _currentPage;
    if (page == null || wordStrokes.isEmpty) return;
    final pageIdx = _currentPageIndex;
    final pageId = page.id;

    final res = await HandwritingRecognitionService.recognizeLinesWithAlignment(
      strokes: wordStrokes,
      paperType: page.paperType,
      pageWidth: page.width,
      pageHeight: page.height,
      coordinateSpace: page.coordinateSpace,
      singleWordMode: true,
      preContext: page.recognizedText.length > 40
          ? page.recognizedText.substring(page.recognizedText.length - 40)
          : page.recognizedText,
    );

    if (!mounted) return;

    // Discard stale recognition results if page changed, Undo ran, or Auto-Text turned off.
    if (!_autoTextMode ||
        _currentPageIndex != pageIdx ||
        _currentPage?.id != pageId ||
        !(_canvasKey.currentState?.isAutoTextGenerationValid(generationId) ??
            false)) {
      return;
    }

    if (!res.success || res.lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Text('${res.engineName}: ${res.statusMessage}'),
          action: res.modelDownloadRequired
              ? SnackBarAction(
                  label: 'Download Model',
                  onPressed: _promptDownloadDigitalInkModelDialog,
                )
              : null,
        ),
      );
      return;
    }

    final currentPage =
        pageIdx < _pages.length ? _pages[pageIdx] : _currentPage;
    if (currentPage == null) return;

    // Ensure at least one of the original strokes is still present (not erased while in-flight).
    final wordStrokeIds = wordStrokes.map((s) => s.id).toSet();
    final stillPresent =
        currentPage.strokes.any((s) => wordStrokeIds.contains(s.id));
    if (!stillPresent) return;

    final defaultFont = BundledConversionFonts.sanitize(
      (widget.settingsController?.settings ?? widget.settings)
          .defaultConversionFont,
    );
    final newTextBoxes = <TextBoxItem>[];
    final recognizedBuffers = <String>[];

    for (final line in res.lines) {
      if (line.bestText.trim().isEmpty) continue;
      final tb = TextBoxItem(
        id: _uuid.v4(),
        text: line.bestText,
        x: line.placement.origin.dx
            .clamp(0.0, math.max(0.0, currentPage.width - 24.0))
            .toDouble(),
        y: line.placement.origin.dy
            .clamp(4.0, math.max(4.0, currentPage.height - 28.0))
            .toDouble(),
        fontSize: line.placement.fontSize,
        fontFamily: defaultFont,
        color: _penColor.toARGB32(),
        alternates: line.candidates,
        isLineAligned: line.placement.isSnappedToLine,
        lineIndex: line.placement.lineIndex,
      );
      newTextBoxes.add(tb);
      recognizedBuffers.add(line.bestText);
    }

    if (newTextBoxes.isEmpty) return;

    // Atomic swap: removes ONLY this word's strokes (leaving any new next-word
    // strokes untouched) and pushes a single Undo step.
    _canvasKey.currentState?.applyTextBoxConversionWithUndo(
      removeStrokeIds: wordStrokeIds,
      addedTextBoxes: newTextBoxes,
    );

    final mergedIndex =
        '${currentPage.recognizedText} ${recognizedBuffers.join(' ')}'.trim();
    final updated = currentPage.copyWith(
      recognizedText: mergedIndex,
      strokes: currentPage.strokes
          .where((s) => !wordStrokeIds.contains(s.id))
          .toList(),
      textBoxes: [...currentPage.textBoxes, ...newTextBoxes],
    );
    setState(() {
      if (pageIdx < _pages.length) {
        _pages[pageIdx] = updated;
      }
      if (res.lines.last.candidates.length > 1) {
        _quickFixElementId = newTextBoxes.last.id;
        _quickFixCandidates = res.lines.last.candidates;
      }
    });
    _scheduleAutosave(updated, pageIndex: pageIdx);
  }

  Future<void> _handleHandwritingToText(List<StrokeModel> strokes) async {
    final page = _currentPage;
    if (page == null) return;
    if (strokes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Draw or select handwritten strokes first.')),
      );
      return;
    }

    var res = await HandwritingRecognitionService.recognizeLinesWithAlignment(
      strokes: strokes,
      paperType: page.paperType,
      pageWidth: page.width,
      pageHeight: page.height,
      coordinateSpace: page.coordinateSpace,
      promptDownloadIfMissing: true,
    );

    if (res.modelDownloadRequired && mounted) {
      await _promptDownloadDigitalInkModelDialog();
      if (!mounted) return;
      res = await HandwritingRecognitionService.recognizeLinesWithAlignment(
        strokes: strokes,
        paperType: page.paperType,
        pageWidth: page.width,
        pageHeight: page.height,
        coordinateSpace: page.coordinateSpace,
        promptDownloadIfMissing: false,
      );
    }

    if (!mounted) return;
    if (!res.success || res.lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${res.engineName}: ${res.statusMessage}'),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () => _handleHandwritingToText(strokes),
          ),
        ),
      );
      return;
    }

    // Mode B: Preview, Edit & Confirm before replacing original handwriting.
    final lineControllers = res.lines
        .map((l) => TextEditingController(text: l.bestText))
        .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Convert Handwriting to Text'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recognized by ${res.engineName}. Review or edit before replacing the selected handwriting:',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  for (int i = 0; i < res.lines.length; i++) ...[
                    TextField(
                      key: ValueKey('preview_line_field_$i'),
                      controller: lineControllers[i],
                      decoration: InputDecoration(
                        labelText: res.lines.length == 1
                            ? 'Recognized Text'
                            : 'Line ${i + 1}',
                      ),
                    ),
                    if (res.lines[i].candidates.length > 1) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final cand in res.lines[i].candidates)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(cand),
                              onPressed: () =>
                                  setLocal(() => lineControllers[i].text = cand),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('confirm_convert_to_text_btn'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Replace with Text'),
            ),
          ],
        ),
      ),
    );

    final editedTexts = lineControllers.map((c) => c.text.trim()).toList();
    for (final c in lineControllers) {
      c.dispose();
    }

    if (confirmed != true || !mounted) return;

    final defaultFont = BundledConversionFonts.sanitize(
      (widget.settingsController?.settings ?? widget.settings)
          .defaultConversionFont,
    );
    final newTextBoxes = <TextBoxItem>[];
    final recognizedBuffers = <String>[];
    final convertedStrokeIds = strokes.map((s) => s.id).toSet();

    for (int i = 0; i < res.lines.length; i++) {
      final text = editedTexts[i];
      if (text.isEmpty) continue;
      final line = res.lines[i];
      final tb = TextBoxItem(
        id: _uuid.v4(),
        text: text,
        x: line.placement.origin.dx
            .clamp(0.0, math.max(0.0, page.width - 24.0))
            .toDouble(),
        y: line.placement.origin.dy
            .clamp(4.0, math.max(4.0, page.height - 28.0))
            .toDouble(),
        fontSize: line.placement.fontSize,
        fontFamily: defaultFont,
        color: _penColor.toARGB32(),
        alternates: line.candidates,
        isLineAligned: line.placement.isSnappedToLine,
        lineIndex: line.placement.lineIndex,
      );
      newTextBoxes.add(tb);
      recognizedBuffers.add(text);
    }

    if (newTextBoxes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Empty text — original handwriting was preserved.'),
        ),
      );
      return;
    }

    _canvasKey.currentState?.applyTextBoxConversionWithUndo(
      removeStrokeIds: convertedStrokeIds,
      addedTextBoxes: newTextBoxes,
    );

    final mergedIndex =
        '${page.recognizedText}\n${recognizedBuffers.join('\n')}'.trim();
    final updated = page.copyWith(
      recognizedText: mergedIndex,
      strokes:
          page.strokes.where((s) => !convertedStrokeIds.contains(s.id)).toList(),
      textBoxes: [...page.textBoxes, ...newTextBoxes],
    );
    setState(() {
      _pages[_currentPageIndex] = updated;
      if (res.lines.last.candidates.length > 1) {
        _quickFixElementId = newTextBoxes.last.id;
        _quickFixCandidates = res.lines.last.candidates;
      } else {
        _quickFixElementId = null;
        _quickFixCandidates = const [];
      }
    });
    _scheduleAutosave(updated);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Converted ${newTextBoxes.length} line(s) to editable text.'),
      ),
    );
  }

  Future<void> _handleZoomWindowStrokesToText(List<StrokeModel> batch) async {
    final page = _currentPage;
    if (page == null || batch.isEmpty) return;

    final res = await HandwritingRecognitionService.recognizeLinesWithAlignment(
      strokes: batch,
      paperType: page.paperType,
      pageWidth: page.width,
      pageHeight: page.height,
      coordinateSpace: page.coordinateSpace,
    );
    if (!mounted) return;
    if (!res.success || res.lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${res.engineName}: ${res.statusMessage}')),
      );
      return;
    }

    final cursor = _zoomTextCursor ??= ZoomTextCursorController(
      paperType: page.paperType,
      pageWidth: page.width,
      pageHeight: page.height,
      initialX: _zoomLensRect.left,
      initialY: _zoomLensRect.top + 48,
    );

    final phrase = res.lines.map((l) => l.bestText).join(' ').trim();
    if (phrase.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No text recognized from zoom window strokes.')),
      );
      return;
    }
    final candidates = res.lines.first.candidates;
    final placed = cursor.placeWord(phrase);
    final defaultFont = BundledConversionFonts.sanitize(
      (widget.settingsController?.settings ?? widget.settings)
          .defaultConversionFont,
    );

    final tbId = _uuid.v4();
    final tb = TextBoxItem(
      id: tbId,
      text: placed.text,
      x: placed.origin.dx,
      y: placed.origin.dy,
      fontSize: placed.fontSize,
      fontFamily: defaultFont,
      color: _penColor.toARGB32(),
      alternates: candidates,
      isLineAligned: cursor.isLined,
    );

    _canvasKey.currentState?.applyTextBoxConversionWithUndo(
      removeStrokeIds: const {},
      addedTextBoxes: [tb],
    );

    final mergedIndex = '${page.recognizedText} ${placed.text}'.trim();
    final updated = page.copyWith(
      recognizedText: mergedIndex,
      textBoxes: [...page.textBoxes, tb],
    );
    setState(() {
      _pages[_currentPageIndex] = updated;
      if (candidates.length > 1) {
        _quickFixElementId = tbId;
        _quickFixCandidates = candidates;
      }
    });
    _scheduleAutosave(updated);
  }

  void _applyQuickFixCandidate(String replacement) {
    final page = _currentPage;
    final targetId = _quickFixElementId;
    if (page == null || targetId == null) return;
    final nextTextBoxes = page.textBoxes
        .map((t) => t.id == targetId ? t.copyWith(text: replacement) : t)
        .toList();
    final nextElements = page.elements
        .map((e) => e.id == targetId ? e.copyWith(text: replacement) : e)
        .toList();
    final updated = page.copyWith(
      textBoxes: nextTextBoxes,
      elements: nextElements,
    );
    setState(() {
      _pages[_currentPageIndex] = updated;
      _quickFixElementId = null;
      _quickFixCandidates = const [];
    });
    _scheduleAutosave(updated);
  }

  Future<void> _openTextBoxEditor(TextBoxItem tb) async {
    final page = _currentPage;
    if (page == null) return;
    final textCtrl = TextEditingController(text: tb.text);
    double fontSize = tb.fontSize;
    String fontFamily = tb.fontFamily;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Edit Converted Text'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tb.alternates.length > 1) ...[
                  const Text(
                    'Alternatives (tap to swap)',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final cand in tb.alternates)
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(cand),
                          onPressed: () => setLocal(() => textCtrl.text = cand),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                DropdownButtonFormField<String>(
                  value: BundledConversionFonts.all
                          .any((f) => f.family == fontFamily)
                      ? fontFamily
                      : BundledConversionFonts.inter,
                  decoration: const InputDecoration(labelText: 'Font'),
                  items: BundledConversionFonts.all
                      .map((f) => DropdownMenuItem(
                            value: f.family,
                            child: Text(
                              f.label,
                              style: TextStyle(fontFamily: f.family),
                            ),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setLocal(() => fontFamily = v);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('Font size: ${fontSize.round()}pt'),
                    Expanded(
                      child: Slider(
                        value: fontSize.clamp(12.0, 36.0).toDouble(),
                        min: 12,
                        max: 36,
                        onChanged: (v) => setLocal(() => fontSize = v),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: textCtrl,
                  maxLines: 3,
                  style: TextStyle(fontFamily: fontFamily),
                  autofocus: !_softKeyboardSuppressed,
                  keyboardType: _softKeyboardSuppressed
                      ? TextInputType.none
                      : TextInputType.multiline,
                ),
                if (_softKeyboardSuppressed) ...[
                  const SizedBox(height: 8),
                  ActionChip(
                    avatar: const Icon(Icons.keyboard_outlined, size: 16),
                    label: const Text(
                      'Soft keyboard is suppressed — Tap to allow',
                      style: TextStyle(fontSize: 12),
                    ),
                    onPressed: () async {
                      await _toggleSoftKeyboardSuppression();
                      setLocal(() {});
                    },
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: const Text('Delete', style: TextStyle(color: Colors.red)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (action == 'delete') {
      final updated = page.copyWith(
        textBoxes: page.textBoxes.where((t) => t.id != tb.id).toList(),
      );
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    } else if (action == 'save') {
      final updated = page.copyWith(
        textBoxes: page.textBoxes
            .map((t) => t.id == tb.id
                ? t.copyWith(
                    text: textCtrl.text.trim(),
                    fontSize: fontSize,
                    fontFamily: fontFamily,
                  )
                : t)
            .toList(),
      );
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    }
  }

  void _handleShapeSnapped(StrokeModel originalInk, VectorShapeModel snapped) {
    _undoSnapTimer?.cancel();
    setState(() {
      _lastSnappedOriginalInk = originalInk;
      _lastSnappedShapeId = snapped.id;
    });
    _undoSnapTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) {
        setState(() {
          _lastSnappedOriginalInk = null;
          _lastSnappedShapeId = null;
        });
      }
    });
  }

  Future<void> _handleHandwritingToMath(List<StrokeModel> strokes) async {
    final res = await HandwritingRecognitionService.recognizeMathToLatex(strokes);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${res.engineName}: ${res.statusMessage}')),
    );
    await _openEquationEditor(initialLatex: res.latex ?? '');
  }

  Future<void> _exportAnnotatedPdf() async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Generating annotated PDF...')),
    );
    try {
      final outFile = await PdfDocumentService.saveExportedPdf(
        notebook: _notebook,
        pages: _pages,
      );
      if (!mounted) return;
      await Share.shareXFiles(
        [XFile(outFile.path)],
        text: '${_notebook.title} — Exported from Notes by Utsav',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF export failed: $e')),
        );
      }
    }
  }

  Future<void> _openAiSheet() async {
    final page = _currentPage;
    if (page == null) return;
    final pageText = [
      page.recognizedText,
      ...page.elements.map((e) => e.latex ?? e.text),
    ].where((s) => s.trim().isNotEmpty).join('\n\n');

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        String output = AiAssistantService.privacyAndCostNotice;
        bool running = false;
        return StatefulBuilder(
          builder: (ctx, setLocal) => Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Optional AI Study & Research Assistant',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final task in AiTaskType.values)
                      ActionChip(
                        label: Text(task.label),
                        onPressed: running
                            ? null
                            : () async {
                                setLocal(() {
                                  running = true;
                                  output = 'Running ${task.label}...';
                                });
                                final res = await AiAssistantService.runTask(
                                  settings: widget.settings,
                                  task: task,
                                  userContent: pageText,
                                );
                                setLocal(() {
                                  running = false;
                                  output = res.output;
                                });
                              },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  constraints: const BoxConstraints(maxHeight: 240),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SingleChildScrollView(child: SelectableText(output)),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openPaperSettingsDialog() async {
    final page = _currentPage;
    if (page == null) return;
    var paperType = page.paperType;
    var paperColor = page.paperColorValue;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Page Background & Paper'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<PaperType>(
                value: paperType,
                decoration: const InputDecoration(labelText: 'Paper Style'),
                items: PaperType.values
                    .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                    .toList(),
                onChanged: (v) => setLocal(() => paperType = v ?? paperType),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final c in const [
                    0xFFFCFBF7,
                    0xFFFFFFFF,
                    0xFFFFF8E7,
                    0xFFF1F7F2,
                    0xFFF0F5FA,
                    0xFFFDF2F4,
                    0xFF171B26,
                  ])
                    GestureDetector(
                      onTap: () => setLocal(() => paperColor = c),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: paperColor == c ? Colors.indigo : Colors.grey,
                            width: paperColor == c ? 2.5 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Apply')),
          ],
        ),
      ),
    );
    if (ok == true) {
      final updated =
          page.copyWith(paperType: paperType, paperColorValue: paperColor);
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    }
  }

  Future<void> _openVersionHistoryDialog() async {
    final versions = await widget.library.db
        .getNotebookVersions(_notebook.id, widget.library.ownerUid);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Notebook Version History'),
        content: SizedBox(
          width: 420,
          height: 280,
          child: versions.isEmpty
              ? const Center(
                  child: Text(
                      'No manual snapshots yet. Tap "Save Snapshot" below.'),
                )
              : ListView.builder(
                  itemCount: versions.length,
                  itemBuilder: (_, i) {
                    final v = versions[i];
                    return ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: Text('v${v.version} — ${v.reason}'),
                      subtitle: Text(
                          v.createdAt.toLocal().toString().substring(0, 16)),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await widget.library.snapshotNotebookVersion(_notebook,
                  reason: 'Manual Checkpoint');
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save Snapshot Now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = _currentPage;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canvasBackdrop =
        isDark ? const Color(0xFF0E111B) : const Color(0xFFE7EAF2);

    return Scaffold(
      backgroundColor: canvasBackdrop,
      appBar: _focusMode
          ? null
          : AppBar(
              titleSpacing: 0,
              backgroundColor: scheme.surfaceContainerLowest,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_notebook.title, style: const TextStyle(fontSize: 15.5)),
                  Text(
                    'Page ${_currentPageIndex + 1}/${_pages.length}  •  ${widget.driveSyncController != null ? widget.driveSyncController!.badgeState.label : _saveIndicator}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              actions: [
                // Quick Zoom Preset Selector (100%..300%) + Lock Zoom Toggle
                if (_scrollMode == PageScrollDirection.singleZoomable)
                  ValueListenableBuilder<ZoomTransformState>(
                    valueListenable: _zoomController,
                    builder: (_, z, __) {
                      final locked = _zoomController.isZoomLocked;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PopupMenuButton<double>(
                            key: const ValueKey('zoom_preset_menu_btn'),
                            tooltip:
                                'Quick Zoom Presets (100%, 150%, 175%, 200%, 225%, 250%, 300%)',
                            onSelected: (value) {
                              if (value < 0) {
                                _resetZoomToFit();
                              } else {
                                _applyZoomPreset(value);
                              }
                            },
                            itemBuilder: (_) => [
                              for (final preset in ZoomViewportController.zoomPresets)
                                CheckedPopupMenuItem<double>(
                                  value: preset,
                                  checked: (z.scale - preset).abs() < 0.02,
                                  child: Text(
                                    '${(preset * 100).round()}%',
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                ),
                              const PopupMenuDivider(),
                              const PopupMenuItem<double>(
                                value: -1,
                                child: Row(
                                  children: [
                                    Icon(Icons.fit_screen_rounded, size: 18),
                                    SizedBox(width: 8),
                                    Text('Fit Page'),
                                  ],
                                ),
                              ),
                            ],
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(
                                  locked
                                      ? Icons.lock_rounded
                                      : Icons.fit_screen_rounded,
                                  size: 14,
                                  color: locked ? const Color(0xFFB5761A) : null,
                                ),
                                backgroundColor: locked
                                    ? const Color(0xFFE2A44D).withValues(alpha: 0.22)
                                    : null,
                                side: locked
                                    ? const BorderSide(color: Color(0xFFE2A44D))
                                    : null,
                                label: Text(
                                  '${(z.scale * 100).round()}%',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: locked ? const Color(0xFFB5761A) : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('zoom_lock_toggle_btn'),
                            tooltip: locked
                                ? 'Zoom Locked at ${(_zoomController.lockedScale * 100).round()}% — Tap to unlock'
                                : 'Lock Zoom (allows panning, blocks pinch rescale)',
                            icon: Icon(
                              locked
                                  ? Icons.lock_rounded
                                  : Icons.lock_open_rounded,
                              size: 20,
                              color: locked ? const Color(0xFFB5761A) : null,
                            ),
                            onPressed: _toggleZoomLock,
                          ),
                        ],
                      );
                    },
                  ),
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
                  tooltip: 'GoodNotes Zoom Writing Window',
                  icon: Icon(
                    Icons.crop_free_rounded,
                    color: _zoomWindowOpen ? scheme.primary : null,
                  ),
                  onPressed: () => setState(() {
                    _zoomWindowOpen = !_zoomWindowOpen;
                    if (_zoomWindowOpen) {
                      _scrollMode = PageScrollDirection.singleZoomable;
                    }
                  }),
                ),
                PopupMenuButton<PageScrollDirection>(
                  tooltip: 'Page Layout & Scroll Mode',
                  icon: Icon(
                    _scrollMode == PageScrollDirection.continuousVertical
                        ? Icons.view_agenda_outlined
                        : _scrollMode == PageScrollDirection.horizontalSwipe
                            ? Icons.view_carousel_outlined
                            : Icons.zoom_out_map_rounded,
                  ),
                  onSelected: (mode) => setState(() {
                    _scrollMode = mode;
                    if (mode != PageScrollDirection.singleZoomable) {
                      _zoomWindowOpen = false;
                    }
                  }),
                  itemBuilder: (_) => PageScrollDirection.values
                      .map((m) => CheckedPopupMenuItem(
                            value: m,
                            checked: _scrollMode == m,
                            child: Text(m.label),
                          ))
                      .toList(),
                ),
                IconButton(
                  key: const ValueKey('toolbar_collapse_toggle_btn'),
                  tooltip: _toolbarVisible
                      ? 'Collapse to Minimal Toolbar'
                      : 'Expand Full Writing Toolbar',
                  icon: Icon(_toolbarVisible
                      ? Icons.unfold_less_rounded
                      : Icons.unfold_more_rounded),
                  onPressed: _toggleToolbarCollapsed,
                ),
                IconButton(
                  tooltip: 'Page Thumbnails',
                  icon: Icon(
                    Icons.view_sidebar_outlined,
                    color: _showThumbnails ? scheme.primary : null,
                  ),
                  onPressed: () =>
                      setState(() => _showThumbnails = !_showThumbnails),
                ),
                IconButton(
                  tooltip: 'Focus Mode (Full-Screen)',
                  icon: const Icon(Icons.fullscreen_rounded),
                  onPressed: () => setState(() => _focusMode = true),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'bookmark' && page != null) {
                      final next = page.copyWith(isBookmarked: !page.isBookmarked);
                      setState(() => _pages[_currentPageIndex] = next);
                      _scheduleAutosave(next);
                    }
                    if (v == 'audio') setState(() => _showAudioPanel = !_showAudioPanel);
                    if (v == 'template') await _openQuickTemplateSwitcher();
                    if (v == 'paper') await _openPaperSettingsDialog();
                    if (v == 'rotate' && page != null) {
                      final next = page.copyWith(
                        rotationDegrees: (page.rotationDegrees + 90) % 360,
                      );
                      setState(() => _pages[_currentPageIndex] = next);
                      _scheduleAutosave(next);
                    }
                    if (v == 'ocr' && page != null) {
                      await _handleHandwritingToText(page.strokes);
                    }
                    if (v == 'equation') await _openEquationEditor();
                    if (v == 'checklist') await _insertChecklist();
                    if (v == 'link') await _insertInternalLink();
                    if (v == 'versions') await _openVersionHistoryDialog();
                    if (v == 'ai') await _openAiSheet();
                    if (v == 'export_pdf') await _exportAnnotatedPdf();
                    if (v == 'pointer_debug') {
                      setState(() => _showPointerDebug = !_showPointerDebug);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'bookmark',
                      child: Text(page?.isBookmarked == true
                          ? 'Remove Page Bookmark'
                          : 'Bookmark This Page'),
                    ),
                    const PopupMenuItem(value: 'template', child: Text('Switch Page Template')),
                    const PopupMenuItem(value: 'paper', child: Text('Paper Pattern & Color')),
                    const PopupMenuItem(value: 'audio', child: Text('Audio Notes Panel')),
                    const PopupMenuItem(value: 'rotate', child: Text('Rotate Page View 90°')),
                    const PopupMenuItem(value: 'equation', child: Text('Insert Math / LaTeX Equation')),
                    const PopupMenuItem(value: 'checklist', child: Text('Insert Interactive Checklist')),
                    const PopupMenuItem(value: 'link', child: Text('Insert Internal Notebook Link')),
                    const PopupMenuItem(value: 'ocr', child: Text('Convert Page to Text (Offline ML Kit)')),
                    const PopupMenuItem(value: 'ai', child: Text('Optional AI Assistant')),
                    const PopupMenuItem(value: 'versions', child: Text('Version History & Snapshots')),
                    const PopupMenuItem(value: 'export_pdf', child: Text('Export Annotated PDF')),
                    PopupMenuItem(
                      value: 'pointer_debug',
                      child: Text(_showPointerDebug
                          ? 'Hide Pointer Debug HUD'
                          : 'Show Pointer Debug HUD'),
                    ),
                  ],
                ),
              ],
            ),
      body: _loading || page == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (!_focusMode && widget.library.openNotebookTabIds.length > 1)
                  _buildOpenTabsBar(scheme),
                // Animated GoodNotes-inspired Top Writing Toolbar (Collapsible to Minimal Floating Bar)
                AnimatedCrossFade(
                  duration: const Duration(milliseconds: 180),
                  crossFadeState: (!_focusMode && _toolbarVisible)
                      ? CrossFadeState.showFirst
                      : CrossFadeState.showSecond,
                  firstChild: _buildGoodNotesTopToolbar(scheme),
                  secondChild: _focusMode
                      ? const SizedBox.shrink()
                      : _buildMinimalFloatingToolbar(scheme),
                ),
                Expanded(
                  child: Row(
                    children: [
                      if (_showThumbnails && !_focusMode)
                        _buildThumbnailsSidebar(scheme),
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(
                              child: Stack(
                                children: [
                                  _buildPageSurface(page),
                                  // Optional On-Screen Pointer Debug Readout (for Tab S10 FE S Pen verification)
                                  if (_showPointerDebug)
                                    Positioned(
                                      top: 12,
                                      left: 12,
                                      child: IgnorePointer(
                                        child: Material(
                                          key: const ValueKey('pointer_debug_hud'),
                                          elevation: 4,
                                          borderRadius: BorderRadius.circular(10),
                                          color: const Color(0xFF0E1324)
                                              .withValues(alpha: 0.88),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 10, vertical: 6),
                                            child: Text(
                                              '$_lastPointerDebugText  |  S Pen Only: ${_stylusOnly ? "ON" : "OFF"}',
                                              style: const TextStyle(
                                                color: Color(0xFF8EF5C8),
                                                fontSize: 11.5,
                                                fontFamily: 'monospace',
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  // Subtle S Pen double-press tool-switch feedback pill
                                  if (_stylusBannerText != null)
                                    Positioned(
                                      top: 14,
                                      left: 0,
                                      right: 0,
                                      child: Center(
                                        child: Material(
                                          elevation: 4,
                                          borderRadius: BorderRadius.circular(20),
                                          color: const Color(0xFF151A30)
                                              .withValues(alpha: 0.9),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 14, vertical: 7),
                                            child: Text(
                                              _stylusBannerText!,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  // Focus mode quick pill
                                  if (_focusMode)
                                    Positioned(
                                      right: 16,
                                      top: 16,
                                      child: SafeArea(
                                        child: FilledButton.tonalIcon(
                                          icon: const Icon(
                                              Icons.fullscreen_exit_rounded),
                                          label: const Text('Exit Focus'),
                                          onPressed: () =>
                                              setState(() => _focusMode = false),
                                        ),
                                      ),
                                    ),
                                  // Quick-Fix alternate candidates bar after handwriting-to-text
                                  if (_quickFixElementId != null &&
                                      _quickFixCandidates.length > 1)
                                    Positioned(
                                      bottom: 18,
                                      left: 16,
                                      child: Material(
                                        elevation: 6,
                                        borderRadius: BorderRadius.circular(16),
                                        color: scheme.surface,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Text(
                                                'Alternatives:',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              for (final cand in _quickFixCandidates)
                                                Padding(
                                                  padding: const EdgeInsets.only(right: 4),
                                                  child: ActionChip(
                                                    visualDensity: VisualDensity.compact,
                                                    label: Text(cand),
                                                    onPressed: () =>
                                                        _applyQuickFixCandidate(cand),
                                                  ),
                                                ),
                                              IconButton(
                                                visualDensity: VisualDensity.compact,
                                                icon: const Icon(Icons.close, size: 16),
                                                onPressed: () => setState(() {
                                                  _quickFixElementId = null;
                                                  _quickFixCandidates = const [];
                                                }),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  // Brief "Undo shape" toast after Draw & Hold snaps a stroke
                                  if (_lastSnappedShapeId != null &&
                                      _lastSnappedOriginalInk != null)
                                    Positioned(
                                      bottom: 18,
                                      left: 0,
                                      right: 0,
                                      child: Center(
                                        child: Material(
                                          elevation: 6,
                                          borderRadius: BorderRadius.circular(20),
                                          color: const Color(0xFF151A30),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 14, vertical: 6),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Text(
                                                  'Snapped to editable shape',
                                                  style: TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                TextButton(
                                                  onPressed: () {
                                                    final sid = _lastSnappedShapeId!;
                                                    final ink = _lastSnappedOriginalInk!;
                                                    _canvasKey.currentState
                                                        ?.revertSnappedShapeToInk(sid, ink);
                                                    setState(() {
                                                      _lastSnappedShapeId = null;
                                                      _lastSnappedOriginalInk = null;
                                                    });
                                                  },
                                                  child: const Text(
                                                    'Undo shape',
                                                    style: TextStyle(
                                                      color: Color(0xFFE2A44D),
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  // Compact floating page navigation pill
                                  if (!_zoomWindowOpen)
                                    Positioned(
                                      right: 16,
                                      bottom: 16,
                                      child: _buildFloatingPagePill(scheme),
                                    ),
                                ],
                              ),
                            ),
                            // GoodNotes-style Docked Zoom Writing Window (real-time synced!)
                            if (_zoomWindowOpen)
                              ZoomWritingWindow(
                                page: page,
                                regionRect: _zoomLensRect,
                                activeTool: _activeTool,
                                penType: _penType,
                                penColor: _penColor,
                                penThickness: _penThickness,
                                penOpacity: _penOpacity,
                                pressureResponse: _pressureResponse,
                                smoothing: _smoothing,
                                palmRejectionStylusOnly: _stylusOnly,
                                accentColor: widget.settings.accent.color,
                                magnification: _zoomWritingMagnification,
                                autoAdvanceEnabled: _zoomWritingAutoAdvance,
                                textModeEnabled: _zoomWritingTextMode,
                                sharedLiveStrokeNotifier:
                                    _sharedLiveStrokeNotifier,
                                onRegionChanged: (next) {
                                  setState(() => _zoomLensRect = next);
                                  _zoomTextCursor?.jumpTo(
                                    Offset(next.left, next.top + next.height * 0.55),
                                  );
                                },
                                onTextModeChanged: (enabled) {
                                  setState(() => _zoomWritingTextMode = enabled);
                                  final sc = widget.settingsController;
                                  if (sc != null) {
                                    sc.update(sc.settings
                                        .copyWith(zoomWritingTextMode: enabled));
                                  }
                                },
                                onConvertZoomStrokesToText:
                                    _handleZoomWindowStrokesToText,
                                onInsertSpace: () => _zoomTextCursor?.insertSpace(),
                                onInsertNewLine: () => _zoomTextCursor?.newLine(),
                                onMagnificationChanged: (mag) {
                                  setState(() => _zoomWritingMagnification = mag);
                                  final sc = widget.settingsController;
                                  if (sc != null) {
                                    sc.update(sc.settings
                                        .copyWith(zoomWritingMagnification: mag));
                                  }
                                },
                                onAutoAdvanceChanged: (enabled) {
                                  setState(
                                      () => _zoomWritingAutoAdvance = enabled);
                                  final sc = widget.settingsController;
                                  if (sc != null) {
                                    sc.update(sc.settings.copyWith(
                                        zoomWritingAutoAdvance: enabled));
                                  }
                                },
                                onStrokeCommitted: (stroke) {
                                  _canvasKey.currentState
                                      ?.commitExternalStroke(stroke);
                                },
                                onStrokesErased: (nextStrokes) {
                                  _canvasKey.currentState
                                      ?.replaceStrokesExternally(nextStrokes);
                                },
                                onClose: () =>
                                    setState(() => _zoomWindowOpen = false),
                              ),
                          ],
                        ),
                      ),
                      if (_showAudioPanel && !_focusMode)
                        _buildAudioPanel(scheme, page),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildPageSurface(PageModel activePage) {
    if (_scrollMode == PageScrollDirection.continuousVertical) {
      // Virtualized ListView.builder handles 100s of pages with minimal RAM!
      return ListView.builder(
        controller: _verticalScrollCtrl,
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        itemCount: _pages.length,
        itemBuilder: (ctx, i) {
          final pg = _pages[i];
          if (pg.pdfPageIndex != null && !_pdfPageCache.containsKey(pg.pdfPageIndex)) {
            _ensurePdfPageCached(pg);
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: _buildPageCard(pg, i, bindActiveCanvasKey: i == _currentPageIndex),
              ),
            ),
          );
        },
      );
    }

    if (_scrollMode == PageScrollDirection.horizontalSwipe) {
      return PageView.builder(
        controller: _horizontalPageCtrl,
        itemCount: _pages.length,
        onPageChanged: (idx) async {
          setState(() => _currentPageIndex = idx);
          await _loadCurrentPageResources();
        },
        itemBuilder: (ctx, i) {
          final pg = _pages[i];
          return LayoutBuilder(
            builder: (context, constraints) => ZoomablePageViewport(
              controller: _zoomController,
              contentSize: _displaySize(pg),
              singleFingerPanEnabled: _stylusOnly || _activeTool == CanvasTool.pan,
              doubleTapZoomEnabled: false,
              onPointerDebug: _handlePointerDebug,
              onMultitouchGestureStart: () {
                setState(() => _isMultitouchNavigating = true);
                _canvasKey.currentState?.cancelActiveTouchStroke();
              },
              onMultitouchGestureEnd: () =>
                  setState(() => _isMultitouchNavigating = false),
              child: _buildPageCard(pg, i, bindActiveCanvasKey: i == _currentPageIndex),
            ),
          );
        },
      );
    }

    // Primary GoodNotes Zoomable Canvas (25%–500% focal pinch-to-zoom + S Pen writing!)
    return LayoutBuilder(
      builder: (context, constraints) {
        _lastViewportSize = constraints.biggest;
        return ZoomablePageViewport(
          controller: _zoomController,
          contentSize: _displaySize(activePage),
          singleFingerPanEnabled: _stylusOnly || _activeTool == CanvasTool.pan,
          doubleTapZoomEnabled: false,
          onPointerDebug: _handlePointerDebug,
          onMultitouchGestureStart: () {
            setState(() => _isMultitouchNavigating = true);
            _canvasKey.currentState?.cancelActiveTouchStroke();
          },
          onMultitouchGestureEnd: () =>
              setState(() => _isMultitouchNavigating = false),
          child: _buildPageCard(
            activePage,
            _currentPageIndex,
            bindActiveCanvasKey: true,
          ),
        );
      },
    );
  }

  Widget _buildPageCard(
    PageModel pg,
    int index, {
    required bool bindActiveCanvasKey,
  }) {
    return RotatedBox(
      quarterTurns: pg.rotationDegrees ~/ 90,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: HandwritingCanvasWidget(
          key: bindActiveCanvasKey ? _canvasKey : ValueKey('page_${pg.id}'),
          width: pg.width,
          height: pg.height,
          paperType: pg.paperType,
          paperColor: Color(pg.paperColorValue),
          templateId: pg.templateId,
          accentColor: widget.settings.accent.color,
          strokes: pg.strokes,
          elements: pg.elements,
          shapes: pg.shapes,
          textBoxes: pg.textBoxes,
          activeTool: _activeTool,
          penType: _penType,
          penColor: _penColor,
          penThickness: _penThickness,
          penOpacity: _penOpacity,
          pressureResponse: _pressureResponse,
          smoothing: _smoothing,
          palmRejectionStylusOnly:
              (widget.settingsController?.settings ?? widget.settings)
                  .palmRejectionStylusOnly,
          autoShapeHoldEnabled: widget.settings.autoShapeHoldEnabled,
          selectedShapeType: _shapeType,
          lineStyle: _lineStyle,
          shapeFillColor: _shapeFillColor,
          showRuler: _showRuler && index == _currentPageIndex && !_isReadOnlyMode,
          snapToGrid: _snapToGrid,
          readOnly: _isReadOnlyMode,
          autoTextMode: _autoTextMode && !_isReadOnlyMode,
          coordinateSpace: pg.coordinateSpace,
          isMultitouchNavigating: _isMultitouchNavigating,
          zoomLensRect:
              (_zoomWindowOpen && index == _currentPageIndex) ? _zoomLensRect : null,
          onZoomLensChanged: (rect) => setState(() => _zoomLensRect = rect),
          sharedLiveStrokeNotifier:
              index == _currentPageIndex ? _sharedLiveStrokeNotifier : null,
          backgroundWidget: pg.pdfPageIndex != null &&
                  _pdfPageCache[pg.pdfPageIndex!] != null
              ? Image.memory(
                  _pdfPageCache[pg.pdfPageIndex!]!,
                  fit: BoxFit.contain,
                )
              : null,
          onEditElement: _openElementEditor,
          onEditTextBox: _openTextBoxEditor,
          onAutoTextWordReady: _handleAutoTextWord,
          onConvertSelectionToText: _handleHandwritingToText,
          onConvertSelectionToMath: _handleHandwritingToMath,
          onOpenInternalLink: (nbId, pgIdx) {
            final match = widget.library.notebooks.where((n) => n.id == nbId);
            if (match.isNotEmpty) {
              widget.onSwitchNotebook(match.first, pageIndex: pgIdx);
            }
          },
          onChanged: (strokes, elements) {
            _currentPageIndex = index;
            final latest = index < _pages.length ? _pages[index] : pg;
            _scheduleAutosave(
              latest.copyWith(strokes: strokes, elements: elements),
              pageIndex: index,
            );
          },
          onShapesChanged: (shapes) {
            _currentPageIndex = index;
            final latest = index < _pages.length ? _pages[index] : pg;
            _scheduleAutosave(
              latest.copyWith(shapes: shapes),
              pageIndex: index,
            );
          },
          onTextBoxesChanged: (textBoxes) {
            _currentPageIndex = index;
            final latest = index < _pages.length ? _pages[index] : pg;
            _scheduleAutosave(
              latest.copyWith(textBoxes: textBoxes),
              pageIndex: index,
            );
          },
          onShapeSnapped: _handleShapeSnapped,
        ),
      ),
    );
  }

  Widget _buildFloatingPagePill(ColorScheme scheme) {
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(24),
      color: scheme.surfaceContainerLowest.withValues(alpha: 0.96),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded, size: 20),
              visualDensity: VisualDensity.compact,
              onPressed: _currentPageIndex > 0
                  ? () => _goToPage(_currentPageIndex - 1)
                  : null,
            ),
            Text(
              '${_currentPageIndex + 1} / ${_pages.length}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded, size: 20),
              visualDensity: VisualDensity.compact,
              onPressed: _currentPageIndex < _pages.length - 1
                  ? () => _goToPage(_currentPageIndex + 1)
                  : null,
            ),
            IconButton(
              tooltip: 'Add Blank Page After',
              icon: const Icon(Icons.note_add_outlined, size: 19),
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                await widget.library.addPageToNotebook(
                  _notebook,
                  insertAtIndex: _currentPageIndex + 1,
                  paperType: _notebook.isPdfDocument
                      ? PaperType.ruled
                      : _notebook.defaultPaperType,
                );
                _currentPageIndex++;
                await _loadPages();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGoodNotesTopToolbar(ColorScheme scheme) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            // Core GoodNotes Primary Writing Tools
            _toolPill(
              icon: Icons.draw_rounded,
              tooltip: 'Pen (${_penType.label})',
              selected: _activeTool == CanvasTool.pen &&
                  _penType != PenType.pencil &&
                  _penType != PenType.highlighter,
              onTap: () {
                if (_activeTool == CanvasTool.pen &&
                    _penType != PenType.pencil &&
                    _penType != PenType.highlighter) {
                  _showPenConfigPopover();
                } else {
                  _selectPenType(PenType.fountain);
                }
              },
            ),
            _toolPill(
              icon: Icons.create_outlined,
              tooltip: 'Pencil',
              selected: _activeTool == CanvasTool.pen && _penType == PenType.pencil,
              onTap: () => _selectPenType(PenType.pencil),
            ),
            _toolPill(
              icon: Icons.highlight_rounded,
              tooltip: 'Highlighter',
              selected:
                  _activeTool == CanvasTool.pen && _penType == PenType.highlighter,
              onTap: () => _selectPenType(PenType.highlighter),
            ),
            _toolPill(
              icon: Icons.auto_fix_off_rounded,
              tooltip: _activeTool == CanvasTool.partialEraser
                  ? 'Partial Eraser (tap again for Stroke Eraser)'
                  : 'Eraser (tap again for Partial Eraser)',
              selected: _activeTool == CanvasTool.strokeEraser ||
                  _activeTool == CanvasTool.partialEraser,
              onTap: () => setState(() {
                _activeTool = _activeTool == CanvasTool.strokeEraser
                    ? CanvasTool.partialEraser
                    : CanvasTool.strokeEraser;
              }),
            ),
            _toolPill(
              icon: Icons.swap_horiz_rounded,
              tooltip: 'Quick Toggle Pen ↔ Eraser (S Pen Double-Press Fallback)',
              selected: false,
              onTap: () => _handlePenEraserShortcut(fromHardwareButton: false),
            ),
            // Read-Only / View Mode Lock (browse notes & PDFs without accidental marks)
            Tooltip(
              message: _isReadOnlyMode
                  ? 'Read-Only View Mode ON — Tap to resume writing'
                  : 'Read-Only View Mode — Lock canvas to browse without accidental marks',
              child: InkWell(
                key: const ValueKey('read_only_mode_toggle_btn'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() {
                  _isReadOnlyMode = !_isReadOnlyMode;
                  if (_isReadOnlyMode) {
                    _zoomWindowOpen = false;
                    _canvasKey.currentState?.clearSelection();
                  }
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  decoration: BoxDecoration(
                    color: _isReadOnlyMode
                        ? Colors.amber.withValues(alpha: 0.22)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _isReadOnlyMode
                          ? Colors.amber.shade700
                          : scheme.outline.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isReadOnlyMode
                            ? Icons.edit_off_rounded
                            : Icons.menu_book_outlined,
                        size: 18,
                        color: _isReadOnlyMode
                            ? Colors.amber.shade800
                            : scheme.onSurface,
                      ),
                      if (_isReadOnlyMode) ...[
                        const SizedBox(width: 4),
                        Text(
                          'Read-Only',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.amber.shade800,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            // Quick Light / Dark Theme Toggle (persisted across restarts)
            if (widget.settingsController != null)
              IconButton(
                key: const ValueKey('editor_theme_toggle_btn'),
                tooltip: Theme.of(context).brightness == Brightness.dark
                    ? 'Switch to Pure White Light Mode'
                    : 'Switch to Deep Charcoal Dark Mode',
                icon: Icon(
                  Theme.of(context).brightness == Brightness.dark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  size: 20,
                ),
                onPressed: () {
                  final sc = widget.settingsController!;
                  final isDark = Theme.of(context).brightness == Brightness.dark;
                  sc.update(sc.settings.copyWith(
                    themeMode: isDark ? ThemeMode.light : ThemeMode.dark,
                  ));
                },
              ),
            // One-Tap One-Finger Toggle: "Pan Only" (S Pen draws) vs. "Allow Drawing"
            Tooltip(
              message: _stylusOnly
                  ? 'Pan Only (Default) — 1 finger pans page, S Pen draws/erases. Tap to allow finger drawing.'
                  : 'Finger Draw — Both S Pen and 1 finger draw. Tap to switch to Pan Only.',
              child: InkWell(
                key: const ValueKey('stylus_only_toggle_btn'),
                borderRadius: BorderRadius.circular(10),
                onTap: _toggleFingerMode,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  decoration: BoxDecoration(
                    color: _stylusOnly
                        ? const Color(0xFF2E7D6B).withValues(alpha: 0.18)
                        : scheme.secondaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _stylusOnly
                          ? const Color(0xFF2E7D6B)
                          : scheme.outline.withValues(alpha: 0.45),
                      width: 1.3,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _stylusOnly
                            ? Icons.pan_tool_alt_outlined
                            : Icons.touch_app_outlined,
                        size: 19,
                        color: _stylusOnly
                            ? const Color(0xFF2E7D6B)
                            : scheme.onSurface,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _stylusOnly ? 'Pan Only' : 'Finger Draw',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _stylusOnly
                              ? const Color(0xFF2E7D6B)
                              : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // One-Tap Soft Keyboard Toggle (S Pen / Detachable Keyboard Lock)
            Tooltip(
              message: _softKeyboardSuppressed
                  ? 'Soft Keyboard Suppressed (S Pen Lock) — Tap to allow on-screen keyboard'
                  : 'Soft Keyboard Allowed — Tap to suppress on-screen keyboard',
              child: InkWell(
                key: const ValueKey('soft_keyboard_toggle_btn'),
                borderRadius: BorderRadius.circular(10),
                onTap: _toggleSoftKeyboardSuppression,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  padding: EdgeInsets.symmetric(
                    horizontal: _softKeyboardSuppressed ? 10 : 8,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: _softKeyboardSuppressed
                        ? const Color(0xFFE2A44D).withValues(alpha: 0.22)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _softKeyboardSuppressed
                          ? const Color(0xFFE2A44D)
                          : Colors.transparent,
                      width: 1.3,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _softKeyboardSuppressed
                            ? Icons.keyboard_hide_rounded
                            : Icons.keyboard_outlined,
                        size: 20,
                        color: _softKeyboardSuppressed
                            ? const Color(0xFFB5761A)
                            : scheme.onSurface,
                      ),
                      if (_softKeyboardSuppressed) ...[
                        const SizedBox(width: 4),
                        const Text(
                          'KB Off',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB5761A),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            _toolPill(
              icon: Icons.gesture_rounded,
              tooltip: 'Lasso Selector',
              selected: _activeTool == CanvasTool.lasso,
              onTap: () => setState(() => _activeTool = CanvasTool.lasso),
            ),
            // One-Tap Screen-Region Select-to-Text Toggle
            // Live Auto-Text Toggle (pause 650ms after writing a word -> in-place aligned font text)
            Tooltip(
              message: _autoTextMode
                  ? 'Auto-Text ON — Pause 650ms after writing a word to convert in-place. Tap to return to normal ink.'
                  : 'Auto-Text OFF — Tap to enable live handwriting-to-text conversion while writing.',
              child: InkWell(
                key: const ValueKey('auto_text_toggle_btn'),
                borderRadius: BorderRadius.circular(10),
                onTap: _toggleAutoTextMode,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  decoration: BoxDecoration(
                    color: _autoTextMode
                        ? scheme.primaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _autoTextMode
                          ? scheme.primary
                          : scheme.outline.withValues(alpha: 0.35),
                      width: 1.3,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.text_fields_rounded,
                        size: 19,
                        color: _autoTextMode
                            ? scheme.primary
                            : scheme.onSurface,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Auto-Text',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _autoTextMode
                              ? scheme.primary
                              : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            PopupMenuButton<ShapeType>(
              tooltip: 'Geometric Shapes',
              onSelected: (s) => setState(() {
                _activeTool = CanvasTool.shape;
                _shapeType = s;
              }),
              itemBuilder: (_) => const [
                PopupMenuItem(value: ShapeType.line, child: Text('Straight Line')),
                PopupMenuItem(value: ShapeType.arrow, child: Text('Arrow')),
                PopupMenuItem(value: ShapeType.rectangle, child: Text('Rectangle')),
                PopupMenuItem(value: ShapeType.circle, child: Text('Circle / Ellipse')),
                PopupMenuItem(value: ShapeType.triangle, child: Text('Triangle')),
              ],
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _activeTool == CanvasTool.shape
                      ? scheme.primaryContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.category_outlined,
                  size: 20,
                  color: _activeTool == CanvasTool.shape
                      ? scheme.primary
                      : scheme.onSurface,
                ),
              ),
            ),
            _toolPill(
              icon: Icons.text_fields_rounded,
              tooltip: 'Text Box',
              selected: _activeTool == CanvasTool.textBox,
              onTap: () => setState(() => _activeTool = CanvasTool.textBox),
            ),
            _toolPill(
              icon: Icons.image_outlined,
              tooltip: 'Insert Image',
              selected: false,
              onTap: _addImageToPage,
            ),
            _toolPill(
              icon: Icons.straighten_rounded,
              tooltip: 'Ruler',
              selected: _showRuler,
              onTap: () => setState(() => _showRuler = !_showRuler),
            ),
            _toolPill(
              icon: Icons.pan_tool_outlined,
              tooltip: 'Read / Pan Mode (S Pen still writes)',
              selected: _activeTool == CanvasTool.pan,
              onTap: () => setState(() {
                _activeTool = _activeTool == CanvasTool.pan
                    ? CanvasTool.pen
                    : CanvasTool.pan;
              }),
            ),
            const SizedBox(width: 8),
            Container(width: 1, height: 24, color: Theme.of(context).dividerColor),
            const SizedBox(width: 8),

            // 3 Instant Thickness Dots (GoodNotes style!)
            for (final w in _quickThicknesses)
              GestureDetector(
                onTap: () => setState(() {
                  _activeTool = CanvasTool.pen;
                  _penThickness = w;
                }),
                child: Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (_penThickness - w).abs() < 0.4
                        ? scheme.primaryContainer
                        : Colors.transparent,
                  ),
                  child: Center(
                    child: Container(
                      width: (w * 2.4).clamp(4.0, 14.0),
                      height: (w * 2.4).clamp(4.0, 14.0),
                      decoration: BoxDecoration(
                        color: _penColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 6),

            // Quick Color Swatches
            for (final c in _quickColors)
              GestureDetector(
                onTap: () => setState(() {
                  _activeTool = CanvasTool.pen;
                  _penColor = c;
                }),
                child: Container(
                  width: 24,
                  height: 24,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _penColor.toARGB32() == c.toARGB32()
                          ? scheme.primary
                          : Colors.white,
                      width: _penColor.toARGB32() == c.toARGB32() ? 2.8 : 1.2,
                    ),
                  ),
                ),
              ),
            IconButton(
              tooltip: 'All 8 Pens, Custom Colors, Pressure & Smoothing',
              icon: const Icon(Icons.tune_rounded, size: 20),
              visualDensity: VisualDensity.compact,
              onPressed: _showPenConfigPopover,
            ),
            const SizedBox(width: 6),
            Container(width: 1, height: 24, color: Theme.of(context).dividerColor),
            const SizedBox(width: 6),

            // 3-Slot Favorites Pen Tray (Tap to activate, Long-press to save current pen)
            for (int slotIdx = 0;
                slotIdx < _liveSettings.effectiveFavoritePens.length;
                slotIdx++)
              Builder(builder: (context) {
                final preset = _liveSettings.effectiveFavoritePens[slotIdx];
                final isSelected = _activeTool == CanvasTool.pen &&
                    _penType == preset.penType &&
                    _penColor.toARGB32() == preset.colorValue &&
                    (_penThickness - preset.thickness).abs() < 0.4;
                return Tooltip(
                  message:
                      '${preset.name} (${preset.thickness.toStringAsFixed(1)}px) — Tap to use, Long-press to save current pen',
                  child: GestureDetector(
                    key: ValueKey('fav_pen_slot_$slotIdx'),
                    onTap: () => _applyPreset(preset),
                    onLongPress: () => _saveCurrentPenToFavoriteSlot(slotIdx),
                    child: Container(
                      width: 28,
                      height: 28,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: preset.color.withValues(alpha: 0.92),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? scheme.primary : Colors.white70,
                          width: isSelected ? 2.6 : 1.6,
                        ),
                      ),
                      child: Icon(
                        preset.penType.icon,
                        size: 13.5,
                        color: preset.color.computeLuminance() > 0.65
                            ? Colors.black87
                            : Colors.white,
                      ),
                    ),
                  ),
                );
              }),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'Quick Template Switcher',
              icon: const Icon(Icons.dashboard_customize_outlined, size: 20),
              visualDensity: VisualDensity.compact,
              onPressed: _openQuickTemplateSwitcher,
            ),
          ],
        ),
      ),
    );
  }

  /// Minimal floating toolbar shown when the main toolbar is collapsed,
  /// maximizing tablet canvas space while keeping expand, undo/redo, active
  /// pen/eraser indicator, and zoom lock one tap away.
  Widget _buildMinimalFloatingToolbar(ColorScheme scheme) {
    final isEraser = _activeTool == CanvasTool.strokeEraser ||
        _activeTool == CanvasTool.partialEraser;
    return Container(
      key: const ValueKey('minimal_floating_toolbar'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.max,
        children: [
          IconButton(
            tooltip: 'Expand Full Toolbar',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.unfold_more_rounded, size: 20),
            onPressed: _toggleToolbarCollapsed,
          ),
          IconButton(
            tooltip: 'Undo',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.undo_rounded, size: 19),
            onPressed: () => _canvasKey.currentState?.undo(),
          ),
          IconButton(
            tooltip: 'Redo',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.redo_rounded, size: 19),
            onPressed: () => _canvasKey.currentState?.redo(),
          ),
          const SizedBox(width: 6),
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: Icon(
              isEraser ? Icons.auto_fix_off_rounded : _penType.icon,
              size: 16,
              color: isEraser ? scheme.primary : _penColor,
            ),
            label: Text(
              isEraser ? 'Eraser' : '${_penType.label} (${_penThickness.toStringAsFixed(1)})',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            onPressed: () => _handlePenEraserShortcut(fromHardwareButton: false),
          ),
          const SizedBox(width: 6),
          ValueListenableBuilder<ZoomTransformState>(
            valueListenable: _zoomController,
            builder: (_, z, __) {
              final locked = _zoomController.isZoomLocked;
              return IconButton(
                tooltip: locked
                    ? 'Zoom Locked (${(z.scale * 100).round()}%) — Tap to unlock'
                    : 'Lock Zoom',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                  size: 19,
                  color: locked ? const Color(0xFFB5761A) : null,
                ),
                onPressed: _toggleZoomLock,
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _toolPill({
    required IconData icon,
    required String tooltip,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            size: 20,
            color: selected ? scheme.primary : scheme.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _buildOpenTabsBar(ColorScheme scheme) {
    return Container(
      height: 38,
      color: scheme.surfaceContainer,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final id in widget.library.openNotebookTabIds)
            Builder(builder: (context) {
              final match = widget.library.notebooks.where((n) => n.id == id);
              if (match.isEmpty) return const SizedBox.shrink();
              final nb = match.first;
              final active = nb.id == _notebook.id;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: InputChip(
                  selected: active,
                  label: Text(nb.title, style: const TextStyle(fontSize: 12)),
                  onPressed: () {
                    if (!active) widget.onSwitchNotebook(nb);
                  },
                  onDeleted: () {
                    widget.library.closeTab(id);
                    setState(() {});
                  },
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _showPenConfigPopover() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${_penType.label} Studio',
                    style:
                        const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in PenType.values)
                      ChoiceChip(
                        avatar: Icon(p.icon, size: 15),
                        label: Text(p.label, style: const TextStyle(fontSize: 12)),
                        selected: _penType == p,
                        onSelected: (_) {
                          _selectPenType(p);
                          setLocal(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final c in const [
                      Color(0xFF141721),
                      Color(0xFF1A2347),
                      Color(0xFF4E68F5),
                      Color(0xFF2E7D6B),
                      Color(0xFFC83E4D),
                      Color(0xFFE2A44D),
                      Color(0xFF7B4DA8),
                      Color(0xFFF7D154),
                    ])
                      GestureDetector(
                        onTap: () {
                          setState(() => _penColor = c);
                          setLocal(() {});
                        },
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _penColor == c ? Colors.indigo : Colors.grey,
                              width: _penColor == c ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _sliderRow('Thickness (${_penThickness.toStringAsFixed(1)}px)',
                    _penThickness, 0.8, 28.0, (v) {
                  setState(() => _penThickness = v);
                  setLocal(() {});
                }),
                _sliderRow('Opacity (${(_penOpacity * 100).round()}%)',
                    _penOpacity, 0.15, 1.0, (v) {
                  setState(() => _penOpacity = v);
                  setLocal(() {});
                }),
                _sliderRow('S Pen Pressure Response', _pressureResponse, 0.0, 1.0,
                    (v) {
                  setState(() => _pressureResponse = v);
                  setLocal(() {});
                }),
                _sliderRow('Stroke Smoothing', _smoothing, 0.0, 1.0, (v) {
                  setState(() => _smoothing = v);
                  setLocal(() {});
                }),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final style in StrokeLineStyle.values)
                      ChoiceChip(
                        label: Text(style.label),
                        selected: _lineStyle == style,
                        onSelected: (_) {
                          setState(() => _lineStyle = style);
                          setLocal(() {});
                        },
                      ),
                    FilterChip(
                      label: const Text('Shape Fill'),
                      selected: _shapeFillColor != null,
                      onSelected: (v) {
                        setState(() => _shapeFillColor =
                            v ? _penColor.withValues(alpha: 0.18) : null);
                        setLocal(() {});
                      },
                    ),
                    FilterChip(
                      label: const Text('Grid Snap'),
                      selected: _snapToGrid,
                      onSelected: (v) {
                        setState(() => _snapToGrid = v);
                        setLocal(() {});
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sliderRow(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(width: 190, child: Text(label, style: const TextStyle(fontSize: 13))),
        Expanded(
            child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                onChanged: onChanged)),
      ],
    );
  }

  Widget _buildThumbnailsSidebar(ColorScheme scheme) {
    return Container(
      width: 210,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(right: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Pages', style: TextStyle(fontWeight: FontWeight.w700)),
                IconButton(
                  tooltip: 'Add Page',
                  icon: const Icon(Icons.add_rounded, size: 18),
                  onPressed: () async {
                    await widget.library.addPageToNotebook(_notebook);
                    await _loadPages();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              itemCount: _pages.length,
              onReorder: (oldIndex, newIndex) async {
                await widget.library.reorderPages(_notebook, oldIndex, newIndex);
                await _loadPages();
              },
              itemBuilder: (ctx, i) {
                final pg = _pages[i];
                final active = i == _currentPageIndex;
                return ListTile(
                  key: ValueKey(pg.id),
                  selected: active,
                  dense: true,
                  leading: Container(
                    width: 34,
                    height: 44,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: active ? scheme.primary : Colors.grey.shade400,
                        width: active ? 2 : 1,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: CustomPaint(
                      painter: PaperBackgroundPainter(
                        paperType: pg.paperType,
                        paperColor: Color(pg.paperColorValue),
                        templateId: pg.templateId,
                      ),
                    ),
                  ),
                  title: Text('Page ${i + 1}'),
                  subtitle: Text(
                    '${pg.strokes.length} stroke${pg.strokes.length == 1 ? "" : "s"}${pg.isBookmarked ? " • ★" : ""}',
                    style: const TextStyle(fontSize: 10.5),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Duplicate Page',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 15),
                        onPressed: () async {
                          await widget.library.duplicatePage(_notebook, pg);
                          await _loadPages();
                        },
                      ),
                      if (_pages.length > 1)
                        IconButton(
                          tooltip: 'Delete Page',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 15,
                            color: Colors.redAccent,
                          ),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Delete Page?'),
                                content: Text(
                                  'Delete Page ${i + 1} from "${_notebook.title}"?',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('Cancel'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Delete'),
                                  ),
                                ],
                              ),
                            );
                            if (confirm == true) {
                              await widget.library.deletePage(_notebook, pg);
                              await _loadPages();
                            }
                          },
                        ),
                    ],
                  ),
                  onTap: () => _goToPage(i),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAudioPanel(ColorScheme scheme, PageModel page) {
    final audio = widget.audioController;
    return AnimatedBuilder(
      animation: audio,
      builder: (context, _) => Container(
        width: 270,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          border: Border(left: BorderSide(color: Theme.of(context).dividerColor)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Audio Notes',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 10),
            if (!audio.isRecording)
              FilledButton.icon(
                icon: const Icon(Icons.mic_rounded),
                label: const Text('Start Recording'),
                onPressed: () async {
                  final started = await audio.startRecording(
                    notebookId: _notebook.id,
                    pageId: page.id,
                  );
                  if (!started && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                            'Microphone permission is required to record audio notes.'),
                      ),
                    );
                  }
                },
              )
            else ...[
              Text(
                'Recording: ${audio.recordDuration.inMinutes.toString().padLeft(2, '0')}:${(audio.recordDuration.inSeconds % 60).toString().padLeft(2, '0')}',
                style: const TextStyle(
                    color: Colors.red, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: audio.pauseOrResumeRecording,
                      child: Text(audio.isPaused ? 'Resume' : 'Pause'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        await audio.stopAndSaveRecording(
                          notebookId: _notebook.id,
                          pageId: page.id,
                          ownerUid: widget.library.ownerUid,
                        );
                        await _loadCurrentPageResources();
                        setState(() {});
                      },
                      child: const Text('Stop'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextButton.icon(
                icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                label: const Text('Add Note Timestamp Marker'),
                onPressed: () => audio.addTimestampMarker('Note Point'),
              ),
            ],
            const Divider(height: 24),
            Expanded(
              child: _pageAudio.isEmpty
                  ? const Center(
                      child: Text('No audio attached to this page yet.'))
                  : ListView.builder(
                      itemCount: _pageAudio.length,
                      itemBuilder: (_, i) {
                        final rec = _pageAudio[i];
                        final playing =
                            audio.playingRecordingId == rec.id && audio.isPlaying;
                        return Card(
                          child: ListTile(
                            dense: true,
                            leading: IconButton(
                              icon: Icon(
                                  playing ? Icons.pause_circle : Icons.play_circle),
                              onPressed: () => audio.playRecording(rec),
                            ),
                            title: Text(rec.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${rec.markers.length} markers'),
                            trailing: IconButton(
                              icon: const Icon(Icons.share_outlined, size: 18),
                              onPressed: () => audio.exportRecording(rec),
                            ),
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
