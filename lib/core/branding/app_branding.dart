import 'package:flutter/material.dart';

/// Shared brand identity system for the "by Utsav" personal productivity suite.
///
/// Designed for visual cohesion across:
/// - Notes by Utsav
/// - Todo by Utsav
/// - Planner by Utsav
/// - Focus by Utsav
/// - Files by Utsav
class UtsavBrand {
  UtsavBrand._();

  static const String appName = 'Notes by Utsav';
  static const String shortName = 'Notes';
  static const String developerLine = 'by Utsav';
  static const String developerName = 'Utsav';
  static const String applicationId = 'com.utsav.notesbyutsav';
  static const String appVersion = '1.2.1';
  static const String repositoryUrl = 'https://github.com/siwakotiutsav/notes-by-utsav';

  // Core signature palette shared across the "by Utsav" family
  static const Color obsidian = Color(0xFF151A30);
  static const Color obsidianLight = Color(0xFF1E2440);
  static const Color ivory = Color(0xFFF7F5F0);
  static const Color warmPaper = Color(0xFFFCFBF7);
  static const Color indigoInk = Color(0xFF4E68F5);
  static const Color amberNib = Color(0xFFE2A44D);
  static const Color sageGreen = Color(0xFF2E7D6B);
  static const Color terracotta = Color(0xFFC8644B);

  static const List<String> suiteApps = [
    'Notes by Utsav',
    'Todo by Utsav',
    'Planner by Utsav',
    'Focus by Utsav',
    'Files by Utsav',
  ];
}

/// Customizable accent color presets for Notes by Utsav.
enum BrandAccent {
  indigoSlate('Indigo Slate', Color(0xFF4E68F5)),
  forestSage('Forest Sage', Color(0xFF2E7D6B)),
  terracottaClay('Terracotta Clay', Color(0xFFC8644B)),
  oceanTeal('Ocean Teal', Color(0xFF1D7A8A)),
  royalPlum('Royal Plum', Color(0xFF7B4DA8)),
  warmAmber('Warm Amber', Color(0xFFC98524)),
  crimsonInk('Crimson Ink', Color(0xFFB83B5E)),
  midnightGraphite('Midnight Graphite', Color(0xFF3F4C6B));

  const BrandAccent(this.label, this.color);
  final String label;
  final Color color;

  static BrandAccent fromName(String? name) {
    return BrandAccent.values.firstWhere(
      (e) => e.name == name,
      orElse: () => BrandAccent.indigoSlate,
    );
  }
}

/// Original geometric emblem widget matching the Android adaptive launcher icon.
class UtsavBrandLogo extends StatelessWidget {
  const UtsavBrandLogo({super.key, this.size = 44, this.borderRadius = 12});

  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _UtsavLogoPainter()),
      ),
    );
  }
}

class _UtsavLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF1E2440), Color(0xFF151A30), Color(0xFF0E1224)],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), bgPaint);

    // Folio card
    final folioPath = Path()
      ..moveTo(w * 0.28, h * 0.24)
      ..lineTo(w * 0.60, h * 0.24)
      ..lineTo(w * 0.72, h * 0.36)
      ..lineTo(w * 0.72, h * 0.74)
      ..quadraticBezierTo(w * 0.72, h * 0.78, w * 0.68, h * 0.78)
      ..lineTo(w * 0.32, h * 0.78)
      ..quadraticBezierTo(w * 0.28, h * 0.78, w * 0.28, h * 0.74)
      ..close();
    canvas.drawPath(folioPath, Paint()..color = UtsavBrand.ivory);

    // Folded corner
    final foldPath = Path()
      ..moveTo(w * 0.60, h * 0.24)
      ..lineTo(w * 0.60, h * 0.36)
      ..lineTo(w * 0.72, h * 0.36)
      ..close();
    canvas.drawPath(foldPath, Paint()..color = const Color(0xFFD9D4C8));

    // Ruled lines
    final linePaint = Paint()
      ..color = const Color(0xFFCBD2E1)
      ..strokeWidth = (w * 0.024).clamp(1.0, 4.0)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.36, h * 0.43), Offset(w * 0.56, h * 0.43), linePaint);
    canvas.drawLine(Offset(w * 0.36, h * 0.52), Offset(w * 0.53, h * 0.52), linePaint);
    canvas.drawLine(Offset(w * 0.36, h * 0.61), Offset(w * 0.48, h * 0.61), linePaint);

    // Amber stylus nib
    final nibPath = Path()
      ..moveTo(w * 0.68, h * 0.42)
      ..lineTo(w * 0.75, h * 0.49)
      ..lineTo(w * 0.58, h * 0.66)
      ..lineTo(w * 0.49, h * 0.68)
      ..lineTo(w * 0.51, h * 0.59)
      ..close();
    canvas.drawPath(nibPath, Paint()..color = UtsavBrand.amberNib);

    // Signature indigo swoosh
    final swooshPath = Path()
      ..moveTo(w * 0.36, h * 0.68)
      ..quadraticBezierTo(w * 0.42, h * 0.72, w * 0.48, h * 0.68);
    canvas.drawPath(
      swooshPath,
      Paint()
        ..color = UtsavBrand.indigoInk
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * 0.03).clamp(1.4, 5.0)
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
