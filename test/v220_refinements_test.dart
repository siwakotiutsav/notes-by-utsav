import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/core/services/settings_service.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/handwriting/zoom_viewport.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.2.0 — ML Kit Monotonic Timestamp Normalization & Line Clustering', () {
    test('normalizeMonotonicTimestamps fixes duplicate, zero, and out-of-order timestamps', () {
      const s1 = StrokeModel(
        id: 's1',
        penType: PenType.fountain,
        colorValue: 0xFF141721,
        width: 1.8,
        points: [
          StrokePoint(x: 10, y: 50, timestampMs: 0),
          StrokePoint(x: 20, y: 50, timestampMs: 0),
          StrokePoint(x: 30, y: 50, timestampMs: 100),
          StrokePoint(x: 40, y: 50, timestampMs: 100), // duplicate!
        ],
      );
      const s2 = StrokeModel(
        id: 's2',
        penType: PenType.fountain,
        colorValue: 0xFF141721,
        width: 1.8,
        points: [
          StrokePoint(x: 60, y: 52, timestampMs: 50), // out-of-order < 100!
          StrokePoint(x: 80, y: 52, timestampMs: 50),
        ],
      );

      final normalized =
          HandwritingLineLayoutEngine.normalizeMonotonicTimestamps([s1, s2]);
      expect(normalized.length, 2);

      int prevT = 0;
      for (final strokePts in normalized) {
        for (final pt in strokePts) {
          expect(pt.timestampMs, greaterThan(prevT));
          prevT = pt.timestampMs;
        }
      }
      // Verify gap between stroke 1 and stroke 2 is at least 25ms
      expect(
        normalized[1].first.timestampMs - normalized[0].last.timestampMs,
        greaterThanOrEqualTo(25),
      );
    });
  });

  group('v2.2.0 — Eraser Tap Selects & Scrub Deletes Vector Objects with Undo', () {
    testWidgets('Eraser tap selects shape, tap empty deselects, scrub deletes, Undo restores', (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
      List<VectorShapeModel> shapes = [
        const VectorShapeModel(
          id: 'shape_rect_1',
          type: ShapeType.rectangle,
          x: 150,
          y: 150,
          width: 160,
          height: 100,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setLocal) => HandwritingCanvasWidget(
                key: canvasKey,
                width: 794,
                height: 1123,
                paperType: PaperType.blank,
                paperColor: Colors.white,
                strokes: const [],
                elements: const [],
                shapes: shapes,
                activeTool: CanvasTool.strokeEraser,
                penType: PenType.fountain,
                penColor: const Color(0xFF141721),
                penThickness: 1.8,
                penOpacity: 1.0,
                pressureResponse: 0.7,
                smoothing: 0.45,
                palmRejectionStylusOnly: true,
                autoShapeHoldEnabled: false,
                selectedShapeType: ShapeType.none,
                lineStyle: StrokeLineStyle.solid,
                onChanged: (_, __) {},
                onShapesChanged: (next) => setLocal(() => shapes = next),
              ),
            ),
          ),
        ),
      );

      // 1. Tap on vector shape with Eraser -> selects it without deleting!
      final tap = await tester.startGesture(
        const Offset(220, 200),
        kind: PointerDeviceKind.stylus,
        pointer: 1,
      );
      await tap.up();
      await tester.pump();

      expect(shapes.length, 1);
      expect(canvasKey.currentState?.selectedShapeId, 'shape_rect_1');

      // 2. Tap empty space -> deselects it.
      final emptyTap = await tester.startGesture(
        const Offset(500, 500),
        kind: PointerDeviceKind.stylus,
        pointer: 2,
      );
      await emptyTap.up();
      await tester.pump();
      expect(canvasKey.currentState?.selectedShapeId, isNull);

      // 3. Scrub across vector shape with Eraser -> deletes it in one stroke.
      final scrub = await tester.startGesture(
        const Offset(120, 200),
        kind: PointerDeviceKind.stylus,
        pointer: 3,
      );
      await scrub.moveTo(const Offset(220, 200));
      await scrub.moveTo(const Offset(330, 200));
      await scrub.up();
      await tester.pump();

      expect(shapes, isEmpty);

      // 4. Undo restores the deleted vector object cleanly!
      canvasKey.currentState?.undo();
      await tester.pump();
      expect(shapes.length, 1);
      expect(shapes.first.id, 'shape_rect_1');
    });
  });

  group('v2.2.0 — Default Pen Size, Zoom Presets & 3-Slot Favorites Pen Tray', () {
    test('Default pen size initializes to index 0 (smallest preset = 1.8)', () {
      const defaults = AppSettings();
      expect(defaults.defaultPenThickness, AppSettings.penThicknessPresets.first);
      expect(defaults.defaultPenThickness, closeTo(1.8, 0.001));

      final fromEmptyJson = AppSettings.fromJson(const {});
      expect(fromEmptyJson.defaultPenThickness, AppSettings.penThicknessPresets.first);
    });

    test('Zoom preset list contains exactly [1.0, 1.5, 1.75, 2.0, 2.25, 2.5, 3.0] and updates lockedScale', () {
      expect(
        ZoomViewportController.zoomPresets,
        const [1.0, 1.5, 1.75, 2.0, 2.25, 2.5, 3.0],
      );

      final ctrl = ZoomViewportController();
      ctrl.setZoomLocked(true, scale: 1.0);
      for (final preset in ZoomViewportController.zoomPresets) {
        ctrl.setZoomPreset(
          preset,
          viewportSize: const Size(1000, 700),
          contentSize: const Size(794, 1123),
        );
        expect(ctrl.scale, closeTo(preset, 0.001));
        expect(ctrl.lockedScale, closeTo(preset, 0.001));
      }
    });

    test('3-slot Favorites Pen Tray and toolbarCollapsed persist across restarts', () async {
      SharedPreferences.setMockInitialValues({});

      final s1 = SettingsController();
      await s1.load();
      expect(s1.settings.effectiveFavoritePens.length, 3);
      expect(s1.settings.effectiveFavoritePens.first.thickness, closeTo(1.8, 0.001));
      expect(s1.settings.toolbarCollapsed, isFalse);

      // Update slot 2 & collapse toolbar
      final slots = List<PenPreset>.from(s1.settings.effectiveFavoritePens);
      slots[1] = const PenPreset(
        id: 'fav_slot_2',
        name: 'Slot 2: Crimson Brush',
        penType: PenType.brush,
        colorValue: 0xFFC83E4D,
        thickness: 5.2,
      );
      await s1.update(
        s1.settings.copyWith(favoritePens: slots, toolbarCollapsed: true),
      );

      // Reload from SharedPreferences (simulating restart)
      final s2 = SettingsController();
      await s2.load();
      expect(s2.settings.effectiveFavoritePens.length, 3);
      expect(s2.settings.effectiveFavoritePens[1].penType, PenType.brush);
      expect(s2.settings.effectiveFavoritePens[1].colorValue, 0xFFC83E4D);
      expect(s2.settings.effectiveFavoritePens[1].thickness, closeTo(5.2, 0.001));
      expect(s2.settings.toolbarCollapsed, isTrue);
    });
  });
}
