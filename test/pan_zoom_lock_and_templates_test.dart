import 'dart:io';
import 'dart:ui' show PictureRecorder, PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/core/services/settings_service.dart';
import 'package:notes_by_utsav/features/audio/audio_note_service.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/paper_painter.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_viewport.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_editor_screen.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:notes_by_utsav/features/templates/template_catalog.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('v1.2.1 — Strict S Pen Writing + One-Finger Panning', () {
    testWidgets('Touch events do not create strokes and do pan viewport in stylus-only mode', (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final zoomController = ZoomViewportController(
        initial: const ZoomTransformState(scale: 1.5, offset: Offset.zero),
      );
      addTearDown(zoomController.dispose);

      List<StrokeModel> recordedStrokes = [];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 700,
              child: ZoomablePageViewport(
                controller: zoomController,
                contentSize: const Size(794, 1123),
                singleFingerPanEnabled: true,
                autoFitOnFirstLayout: false,
                child: HandwritingCanvasWidget(
                  width: 794,
                  height: 1123,
                  paperType: PaperType.ruled,
                  paperColor: const Color(0xFFFCFBF7),
                  strokes: recordedStrokes,
                  elements: const [],
                  activeTool: CanvasTool.pen,
                  penType: PenType.fountain,
                  penColor: const Color(0xFF1A2347),
                  penThickness: 2.8,
                  penOpacity: 1.0,
                  pressureResponse: 0.7,
                  smoothing: 0.45,
                  palmRejectionStylusOnly: true,
                  autoShapeHoldEnabled: false,
                  selectedShapeType: ShapeType.none,
                  lineStyle: StrokeLineStyle.solid,
                  onChanged: (strokes, _) => recordedStrokes = strokes,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final initialOffset = zoomController.offset;

      // 1. Single-finger touch drag: MUST pan viewport and create ZERO strokes.
      final touchGesture = await tester.startGesture(
        const Offset(300, 300),
        kind: PointerDeviceKind.touch,
      );
      await touchGesture.moveBy(const Offset(-80, -60));
      await touchGesture.up();
      await tester.pump();

      expect(recordedStrokes, isEmpty);
      expect(zoomController.offset.dx, closeTo(initialOffset.dx - 80, 0.5));
      expect(zoomController.offset.dy, closeTo(initialOffset.dy - 60, 0.5));

      final offsetAfterPan = zoomController.offset;

      // 2. Stylus drag: MUST create a stroke and MUST NOT pan viewport.
      final stylusGesture = await tester.startGesture(
        const Offset(250, 250),
        kind: PointerDeviceKind.stylus,
      );
      await stylusGesture.moveBy(const Offset(60, 40));
      await stylusGesture.up();
      await tester.pump();

      expect(recordedStrokes.length, 1);
      expect(recordedStrokes.first.points.length, greaterThanOrEqualTo(2));
      expect(zoomController.offset.dx, closeTo(offsetAfterPan.dx, 0.01));
      expect(zoomController.offset.dy, closeTo(offsetAfterPan.dy, 0.01));
    });
  });

  group('v1.2.1 — Lock Zoom & Quick Zoom Presets', () {
    test('Lock Zoom blocks pinch scale changes and double-tap while allowing pan', () {
      final ctrl = ZoomViewportController(
        initial: const ZoomTransformState(scale: 1.5, offset: Offset.zero),
      );
      ctrl.setZoomLocked(true);
      expect(ctrl.isZoomLocked, isTrue);
      expect(ctrl.lockedScale, closeTo(1.5, 0.001));

      // Pinch attempt must NOT alter scale, but panDelta MUST move offset.
      ctrl.applyPinchAndPan(
        scaleFactor: 2.2,
        focalPoint: const Offset(400, 300),
        panDelta: const Offset(-40, 25),
      );
      expect(ctrl.scale, closeTo(1.5, 0.001));
      expect(ctrl.offset.dx, closeTo(-40, 0.01));
      expect(ctrl.offset.dy, closeTo(25, 0.01));

      // Double-tap target must leave transform frozen when locked.
      final dtTarget = ctrl.computeDoubleTapTarget(
        focalPoint: const Offset(400, 300),
        viewportSize: const Size(1000, 700),
        contentSize: const Size(794, 1123),
      );
      expect(dtTarget.scale, closeTo(1.5, 0.001));

      // Unlocking restores free pinch zooming.
      ctrl.setZoomLocked(false);
      ctrl.applyPinchAndPan(
        scaleFactor: 1.5,
        focalPoint: const Offset(400, 300),
      );
      expect(ctrl.scale, closeTo(2.25, 0.001));
    });

    test('Preset jumps (100%, 150%, 200%, 500%) update scale accurately even when locked', () {
      final ctrl = ZoomViewportController(
        initial: const ZoomTransformState(scale: 1.0, offset: Offset.zero),
      );
      ctrl.setZoomLocked(true);

      for (final preset in const [1.0, 1.5, 2.0, 5.0]) {
        ctrl.setZoomPreset(
          preset,
          viewportSize: const Size(1000, 700),
          contentSize: const Size(794, 1123),
        );
        expect(ctrl.scale, closeTo(preset, 0.001));
        expect(ctrl.lockedScale, closeTo(preset, 0.001));
      }
      expect(ctrl.zoomPercent, 500);
    });

    test('AppSettings persists isZoomLocked and lockedScale with safe v1.2.0 upgrade defaults', () async {
      SharedPreferences.setMockInitialValues({});

      // Legacy JSON without v1.2.1 keys defaults safely.
      final legacy = AppSettings.fromJson(const {'defaultPenThickness': 3.0});
      expect(legacy.isZoomLocked, isFalse);
      expect(legacy.lockedScale, 1.0);

      final s1 = SettingsController();
      await s1.load();
      await s1.update(
        s1.settings.copyWith(isZoomLocked: true, lockedScale: 2.0),
      );

      final s2 = SettingsController();
      await s2.load();
      expect(s2.settings.isZoomLocked, isTrue);
      expect(s2.settings.lockedScale, closeTo(2.0, 0.001));
    });

    testWidgets('NotebookEditorScreen Lock Zoom button and preset menu update & persist state', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});

      late Directory tmpDir;
      late AppDatabase db;
      late LibraryController library;
      late NotebookModel notebook;
      late SettingsController settingsController;
      late AudioNoteController audioController;

      await tester.runAsync(() async {
        tmpDir = await Directory.systemTemp.createTemp('nbu_v121_zoom_lock_');
        db = AppDatabase(
          factory: databaseFactoryFfiNoIsolate,
          customPath: p.join(tmpDir.path, 'zoom_lock.db'),
        );
        library = LibraryController(db: db);
        await library.setActiveOwner(AppDatabase.localOwnerUid);
        notebook = await library.createNotebook(title: 'Zoom Lock Widget Test');

        settingsController = SettingsController();
        await settingsController.load();
        audioController = AudioNoteController(db: db);
      });

      addTearDown(() async {
        audioController.dispose();
        await tester.runAsync(() async {
          await db.close();
          if (tmpDir.existsSync()) {
            await tmpDir.delete(recursive: true);
          }
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          home: NotebookEditorScreen(
            notebook: notebook,
            library: library,
            settings: settingsController.settings,
            settingsController: settingsController,
            audioController: audioController,
            onSwitchNotebook: (_, {int pageIndex = 0}) {},
          ),
        ),
      );

      final lockBtn = find.byKey(const ValueKey('zoom_lock_toggle_btn'));
      final presetBtn = find.byKey(const ValueKey('zoom_preset_menu_btn'));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (lockBtn.evaluate().isNotEmpty && presetBtn.evaluate().isNotEmpty) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }

      expect(lockBtn, findsOneWidget);
      expect(presetBtn, findsOneWidget);
      expect(find.byIcon(Icons.lock_open_rounded), findsOneWidget);

      // Lock zoom
      await tester.tap(lockBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(settingsController.settings.isZoomLocked, isTrue);
      expect(find.byIcon(Icons.lock_rounded), findsWidgets);

      // Open preset menu and pick 200%
      await tester.tap(presetBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('200%'));
      await tester.pumpAndSettle();

      expect(settingsController.settings.isZoomLocked, isTrue);
      expect(settingsController.settings.lockedScale, closeTo(2.0, 0.001));
      expect(find.text('200%'), findsOneWidget);

      // Drain banner timer
      await tester.pump(const Duration(milliseconds: 1600));
    });
  });

  group('v1.2.1 — Built-In Template & Preset Layout Integrity', () {
    test('All 40 built-in templates render cleanly across portrait, landscape, A5, and preview sizes', () {
      const testSizes = [
        Size(794, 1123), // A4 portrait
        Size(1123, 794), // A4 landscape
        Size(559, 794), // A5 portrait
        Size(200, 160), // Gallery preview thumbnail
      ];

      expect(TemplateCatalog.builtInTemplates.length, 40);

      for (final template in TemplateCatalog.builtInTemplates) {
        final painter = PaperBackgroundPainter(
          paperType: template.paperType,
          paperColor: Color(template.paperColorValue),
          templateId: template.id,
          accentColor: Color(template.accentColorValue),
        );
        for (final size in testSizes) {
          final recorder = PictureRecorder();
          final canvas = Canvas(recorder, Offset.zero & size);
          expect(
            () => painter.paint(canvas, size),
            returnsNormally,
            reason: 'Template ${template.id} failed to paint at $size',
          );
          final picture = recorder.endRecording();
          picture.dispose();
        }
      }
    });
  });
}
