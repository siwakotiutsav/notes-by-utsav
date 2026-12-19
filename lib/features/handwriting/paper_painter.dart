import 'package:flutter/material.dart';
import '../../core/models/models.dart';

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

  @override
  void paint(Canvas canvas, Size size) {
    final isDark = paperType == PaperType.darkPaper ||
        paperColor.computeLuminance() < 0.25;
    final bg = paperType == PaperType.darkPaper
        ? const Color(0xFF171B26)
        : paperColor;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), Paint()..color = bg);

    final lineColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFF94A3B8).withValues(alpha: 0.36);
    final marginColor = isDark
        ? const Color(0xFFF87171).withValues(alpha: 0.35)
        : const Color(0xFFEF4444).withValues(alpha: 0.30);
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.0;

    // 1. Base paper pattern
    switch (paperType) {
      case PaperType.blank:
      case PaperType.coloredPaper:
      case PaperType.customPdf:
        break;
      case PaperType.darkPaper:
        _drawDotGrid(canvas, size, 28, lineColor);
        break;
      case PaperType.ruled:
        _drawRuled(canvas, size, 32, 84, linePaint, marginColor);
        break;
      case PaperType.wideRuled:
        _drawRuled(canvas, size, 40, 88, linePaint, marginColor);
        break;
      case PaperType.collegeRuled:
        _drawRuled(canvas, size, 26, 76, linePaint, marginColor);
        break;
      case PaperType.graph:
        _drawGrid(canvas, size, 24, lineColor);
        break;
      case PaperType.dotGrid:
        _drawDotGrid(canvas, size, 26, lineColor);
        break;
      case PaperType.cornell:
        _drawCornell(canvas, size, linePaint, accentColor);
        break;
      case PaperType.musicStaff:
        _drawMusicStaff(canvas, size, linePaint);
        break;
    }

    // 2. Specialized structured template overlays
    if (templateId != null && templateId!.isNotEmpty) {
      _drawTemplateOverlay(canvas, size, templateId!, isDark);
    }
  }

  void _drawRuled(
    Canvas canvas,
    Size size,
    double spacing,
    double topMargin,
    Paint linePaint,
    Color marginColor,
  ) {
    for (double y = topMargin; y < size.height - 24; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    canvas.drawLine(
      Offset(size.width * 0.11, 0),
      Offset(size.width * 0.11, size.height),
      Paint()
        ..color = marginColor
        ..strokeWidth = 1.2,
    );
  }

  void _drawGrid(Canvas canvas, Size size, double step, Color color) {
    final minor = Paint()
      ..color = color.withValues(alpha: 0.25)
      ..strokeWidth = 0.8;
    final major = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..strokeWidth = 1.2;
    int idx = 0;
    for (double x = step; x < size.width; x += step) {
      idx++;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), idx % 5 == 0 ? major : minor);
    }
    idx = 0;
    for (double y = step; y < size.height; y += step) {
      idx++;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), idx % 5 == 0 ? major : minor);
    }
  }

  void _drawDotGrid(Canvas canvas, Size size, double step, Color color) {
    final p = Paint()..color = color.withValues(alpha: 0.65);
    for (double y = step; y < size.height; y += step) {
      for (double x = step; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.35, p);
      }
    }
  }

  void _drawCornell(Canvas canvas, Size size, Paint linePaint, Color accent) {
    final headerY = size.height * 0.11;
    final summaryY = size.height * 0.82;
    final cueX = size.width * 0.28;
    final divider = Paint()
      ..color = accent.withValues(alpha: 0.55)
      ..strokeWidth = 1.8;

    canvas.drawLine(Offset(0, headerY), Offset(size.width, headerY), divider);
    canvas.drawLine(Offset(cueX, headerY), Offset(cueX, summaryY), divider);
    canvas.drawLine(Offset(0, summaryY), Offset(size.width, summaryY), divider);

    for (double y = headerY + 30; y < summaryY - 12; y += 30) {
      canvas.drawLine(Offset(cueX + 12, y), Offset(size.width - 20, y), linePaint);
    }
    for (double y = summaryY + 30; y < size.height - 20; y += 30) {
      canvas.drawLine(Offset(24, y), Offset(size.width - 24, y), linePaint);
    }

    _drawLabel(canvas, 'TOPIC / DATE', const Offset(28, 28), accent);
    _drawLabel(canvas, 'CUES & QUESTIONS', Offset(24, headerY + 10), accent);
    _drawLabel(canvas, 'NOTES', Offset(cueX + 16, headerY + 10), accent);
    _drawLabel(canvas, 'SUMMARY', Offset(24, summaryY + 10), accent);
  }

  void _drawMusicStaff(Canvas canvas, Size size, Paint linePaint) {
    const double staffGap = 10;
    const double groupGap = 96;
    for (double top = 84; top < size.height - 60; top += groupGap) {
      for (int i = 0; i < 5; i++) {
        final y = top + i * staffGap;
        canvas.drawLine(Offset(42, y), Offset(size.width - 42, y), linePaint);
      }
    }
  }

  void _drawTemplateOverlay(
    Canvas canvas,
    Size size,
    String id,
    bool isDark,
  ) {
    final borderColor = accentColor.withValues(alpha: isDark ? 0.45 : 0.35);
    final boxPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final fillPaint = Paint()
      ..color = accentColor.withValues(alpha: isDark ? 0.12 : 0.06)
      ..style = PaintingStyle.fill;

    // Header banner for structured templates
    if (id != 'dot_grid' && id != 'blank_sketchbook') {
      final headerRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(28, 22, size.width - 56, 46),
        const Radius.circular(10),
      );
      canvas.drawRRect(headerRect, fillPaint);
      canvas.drawRRect(headerRect, boxPaint);
      _drawLabel(
        canvas,
        id.replaceAll('_', ' ').toUpperCase(),
        const Offset(42, 38),
        accentColor,
        fontSize: 13,
      );
    }

    // Layout-specific vector blocks
    if (id == 'priority_matrix') {
      final area = Rect.fromLTWH(32, 92, size.width - 64, size.height - 128);
      canvas.drawRect(area, boxPaint);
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
      _drawLabel(canvas, 'URGENT & IMPORTANT', area.topLeft + const Offset(12, 12), accentColor);
      _drawLabel(canvas, 'SCHEDULE', Offset(area.center.dx + 12, area.top + 12), accentColor);
      _drawLabel(canvas, 'DELEGATE', Offset(area.left + 12, area.center.dy + 12), accentColor);
      _drawLabel(canvas, 'ELIMINATE / LATER', area.center + const Offset(12, 12), accentColor);
    } else if (id == 'storyboard') {
      final cols = 2;
      final rows = 3;
      final pad = 28.0;
      final cellW = (size.width - pad * (cols + 1)) / cols;
      final cellH = (size.height - 120 - pad * (rows + 1)) / rows;
      int panel = 1;
      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final rect = Rect.fromLTWH(
            pad + c * (cellW + pad),
            92 + r * (cellH + pad),
            cellW,
            cellH * 0.72,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(8)),
            boxPaint,
          );
          _drawLabel(canvas, 'SCENE $panel', rect.topLeft + const Offset(8, 8), accentColor);
          panel++;
        }
      }
    } else if (id == 'mind_map' || id == 'brainstorming_canvas') {
      final center = Offset(size.width / 2, size.height / 2);
      canvas.drawOval(
        Rect.fromCenter(center: center, width: 170, height: 96),
        fillPaint,
      );
      canvas.drawOval(
        Rect.fromCenter(center: center, width: 170, height: 96),
        boxPaint,
      );
      _drawLabel(canvas, 'CENTRAL IDEA', center - const Offset(48, 7), accentColor);
    } else if (id == 'habit_tracker') {
      final top = 96.0;
      final left = 32.0;
      final w = size.width - 64;
      final rowH = 34.0;
      for (int r = 0; r < 14; r++) {
        final y = top + r * rowH;
        canvas.drawLine(Offset(left, y), Offset(left + w, y), boxPaint);
      }
      final habitCol = left + w * 0.34;
      canvas.drawLine(Offset(habitCol, top), Offset(habitCol, top + 13 * rowH), boxPaint);
      final dayW = (w * 0.66) / 7;
      const days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
      for (int d = 0; d < 7; d++) {
        final x = habitCol + d * dayW;
        canvas.drawLine(Offset(x, top), Offset(x, top + 13 * rowH), boxPaint);
        _drawLabel(canvas, days[d], Offset(x + dayW * 0.38, top + 10), accentColor);
      }
      _drawLabel(canvas, 'HABIT', Offset(left + 12, top + 10), accentColor);
    } else if (id == 'budget_planner' || id == 'expense_tracker') {
      final top = 96.0;
      final left = 32.0;
      final w = size.width - 64;
      final colPositions = [left, left + w * 0.16, left + w * 0.58, left + w * 0.78, left + w];
      const headers = ['DATE', 'DESCRIPTION', 'CATEGORY', 'AMOUNT'];
      for (int i = 0; i < headers.length; i++) {
        _drawLabel(canvas, headers[i], Offset(colPositions[i] + 8, top + 8), accentColor);
      }
      for (final x in colPositions) {
        canvas.drawLine(Offset(x, top), Offset(x, size.height - 48), boxPaint);
      }
      for (double y = top; y <= size.height - 48; y += 34) {
        canvas.drawLine(Offset(left, y), Offset(left + w, y), boxPaint);
      }
    } else if (id == 'physics_notebook' ||
        id == 'mathematics_notebook' ||
        id == 'engineering_graph_paper') {
      // Coordinate axes inset in top-right quadrant for scientific derivations
      final origin = Offset(size.width * 0.76, 210);
      final axisPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.6)
        ..strokeWidth = 1.5;
      canvas.drawLine(origin + const Offset(-90, 0), origin + const Offset(90, 0), axisPaint);
      canvas.drawLine(origin + const Offset(0, -90), origin + const Offset(0, 90), axisPaint);
      _drawLabel(canvas, 'GIVEN / EQUATIONS', const Offset(36, 92), accentColor);
      _drawLabel(canvas, 'DERIVATION', const Offset(36, 330), accentColor);
    } else if (id.contains('weekly') || id == 'personal_schedule') {
      final cols = 2;
      final rows = 4;
      final pad = 18.0;
      final cellW = (size.width - 56 - pad) / cols;
      final cellH = (size.height - 130 - pad * 3) / rows;
      const labels = [
        'MONDAY',
        'TUESDAY',
        'WEDNESDAY',
        'THURSDAY',
        'FRIDAY',
        'SATURDAY',
        'SUNDAY',
        'NOTES & GOALS'
      ];
      int idx = 0;
      for (int r = 0; r < rows; r++) {
        for (int c = 0; c < cols; c++) {
          final rect = Rect.fromLTWH(
            28 + c * (cellW + pad),
            88 + r * (cellH + pad),
            cellW,
            cellH,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(10)),
            boxPaint,
          );
          _drawLabel(canvas, labels[idx++], rect.topLeft + const Offset(10, 8), accentColor);
        }
      }
    } else if (id.contains('monthly')) {
      final top = 96.0;
      final left = 28.0;
      final w = size.width - 56;
      final h = size.height - 180;
      final colW = w / 7;
      final rowH = h / 5;
      const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
      for (int c = 0; c < 7; c++) {
        _drawLabel(canvas, days[c], Offset(left + c * colW + 8, top - 18), accentColor);
        canvas.drawLine(Offset(left + c * colW, top), Offset(left + c * colW, top + h), boxPaint);
      }
      canvas.drawLine(Offset(left + w, top), Offset(left + w, top + h), boxPaint);
      for (int r = 0; r <= 5; r++) {
        canvas.drawLine(Offset(left, top + r * rowH), Offset(left + w, top + r * rowH), boxPaint);
      }
    } else if (id.contains('yearly')) {
      const months = [
        'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
        'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'
      ];
      final cellW = (size.width - 80) / 3;
      final cellH = (size.height - 160) / 4;
      for (int i = 0; i < 12; i++) {
        final r = i ~/ 3;
        final c = i % 3;
        final rect = Rect.fromLTWH(28 + c * (cellW + 12), 90 + r * (cellH + 12), cellW, cellH);
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), boxPaint);
        _drawLabel(canvas, months[i], rect.topLeft + const Offset(8, 6), accentColor);
      }
    } else if (id.contains('daily') || id == 'time_blocking_planner' || id == 'appointment_planner') {
      final splitX = size.width * 0.54;
      canvas.drawLine(Offset(splitX, 88), Offset(splitX, size.height - 32), boxPaint);
      _drawLabel(canvas, 'HOURLY SCHEDULE', const Offset(32, 92), accentColor);
      _drawLabel(canvas, 'PRIORITIES & TASKS', Offset(splitX + 16, 92), accentColor);
      for (int h = 6; h <= 21; h++) {
        final y = 124.0 + (h - 6) * 56.0;
        if (y > size.height - 40) break;
        _drawLabel(canvas, '${h.toString().padLeft(2, '0')}:00', Offset(32, y - 6), accentColor.withValues(alpha: 0.7), fontSize: 10);
        canvas.drawLine(Offset(76, y), Offset(splitX - 14, y), boxPaint);
      }
    } else if (id == 'to_do_list' || id == 'task_tracker' || id == 'assignment_tracker') {
      for (double y = 104; y < size.height - 48; y += 36) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(34, y, 16, 16), const Radius.circular(4)),
          boxPaint,
        );
        canvas.drawLine(Offset(62, y + 16), Offset(size.width - 34, y + 16), boxPaint);
      }
    }
  }

  void _drawLabel(
    Canvas canvas,
    String text,
    Offset offset,
    Color color, {
    double fontSize = 11,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant PaperBackgroundPainter oldDelegate) {
    return oldDelegate.paperType != paperType ||
        oldDelegate.paperColor != paperColor ||
        oldDelegate.templateId != templateId ||
        oldDelegate.accentColor != accentColor;
  }
}
