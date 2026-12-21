import 'dart:io';
import 'dart:ui' show Color, Rect, Size;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/core/services/stylus_platform_service.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/stroke_engine.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_writing_window.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:notes_by_utsav/features/pdf/pdf_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Phase 1 — GoodNotes-Style Real-Time Zoom Writing', () {
    test('Zoom window transforms coordinates into shared document space, persists, and exports PDF', () async {
      final tmp = await Directory.systemTemp.createTemp('nbu_v111_zoom_');
      final dbPath = p.join(tmp.path, 'zoom.db');
      final db = AppDatabase(factory: databaseFactoryFfi, customPath: dbPath);
      final lib = LibraryController(db: db);
      await lib.setActiveOwner('local');

      final nb = await lib.createNotebook(title: 'Zoom Sync Verification');
      final pages = await lib.getPages(nb.id);
      final page = pages.first;

      final regionCtrl = ZoomWritingRegionController(
        pageSize: Size(page.width, page.height),
        initialRegion: const Rect.fromLTWH(60, 120, 300, 100),
      );
      const windowSize = Size(900, 300); // Exact 3.0x magnification

      // Simulate shared live stroke written in Zoom Window and observed on Original Page
      final sharedLiveStroke = ValueNotifier<StrokeModel?>(null);
      final p1 = regionCtrl.windowToPage(const Offset(150, 90), windowSize);
      final p2 = regionCtrl.windowToPage(const Offset(450, 180), windowSize);
      expect(p1.dx, closeTo(110, 0.01));
      expect(p1.dy, closeTo(150, 0.01));
      expect(p2.dx, closeTo(210, 0.01));
      expect(p2.dy, closeTo(180, 0.01));

      final stroke = StrokeModel(
        id: 'zoom_stroke_1',
        penType: PenType.fountain,
        colorValue: 0xFF4E68F5,
        width: 3.2,
        opacity: 0.92,
        points: [
          StrokePoint(x: p1.dx, y: p1.dy, pressure: 0.72),
          StrokePoint(x: p2.dx, y: p2.dy, pressure: 0.88),
        ],
      );
      sharedLiveStroke.value = stroke;
      expect(sharedLiveStroke.value!.points.first.x, closeTo(110, 0.01));

      // Save to SQLite, close DB, reopen notebook, and verify exact stroke alignment
      await lib.savePage(nb, page.copyWith(strokes: [stroke]));
      await db.close();

      final reopenedDb = AppDatabase(factory: databaseFactoryFfi, customPath: dbPath);
      final reopenedPages = await reopenedDb.getPagesForNotebook(nb.id, 'local');
      expect(reopenedPages.first.strokes.length, 1);
      expect(reopenedPages.first.strokes.first.width, 3.2);
      expect(reopenedPages.first.strokes.first.opacity, 0.92);
      expect(reopenedPages.first.strokes.first.points.last.x, closeTo(210, 0.01));

      // Verify eraser removes stroke cleanly at mapped zoom coordinates
      final erasePt = regionCtrl.windowToPage(const Offset(300, 135), windowSize);
      final remaining = reopenedPages.first.strokes
          .where((s) => !StrokeEngine.strokeIntersectsPoint(s, erasePt, 16))
          .toList();
      expect(remaining, isEmpty);

      // Export annotated page to valid PDF
      final pdfBytes = await PdfDocumentService.exportNotebookToPdfBytes(
        notebook: nb,
        pages: reopenedPages,
      );
      expect(String.fromCharCodes(pdfBytes.sublist(0, 5)), '%PDF-');

      sharedLiveStroke.dispose();
      await reopenedDb.close();
      await tmp.delete(recursive: true);
    });

    test('Adjustable magnification resizes target region around center & reset restores default', () {
      final ctrl = ZoomWritingRegionController(
        pageSize: const Size(794, 1123),
        initialRegion: const Rect.fromLTWH(100, 200, 320, 120),
      );
      final initialCenter = ctrl.region.center;

      final zoomedIn = ctrl.applyMagnification(4.0, const Size(800, 240));
      expect(zoomedIn.width, lessThan(320));
      expect(zoomedIn.center.dx, closeTo(initialCenter.dx, 1.0));

      final reset = ctrl.resetRegion(magnification: 2.5, windowSize: const Size(800, 240));
      expect(reset.left, closeTo(ctrl.leftMargin, 0.01));
    });
  });

  group('Phase 2 — Samsung S Pen Button Double-Press Integration', () {
    test('StylusDoublePressDetector filters bounce, detects clean double-press, and prevents triple-press double trigger', () {
      final detector = StylusDoublePressDetector(minIntervalMs: 65, maxIntervalMs: 420);

      // First press sets baseline
      expect(detector.registerPress(1000), isFalse);
      // Bounce 20ms later is ignored
      expect(detector.registerPress(1020), isFalse);
      // Valid second press 210ms later triggers double-press
      expect(detector.registerPress(1210), isTrue);
      // Immediate third press 150ms later starts a fresh window (no accidental second toggle!)
      expect(detector.registerPress(1360), isFalse);
      // Slow press 700ms later does not trigger
      expect(detector.registerPress(2060), isFalse);
    });

    test('StylusToolToggleController switches Pen <-> Eraser while preserving exact pen properties', () {
      final controller = StylusToolToggleController();
      const fountainPen = SavedPenState(
        penType: PenType.fountain,
        color: Color(0xFFC83E4D),
        thickness: 4.2,
        opacity: 0.88,
        pressureResponse: 0.80,
        smoothing: 0.55,
      );

      // 1. Pen -> Eraser
      final toEraser = controller.toggle(
        action: SPenDoublePressAction.togglePenEraser,
        currentTool: CanvasTool.pen,
        currentPen: fountainPen,
      );
      expect(toEraser.didSwitch, isTrue);
      expect(toEraser.nextTool, CanvasTool.strokeEraser);

      // 2. Eraser -> Previous Pen (all settings preserved!)
      final backToPen = controller.toggle(
        action: SPenDoublePressAction.togglePenEraser,
        currentTool: CanvasTool.strokeEraser,
        currentPen: const SavedPenState(
          penType: PenType.ballpoint,
          color: Color(0xFF000000),
          thickness: 1.0,
          opacity: 1.0,
          pressureResponse: 0.1,
          smoothing: 0.1,
        ),
      );
      expect(backToPen.didSwitch, isTrue);
      expect(backToPen.nextTool, CanvasTool.pen);
      expect(backToPen.restoredPen, isNotNull);
      expect(backToPen.restoredPen!.penType, PenType.fountain);
      expect(backToPen.restoredPen!.color.toARGB32(), 0xFFC83E4D);
      expect(backToPen.restoredPen!.thickness, 4.2);
      expect(backToPen.restoredPen!.opacity, 0.88);

      // 3. Disabled setting ignores double-press
      final disabled = controller.toggle(
        action: SPenDoublePressAction.disabled,
        currentTool: CanvasTool.pen,
        currentPen: fountainPen,
      );
      expect(disabled.didSwitch, isFalse);
      expect(disabled.nextTool, CanvasTool.pen);
    });

    test('Unsupported device reports honest fallback capability summary', () {
      const fallback = StylusCapabilityInfo.unsupportedFallback;
      expect(fallback.supportsStylusSideButton, isFalse);
      expect(fallback.capabilitySummary, contains('toolbar'));
    });
  });
}
