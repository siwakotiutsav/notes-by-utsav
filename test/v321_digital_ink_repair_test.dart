import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/handwriting/auto_text_buffer.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';
import 'package:notes_by_utsav/features/pdf/pdf_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Deterministic mocked recognition backend for unit testing the full
/// Flutter recognition pipeline without requiring an Android ML Kit runtime.
/// NOTE: Mocked tests verify pipeline wiring, ordering, error handling, and
/// persistence — real S Pen accuracy must be verified on Android hardware.
class _MockRecognitionBackend implements HandwritingRecognitionBackend {
  _MockRecognitionBackend({
    this.modelDownloaded = true,
    this.downloadSucceeds = true,
    this.digitalInkResult = const ['Hello world'],
    this.ocrFallbackResult = const ['Fallback text'],
    this.throwOnDigitalInk = false,
    this.throwOnOcr = false,
  });

  bool modelDownloaded;
  bool downloadSucceeds;
  List<String> digitalInkResult;
  List<String> ocrFallbackResult;
  bool throwOnDigitalInk;
  bool throwOnOcr;

  int modelCheckCalls = 0;
  int digitalInkCalls = 0;
  int ocrFallbackCalls = 0;
  NormalizedRecognitionInk? lastReceivedInk;

  @override
  Future<bool> isModelDownloaded(String languageCode) async {
    modelCheckCalls++;
    return modelDownloaded;
  }

  @override
  Future<({bool success, String? errorMessage})> downloadModel(
    String languageCode,
  ) async {
    if (!downloadSucceeds) {
      return (success: false, errorMessage: 'Simulated offline network error');
    }
    modelDownloaded = true;
    return (success: true, errorMessage: null);
  }

  @override
  Future<({bool success, String? errorMessage})> deleteModel(
    String languageCode,
  ) async {
    modelDownloaded = false;
    return (success: true, errorMessage: null);
  }

  @override
  Future<List<String>> recognizeDigitalInk({
    required NormalizedRecognitionInk normalizedInk,
    required String languageCode,
    String preContext = '',
  }) async {
    digitalInkCalls++;
    lastReceivedInk = normalizedInk;
    if (throwOnDigitalInk) {
      throw StateError('Simulated Digital Ink native exception');
    }
    return digitalInkResult;
  }

  @override
  Future<List<String>> recognizeBundledLatinOcr({
    required List<StrokeModel> strokes,
  }) async {
    ocrFallbackCalls++;
    if (throwOnOcr) {
      throw StateError('Simulated OCR exception');
    }
    return ocrFallbackResult;
  }
}

