import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/branding/app_branding.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/core/theme/app_theme.dart';
import 'package:notes_by_utsav/features/handwriting/canvas_widget.dart';
import 'package:notes_by_utsav/features/math_ocr/recognition_service.dart';
import 'package:notes_by_utsav/features/updates/github_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v3.0.0 — Theme Palette (Pure White Light & Deep Charcoal Dark)', () {
    test('light and dark ThemeData match the siwakotiutsav.com.np palette', () {
      final light = AppTheme.light(BrandAccent.indigoSlate, UiDensity.standard);
      expect(light.scaffoldBackgroundColor, equals(const Color(0xFFFFFFFF)));
      expect(light.colorScheme.onSurface, equals(const Color(0xFF0F172A)));
      expect(light.colorScheme.primary, equals(const Color(0xFF1D4ED8)));

      final dark = AppTheme.dark(BrandAccent.indigoSlate, UiDensity.standard);
      expect(dark.scaffoldBackgroundColor, equals(const Color(0xFF0B1120)));
      expect(dark.colorScheme.onSurface, equals(const Color(0xFFF8FAFC)));
      expect(dark.colorScheme.primary, equals(const Color(0xFF60A5FA)));
    });
  });

  group('v3.0.0 — Old Note JSON Migration & Vector Coordinate Grid', () {
    test('older note JSON missing textBoxes, shapes, lineHeight, firstLineY migrates cleanly', () {
      final oldMap = <String, dynamic>{
        'id': 'pg_old_300',
        'notebook_id': 'nb_old',
        'owner_uid': 'local',
        'page_index': 0,
        'paper_type': 'ruled',
        'paper_color': 0xFFFFFFFF,
        'width': 794.0,
        'height': 1123.0,
        'strokes_json': '[]',
        'elements_json': '[]',
        'recognized_text': '',
        'is_bookmarked': 0,
        'updated_at': '2025-11-01T12:00:00.000Z',
        'version': 1,
        'checksum': '',
      };

      final page = PageModel.fromDbMap(oldMap);
      expect(page.textBoxes, isEmpty);
      expect(page.shapes, isEmpty);
      expect(page.lineHeight, closeTo(32.0, 0.01));
      expect(page.firstLineY, greaterThan(0));
    });
  });

  group('v3.0.0 — Baseline Snapping Math', () {
    test('snaps centerY to exact nearest ruled line with fontSize = (lineHeight * 0.65).clamp(12, 36)', () {
      const firstLineY = 48.0;
      const lineHeight = 32.0;

      // centerY = 175 -> (175 - 48) / 32 = 3.96875 -> rounds to line 4 -> baseline 176.0
      final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
        strokeBounds: const Rect.fromLTRB(64, 160, 260, 190),
        paperType: PaperType.ruled,
        pageWidth: 794,
        pageHeight: 1123,
        overrideLineHeight: lineHeight,
        overrideFirstLineY: firstLineY,
      );

      expect(placement.isSnappedToLine, isTrue);
      expect(placement.lineIndex, equals(4));
      expect(
        placement.snappedBaselineY,
        closeTo(firstLineY + 4 * lineHeight, 0.001),
      );
      expect(
        placement.fontSize,
        closeTo((lineHeight * 0.65).clamp(12.0, 36.0), 0.001),
      );
    });
  });

  group('v3.0.0 — Atomic Erase + Aligned TextBoxItem + Font Switch + Undo', () {
    testWidgets(
      'erases strokes, inserts TextBoxItem with bundled font, switches font, and Undo restores strokes',
      (tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final canvasKey = GlobalKey<HandwritingCanvasWidgetState>();
        List<StrokeModel> strokes = const [
          StrokeModel(
            id: 'stroke_a',
            penType: PenType.fountain,
            colorValue: 0xFF0F172A,
            width: 1.8,
            points: [
              StrokePoint(x: 80, y: 120, timestampMs: 10),
              StrokePoint(x: 200, y: 124, timestampMs: 40),
            ],
          ),
        ];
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
                  onChanged: (nextStrokes, _) =>
                      setLocal(() => strokes = nextStrokes),
                  onTextBoxesChanged: (nextBoxes) =>
                      setLocal(() => textBoxes = nextBoxes),
                ),
              ),
            ),
          ),
        );

        canvasKey.currentState!.applyTextBoxConversionWithUndo(
          removeStrokeIds: const {'stroke_a'},
          addedTextBoxes: const [
            TextBoxItem(
              id: 'tb_300',
              text: 'Quantum Mechanics',
              x: 80,
              y: 110,
              fontSize: 20.8,
              fontFamily: BundledConversionFonts.inter,
              color: 0xFF0F172A,
              isLineAligned: true,
              lineIndex: 2,
            ),
          ],
        );
        await tester.pump();

        expect(strokes, isEmpty);
        expect(textBoxes.length, 1);
        expect(textBoxes.first.fontFamily, BundledConversionFonts.inter);

        // Cycle bundled font via Font Switch button: Inter -> PatrickHand -> JetBrainsMono
        final fontBtn = find.byKey(const ValueKey('textbox_font_btn'));
        expect(fontBtn, findsOneWidget);
        await tester.tap(fontBtn);
        await tester.pump();
        expect(textBoxes.first.fontFamily, BundledConversionFonts.patrickHand);

        await tester.tap(fontBtn);
        await tester.pump();
        expect(textBoxes.first.fontFamily, BundledConversionFonts.jetBrainsMono);

        // Undo font switches + conversion -> restores stroke_a and clears textBoxes
        canvasKey.currentState!.undo();
        await tester.pump();
        canvasKey.currentState!.undo();
        await tester.pump();
        canvasKey.currentState!.undo();
        await tester.pump(const Duration(milliseconds: 400));

        expect(strokes.map((s) => s.id).toList(), equals(['stroke_a']));
        expect(textBoxes, isEmpty);
      },
    );
  });

  group('v3.0.0 — Updater SemanticVersion Comparison Logic', () {
    test('strips leading v and build numbers and compares major/minor/patch accurately', () {
      final v300 = SemanticVersion.parse('v3.0.0');
      final v240 = SemanticVersion.parse('2.4.0+12');
      final v300Build = SemanticVersion.parse('3.0.0+13');
      final v210 = SemanticVersion.parse('v2.10.0');
      final v299 = SemanticVersion.parse('v2.9.9');

      expect(v300 > v240, isTrue);
      expect(v300 == v300Build, isTrue);
      expect(v210 > v299, isTrue);
      expect(v240 < v300, isTrue);
      expect(v300.toString(), equals('3.0.0'));
    });
  });
}
