import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../../core/models/models.dart';
import '../ai/ai_assistant_service.dart';
import '../audio/audio_note_service.dart';
import '../handwriting/canvas_widget.dart';
import '../handwriting/paper_painter.dart';
import '../math_ocr/latex_math_view.dart';
import '../math_ocr/recognition_service.dart';
import '../pdf/pdf_service.dart';
import 'notebook_repository.dart';

/// Primary Tablet-First Notebook & PDF Annotation Editor.
///
/// Features:
/// - Multi-document tab bar & Focus/Full-screen writing mode
/// - S Pen optimized canvas with 8 pen types, favorite presets, stroke/partial eraser,
///   lasso, shapes, dashed/dotted styles, ruler, grid snap, zoom/pan
/// - PDF page rendering, rotation, text search, blank page insertion, annotated PDF export
/// - Rich text boxes, checklists, sticky notes, images, LaTeX equations, internal links
/// - Attached audio recordings with timestamp markers
/// - Page thumbnails sidebar (reorder, duplicate, copy to another notebook, delete, bookmark)
/// - Debounced incremental autosaving + Version History snapshots
class NotebookEditorScreen extends StatefulWidget {
  const NotebookEditorScreen({
    super.key,
    required this.notebook,
    required this.library,
    required this.settings,
    required this.audioController,
    this.initialPageIndex = 0,
    required this.onSwitchNotebook,
  });

  final NotebookModel notebook;
  final LibraryController library;
  final AppSettings settings;
  final AudioNoteController audioController;
  final int initialPageIndex;
  final void Function(NotebookModel target, {int pageIndex}) onSwitchNotebook;

  @override
  State<NotebookEditorScreen> createState() => _NotebookEditorScreenState();
}

class _NotebookEditorScreenState extends State<NotebookEditorScreen> {
  static const _uuid = Uuid();
  final GlobalKey<HandwritingCanvasWidgetState> _canvasKey = GlobalKey();
  final TransformationController _zoomCtrl = TransformationController();

  late NotebookModel _notebook;
  List<PageModel> _pages = [];
  int _currentPageIndex = 0;
  bool _loading = true;
  bool _focusMode = false;
  bool _showThumbnails = false;
  bool _showAudioPanel = false;
  bool _showRuler = false;
  bool _snapToGrid = false;
  bool _zoomMagnifier = false;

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