StrokeModel _makeStroke(String id, double x1, double y1, double x2, double y2) {
  return StrokeModel(
    id: id,
    penType: PenType.fountain,
    colorValue: 0xFF0F172A,
    width: 2.0,
    points: [
      StrokePoint(x: x1, y: y1, timestampMs: 1000),
      StrokePoint(x: (x1 + x2) * 0.5, y: (y1 + y2) * 0.5, timestampMs: 1015),
      StrokePoint(x: x2, y: y2, timestampMs: 1030),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  tearDown(() {
    HandwritingRecognitionService.testBackendOverride = null;
    HandwritingRecognitionService.clearModelStatusCache();
    RecognitionDiagnosticsStore.clear();
  });

  group('v3.2.1 — Stroke Conversion & Coordinate Transformations (Scenarios 1–2)', () {
    test('buildNormalizedRecognitionInk translates edge/scrolled strokes without mutating stored geometry', () {
      final original = _makeStroke('edge_s1', 640, 980, 760, 1010);
      final normalized =
          HandwritingRecognitionService.buildNormalizedRecognitionInk([original]);

      expect(normalized.strokes.length, 1);
      expect(normalized.totalPoints, 3);
      // Local recognition coords start at positive padding (16.0), well inside WritingArea.
      expect(normalized.strokes.first.first.x, greaterThanOrEqualTo(16.0));
      expect(normalized.strokes.first.first.y, greaterThanOrEqualTo(16.0));
      expect(normalized.writingAreaWidth, greaterThanOrEqualTo(80.0));
      expect(normalized.writingAreaHeight, greaterThanOrEqualTo(48.0));

      // Original stored page geometry is completely untouched!
      expect(original.points.first.x, equals(640.0));
      expect(original.points.first.y, equals(980.0));
    });
  });

  group('v3.2.1 — Model Availability, Initialization Failure & Offline Caching (Scenarios 3–4, 15)', () {
    test('caches positive model availability, handles download failure, and recognizes offline', () async {
      final mock = _MockRecognitionBackend(
        modelDownloaded: false,
        downloadSucceeds: false,
      );
      HandwritingRecognitionService.testBackendOverride = mock;

      // Not downloaded -> prompts download when promptDownloadIfMissing is true.
      final promptRes =
          await HandwritingRecognitionService.recognizeLinesWithAlignment(
        strokes: [_makeStroke('s1', 50, 100, 180, 120)],
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
        promptDownloadIfMissing: true,
      );
      expect(promptRes.success, isFalse);
      expect(promptRes.modelDownloadRequired, isTrue);

      // Failed download returns clear error without crashing.
      final failDl = await HandwritingRecognitionService.downloadLanguageModel();
      expect(failDl.success, isFalse);
      expect(failDl.errorMessage, contains('Simulated offline'));

      // Retry succeeds -> caches installed status -> recognizes offline via Digital Ink.
      mock.downloadSucceeds = true;
      final okDl = await HandwritingRecognitionService.downloadLanguageModel();
      expect(okDl.success, isTrue);

      final callsBefore = mock.modelCheckCalls;
      expect(await HandwritingRecognitionService.isLanguageModelDownloaded(), isTrue);
      // Cached positive check avoids redundant platform channel calls.
      expect(mock.modelCheckCalls, equals(callsBefore));

      final offlineRes =
          await HandwritingRecognitionService.recognizeLinesWithAlignment(
        strokes: [_makeStroke('s1', 50, 100, 180, 120)],
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(offlineRes.success, isTrue);
      expect(offlineRes.lines.first.bestText, equals('Hello world'));
      expect(mock.digitalInkCalls, equals(1));
      expect(mock.ocrFallbackCalls, equals(0));
    });
  });

  group('v3.2.1 — Empty, Single-Stroke, Multi-Stroke & Math Protection (Scenarios 5–7, 10, 17)', () {
    test('handles empty handwriting, single stroke, multi-stroke lines, math notation, and failure recovery', () async {
      final mock = _MockRecognitionBackend(
        modelDownloaded: true,
        digitalInkResult: ['x1 + 5y = 0'],
      );
      HandwritingRecognitionService.testBackendOverride = mock;

      // Empty handwriting
      final emptyRes =
          await HandwritingRecognitionService.recognizeLinesWithAlignment(
        strokes: const [],
        paperType: PaperType.blank,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(emptyRes.success, isFalse);
      expect(RecognitionDiagnosticsStore.entries.first.textInsertionStatus,
          equals('skipped_empty'));

      // Single-stroke mathematical expression must NOT be silently altered by spellcheck!
      final mathRes =
          await HandwritingRecognitionService.recognizeLinesWithAlignment(
        strokes: [_makeStroke('m1', 60, 120, 220, 130)],
        paperType: PaperType.blank,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(mathRes.success, isTrue);
      expect(mathRes.lines.first.bestText, equals('x1 + 5y = 0'));

      // Multiple strokes across 2 lines -> recognized into 2 separate aligned lines
      mock.digitalInkResult = ['Line text'];
      final multiRes =
          await HandwritingRecognitionService.recognizeLinesWithAlignment(
        strokes: [
          _makeStroke('l1a', 60, 120, 120, 130),
          _makeStroke('l1b', 140, 122, 200, 132),
          _makeStroke('l2a', 60, 240, 180, 250),
        ],
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(multiRes.success, isTrue);
      expect(multiRes.lines.length, equals(2));

      // Failure recovery when both engines throw -> graceful failure + diagnostic recorded
      mock.throwOnDigitalInk = true;
      mock.throwOnOcr = true;
      final failRes =
          await HandwritingRecognitionService.recognizeLinesWithAlignment(
        strokes: [_makeStroke('f1', 60, 120, 180, 130)],
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
      );
      expect(failRes.success, isFalse);
      expect(failRes.lines, isEmpty);
      expect(RecognitionDiagnosticsStore.entries.first.success, isFalse);
    });
  });

  group('v3.2.1 — Debounce, Dedup & Stale Generation Cancellation (Scenarios 8–9)', () {
    test('cancels stale in-flight generations and skips unchanged stroke sets', () async {
      final dispatched = <(List<StrokeModel>, int)>[];
      final buffer = AutoTextWordBuffer(
        debounceDuration: const Duration(milliseconds: 50),
        onWordReady: (strokes, gen) => dispatched.add((strokes, gen)),
      );

      final s1 = _makeStroke('d1', 40, 100, 120, 110);
      buffer.onPointerDown();
      buffer.addStrokeAndStartTimer(s1);
      await Future<void>.delayed(const Duration(milliseconds: 90));

      expect(dispatched.length, 1);
      final gen1 = dispatched.first.$2;
      expect(buffer.isGenerationValid(gen1), isTrue);

      // Re-submitting identical unchanged stroke signature is deduplicated.
      buffer.addStrokeAndStartTimer(s1);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(dispatched.length, 1);

      // Invalidating (e.g. Undo / page switch) rejects stale gen1 result!
      buffer.invalidateInFlight();
      expect(buffer.isGenerationValid(gen1), isFalse);
      buffer.dispose();
    });
  });

  group('v3.2.1 — Editable Text, Resize, Undo/Redo, Save/Reload, PDF Export & Legacy Compat (Scenarios 11–14, 16, 18)', () {
    testWidgets(
      'inserts editable TextBoxItem, resizes it, Undo restores ink, Redo reapplies conversion',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        List<StrokeModel> strokes = [_makeStroke('orig_1', 80, 140, 200, 150)];
        List<TextBoxItem> textBoxes = const [];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setLocal) => HandwritingCanvasWidget(
                  key: canvasKey,
                  width: 794,
                  height: 1123,
                  paperType: PaperType.ruled,
                  paperColor: Colors.white,
                  strokes: strokes,
                  elements: const [],
                  textBoxes: textBoxes,
                  activeTool: CanvasTool.pen,
                  penType: PenType.fountain,
                  penColor: const Color(0xFF0F172A),
                  penThickness: 1.8,
                  penOpacity: 1.0,
                  pressureResponse: 0.7,
                  smoothing: 0.45,
                  palmRejectionStylusOnly: true,
                  autoShapeHoldEnabled: false,
                  selectedShapeType: ShapeType.none,
                  lineStyle: StrokeLineStyle.solid,
                  onChanged: (nextS, _) => setLocal(() => strokes = nextS),
                  onTextBoxesChanged: (nextT) =>
                      setLocal(() => textBoxes = nextT),
                ),
              ),
            ),
          ),
        );

        // Atomic conversion (Lasso / Auto-Text commit)
        canvasKey.currentState!.applyTextBoxConversionWithUndo(
          removeStrokeIds: const {'orig_1'},
          addedTextBoxes: const [
            TextBoxItem(
              id: 'tb_edit_1',
              text: 'Hello world',
              x: 80,
              y: 120,
              fontSize: 20.0,
              fontFamily: BundledConversionFonts.inter,
              isLineAligned: true,
              lineIndex: 3,
            ),
          ],
        );
        await tester.pump();
        expect(strokes, isEmpty);
        expect(textBoxes.single.text, 'Hello world');

        // Resize larger via A+ button
        await tester.tap(find.byKey(const ValueKey('textbox_larger_btn')));
        await tester.pump();
        expect(textBoxes.single.fontSize, equals(22.0));

        // Undo resize -> back to 20.0; Undo conversion -> restores orig_1 ink!
        canvasKey.currentState!.undo();
        await tester.pump();
        expect(textBoxes.single.fontSize, equals(20.0));

        canvasKey.currentState!.undo();
        await tester.pump();
        expect(strokes.map((s) => s.id).toList(), equals(['orig_1']));
        expect(textBoxes, isEmpty);

        // Redo reapplies conversion!
        canvasKey.currentState!.redo();
        await tester.pump(const Duration(milliseconds: 400));
        expect(strokes, isEmpty);
        expect(textBoxes.single.text, equals('Hello world'));
      },
    );

    test('SQLite save/reload preserves editable TextBoxItem, PDF export succeeds, and legacy notes load cleanly', () async {
      final tmpDir = await Directory.systemTemp.createTemp('nbu_v321_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final dbPath = '${tmpDir.path}/notes.db';
      final db1 = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: dbPath,
      );

      final now = DateTime.utc(2026, 12, 29, 20, 0);
      final nb = NotebookModel(
        id: 'nb_reload',
        title: 'Tab S10 FE Test',
        ownerUid: AppDatabase.localOwnerUid,
        createdAt: now,
        updatedAt: now,
      );
      final page = PageModel(
        id: 'pg_reload',
        notebookId: nb.id,
        ownerUid: AppDatabase.localOwnerUid,
        pageIndex: 0,
        paperType: PaperType.blank,
        updatedAt: now,
        textBoxes: const [
          TextBoxItem(
            id: 'tb_persisted',
            text: 'Hello world',
            x: 72,
            y: 120,
            fontSize: 20.8,
            fontFamily: BundledConversionFonts.inter,
            isLineAligned: false,
          ),
        ],
      );
      await db1.upsertNotebook(nb);
      await db1.upsertPage(page);
      await db1.close();

      // Reopen database fresh (simulating app restart)
      final db2 = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: dbPath,
      );
      addTearDown(db2.close);
      final reloaded =
          await db2.getPagesForNotebook(nb.id, AppDatabase.localOwnerUid);
      expect(reloaded.length, 1);
      expect(reloaded.first.textBoxes.single.text, equals('Hello world'));

      // Export to PDF including converted TextBoxItem
      final pdfBytes = await PdfDocumentService.exportNotebookToPdfBytes(
        notebook: nb,
        pages: reloaded,
      );
      expect(pdfBytes.length, greaterThan(500));

      // Existing legacy note JSON compatibility
      final legacy = PageModel.fromDbMap({
        'id': 'pg_legacy',
        'notebook_id': nb.id,
        'owner_uid': AppDatabase.localOwnerUid,
        'page_index': 1,
        'paper_type': 'ruled',
        'paper_color': 0xFFFFFFFF,
        'strokes_json': '[]',
        'elements_json': '[]',
        'recognized_text': '',
        'is_bookmarked': 0,
        'updated_at': now.toIso8601String(),
        'version': 1,
        'checksum': '',
      });
      expect(legacy.textBoxes, isEmpty);
      expect(legacy.lineHeight, closeTo(32.0, 0.01));
    });
  });
}
