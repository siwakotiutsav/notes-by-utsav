import 'dart:io';
import 'package:flutter/material.dart';

class CoverPreset {
  const CoverPreset({
    required this.id,
    required this.name,
    required this.primaryColor,
    required this.secondaryColor,
    required this.pattern,
  });

  final String id;
  final String name;
  final int primaryColor;
  final int secondaryColor;
  final String pattern;
}

/// Original sculpted notebook covers designed specifically for Notes by Utsav.
class NotebookCoverCatalog {
  NotebookCoverCatalog._();

  static const List<CoverPreset> presets = [
    CoverPreset(
      id: 'obsidian_grid',
      name: 'Obsidian Architectural',
      primaryColor: 0xFF151A30,
      secondaryColor: 0xFF28325C,
      pattern: 'grid',
    ),
    CoverPreset(
      id: 'indigo_linen',
      name: 'Indigo Linen',
      primaryColor: 0xFF394FC4,
      secondaryColor: 0xFF223080,
      pattern: 'stripe',
    ),
    CoverPreset(
      id: 'sage_botanical',
      name: 'Forest Sage',
      primaryColor: 0xFF2E7D6B,
      secondaryColor: 0xFF1B5246,
      pattern: 'arc',
    ),
    CoverPreset(
      id: 'terracotta_studio',
      name: 'Terracotta Studio',
      primaryColor: 0xFFC8644B,
      secondaryColor: 0xFF8F3E2B,
      pattern: 'minimal',
    ),
    CoverPreset(
      id: 'amber_folio',
      name: 'Amber Leatherette',
      primaryColor: 0xFFC98524,
      secondaryColor: 0xFF8B5811,
      pattern: 'stripe',
    ),
    CoverPreset(
      id: 'plum_research',
      name: 'Royal Plum',
      primaryColor: 0xFF6B3FA0,
      secondaryColor: 0xFF422269,
      pattern: 'grid',
    ),
    CoverPreset(
      id: 'ocean_teal',
      name: 'Ocean Teal',
      primaryColor: 0xFF1D7A8A,
      secondaryColor: 0xFF104F5B,
      pattern: 'arc',
    ),
    CoverPreset(
      id: 'ivory_classic',
      name: 'Warm Ivory',
      primaryColor: 0xFFEFECE3,
      secondaryColor: 0xFFD9D2C0,
      pattern: 'minimal',
    ),
  ];

  static CoverPreset byId(String id) {
    return presets.firstWhere(
      (c) => c.id == id,
      orElse: () => presets.first,
    );
  }
}

class NotebookCoverWidget extends StatelessWidget {
  const NotebookCoverWidget({
    super.key,
    required this.title,
    required this.coverId,
    required this.coverColorValue,
    this.customCoverPath,
    this.isPdf = false,
    this.isFavorite = false,
    this.pageCount = 1,
  });

  final String title;
  final String coverId;
  final int coverColorValue;
  final String? customCoverPath;
  final bool isPdf;
  final bool isFavorite;
  final int pageCount;

  @override
  Widget build(BuildContext context) {
    final preset = NotebookCoverCatalog.byId(coverId);
    final baseColor = Color(coverColorValue);
    final isLight = baseColor.computeLuminance() > 0.65;
    final textColor = isLight ? const Color(0xFF151A30) : Colors.white;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (customCoverPath != null && File(customCoverPath!).existsSync())
              Image.file(File(customCoverPath!), fit: BoxFit.cover)
            else
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      baseColor,
                      Color.lerp(baseColor, Colors.black, 0.25) ??
                          Color(preset.secondaryColor),
                    ],
                  ),
                ),
              ),
            // Left spine accent strip
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 12,
              child: Container(
                color: Colors.black.withValues(alpha: isLight ? 0.10 : 0.24),
              ),
            ),
            // Geometric cover motif
            Positioned(
              right: -24,
              bottom: -24,
              child: Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: textColor.withValues(alpha: 0.14),
                    width: 14,
                  ),
                ),
              ),
            ),
            // Content
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (isPdf)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'PDF',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        )
                      else
                        Container(
                          width: 24,
                          height: 4,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE2A44D),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      if (isFavorite)
                        const Icon(
                          Icons.star_rounded,
                          color: Color(0xFFE2A44D),
                          size: 18,
                        ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$pageCount ${pageCount == 1 ? 'page' : 'pages'}',
                    style: TextStyle(
                      color: textColor.withValues(alpha: 0.72),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