  // PDF raster cache (pdfPageIndex -> PNG bytes)
  final Map<int, Uint8List> _pdfPageCache = {};
  List<AudioRecordingModel> _pageAudio = [];
  Timer? _autosaveTimer;
  String _saveIndicator = 'Saved locally';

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
    _currentPageIndex = widget.initialPageIndex;
    widget.library.registerOpenTab(_notebook.id);
    _loadPages();
  }

  @override
  void didUpdateWidget(covariant NotebookEditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notebook.id != widget.notebook.id) {
      _notebook = widget.notebook;
      _currentPageIndex = widget.initialPageIndex;
      _pdfPageCache.clear();
      _loadPages();
    }
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _zoomCtrl.dispose();
    super.dispose();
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
    await _loadCurrentPageResources();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadCurrentPageResources() async {
    final page = _currentPage;
    if (page == null) return;
    _pageAudio = await widget.library.db
        .getAudioForPage(page.id, widget.library.ownerUid);
    if (page.pdfPageIndex != null &&
        _notebook.sourcePdfPath != null &&
        !_pdfPageCache.containsKey(page.pdfPageIndex)) {
      final png = await PdfDocumentService.renderPdfPagePng(
        _notebook.sourcePdfPath!,
        page.pdfPageIndex!,
      );
      if (png != null && mounted) {
        setState(() => _pdfPageCache[page.pdfPageIndex!] = png);
      }
    }
  }

  void _scheduleAutosave(PageModel updatedPage) {
    _pages[_currentPageIndex] = updatedPage;
    setState(() => _saveIndicator = 'Saving...');
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 350), () async {
      await widget.library.savePage(_notebook, updatedPage);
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
                      hintText: r'e.g. E = m c^2  or  \frac{-b \pm \sqrt{b^2-4ac}}{2a}',
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  const SizedBox(height: 12),
                  const Text('Scientific Symbols',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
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
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final f in ScientificSymbols.physicsFormulas)
                        ActionChip(
                          label: Text(f['name']!, style: const TextStyle(fontSize: 12)),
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
              children: [
                Row(
                  children: [
                    FilterChip(
                      label: const Text('B', style: TextStyle(fontWeight: FontWeight.bold)),
                      selected: isBold,
                      onSelected: (v) => setLocal(() => isBold = v),
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: const Text('I', style: TextStyle(fontStyle: FontStyle.italic)),
                      selected: isItalic,
                      onSelected: (v) => setLocal(() => isItalic = v),
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: const Text('U', style: TextStyle(decoration: TextDecoration.underline)),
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
                  autofocus: true,
                ),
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

  Future<void> _handleHandwritingToText(List<StrokeModel> strokes) async {
    final page = _currentPage;
    if (page == null) return;
    final res = await HandwritingRecognitionService.recognizeHandwriting(strokes);
    if (!mounted) return;
    if (res.success && res.text.isNotEmpty) {
      // Preserve original handwriting AND store searchable text + optional text box
      final el = PageElementModel(
        id: _uuid.v4(),
        type: PageElementType.textBox,
        x: 64,
        y: 64,
        width: 300,
        height: 84,
        text: res.text,
      );
      final mergedIndex =
          '${page.recognizedText}\n${res.text}'.trim();
      final updated = page.copyWith(
        recognizedText: mergedIndex,
        elements: [...page.elements, el],
      );
      setState(() => _pages[_currentPageIndex] = updated);
      _scheduleAutosave(updated);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${res.engineName}: ${res.statusMessage}')),
    );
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
                initialValue: paperType,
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
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Apply')),
          ],
        ),
      ),
    );
    if (ok == true) {
      final updated = page.copyWith(paperType: paperType, paperColorValue: paperColor);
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
                  child: Text('No manual snapshots yet. Tap "Save Snapshot" below.'),
                )
              : ListView.builder(
                  itemCount: versions.length,
                  itemBuilder: (_, i) {
                    final v = versions[i];
                    return ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: Text('v${v.version} — ${v.reason}'),
                      subtitle: Text(v.createdAt.toLocal().toString().substring(0, 16)),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await widget.library
                  .snapshotNotebookVersion(_notebook, reason: 'Manual Checkpoint');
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
    final toolbarPos = widget.settings.toolbarPosition;

    return Scaffold(
      appBar: _focusMode
          ? null
          : AppBar(
              titleSpacing: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_notebook.title, style: const TextStyle(fontSize: 16)),
                  Text(
                    'Page ${_currentPageIndex + 1} of ${_pages.length}  •  $_saveIndicator',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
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
                  tooltip: 'Toggle Bookmark',
                  icon: Icon(
                    page?.isBookmarked == true
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                  ),
                  onPressed: page == null
                      ? null
                      : () {
                          final next = page.copyWith(isBookmarked: !page.isBookmarked);
                          setState(() => _pages[_currentPageIndex] = next);
                          _scheduleAutosave(next);
                        },
                ),
                IconButton(
                  tooltip: 'Page Thumbnails',
                  icon: const Icon(Icons.view_sidebar_outlined),
                  onPressed: () => setState(() => _showThumbnails = !_showThumbnails),
                ),
                IconButton(
                  tooltip: 'Audio Notes',
                  icon: Icon(
                    widget.audioController.isRecording
                        ? Icons.mic_rounded
                        : Icons.mic_none_rounded,
                    color: widget.audioController.isRecording ? Colors.red : null,
                  ),
                  onPressed: () => setState(() => _showAudioPanel = !_showAudioPanel),
                ),
                IconButton(
                  tooltip: 'Focus Mode (Full-Screen Writing)',
                  icon: const Icon(Icons.fullscreen_rounded),
                  onPressed: () => setState(() => _focusMode = true),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'export_pdf') await _exportAnnotatedPdf();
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
                    if (v == 'image') await _addImageToPage();
                    if (v == 'versions') await _openVersionHistoryDialog();
                    if (v == 'ai') await _openAiSheet();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'paper', child: Text('Change Paper / Color')),
                    PopupMenuItem(value: 'rotate', child: Text('Rotate Page View 90°')),
                    PopupMenuItem(value: 'image', child: Text('Insert Image')),
                    PopupMenuItem(value: 'equation', child: Text('Insert Math / LaTeX Equation')),
                    PopupMenuItem(value: 'checklist', child: Text('Insert Interactive Checklist')),
                    PopupMenuItem(value: 'link', child: Text('Insert Internal Notebook Link')),
                    PopupMenuItem(value: 'ocr', child: Text('Convert Handwriting to Text')),
                    PopupMenuItem(value: 'ai', child: Text('Optional AI Assistant')),
                    PopupMenuItem(value: 'versions', child: Text('Version History & Snapshots')),
                    PopupMenuItem(value: 'export_pdf', child: Text('Export Annotated PDF')),
                  ],
                ),
              ],
            ),
      body: _loading || page == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                // Multi-document tab bar
                if (!_focusMode && widget.library.openNotebookTabIds.length > 1)
                  _buildOpenTabsBar(scheme),
                if (!_focusMode && toolbarPos == ToolbarPosition.top)
                  _buildWritingToolbar(scheme, vertical: false),
                Expanded(
                  child: Row(
                    children: [
                      if (!_focusMode && toolbarPos == ToolbarPosition.left)
                        _buildWritingToolbar(scheme, vertical: true),
                      if (_showThumbnails && !_focusMode)
                        _buildThumbnailsSidebar(scheme),
                      Expanded(
                        child: Stack(
                          children: [
                            // Zoomable / Pannable Page Surface
                            InteractiveViewer(
                              transformationController: _zoomCtrl,
                              minScale: 0.5,
                              maxScale: 5.0,
                              panEnabled: _activeTool == CanvasTool.pan || _zoomMagnifier,
                              child: Center(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.all(24),
                                  child: RotatedBox(
                                    quarterTurns: page.rotationDegrees ~/ 90,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.14),
                                            blurRadius: 18,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: HandwritingCanvasWidget(
                                        key: _canvasKey,
                                        width: page.width,
                                        height: page.height,
                                        paperType: page.paperType,
                                        paperColor: Color(page.paperColorValue),
                                        templateId: page.templateId,
                                        accentColor: widget.settings.accent.color,
                                        strokes: page.strokes,
                                        elements: page.elements,
                                        activeTool: _activeTool,
                                        penType: _penType,
                                        penColor: _penColor,
                                        penThickness: _penThickness,
                                        penOpacity: _penOpacity,
                                        pressureResponse: _pressureResponse,
                                        smoothing: _smoothing,
                                        palmRejectionStylusOnly:
                                            widget.settings.palmRejectionStylusOnly,
                                        autoShapeHoldEnabled:
                                            widget.settings.autoShapeHoldEnabled,
                                        selectedShapeType: _shapeType,
                                        lineStyle: _lineStyle,
                                        shapeFillColor: _shapeFillColor,
                                        showRuler: _showRuler,
                                        snapToGrid: _snapToGrid,
                                        backgroundWidget: page.pdfPageIndex != null &&
                                                _pdfPageCache[page.pdfPageIndex!] != null
                                            ? Image.memory(
                                                _pdfPageCache[page.pdfPageIndex!]!,
                                                fit: BoxFit.contain,
                                              )
                                            : null,
                                        onEditElement: _openElementEditor,
                                        onConvertSelectionToText: _handleHandwritingToText,
                                        onConvertSelectionToMath: _handleHandwritingToMath,
                                        onOpenInternalLink: (nbId, pgIdx) {
                                          final match = widget.library.notebooks
                                              .where((n) => n.id == nbId);
                                          if (match.isNotEmpty) {
                                            widget.onSwitchNotebook(
                                              match.first,
                                              pageIndex: pgIdx,
                                            );
                                          }
                                        },
                                        onChanged: (strokes, elements) {
                                          _scheduleAutosave(page.copyWith(
                                            strokes: strokes,
                                            elements: elements,
                                          ));
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Focus-mode exit pill
                            if (_focusMode)
                              Positioned(
                                right: 16,
                                top: 16,
                                child: FilledButton.tonalIcon(
                                  icon: const Icon(Icons.fullscreen_exit_rounded),
                                  label: const Text('Exit Focus Mode'),
                                  onPressed: () => setState(() => _focusMode = false),
                                ),
                              ),
                            // Quick page switcher pill
                            Positioned(
                              right: 16,
                              bottom: 16,
                              child: Material(
                                elevation: 4,
                                borderRadius: BorderRadius.circular(24),
                                color: scheme.surfaceContainerLowest,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.chevron_left_rounded),
                                        onPressed: _currentPageIndex > 0
                                            ? () async {
                                                setState(() => _currentPageIndex--);
                                                await _loadCurrentPageResources();
                                              }
                                            : null,
                                      ),
                                      Text(
                                        '${_currentPageIndex + 1} / ${_pages.length}',
                                        style: const TextStyle(fontWeight: FontWeight.w700),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.chevron_right_rounded),
                                        onPressed: _currentPageIndex < _pages.length - 1
                                            ? () async {
                                                setState(() => _currentPageIndex++);
                                                await _loadCurrentPageResources();
                                              }
                                            : null,
                                      ),
                                      IconButton(
                                        tooltip: 'Add Blank Page After',
                                        icon: const Icon(Icons.note_add_outlined),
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
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_showAudioPanel && !_focusMode) _buildAudioPanel(scheme, page),
                      if (!_focusMode && toolbarPos == ToolbarPosition.right)
                        _buildWritingToolbar(scheme, vertical: true),
                    ],
                  ),
                ),
                if (!_focusMode && toolbarPos == ToolbarPosition.bottom)
                  _buildWritingToolbar(scheme, vertical: false),
              ],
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

  Widget _buildWritingToolbar(ColorScheme scheme, {required bool vertical}) {
    final items = <Widget>[
      // Favorite pen quick presets
      for (final preset in widget.settings.effectiveFavoritePens)
        Tooltip(
          message: preset.name,
          child: GestureDetector(
            onTap: () => _applyPreset(preset),
            child: Container(
              width: 28,
              height: 28,
              margin: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: preset.color.withValues(alpha: 0.9),
                shape: BoxShape.circle,
                border: Border.all(
                  color: _activeTool == CanvasTool.pen &&
                          _penType == preset.penType &&
                          _penColor.toARGB32() == preset.colorValue
                      ? scheme.primary
                      : Colors.white,
                  width: 2.5,
                ),
              ),
              child: Icon(preset.penType.icon, size: 14, color: Colors.white),
            ),
          ),
        ),
      const VerticalDivider(width: 12),
      // All 8 Pen types picker
      PopupMenuButton<PenType>(
        tooltip: 'Pen Type (${_penType.label})',
        icon: Icon(_penType.icon,
            color: _activeTool == CanvasTool.pen ? scheme.primary : null),
        onSelected: (p) => setState(() {
          _activeTool = CanvasTool.pen;
          _penType = p;
          if (p == PenType.highlighter) {
            _penThickness = 18;
            _penOpacity = 0.36;
          } else if (_penThickness > 12) {
            _penThickness = 2.8;
            _penOpacity = 1.0;
          }
        }),
        itemBuilder: (_) => PenType.values
            .map((p) => PopupMenuItem(
                  value: p,
                  child: Row(
                    children: [
                      Icon(p.icon, size: 18),
                      const SizedBox(width: 8),
                      Text(p.label),
                    ],
                  ),
                ))
            .toList(),
      ),
      IconButton(
        tooltip: 'Pen Settings (Thickness / Opacity / Pressure / Smoothing)',
        icon: const Icon(Icons.tune_rounded),
        onPressed: _showPenConfigPopover,
      ),
      IconButton(
        tooltip: 'Stroke Eraser',
        icon: Icon(Icons.auto_fix_off_rounded,
            color: _activeTool == CanvasTool.strokeEraser ? scheme.primary : null),
        onPressed: () => setState(() => _activeTool = CanvasTool.strokeEraser),
      ),
      IconButton(
        tooltip: 'Partial Eraser',
        icon: Icon(Icons.cleaning_services_outlined,
            color: _activeTool == CanvasTool.partialEraser ? scheme.primary : null),
        onPressed: () => setState(() => _activeTool = CanvasTool.partialEraser),
      ),
      IconButton(
        tooltip: 'Lasso Selector',
        icon: Icon(Icons.gesture_rounded,
            color: _activeTool == CanvasTool.lasso ? scheme.primary : null),
        onPressed: () => setState(() => _activeTool = CanvasTool.lasso),
      ),
      PopupMenuButton<ShapeType>(
        tooltip: 'Geometric Shapes',
        icon: Icon(Icons.category_outlined,
            color: _activeTool == CanvasTool.shape ? scheme.primary : null),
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
      ),
      IconButton(
        tooltip: 'Text Box',
        icon: Icon(Icons.text_fields_rounded,
            color: _activeTool == CanvasTool.textBox ? scheme.primary : null),
        onPressed: () => setState(() => _activeTool = CanvasTool.textBox),
      ),
      IconButton(
        tooltip: 'Sticky Note',
        icon: Icon(Icons.sticky_note_2_outlined,
            color: _activeTool == CanvasTool.stickyNote ? scheme.primary : null),
        onPressed: () => setState(() => _activeTool = CanvasTool.stickyNote),
      ),
      IconButton(
        tooltip: 'Ruler',
        icon: Icon(Icons.straighten_rounded,
            color: _showRuler ? scheme.primary : null),
        onPressed: () => setState(() => _showRuler = !_showRuler),
      ),
      IconButton(
        tooltip: 'Grid Snap',
        icon: Icon(Icons.grid_4x4_rounded,
            color: _snapToGrid ? scheme.primary : null),
        onPressed: () => setState(() => _snapToGrid = !_snapToGrid),
      ),
      IconButton(
        tooltip: 'Pan / Handwriting Zoom',
        icon: Icon(Icons.pan_tool_outlined,
            color: _activeTool == CanvasTool.pan ? scheme.primary : null),
        onPressed: () => setState(() {
          _activeTool = _activeTool == CanvasTool.pan
              ? CanvasTool.pen
              : CanvasTool.pan;
        }),
      ),
      IconButton(
        tooltip: 'Zoom 2x Writing Loupe',
        icon: Icon(Icons.zoom_in_rounded,
            color: _zoomMagnifier ? scheme.primary : null),
        onPressed: () {
          setState(() {
            _zoomMagnifier = !_zoomMagnifier;
            _zoomCtrl.value = _zoomMagnifier
                ? Matrix4.diagonal3Values(2.0, 2.0, 1.0)
                : Matrix4.identity();
          });
        },
      ),
      IconButton(
        tooltip: 'Paste Copied Strokes',
        icon: const Icon(Icons.paste_rounded),
        onPressed: () => _canvasKey.currentState?.pasteClipboard(),
      ),
    ];

    return Container(
      color: scheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: vertical ? Axis.vertical : Axis.horizontal,
        child: vertical ? Column(children: items) : Row(children: items),
      ),
    );
  }

  Future<void> _showPenConfigPopover() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${_penType.label} Configuration',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 10),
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
              _sliderRow('S Pen Pressure Response', _pressureResponse, 0.0, 1.0, (v) {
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
                ],
              ),
            ],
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
        Expanded(child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged)),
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
                      ),
                    ),
                  ),
                  title: Text('Page ${i + 1}'),
                  subtitle: pg.isBookmarked
                      ? const Text('Bookmarked', style: TextStyle(fontSize: 10))
                      : null,
                  trailing: PopupMenuButton<String>(
                    iconSize: 16,
                    onSelected: (v) async {
                      if (v == 'dup') {
                        await widget.library.duplicatePage(_notebook, pg);
                        await _loadPages();
                      } else if (v == 'del') {
                        await widget.library.deletePage(_notebook, pg);
                        await _loadPages();
                      } else if (v == 'copy_to') {
                        final targets = widget.library.notebooks
                            .where((n) => n.id != _notebook.id)
                            .toList();
                        if (targets.isNotEmpty) {
                          await widget.library.copyPageToNotebook(pg, targets.first);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Copied page to ${targets.first.title}')),
                            );
                          }
                        }
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'dup', child: Text('Duplicate Page')),
                      PopupMenuItem(value: 'copy_to', child: Text('Copy to Next Notebook')),
                      PopupMenuItem(value: 'del', child: Text('Delete Page')),
                    ],
                  ),
                  onTap: () async {
                    setState(() => _currentPageIndex = i);
                    await _loadCurrentPageResources();
                  },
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
            const Text('Audio Notes', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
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
                        content: Text('Microphone permission is required to record audio notes.'),
                      ),
                    );
                  }
                },
              )
            else ...[
              Text(
                'Recording: ${audio.recordDuration.inMinutes.toString().padLeft(2, '0')}:${(audio.recordDuration.inSeconds % 60).toString().padLeft(2, '0')}',
                style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w700),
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
                  ? const Center(child: Text('No audio attached to this page yet.'))
                  : ListView.builder(
                      itemCount: _pageAudio.length,
                      itemBuilder: (_, i) {
                        final rec = _pageAudio[i];
                        final playing = audio.playingRecordingId == rec.id && audio.isPlaying;
                        return Card(
                          child: ListTile(
                            dense: true,
                            leading: IconButton(
                              icon: Icon(playing ? Icons.pause_circle : Icons.play_circle),
                              onPressed: () => audio.playRecording(rec),
                            ),
                            title: Text(rec.title, maxLines: 1, overflow: TextOverflow.ellipsis),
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
