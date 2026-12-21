import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/core/services/settings_service.dart';
import 'package:notes_by_utsav/core/services/soft_keyboard_service.dart';
import 'package:notes_by_utsav/features/audio/audio_note_service.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_editor_screen.dart';
import 'package:notes_by_utsav/features/notebooks/notebook_repository.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RecordingSoftKeyboardBridge implements SoftKeyboardPlatformBridge {
  final List<bool> setCalls = [];
  int hideNowCalls = 0;

  @override
  Future<void> setNativeSuppressed(bool suppressed) async {
    setCalls.add(suppressed);
  }

  @override
  Future<void> hideSoftKeyboardNow() async {
    hideNowCalls += 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('v1.2.0 — Soft Keyboard Toggle (S Pen / Detachable Keyboard Lock)', () {
    test('AppSettings serializes softKeyboardSuppressed and defaults safely for v1.1.1 upgrades', () {
      const defaults = AppSettings();
      expect(defaults.softKeyboardSuppressed, isFalse);

      // Backward compatibility: older JSON without the key defaults to false.
      final legacy = AppSettings.fromJson(const {'defaultPenThickness': 3.5});
      expect(legacy.softKeyboardSuppressed, isFalse);

      // Round-trip when enabled.
      final enabled = defaults.copyWith(softKeyboardSuppressed: true);
      final restored = AppSettings.fromJson(enabled.toJson());
      expect(restored.softKeyboardSuppressed, isTrue);
    });

    test('SoftKeyboardController toggles state, invokes native bridge, and persists across restarts', () async {
      SharedPreferences.setMockInitialValues({});

      final settings1 = SettingsController();
      await settings1.load();
      final bridge1 = _RecordingSoftKeyboardBridge();
      final ctrl1 = SoftKeyboardController(
        settingsController: settings1,
        bridge: bridge1,
      );

      expect(ctrl1.isSuppressed, isFalse);

      // Startup applies persisted default (false).
      await ctrl1.applyPersistedPreference();
      expect(bridge1.setCalls, [false]);

      // enforceSuppressionIfActive is a no-op when soft keyboard is allowed.
      await ctrl1.enforceSuppressionIfActive();
      expect(bridge1.hideNowCalls, 0);

      // Toggle ON (suppress soft keyboard).
      final afterFirstToggle = await ctrl1.toggle();
      expect(afterFirstToggle, isTrue);
      expect(ctrl1.isSuppressed, isTrue);
      expect(settings1.settings.softKeyboardSuppressed, isTrue);
      expect(bridge1.setCalls, [false, true]);

      // Window metrics / keyboard detach guard actively hides IME when suppressed.
      await ctrl1.enforceSuppressionIfActive();
      expect(bridge1.hideNowCalls, 1);

      // Simulate app restart with fresh controllers reading SharedPreferences.
      final settings2 = SettingsController();
      await settings2.load();
      final bridge2 = _RecordingSoftKeyboardBridge();
      final ctrl2 = SoftKeyboardController(
        settingsController: settings2,
        bridge: bridge2,
      );
      expect(ctrl2.isSuppressed, isTrue);
      await ctrl2.applyPersistedPreference();
      expect(bridge2.setCalls, [true]);

      // Toggle OFF restores normal soft keyboard immediately and persists false.
      final afterSecondToggle = await ctrl2.toggle();
      expect(afterSecondToggle, isFalse);
      expect(ctrl2.isSuppressed, isFalse);
      expect(settings2.settings.softKeyboardSuppressed, isFalse);
      expect(bridge2.setCalls, [true, false]);

      // Subsequent guard call is a no-op again.
      await ctrl2.enforceSuppressionIfActive();
      expect(bridge2.hideNowCalls, 0);
    });

    testWidgets('NotebookEditorScreen toolbar button toggles visual indicator and persists choice', (tester) async {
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
      late _RecordingSoftKeyboardBridge bridge;
      late SoftKeyboardController keyboardController;
      late AudioNoteController audioController;

      await tester.runAsync(() async {
        tmpDir = await Directory.systemTemp.createTemp('nbu_v120_kb_widget_');
        db = AppDatabase(
          factory: databaseFactoryFfiNoIsolate,
          customPath: p.join(tmpDir.path, 'kb_test.db'),
        );
        library = LibraryController(db: db);
        await library.setActiveOwner(AppDatabase.localOwnerUid);
        notebook = await library.createNotebook(title: 'S Pen Keyboard Lock Test');

        settingsController = SettingsController();
        await settingsController.load();
        bridge = _RecordingSoftKeyboardBridge();
        keyboardController = SoftKeyboardController(
          settingsController: settingsController,
          bridge: bridge,
        );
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
            softKeyboardController: keyboardController,
            audioController: audioController,
            onSwitchNotebook: (_, {int pageIndex = 0}) {},
          ),
        ),
      );

      // Wait until NotebookEditorScreen finishes loading pages from SQLite.
      final toggleFinder = find.byKey(const ValueKey('soft_keyboard_toggle_btn'));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        if (toggleFinder.evaluate().isNotEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(toggleFinder, findsOneWidget);

      // Initially soft keyboard is allowed: standard keyboard icon, no "KB Off" badge.
      expect(find.byIcon(Icons.keyboard_outlined), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_hide_rounded), findsNothing);
      expect(find.text('KB Off'), findsNothing);
      expect(keyboardController.isSuppressed, isFalse);

      // First tap: suppress soft keyboard (S Pen lock mode).
      await tester.tap(toggleFinder);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(keyboardController.isSuppressed, isTrue);
      expect(settingsController.settings.softKeyboardSuppressed, isTrue);
      expect(bridge.setCalls, [true]);
      expect(find.byIcon(Icons.keyboard_hide_rounded), findsOneWidget);
      expect(find.text('KB Off'), findsOneWidget);
      expect(find.text('Soft Keyboard Suppressed (S Pen Lock)'), findsOneWidget);

      // Allow status banner timer to expire cleanly.
      await tester.pump(const Duration(milliseconds: 1500));

      // Second tap: restore normal soft keyboard immediately.
      await tester.tap(toggleFinder);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(keyboardController.isSuppressed, isFalse);
      expect(settingsController.settings.softKeyboardSuppressed, isFalse);
      expect(bridge.setCalls, [true, false]);
      expect(find.byIcon(Icons.keyboard_outlined), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_hide_rounded), findsNothing);
      expect(find.text('KB Off'), findsNothing);
      expect(find.text('Soft Keyboard Allowed'), findsOneWidget);

      // Drain second banner timer cleanly before widget disposal.
      await tester.pump(const Duration(milliseconds: 1500));
    });
  });
}
