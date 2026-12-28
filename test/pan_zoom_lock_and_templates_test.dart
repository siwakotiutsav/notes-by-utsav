import 'dart:io';
import 'dart:ui' show PictureRecorder, PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/core/services/saf_sync_service.dart';
import 'package:notes_by_utsav/core/services/settings_service.dart';
import 'package:notes_by_utsav/features/audio/audio_note_service.dart';
import 'package:notes_by_utsav/features/auth/auth_service.dart';
import 'package:notes_by_utsav/features/auth/welcome_screen.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/paper_painter.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_viewport.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_editor_screen.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:notes_by_utsav/features/templates/template_catalog.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeSafBridge implements SafPlatformBridge {
  SafFolderGrant? nextGrant = const SafFolderGrant(
    uri: 'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FNotesSync',
    displayName: 'NotesSync',
  );
  bool permissionGranted = true;
  bool throwRevokedOnWrite = false;
  final Map<String, String> writtenFiles = {};
  final List<String> deletedFiles = [];
  int releaseCount = 0;

  @override
  Future<SafFolderGrant?> pickSyncFolder() async => nextGrant;

  @override
  Future<bool> hasPersistedPermission(String treeUri) async => permissionGranted;

  @override
  Future<void> writeNoteFile({
    required String treeUri,
    required String fileName,
    required String content,
  }) async {
    if (throwRevokedOnWrite) {
      throw const SafPermissionException('Folder permission revoked');
    }
    writtenFiles[fileName] = content;
  }

  @override
  Future<void> deleteNoteFile({
    required String treeUri,
    required String fileName,
  }) async {
    if (throwRevokedOnWrite) {
      throw const SafPermissionException('Folder permission revoked');
    }
    writtenFiles.remove(fileName);
    deletedFiles.add(fileName);
  }

  @override
  Future<void> releaseSyncFolder(String treeUri) async {
    releaseCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('v2.0.0 — One-Finger Toggle: Pan Only vs. Finger Draw', () {
    testWidgets(
      'Pan Mode (ON): 1-finger touch pans viewport and creates 0 strokes; stylus creates strokes normally',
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
                  singleFingerPanEnabled: true,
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

        // 1-finger touch drag: MUST pan viewport and create 0 strokes.
        final singleFinger = await tester.startGesture(
          const Offset(300, 300),
          kind: PointerDeviceKind.touch,
          pointer: 1,
        );
        await singleFinger.moveBy(const Offset(-80, -60));
        await singleFinger.up();
        await tester.pump();

        expect(recordedStrokes, isEmpty);
        expect(zoomController.offset.dx, closeTo(initialOffset.dx - 80, 0.5));
        expect(zoomController.offset.dy, closeTo(initialOffset.dy - 60, 0.5));

        final offsetBeforeStylus = zoomController.offset;

        // Stylus drag: MUST create a stroke normally and NOT pan viewport.
        final stylusGesture = await tester.startGesture(
          const Offset(250, 250),
          kind: PointerDeviceKind.stylus,
          pointer: 2,
        );
        await stylusGesture.moveBy(const Offset(60, 40));
        await stylusGesture.up();
        await tester.pump();

        expect(recordedStrokes.length, 1);
        expect(recordedStrokes.first.points.length, greaterThanOrEqualTo(2));
        expect(zoomController.offset.dx, closeTo(offsetBeforeStylus.dx, 0.01));
        expect(zoomController.offset.dy, closeTo(offsetBeforeStylus.dy, 0.01));
      },
    );

    testWidgets(
      'Finger Draw Mode (OFF): 1-finger touch creates strokes normally without panning',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final zoomController = ZoomViewportController(
          initial: const ZoomTransformState(scale: 1.0, offset: Offset.zero),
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
                    palmRejectionStylusOnly: false,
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

        final fingerDraw = await tester.startGesture(
          const Offset(200, 200),
          kind: PointerDeviceKind.touch,
          pointer: 5,
        );
        await fingerDraw.moveBy(const Offset(90, 45));
        await fingerDraw.up();
        await tester.pump();

        expect(recordedStrokes.length, 1);
        expect(recordedStrokes.first.points.length, greaterThanOrEqualTo(2));
        expect(zoomController.offset, Offset.zero);
      },
    );
  });

  group('v2.0.0 — Simple Lock / Unlock Zoom Toggle (Freeze Current Scale)', () {
    testWidgets(
      'Lock Zoom at custom scale (300%) blocks 2-finger pinch rescale while allowing 2-finger & 1-finger pan',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final zoomController = ZoomViewportController(
          initial: const ZoomTransformState(scale: 3.0, offset: Offset.zero),
        );
        addTearDown(zoomController.dispose);
        zoomController.setZoomLocked(true);

        expect(zoomController.isZoomLocked, isTrue);
        expect(zoomController.lockedScale, closeTo(3.0, 0.001));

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
                  doubleTapZoomEnabled: false,
                  child: const SizedBox(width: 794, height: 1123),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // 1. Two-finger pinch + translate while locked: scale stays 3.0, offset pans.
        final f1 = await tester.startGesture(
          const Offset(300, 300),
          kind: PointerDeviceKind.touch,
          pointer: 10,
        );
        final f2 = await tester.startGesture(
          const Offset(400, 300),
          kind: PointerDeviceKind.touch,
          pointer: 11,
        );
        await f1.moveTo(const Offset(200, 260));
        await f2.moveTo(const Offset(420, 260));
        await f1.up();
        await f2.up();
        await tester.pump();

        expect(zoomController.scale, closeTo(3.0, 0.001));
        expect(zoomController.offset.dy, lessThan(-20));

        // 2. Single-finger pan while locked also works cleanly.
        final offsetBefore1F = zoomController.offset;
        final single = await tester.startGesture(
          const Offset(400, 400),
          kind: PointerDeviceKind.touch,
          pointer: 12,
        );
        await single.moveBy(const Offset(-50, -30));
        await single.up();
        await tester.pump();

        expect(zoomController.scale, closeTo(3.0, 0.001));
        expect(zoomController.offset.dx, closeTo(offsetBefore1F.dx - 50, 0.5));
        expect(zoomController.offset.dy, closeTo(offsetBefore1F.dy - 30, 0.5));

        // 3. Unlocking restores 2-finger pinch scaling immediately.
        zoomController.setZoomLocked(false);
        final uf1 = await tester.startGesture(
          const Offset(300, 300),
          kind: PointerDeviceKind.touch,
          pointer: 13,
        );
        final uf2 = await tester.startGesture(
          const Offset(400, 300),
          kind: PointerDeviceKind.touch,
          pointer: 14,
        );
        await uf1.moveTo(const Offset(325, 300));
        await uf2.moveTo(const Offset(375, 300));
        await uf1.up();
        await uf2.up();
        await tester.pump();

        expect(zoomController.scale, lessThan(2.5));
      },
    );

    test('Preset jumps (100%, 150%, 200%, 500%) and custom scale freeze persist cleanly', () async {
      SharedPreferences.setMockInitialValues({});

      final ctrl = ZoomViewportController(
        initial: const ZoomTransformState(scale: 1.85, offset: Offset.zero),
      );
      ctrl.setZoomLocked(true);
      expect(ctrl.lockedScale, closeTo(1.85, 0.001));

      for (final preset in const [1.0, 1.5, 2.0, 5.0]) {
        ctrl.setZoomPreset(
          preset,
          viewportSize: const Size(1000, 700),
          contentSize: const Size(794, 1123),
        );
        expect(ctrl.scale, closeTo(preset, 0.001));
        expect(ctrl.lockedScale, closeTo(preset, 0.001));
      }

      final s1 = SettingsController();
      await s1.load();
      await s1.update(
        s1.settings.copyWith(isZoomLocked: true, lockedScale: 1.85),
      );
      final s2 = SettingsController();
      await s2.load();
      expect(s2.settings.isZoomLocked, isTrue);
      expect(s2.settings.lockedScale, closeTo(1.85, 0.001));
    });

    testWidgets('NotebookEditorScreen shows Pan Only toggle and Lock Zoom button', (tester) async {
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
        tmpDir = await Directory.systemTemp.createTemp('nbu_v200_editor_');
        db = AppDatabase(
          factory: databaseFactoryFfiNoIsolate,
          customPath: p.join(tmpDir.path, 'editor.db'),
        );
        library = LibraryController(db: db);
        await library.setActiveOwner(AppDatabase.localOwnerUid);
        notebook = await library.createNotebook(title: 'v2.0.0 Editor Test');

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
      final fingerBtn = find.byKey(const ValueKey('stylus_only_toggle_btn'));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (lockBtn.evaluate().isNotEmpty && fingerBtn.evaluate().isNotEmpty) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }

      expect(lockBtn, findsOneWidget);
      expect(fingerBtn, findsOneWidget);
      expect(find.text('Pan Only'), findsOneWidget);

      // Toggle Pan Only -> Finger Draw
      await tester.tap(fingerBtn);
      await tester.pump();
      expect(settingsController.settings.palmRejectionStylusOnly, isFalse);
      expect(find.text('Finger Draw'), findsOneWidget);

      // Toggle Lock Zoom ON
      await tester.tap(lockBtn);
      await tester.pump();
      expect(settingsController.settings.isZoomLocked, isTrue);

      await tester.pump(const Duration(milliseconds: 1600));
    });
  });

  group('v2.0.0 — Welcome Screen & Persistent SAF Sync Folder', () {
    test('SafSyncController persists URI across restarts, mirrors create/edit/delete, and handles SafPermissionException', () async {
      SharedPreferences.setMockInitialValues({});
      final tmpDir = await Directory.systemTemp.createTemp('nbu_v200_saf_');
      final db = AppDatabase(
        factory: databaseFactoryFfiNoIsolate,
        customPath: p.join(tmpDir.path, 'saf.db'),
      );

      final settings1 = SettingsController();
      await settings1.load();
      final bridge = _FakeSafBridge();
      final saf1 = SafSyncController(
        settingsController: settings1,
        bridge: bridge,
      );

      final grant = await saf1.pickSyncFolder(SyncFolderProvider.localSynced);
      expect(grant?.displayName, 'NotesSync');
      expect(saf1.isConfigured, isTrue);

      // Simulate restart with new controllers reading SharedPreferences
      final settings2 = SettingsController();
      await settings2.load();
      final saf2 = SafSyncController(
        settingsController: settings2,
        bridge: bridge,
      );
      expect(saf2.isConfigured, isTrue);
      expect(saf2.folderName, 'NotesSync');
      expect(await saf2.verifyPersistedAccess(), isTrue);

      // Hook into LibraryController: create, savePage, and delete mirror to SAF
      final lib = LibraryController(db: db, safSync: saf2);
      await lib.setActiveOwner(AppDatabase.localOwnerUid);
      final nb = await lib.createNotebook(title: 'SAF Mirrored Physics');
      final expectedFile = SafSyncController.fileNameForNotebook(nb.id);
      expect(bridge.writtenFiles.containsKey(expectedFile), isTrue);

      // Simulate permission revoked during edit
      bridge.throwRevokedOnWrite = true;
      await lib.updateNotebook(nb.copyWith(title: 'Edited Title'));
      expect(saf2.permissionRevoked, isTrue);

      // Restore permission and delete notebook -> mirrored file deleted
      bridge.throwRevokedOnWrite = false;
      await lib.moveNotebookToTrash(nb.id);
      expect(bridge.deletedFiles, contains(expectedFile));

      // Disconnect releases grant and clears persisted URI
      await saf2.disconnectFolder();
      expect(saf2.isConfigured, isFalse);
      expect(bridge.releaseCount, 1);

      await db.close();
      await tmpDir.delete(recursive: true);
    });

    testWidgets('WelcomeScreen offers Drive/OneDrive/Local Folder, 2-step guidance, and Skip button', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController();
      await settings.load();
      final bridge = _FakeSafBridge()..nextGrant = null;
      final saf = SafSyncController(settingsController: settings, bridge: bridge);
      final auth = AuthController();
      bool skipped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: WelcomeScreen(
            auth: auth,
            safSync: saf,
            onContinueOffline: () => skipped = true,
            onSignedInWithGoogle: () {},
          ),
        ),
      );

      expect(find.byKey(const ValueKey('welcome_sync_gdrive')), findsOneWidget);
      expect(find.byKey(const ValueKey('welcome_sync_onedrive')), findsOneWidget);
      expect(find.byKey(const ValueKey('welcome_sync_local')), findsOneWidget);
      expect(find.text('Skip / Use Local Storage'), findsOneWidget);

      // Tapping Google Drive reveals the 2-step FolderSync/Autosync/Syncthing guidance
      await tester.tap(find.byKey(const ValueKey('welcome_sync_gdrive')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('welcome_cloud_saf_tip')), findsOneWidget);

      // Tapping Skip / Use Local Storage completes onboarding immediately
      await tester.tap(find.byKey(const ValueKey('welcome_continue_btn')));
      await tester.pump();
      expect(skipped, isTrue);
    });
  });

  group('v2.0.0 — Built-In Template & Preset Layout Integrity', () {
    test('All 40 built-in templates render cleanly across portrait, landscape, A5, and preview sizes', () {
      const testSizes = [
        Size(794, 1123),
        Size(1123, 794),
        Size(559, 794),
        Size(200, 160),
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
