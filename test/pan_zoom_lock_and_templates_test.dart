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

  group('v1.2.2 — Strict Wacom EMR S Pen Filtering & Two-Finger Pan/Zoom', () {
    testWidgets(
      '1-finger touch creates 0 strokes and 0 pan/zoom; 2-finger touch pans & zooms (or pans only when locked); stylus draws normally',
      (tester) async {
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
                  singleFingerPanEnabled: false,
                  autoFitOnFirstLayout: false,
                  doubleTapZoomEnabled: false,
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
        final initialScale = zoomController.scale;

        // 1. Single-finger touch down/move/up: 0 strokes AND 0 pan/zoom delta.
        final singleFinger = await tester.startGesture(
          const Offset(300, 300),
          kind: PointerDeviceKind.touch,
        );
        await singleFinger.moveBy(const Offset(-80, -60));
        await singleFinger.up();
        await tester.pump();

        expect(recordedStrokes, isEmpty);
        expect(zoomController.offset.dx, closeTo(initialOffset.dx, 0.01));
        expect(zoomController.offset.dy, closeTo(initialOffset.dy, 0.01));
        expect(zoomController.scale, closeTo(initialScale, 0.001));

        // 2. Two-finger touch when UNLOCKED: pans AND pinch-zooms, 0 strokes.
        final finger1 = await tester.startGesture(
          const Offset(300, 300),
          kind: PointerDeviceKind.touch,
          pointer: 10,
        );
        final finger2 = await tester.startGesture(
          const Offset(400, 300),
          kind: PointerDeviceKind.touch,
          pointer: 11,
        );
        // Spread fingers apart (span 100 -> 160) AND shift midpoint (-20, -15)
        await finger1.moveTo(const Offset(250, 285));
        await finger2.moveTo(const Offset(410, 285));
        await finger1.up();
        await finger2.up();
        await tester.pump();

        expect(recordedStrokes, isEmpty);
        expect(zoomController.scale, greaterThan(initialScale + 0.5));

        // 3. Two-finger touch when LOCKED: pans ONLY, scale stays frozen!
        zoomController.setZoomLocked(true, scale: 2.0);
        final lockedScaleBefore = zoomController.scale;
        final lockedOffsetBefore = zoomController.offset;

        final lf1 = await tester.startGesture(
          const Offset(300, 300),
          kind: PointerDeviceKind.touch,
          pointer: 20,
        );
        final lf2 = await tester.startGesture(
          const Offset(400, 300),
          kind: PointerDeviceKind.touch,
          pointer: 21,
        );
        // Try both pinching (span 100 -> 200) and translating midpoint (-40, -30)
        await lf1.moveTo(const Offset(210, 270));
        await lf2.moveTo(const Offset(410, 270));
        await lf1.up();
        await lf2.up();
        await tester.pump();

        expect(recordedStrokes, isEmpty);
        expect(zoomController.scale, closeTo(lockedScaleBefore, 0.001));
        expect(
          (zoomController.offset - lockedOffsetBefore).distance,
          greaterThan(20.0),
        );

        final offsetBeforeStylus = zoomController.offset;
        final scaleBeforeStylus = zoomController.scale;

        // 4. Stylus down/move/up: creates a stroke normally, 0 pan/zoom delta.
        final stylusGesture = await tester.startGesture(
          const Offset(250, 250),
          kind: PointerDeviceKind.stylus,
          pointer: 30,
        );
        await stylusGesture.moveBy(const Offset(60, 40));
        await stylusGesture.up();
        await tester.pump();

        expect(recordedStrokes.length, 1);
        expect(recordedStrokes.first.points.length, greaterThanOrEqualTo(2));
        expect(zoomController.offset.dx, closeTo(offsetBeforeStylus.dx, 0.01));
        expect(zoomController.offset.dy, closeTo(offsetBeforeStylus.dy, 0.01));
        expect(zoomController.scale, closeTo(scaleBeforeStylus, 0.001));
      },
    );
  });

  group('v1.2.2 — Lock Zoom & Quick Zoom Presets', () {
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

    test('AppSettings defaults palmRejectionStylusOnly to true and persists Lock Zoom state', () async {
      SharedPreferences.setMockInitialValues({});

      // Fresh defaults & legacy v1.2.1 settings migrate to stylus-only ON.
      const fresh = AppSettings();
      expect(fresh.palmRejectionStylusOnly, isTrue);

      final legacy = AppSettings.fromJson(const {
        'defaultPenThickness': 3.0,
        'palmRejectionStylusOnly': false,
      });
      expect(legacy.palmRejectionStylusOnly, isTrue);
      expect(legacy.isZoomLocked, isFalse);
      expect(legacy.lockedScale, 1.0);

      // Explicit v2 user toggle to false is respected across restarts.
      final s1 = SettingsController();
      await s1.load();
      await s1.update(
        s1.settings.copyWith(
          palmRejectionStylusOnly: false,
          isZoomLocked: true,
          lockedScale: 2.0,
        ),
      );

      final s2 = SettingsController();
      await s2.load();
      expect(s2.settings.palmRejectionStylusOnly, isFalse);
      expect(s2.settings.isZoomLocked, isTrue);
      expect(s2.settings.lockedScale, closeTo(2.0, 0.001));
    });

    testWidgets('NotebookEditorScreen S Pen toggle, Lock Zoom button, and preset menu update & persist state', (tester) async {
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
        tmpDir = await Directory.systemTemp.createTemp('nbu_v122_zoom_lock_');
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
      final stylusBtn = find.byKey(const ValueKey('stylus_only_toggle_btn'));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (lockBtn.evaluate().isNotEmpty &&
            presetBtn.evaluate().isNotEmpty &&
            stylusBtn.evaluate().isNotEmpty) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }

      expect(lockBtn, findsOneWidget);
      expect(presetBtn, findsOneWidget);
      expect(stylusBtn, findsOneWidget);
      expect(find.text('S Pen'), findsOneWidget);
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

  group('v1.2.2 — Built-In Template & Preset Layout Integrity', () {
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
