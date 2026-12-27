import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/models/models.dart';

/// Unified proportional layout metrics computed from a page's coordinate box.
///
/// Guarantees consistent margins, zero header/border overlap, balanced rows and
/// columns, and crisp alignment across A4, A5, Letter, Legal, landscape spreads,
/// thumbnail previews, and every zoom level (100%, 150%, 200%, 500%).
class _PageLayout {
  _PageLayout(this.size)
      : u = (math.min(size.width, size.height) / 794.0).clamp(0.18, 1.45),
        mx = size.width * 0.045,
        mt = size.height * 0.028,
        mb = size.height * 0.032 {
    headerH = (size.height * 0.046).clamp(14.0, 56.0);
    gap = (size.height * 0.014).clamp(4.0, 18.0);
    headerRect = Rect.fromLTWH(mx, mt, math.max(10.0, size.width - mx * 2), headerH);
    contentRect = Rect.fromLTRB(
      mx,
      headerRect.bottom + gap,
      math.max(mx + 10.0, size.width - mx),
      math.max(headerRect.bottom + gap + 10.0, size.height - mb),
    );
  }

  final Size size;
  final double u;
  final double mx;
  final double mt;
  final double mb;
  late final double headerH;
  late final double gap;
  late final Rect headerRect;
  late final Rect contentRect;

  double get radius => (8.0 * u).clamp(2.0, 12.0);
  double get strokeW => (1.25 * u).clamp(0.55, 1.8);
  double get thinStrokeW => (0.85 * u).clamp(0.4, 1.25);
  double get labelSize => (10.5 * u).clamp(4.5, 13.0);
  double get smallLabelSize => (9.0 * u).clamp(4.0, 11.0);
  double get headerLabelSize => (13.0 * u).clamp(5.5, 16.0);
  double get cellPad => (10.0 * u).clamp(3.0, 14.0);
  double get gridGap => (14.0 * u).clamp(4.0, 20.0);
}

/// Paints crisp vector paper backgrounds and structured template layouts
/// across all 11 paper types and all 40 built-in free templates.
class PaperBackgroundPainter extends CustomPainter {
  const PaperBackgroundPainter({
    required this.paperType,
    required this.paperColor,
    this.templateId,
    this.accentColor = const Color(0xFF4E68F5),
  });

  final PaperType paperType;
  final Color paperColor;
  final String? templateId;
  final Color accentColor;

