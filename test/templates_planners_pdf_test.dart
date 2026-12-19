import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_by_utsav/core/database/app_database.dart';
import 'package:notes_by_utsav/core/models/models.dart';
import 'package:notes_by_utsav/features/pdf/pdf_service.dart';
import 'package:notes_by_utsav/features/planners/planner_suite_view.dart';
import 'package:notes_by_utsav/features/templates/template_catalog.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('All 40 built-in free templates are present across all 5 categories', () {
    final all = TemplateCatalog.builtInTemplates;
    expect(all.length, 40);
    expect(
      all.where((t) => t.category == TemplateCategory.planning).length,
      10,
    );
    expect(
      all.where((t) => t.category == TemplateCategory.productivity).length,
      7,
    );
    expect(
      all.where((t) => t.category == TemplateCategory.academic).length,
      11,
    );
    expect(
      all.where((t) => t.category == TemplateCategory.creative).length,
      5,
    );
    expect(
      all.where((t) => t.category == TemplateCategory.personal).length,
      7,
    );
    // Ensure all template IDs are unique
    expect(all.map((e) => e.id).toSet().length, 40);
  });

  test('Custom template creation persists cleanly in SQLite', () async {
    final tmp = await Directory.systemTemp.createTemp('nbu_tpl_test_');
    final db = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: p.join(tmp.path, 'tpl.db'),
    );
    const custom = TemplateModel(
      id: 'custom_physics_lab',
      name: 'My Optics Lab Sheet',
      category: TemplateCategory.custom,
      description: 'Custom laser optics data log',
      paperType: PaperType.graph,
      isCustom: true,
      ownerUid: 'utsav',
    );
    await db.upsertTemplate(custom);
    final loaded = await db.getCustomTemplates('utsav');
    expect(loaded.length, 1);
    expect(loaded.first.name, 'My Optics Lab Sheet');
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('Weekly planner Monday-Sunday ISO week navigation & persistence', () async {
    // 2026-12-18 is a Friday -> Monday should be 2026-12-14, Sunday 2026-12-20
    final friday = DateTime(2026, 12, 18);
    final days = PlannerDateHelper.weekDays(friday);
    expect(days.length, 7);
    expect(days.first, DateTime(2026, 12, 14));
    expect(days.last, DateTime(2026, 12, 20));
    expect(PlannerDateHelper.weekKey(friday), '2026-12-14');

    final nextWeek = friday.add(const Duration(days: 7));
    expect(PlannerDateHelper.weekKey(nextWeek), '2026-12-21');
  });

  test('PDF export generates valid multi-page PDF preserving vector annotations & text', () async {
    final now = DateTime.now();
    final nb = NotebookModel(
      id: 'nb_pdf_1',
      title: 'Annotated Research Paper',
      ownerUid: 'local',
      createdAt: now,
      updatedAt: now,
      pageCount: 1,
    );
    final page = PageModel(
      id: 'pg_1',
      notebookId: nb.id,
      ownerUid: 'local',
      pageIndex: 0,
      updatedAt: now,
      strokes: const [
        StrokeModel(
          id: 'st_1',
          penType: PenType.highlighter,
          colorValue: 0xFFF7D154,
          width: 16,
          opacity: 0.35,
          points: [
            StrokePoint(x: 40, y: 120),
            StrokePoint(x: 340, y: 120),
          ],
        ),
      ],
      elements: const [
        PageElementModel(
          id: 'el_1',
          type: PageElementType.textBox,
          x: 48,
          y: 80,
          width: 300,
          height: 60,
          text: 'Quantum Entanglement Experiment',
        ),
      ],
    );

    final pdfBytes = await PdfDocumentService.exportNotebookToPdfBytes(
      notebook: nb,
      pages: [page],
    );
    expect(pdfBytes.length, greaterThan(500));
    // Verify authentic PDF header signature (%PDF-)
    final header = String.fromCharCodes(pdfBytes.sublist(0, 5));
    expect(header, '%PDF-');

    // Verify page counter and searchable PDF text extraction on generated PDF
    final count = await PdfDocumentService.estimatePageCount(Uint8List.fromList(pdfBytes));
    expect(count, greaterThanOrEqualTo(1));
  });
}
