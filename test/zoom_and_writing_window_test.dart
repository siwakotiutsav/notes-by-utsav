import 'dart:io';
import 'dart:ui' show Rect, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_viewport.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_writing_window.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('ZoomViewportController supports 25% to 500% zoom with exact focal-point anchoring', () {
    final ctrl = ZoomViewportController(minScale: 0.25, maxScale: 5.0);
    const focal = Offset(320, 240);

    final contentBefore = ctrl.value.viewportToContent(focal);
    ctrl.applyPinchAndPan(scaleFactor: 2.5, focalPoint: focal);
    expect(ctrl.scale, closeTo(2.5, 0.001));
    final contentAfter = ctrl.value.viewportToContent(focal);
    expect(contentAfter.dx, closeTo(contentBefore.dx, 0.01));
    expect(contentAfter.dy, closeTo(contentBefore.dy, 0.01));

    // Clamp upper bound at 500% (5.0x)
    ctrl.applyPinchAndPan(scaleFactor: 4.0, focalPoint: focal);
    expect(ctrl.scale, 5.0);
    expect(ctrl.zoomPercent, 500);

    // Clamp lower bound at 25% (0.25x)
    ctrl.applyPinchAndPan(scaleFactor: 0.01, focalPoint: focal);
    expect(ctrl.scale, 0.25);
    expect(ctrl.zoomPercent, 25);
  });

  test('ZoomViewportController fit-to-page and double-tap toggle work cleanly', () {
    final ctrl = ZoomViewportController();
    const viewport = Size(1000, 700);
    const pageSize = Size(794, 1123);

    ctrl.fitToPage(viewport, pageSize);
    final fitScale = ctrl.scale;
    expect(fitScale, greaterThan(0.5));
    expect(fitScale, lessThan(0.8));

    // Double-tap zooms in to 2.25x
    final zoomed = ctrl.computeDoubleTapTarget(
      focalPoint: const Offset(500, 350),
      viewportSize: viewport,
      contentSize: pageSize,
    );
    expect(zoomed.scale, closeTo(2.25, 0.01));

    // Second double-tap resets smoothly back to fit-page
    ctrl.setTransform(zoomed);
    final reset = ctrl.computeDoubleTapTarget(
      focalPoint: const Offset(500, 350),
      viewportSize: viewport,
      contentSize: pageSize,
    );
    expect(reset.scale, closeTo(fitScale, 0.01));
  });

  test('ZoomWritingRegionController maps magnified stylus points & auto-advances accurately', () {
    final regionCtrl = ZoomWritingRegionController(
      pageSize: const Size(794, 1123),
      initialRegion: const Rect.fromLTWH(50, 100, 300, 100),
    );

    const windowSize = Size(900, 300); // Exact 3.0x magnification
    expect(regionCtrl.computeScale(windowSize), closeTo(3.0, 0.001));

    // Center of zoom window (450, 150) should map to center of page region (200, 150)
    final mappedCenter = regionCtrl.windowToPage(const Offset(450, 150), windowSize);
    expect(mappedCenter.dx, closeTo(200, 0.01));
    expect(mappedCenter.dy, closeTo(150, 0.01));

    // Auto-advance zone check (rightmost 22% of 300px wide box => x >= 284)
    expect(regionCtrl.isInAutoAdvanceZone(const Offset(180, 150)), isFalse);
    expect(regionCtrl.isInAutoAdvanceZone(const Offset(330, 150)), isTrue);

    // Advance right keeps overlap context on the left
    final next1 = regionCtrl.advanceHorizontally();
    expect(next1.left, greaterThan(50));
    expect(next1.top, 100);

    // Advancing past the right margin wraps cleanly to next line at leftMargin
    regionCtrl.advanceHorizontally();
    final wrapped = regionCtrl.advanceHorizontally();
    expect(wrapped.left, closeTo(regionCtrl.leftMargin, 0.01));
    expect(wrapped.top, greaterThan(100));
  });

  test('Large 150-page notebook persists and loads cleanly without errors', () async {
    final tmp = await Directory.systemTemp.createTemp('nbu_large_nb_');
    final db = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tmp.path, 'large.db'),
    );
    final lib = LibraryController(db: db);
    await lib.setActiveOwner('utsav');

    final nb = await lib.createNotebook(
      title: '150-Page Physics Textbook Notes',
      initialPageCount: 150,
    );
    final pages = await lib.getPages(nb.id);
    expect(pages.length, 150);
    expect(pages.first.pageIndex, 0);
    expect(pages.last.pageIndex, 149);

    await db.close();
    await tmp.delete(recursive: true);
  });
}