  /// Templates whose layout owns the full content area and should not receive
  /// redundant base ruling/cornell lines behind boxed tables or grids.
  static const Set<String> _structuredFullLayoutTemplates = {
    'daily_planner',
    'weekly_planner',
    'monthly_planner',
    'yearly_planner',
    'habit_tracker',
    'goal_planner',
    'time_blocking_planner',
    'weekly_review',
    'appointment_planner',
    'personal_schedule',
    'to_do_list',
    'project_planner',
    'priority_matrix',
    'task_tracker',
    'focus_session_planner',
    'productivity_dashboard',
    'study_planner',
    'exam_preparation_planner',
    'assignment_tracker',
    'storyboard',
    'budget_planner',
    'expense_tracker',
    'health_and_wellness_journal',
    'travel_planner',
  };

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final layout = _PageLayout(size);
    final isDark = paperType == PaperType.darkPaper ||
        paperColor.computeLuminance() < 0.25;
    final bg = paperType == PaperType.darkPaper
        ? const Color(0xFF171B26)
        : paperColor;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..color = bg,
    );

    final lineColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFF94A3B8).withValues(alpha: 0.36);
    final marginColor = isDark
        ? const Color(0xFFF87171).withValues(alpha: 0.35)
        : const Color(0xFFEF4444).withValues(alpha: 0.30);
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = layout.thinStrokeW;

    final id = templateId ?? '';
    final suppressBaseLines =
        id.isNotEmpty && _structuredFullLayoutTemplates.contains(id);

    // 1. Base paper pattern (proportional to page size)
    if (!suppressBaseLines) {
      final hasHeaderOverlay =
          id.isNotEmpty && id != 'dot_grid' && id != 'blank_sketchbook';
      final topForLines = hasHeaderOverlay ? layout.contentRect.top : layout.mt;

      switch (paperType) {
        case PaperType.blank:
        case PaperType.coloredPaper:
        case PaperType.customPdf:
          break;
        case PaperType.darkPaper:
          _drawDotGrid(canvas, size, 28.0 * layout.u, lineColor, layout.u);
          break;
        case PaperType.ruled:
          _drawRuled(
            canvas,
            size,
            (32.0 * layout.u).clamp(8.0, 42.0),
            topForLines,
            layout.mb,
            linePaint,
            marginColor,
            layout.strokeW,
          );
          break;
        case PaperType.wideRuled:
          _drawRuled(
            canvas,
            size,
            (40.0 * layout.u).clamp(10.0, 52.0),
            topForLines,
            layout.mb,
            linePaint,
            marginColor,
            layout.strokeW,
          );
          break;
        case PaperType.collegeRuled:
          _drawRuled(
            canvas,
            size,
            (26.0 * layout.u).clamp(7.0, 34.0),
            topForLines,
            layout.mb,
            linePaint,
            marginColor,
            layout.strokeW,
          );
          break;
        case PaperType.graph:
          _drawGrid(
            canvas,
            size,
            (24.0 * layout.u).clamp(6.0, 34.0),
            lineColor,
            layout.u,
          );
          break;
        case PaperType.dotGrid:
          _drawDotGrid(
            canvas,
            size,
            (26.0 * layout.u).clamp(6.5, 36.0),
            lineColor,
            layout.u,
          );
          break;
        case PaperType.cornell:
          _drawCornell(canvas, layout, linePaint, accentColor, isDark);
          break;
        case PaperType.musicStaff:
          _drawMusicStaff(canvas, layout, linePaint);
          break;
      }
    } else if (paperType == PaperType.dotGrid) {
      // Subtle dot grid behind structured productivity/planner cards for alignment
      _drawDotGrid(
        canvas,
        size,
        (26.0 * layout.u).clamp(6.5, 36.0),
        lineColor.withValues(alpha: isDark ? 0.08 : 0.16),
        layout.u,
      );
    }

    // 2. Specialized structured template overlays
    if (id.isNotEmpty) {
      _drawTemplateOverlay(canvas, layout, id, isDark, linePaint);
    }
  }

  void _drawRuled(
    Canvas canvas,
    Size size,
    double spacing,
    double topMargin,
    double bottomMargin,
    Paint linePaint,
    Color marginColor,
    double strokeW,
  ) {
    final startY = topMargin + spacing * 0.5;
    final endY = size.height - bottomMargin;
    for (double y = startY; y <= endY; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    final marginX = size.width * 0.11;
    canvas.drawLine(
      Offset(marginX, 0),
      Offset(marginX, size.height),
      Paint()
        ..color = marginColor
        ..strokeWidth = strokeW,
    );
  }

  void _drawGrid(Canvas canvas, Size size, double step, Color color, double u) {
    final minor = Paint()
      ..color = color.withValues(alpha: 0.25)
      ..strokeWidth = (0.75 * u).clamp(0.35, 1.0);
    final major = Paint()
      ..color = color.withValues(alpha: 0.52)
      ..strokeWidth = (1.15 * u).clamp(0.5, 1.5);
    int idx = 0;
    for (double x = step; x < size.width; x += step) {
      idx++;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        idx % 5 == 0 ? major : minor,
      );
    }
    idx = 0;
    for (double y = step; y < size.height; y += step) {
      idx++;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        idx % 5 == 0 ? major : minor,
      );
    }
  }

  void _drawDotGrid(
    Canvas canvas,
    Size size,
    double step,
    Color color,
    double u,
  ) {
    final safeStep = step.clamp(6.0, 44.0);
    final p = Paint()..color = color.withValues(alpha: 0.65);
    final r = (1.35 * u).clamp(0.55, 1.8);
    // Center dot grid symmetrically inside the page.
    final cols = math.max(1, ((size.width - safeStep) / safeStep).floor());
    final rows = math.max(1, ((size.height - safeStep) / safeStep).floor());
    final startX = (size.width - cols * safeStep) * 0.5;
    final startY = (size.height - rows * safeStep) * 0.5;
    for (int row = 0; row <= rows; row++) {
      final y = startY + row * safeStep;
      for (int col = 0; col <= cols; col++) {
        canvas.drawCircle(Offset(startX + col * safeStep, y), r, p);
      }
    }
  }

  void _drawCornell(
    Canvas canvas,
    _PageLayout l,
    Paint linePaint,
    Color accent,
    bool isDark,
  ) {
    final area = l.contentRect;
    final headerLineY = area.top + area.height * 0.06;
    final summaryY = area.top + area.height * 0.80;
    final cueX = area.left + area.width * 0.29;
    final divider = Paint()
      ..color = accent.withValues(alpha: isDark ? 0.55 : 0.48)
      ..strokeWidth = l.strokeW * 1.25;

    final outer = RRect.fromRectAndRadius(area, Radius.circular(l.radius));
    canvas.drawRRect(outer, divider..style = PaintingStyle.stroke);
    canvas.drawLine(Offset(area.left, headerLineY), Offset(area.right, headerLineY), divider);
    canvas.drawLine(Offset(cueX, headerLineY), Offset(cueX, summaryY), divider);
    canvas.drawLine(Offset(area.left, summaryY), Offset(area.right, summaryY), divider);

    final topicW = (cueX - area.left) - l.cellPad * 2;
    _drawLabelCenteredY(
      canvas,
      'TOPIC / DATE',
      Rect.fromLTRB(area.left + l.cellPad, area.top, area.right - l.cellPad, headerLineY),
      accent,
      fontSize: l.smallLabelSize,
    );
    _drawLabelCenteredY(
      canvas,
      'CUES & QUESTIONS',
      Rect.fromLTWH(area.left + l.cellPad, headerLineY + 2 * l.u, math.max(8, topicW), l.labelSize * 2.1),
      accent,
      fontSize: l.smallLabelSize,
    );
    _drawLabelCenteredY(
      canvas,
      'NOTES',
      Rect.fromLTWH(cueX + l.cellPad, headerLineY + 2 * l.u, math.max(8, area.right - cueX - l.cellPad * 2), l.labelSize * 2.1),
      accent,
      fontSize: l.smallLabelSize,
    );
    _drawLabelCenteredY(
      canvas,
      'SUMMARY',
      Rect.fromLTWH(area.left + l.cellPad, summaryY + 2 * l.u, math.max(8, area.width - l.cellPad * 2), l.labelSize * 2.1),
      accent,
      fontSize: l.smallLabelSize,
    );

    final ruleStep = (28.0 * l.u).clamp(8.0, 36.0);
    final notesStartY = headerLineY + l.labelSize * 2.6;
    for (double y = notesStartY; y < summaryY - l.cellPad * 0.5; y += ruleStep) {
      canvas.drawLine(
        Offset(cueX + l.cellPad, y),
        Offset(area.right - l.cellPad, y),
        linePaint,
      );
    }
    final summaryStartY = summaryY + l.labelSize * 2.6;
    for (double y = summaryStartY; y < area.bottom - l.cellPad * 0.5; y += ruleStep) {
      canvas.drawLine(
        Offset(area.left + l.cellPad, y),
        Offset(area.right - l.cellPad, y),
        linePaint,
      );
    }
  }

  void _drawMusicStaff(Canvas canvas, _PageLayout l, Paint linePaint) {
    final staffGap = (9.5 * l.u).clamp(2.5, 13.0);
    final groupGap = staffGap * 4 + (54.0 * l.u).clamp(14.0, 68.0);
    final left = l.mx;
    final right = l.size.width - l.mx;
    for (double top = l.contentRect.top;
        top + staffGap * 4 <= l.size.height - l.mb;
        top += groupGap) {
      for (int i = 0; i < 5; i++) {
        final y = top + i * staffGap;
        canvas.drawLine(Offset(left, y), Offset(right, y), linePaint);
      }
    }
  }

  void _drawTemplateOverlay(
    Canvas canvas,
    _PageLayout l,
    String id,
    bool isDark,
    Paint linePaint,
  ) {
    final borderColor = accentColor.withValues(alpha: isDark ? 0.48 : 0.36);
    final boxPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = l.strokeW;
    final fillPaint = Paint()
      ..color = accentColor.withValues(alpha: isDark ? 0.14 : 0.065)
      ..style = PaintingStyle.fill;
    final subtleRule = Paint()
      ..color = borderColor.withValues(alpha: isDark ? 0.28 : 0.22)
      ..strokeWidth = l.thinStrokeW;

    // 1. Consistent Header Banner (skip pure canvas templates)
    if (id != 'dot_grid' && id != 'blank_sketchbook') {
      final headerRRect =
          RRect.fromRectAndRadius(l.headerRect, Radius.circular(l.radius));
      canvas.drawRRect(headerRRect, fillPaint);
      canvas.drawRRect(headerRRect, boxPaint);
      _drawLabelCenteredY(
        canvas,
        id.replaceAll('_', ' ').toUpperCase(),
        l.headerRect.deflate(l.cellPad),
        accentColor,
        fontSize: l.headerLabelSize,
      );
      // Right-aligned subtle date underline inside header on full pages
      if (l.headerRect.width > 280) {
        final dateRect = Rect.fromLTWH(
          l.headerRect.right - l.headerRect.width * 0.24,
          l.headerRect.top,
          l.headerRect.width * 0.24 - l.cellPad,
          l.headerRect.height,
        );
        _drawLabelCenteredY(
          canvas,
          'DATE: __________',
          dateRect,
          accentColor.withValues(alpha: 0.72),
          fontSize: l.smallLabelSize,
          alignRight: true,
        );
      }
    }

    final area = l.contentRect;

    // 2. Template-specific aligned vector layouts
    if (id == 'priority_matrix') {
      final outer = RRect.fromRectAndRadius(area, Radius.circular(l.radius));
      canvas.drawRRect(outer, boxPaint);
      canvas.drawLine(
        Offset(area.center.dx, area.top),
        Offset(area.center.dx, area.bottom),
        boxPaint,
      );
      canvas.drawLine(
        Offset(area.left, area.center.dy),
        Offset(area.right, area.center.dy),
        boxPaint,
      );
      final qW = area.width / 2;
      final qH = area.height / 2;
      final quads = [
        ('URGENT & IMPORTANT', Rect.fromLTWH(area.left, area.top, qW, qH)),
        ('SCHEDULE', Rect.fromLTWH(area.center.dx, area.top, qW, qH)),
        ('DELEGATE', Rect.fromLTWH(area.left, area.center.dy, qW, qH)),
        ('ELIMINATE / LATER', Rect.fromLTWH(area.center.dx, area.center.dy, qW, qH)),
      ];
      for (final q in quads) {
        _drawBoxHeaderBand(canvas, q.$2, q.$1, l, fillPaint, boxPaint);
      }
    } else if (id == 'storyboard') {
      const cols = 2;
      const rows = 3;
      final g = l.gridGap;
      final cellW = (area.width - g * (cols - 1)) / cols;
      final cellH = (area.height - g * (rows - 1)) / rows;
      int panel = 1;
      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final rect = Rect.fromLTWH(
            area.left + c * (cellW + g),
            area.top + r * (cellH + g),
            cellW,
            cellH,
          );
          final frameH = cellH * 0.72;
          final frameRect = Rect.fromLTWH(rect.left, rect.top, rect.width, frameH);
          canvas.drawRRect(
            RRect.fromRectAndRadius(frameRect, Radius.circular(l.radius)),
            boxPaint,
          );
          _drawBoxHeaderBand(canvas, frameRect, 'SCENE $panel', l, fillPaint, boxPaint);
          // Aligned caption lines directly below each frame
          final capTop = frameRect.bottom + g * 0.45;
          final capBottom = rect.bottom;
          final lineCount = 2;
          final step = (capBottom - capTop) / lineCount;
          for (int i = 1; i <= lineCount; i++) {
            final y = capTop + step * i - step * 0.15;
            canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), subtleRule);
          }
          panel++;
        }
      }
    } else if (id == 'mind_map' || id == 'brainstorming_canvas') {
      final center = area.center;
      final ovalW = (area.width * 0.28).clamp(48.0, 220.0);
      final ovalH = (area.height * 0.16).clamp(28.0, 118.0);
      final ovalRect = Rect.fromCenter(center: center, width: ovalW, height: ovalH);
      canvas.drawOval(ovalRect, fillPaint);
      canvas.drawOval(ovalRect, boxPaint);
      _drawLabelCentered(
        canvas,
        id == 'mind_map' ? 'CENTRAL IDEA' : 'CORE TOPIC',
        ovalRect.deflate(l.cellPad * 0.6),
        accentColor,
        fontSize: l.labelSize,
      );
      // Four subtle radiating branch guide lines
      final offsets = [
        Offset(-area.width * 0.28, -area.height * 0.26),
        Offset(area.width * 0.28, -area.height * 0.26),
        Offset(-area.width * 0.28, area.height * 0.26),
        Offset(area.width * 0.28, area.height * 0.26),
      ];
      for (final d in offsets) {
        final end = center + d;
        final dir = d / d.distance;
        final start = Offset(
          center.dx + dir.dx * (ovalW * 0.52),
          center.dy + dir.dy * (ovalH * 0.52),
        );
        canvas.drawLine(start, end, subtleRule);
        canvas.drawCircle(end, (4.0 * l.u).clamp(1.6, 5.5), boxPaint);
      }
    } else if (id == 'habit_tracker') {
      const rows = 16; // 1 header + 15 habit rows filling content area evenly
      final rowH = area.height / rows;
      final habitW = area.width * 0.34;
      final dayW = (area.width - habitW) / 7;
      final outer = RRect.fromRectAndRadius(area, Radius.circular(l.radius));
      // Shaded header row
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(area.left, area.top, area.width, rowH),
          topLeft: Radius.circular(l.radius),
          topRight: Radius.circular(l.radius),
        ),
        fillPaint,
      );
      canvas.drawRRect(outer, boxPaint);
      for (int r = 1; r < rows; r++) {
        final y = area.top + r * rowH;
        canvas.drawLine(Offset(area.left, y), Offset(area.right, y), r == 1 ? boxPaint : subtleRule);
      }
      final habitRight = area.left + habitW;
      canvas.drawLine(Offset(habitRight, area.top), Offset(habitRight, area.bottom), boxPaint);
      _drawLabelCenteredY(
        canvas,
        'HABIT',
        Rect.fromLTWH(area.left + l.cellPad, area.top, habitW - l.cellPad * 2, rowH),
        accentColor,
        fontSize: l.smallLabelSize,
      );
      const days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
      for (int d = 0; d < 7; d++) {
        final x = habitRight + d * dayW;
        if (d > 0) {
          canvas.drawLine(Offset(x, area.top), Offset(x, area.bottom), subtleRule);
        }
        _drawLabelCentered(
          canvas,
          days[d],
          Rect.fromLTWH(x, area.top, dayW, rowH),
          accentColor,
          fontSize: l.smallLabelSize,
        );
      }
    } else if (id == 'budget_planner' || id == 'expense_tracker') {
      final rows = (area.height / (34.0 * l.u).clamp(11.0, 40.0)).floor().clamp(8, 28);
      final rowH = area.height / rows;
      final colPositions = [
        area.left,
        area.left + area.width * 0.16,
        area.left + area.width * 0.56,
        area.left + area.width * 0.78,
        area.right,
      ];
      const headers = ['DATE', 'DESCRIPTION', 'CATEGORY', 'AMOUNT'];
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(area.left, area.top, area.width, rowH),
          topLeft: Radius.circular(l.radius),
          topRight: Radius.circular(l.radius),
        ),
        fillPaint,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(area, Radius.circular(l.radius)), boxPaint);
      for (int i = 0; i < headers.length; i++) {
        _drawLabelCenteredY(
          canvas,
          headers[i],
          Rect.fromLTWH(
            colPositions[i] + l.cellPad * 0.6,
            area.top,
            math.max(8, colPositions[i + 1] - colPositions[i] - l.cellPad * 1.2),
            rowH,
          ),
          accentColor,
          fontSize: l.smallLabelSize,
        );
        if (i > 0) {
          canvas.drawLine(
            Offset(colPositions[i], area.top),
            Offset(colPositions[i], area.bottom),
            boxPaint,
          );
        }
      }
      for (int r = 1; r < rows; r++) {
        final y = area.top + r * rowH;
        canvas.drawLine(
          Offset(area.left, y),
          Offset(area.right, y),
          r == 1 ? boxPaint : subtleRule,
        );
      }
    } else if (id == 'physics_notebook' ||
        id == 'mathematics_notebook' ||
        id == 'engineering_graph_paper') {
      final topBandH = (area.height * 0.28).clamp(48.0, 290.0);
      final topBand = Rect.fromLTWH(area.left, area.top, area.width, topBandH);
      final givenRect = Rect.fromLTWH(topBand.left, topBand.top, topBand.width * 0.60, topBand.height);
      final axisRect = Rect.fromLTWH(
        givenRect.right + l.gridGap,
        topBand.top,
        math.max(24, topBand.right - givenRect.right - l.gridGap),
        topBand.height,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(givenRect, Radius.circular(l.radius)), boxPaint);
      _drawBoxHeaderBand(canvas, givenRect, 'GIVEN / EQUATIONS', l, fillPaint, boxPaint);
      canvas.drawRRect(RRect.fromRectAndRadius(axisRect, Radius.circular(l.radius)), boxPaint);

      // Properly bounded coordinate axes centered inside the diagram box
      final origin = axisRect.center;
      final halfW = (axisRect.width * 0.36).clamp(10.0, 120.0);
      final halfH = (axisRect.height * 0.34).clamp(10.0, 110.0);
      final axisPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.68)
        ..strokeWidth = l.strokeW * 1.15;
      canvas.drawLine(origin + Offset(-halfW, 0), origin + Offset(halfW, 0), axisPaint);
      canvas.drawLine(origin + Offset(0, -halfH), origin + Offset(0, halfH), axisPaint);
      _drawLabelCentered(
        canvas,
        'y',
        Rect.fromCenter(center: origin + Offset(0, -halfH - 8 * l.u), width: 16 * l.u, height: 14 * l.u),
        accentColor,
        fontSize: l.smallLabelSize,
      );
      _drawLabelCentered(
        canvas,
        'x',
        Rect.fromCenter(center: origin + Offset(halfW + 8 * l.u, 0), width: 16 * l.u, height: 14 * l.u),
        accentColor,
        fontSize: l.smallLabelSize,
      );

      final derivRect = Rect.fromLTRB(
        area.left,
        topBand.bottom + l.gridGap,
        area.right,
        area.bottom,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(derivRect, Radius.circular(l.radius)), boxPaint);
      _drawBoxHeaderBand(canvas, derivRect, 'DERIVATION / WORK', l, fillPaint, boxPaint);
    } else if (id.contains('weekly') || id == 'personal_schedule') {
      const cols = 2;
      const rows = 4;
      final g = l.gridGap;
      final cellW = (area.width - g * (cols - 1)) / cols;
      final cellH = (area.height - g * (rows - 1)) / rows;
      const labels = [
        'MONDAY',
        'TUESDAY',
        'WEDNESDAY',
        'THURSDAY',
        'FRIDAY',
        'SATURDAY',
        'SUNDAY',
        'NOTES & GOALS',
      ];
      int idx = 0;
      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final rect = Rect.fromLTWH(
            area.left + c * (cellW + g),
            area.top + r * (cellH + g),
            cellW,
            cellH,
          );
          canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(l.radius)), boxPaint);
          _drawBoxHeaderBand(canvas, rect, labels[idx++], l, fillPaint, boxPaint);
        }
      }
    } else if (id.contains('monthly')) {
      const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
      final labelBandH = (24.0 * l.u).clamp(9.0, 30.0);
      final gridTop = area.top + labelBandH;
      final notesH = area.height * 0.14;
      final gridH = area.height - labelBandH - notesH - l.gridGap;
      final gridRect = Rect.fromLTWH(area.left, gridTop, area.width, gridH);
      final colW = gridRect.width / 7;
      final rowH = gridRect.height / 5;

      // Weekday header row
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(area.left, area.top, area.width, labelBandH),
          topLeft: Radius.circular(l.radius),
          topRight: Radius.circular(l.radius),
        ),
        fillPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(area.left, area.top, area.right, gridRect.bottom),
          Radius.circular(l.radius),
        ),
        boxPaint,
      );
      for (int c = 0; c < 7; c++) {
        _drawLabelCentered(
          canvas,
          days[c],
          Rect.fromLTWH(area.left + c * colW, area.top, colW, labelBandH),
          accentColor,
          fontSize: l.smallLabelSize,
        );
        if (c > 0) {
          canvas.drawLine(
            Offset(area.left + c * colW, area.top),
            Offset(area.left + c * colW, gridRect.bottom),
            subtleRule,
          );
        }
      }
      for (int r = 0; r < 5; r++) {
        final y = gridRect.top + r * rowH;
        canvas.drawLine(
          Offset(gridRect.left, y),
          Offset(gridRect.right, y),
          r == 0 ? boxPaint : subtleRule,
        );
      }

      // Monthly Goals & Deadlines box cleanly below calendar grid
      final notesRect = Rect.fromLTRB(
        area.left,
        gridRect.bottom + l.gridGap,
        area.right,
        area.bottom,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(notesRect, Radius.circular(l.radius)), boxPaint);
      _drawBoxHeaderBand(canvas, notesRect, 'MONTHLY GOALS & DEADLINES', l, fillPaint, boxPaint);
    } else if (id.contains('yearly')) {
      const months = [
        'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
        'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
      ];
      final cols = area.width > area.height ? 4 : 3;
      final rows = 12 ~/ cols;
      final g = l.gridGap;
      final cellW = (area.width - g * (cols - 1)) / cols;
      final cellH = (area.height - g * (rows - 1)) / rows;
      for (int i = 0; i < 12; i++) {
        final r = i ~/ cols;
        final c = i % cols;
        final rect = Rect.fromLTWH(
          area.left + c * (cellW + g),
          area.top + r * (cellH + g),
          cellW,
          cellH,
        );
        canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(l.radius)), boxPaint);
        _drawBoxHeaderBand(canvas, rect, months[i], l, fillPaint, boxPaint);
      }
    } else if (id.contains('daily') ||
        id == 'time_blocking_planner' ||
        id == 'appointment_planner') {
      final splitGap = l.gridGap;
      final leftW = area.width * 0.54;
      final leftRect = Rect.fromLTWH(area.left, area.top, leftW, area.height);
      final rightRect = Rect.fromLTWH(
        leftRect.right + splitGap,
        area.top,
        math.max(24, area.right - leftRect.right - splitGap),
        area.height,
      );

      // Left column: Hourly schedule evenly distributed from 06:00 to 21:00
      canvas.drawRRect(RRect.fromRectAndRadius(leftRect, Radius.circular(l.radius)), boxPaint);
      final bandH = _drawBoxHeaderBand(canvas, leftRect, 'HOURLY SCHEDULE', l, fillPaint, boxPaint);
      final schedTop = leftRect.top + bandH;
      const startHour = 6;
      const endHour = 21;
      const hourCount = endHour - startHour + 1;
      final rowH = (leftRect.bottom - schedTop) / hourCount;
      final timeColW = (44.0 * l.u).clamp(16.0, 56.0);
      for (int i = 0; i < hourCount; i++) {
        final y = schedTop + i * rowH;
        if (i > 0) {
          canvas.drawLine(Offset(leftRect.left, y), Offset(leftRect.right, y), subtleRule);
        }
        final h = startHour + i;
        _drawLabelCentered(
          canvas,
          '${h.toString().padLeft(2, '0')}:00',
          Rect.fromLTWH(leftRect.left, y, timeColW, rowH),
          accentColor.withValues(alpha: 0.78),
          fontSize: (l.smallLabelSize * 0.92).clamp(3.8, 10.5),
        );
      }
      canvas.drawLine(
        Offset(leftRect.left + timeColW, schedTop),
        Offset(leftRect.left + timeColW, leftRect.bottom),
        subtleRule,
      );

      // Right column: Top Priorities + To-Do + Notes stacked cleanly
      final prioH = rightRect.height * 0.24;
      final todoH = rightRect.height * 0.42;
      final prioRect = Rect.fromLTWH(rightRect.left, rightRect.top, rightRect.width, prioH);
      final todoRect = Rect.fromLTWH(rightRect.left, prioRect.bottom + splitGap, rightRect.width, todoH - splitGap);
      final notesRect = Rect.fromLTRB(rightRect.left, todoRect.bottom + splitGap, rightRect.right, rightRect.bottom);
      for (final section in [
        (prioRect, 'TOP 3 PRIORITIES'),
        (todoRect, 'TASKS'),
        (notesRect, 'NOTES & REFLECTION'),
      ]) {
        canvas.drawRRect(RRect.fromRectAndRadius(section.$1, Radius.circular(l.radius)), boxPaint);
        final bh = _drawBoxHeaderBand(canvas, section.$1, section.$2, l, fillPaint, boxPaint);
        final innerTop = section.$1.top + bh;
        final step = (28.0 * l.u).clamp(8.0, 34.0);
        for (double y = innerTop + step; y < section.$1.bottom - step * 0.25; y += step) {
          canvas.drawLine(
            Offset(section.$1.left + l.cellPad, y),
            Offset(section.$1.right - l.cellPad, y),
            subtleRule,
          );
        }
      }
    } else if (id == 'to_do_list' ||
        id == 'task_tracker' ||
        id == 'assignment_tracker') {
      canvas.drawRRect(RRect.fromRectAndRadius(area, Radius.circular(l.radius)), boxPaint);
      final bandH = _drawBoxHeaderBand(
        canvas,
        area,
        id == 'assignment_tracker' ? 'COURSE / ASSIGNMENT / DUE DATE' : 'ACTION ITEMS',
        l,
        fillPaint,
        boxPaint,
      );
      final listTop = area.top + bandH;
      final targetRowH = (36.0 * l.u).clamp(12.0, 44.0);
      final rowCount = ((area.bottom - listTop) / targetRowH).floor().clamp(6, 28);
      final rowH = (area.bottom - listTop) / rowCount;
      final cbSize = (rowH * 0.44).clamp(4.5, 17.0);
      for (int r = 0; r < rowCount; r++) {
        final top = listTop + r * rowH;
        final cbRect = Rect.fromLTWH(
          area.left + l.cellPad,
          top + (rowH - cbSize) * 0.5,
          cbSize,
          cbSize,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(cbRect, Radius.circular((3.5 * l.u).clamp(1.2, 4.5))),
          boxPaint,
        );
        if (r < rowCount - 1) {
          canvas.drawLine(
            Offset(cbRect.right + l.cellPad * 0.9, top + rowH),
            Offset(area.right - l.cellPad, top + rowH),
            subtleRule,
          );
        }
      }
    } else if (id == 'goal_planner' ||
        id == 'project_planner' ||
        id == 'study_planner' ||
        id == 'exam_preparation_planner' ||
        id == 'focus_session_planner' ||
        id == 'productivity_dashboard' ||
        id == 'health_and_wellness_journal' ||
        id == 'travel_planner') {
      final titles = switch (id) {
        'goal_planner' => ['MAIN GOAL', 'MILESTONES', 'ACTION STEPS', 'DEADLINE & REVIEW'],
        'project_planner' => ['SCOPE & OBJECTIVES', 'DELIVERABLES', 'RISKS / BLOCKERS', 'SPRINT MILESTONES'],
        'study_planner' => ['SUBJECTS', 'SPACED REPETITION', 'PRACTICE PROBLEMS', 'KEY TAKEAWAYS'],
        'exam_preparation_planner' => ['TOPIC CHECKLIST', 'WEAK AREAS', 'MOCK SCORES', 'COUNTDOWN PLAN'],
        'focus_session_planner' => ['SESSION TARGET', 'POMODORO BLOCKS', 'DISTRACTION LOG', 'OUTCOME REVIEW'],
        'productivity_dashboard' => ['TOP OUTCOMES', 'KEY METRICS', 'ENERGY TRACKER', 'NEXT ACTIONS'],
        'health_and_wellness_journal' => ['SLEEP & HYDRATION', 'MOVEMENT / WORKOUT', 'NUTRITION', 'MOOD & REFLECTION'],
        _ => ['ITINERARY', 'RESERVATIONS', 'PACKING CHECKLIST', 'TRAVEL NOTES'],
      };
      const cols = 2;
      const rows = 2;
      final g = l.gridGap;
      final cellW = (area.width - g) / cols;
      final cellH = (area.height - g) / rows;
      for (int i = 0; i < 4; i++) {
        final r = i ~/ 2;
        final c = i % 2;
        final rect = Rect.fromLTWH(
          area.left + c * (cellW + g),
          area.top + r * (cellH + g),
          cellW,
          cellH,
        );
        canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(l.radius)), boxPaint);
        final bh = _drawBoxHeaderBand(canvas, rect, titles[i], l, fillPaint, boxPaint);
        final step = (28.0 * l.u).clamp(8.0, 34.0);
        for (double y = rect.top + bh + step; y < rect.bottom - step * 0.25; y += step) {
          canvas.drawLine(
            Offset(rect.left + l.cellPad, y),
            Offset(rect.right - l.cellPad, y),
            subtleRule,
          );
        }
      }
    }
  }

  /// Draws a tinted top header band inside [box] with vertically centered label,
  /// returning the band height so subsequent rows start strictly below it.
  double _drawBoxHeaderBand(
    Canvas canvas,
    Rect box,
    String title,
    _PageLayout l,
    Paint fillPaint,
    Paint borderPaint,
  ) {
    final maxBandH = math.max(1.0, math.min(30.0, box.height * 0.42));
    final bandH = (24.0 * l.u).clamp(math.min(8.5, maxBandH), maxBandH).toDouble();
    final bandRect = Rect.fromLTWH(box.left, box.top, box.width, bandH);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        bandRect,
        topLeft: Radius.circular(l.radius),
        topRight: Radius.circular(l.radius),
      ),
      fillPaint,
    );
    canvas.drawLine(
      Offset(bandRect.left, bandRect.bottom),
      Offset(bandRect.right, bandRect.bottom),
      borderPaint,
    );
    _drawLabelCenteredY(
      canvas,
      title,
      bandRect.deflate(l.cellPad * 0.7),
      accentColor,
      fontSize: l.smallLabelSize,
    );
    return bandH;
  }

  void _drawLabelCenteredY(
    Canvas canvas,
    String text,
    Rect bounds,
    Color color, {
    required double fontSize,
    bool alignRight = false,
  }) {
    if (bounds.width <= 4 || bounds.height <= 4) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: bounds.width);
    final dx = alignRight ? bounds.right - tp.width : bounds.left;
    final dy = bounds.top + (bounds.height - tp.height) * 0.5;
    tp.paint(canvas, Offset(dx, dy));
  }

  void _drawLabelCentered(
    Canvas canvas,
    String text,
    Rect bounds,
    Color color, {
    required double fontSize,
  }) {
    if (bounds.width <= 4 || bounds.height <= 4) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
      textAlign: TextAlign.center,
    )..layout(maxWidth: bounds.width);
    final dx = bounds.left + (bounds.width - tp.width) * 0.5;
    final dy = bounds.top + (bounds.height - tp.height) * 0.5;
    tp.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(covariant PaperBackgroundPainter oldDelegate) {
    return oldDelegate.paperType != paperType ||
        oldDelegate.paperColor != paperColor ||
        oldDelegate.templateId != templateId ||
        oldDelegate.accentColor != accentColor;
  }
}
