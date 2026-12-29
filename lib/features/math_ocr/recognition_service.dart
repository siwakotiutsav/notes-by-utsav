import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as ml_ink;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart'
    as ml_text;
import '../../core/models/models.dart';

class RecognitionResult {
  const RecognitionResult({
    required this.success,
    required this.text,
    this.latex,
    this.candidates = const [],
    required this.engineName,
    required this.statusMessage,
  });

  final bool success;
  final String text;
  final String? latex;
  final List<String> candidates;
  final String engineName;
  final String statusMessage;
}

/// Metrics describing the ruled/grid lines of a page for baseline snapping.
class RuledLineMetrics {
  const RuledLineMetrics({
    required this.isLined,
    required this.lineHeight,
    required this.firstLineY,
  });

  final bool isLined;
  final double lineHeight;
  final double firstLineY;
}

/// Vertical cluster of strokes representing one handwritten line.
class HandwritingLineCluster {
  const HandwritingLineCluster({
    required this.strokes,
    required this.bounds,
    required this.midY,
  });

  final List<StrokeModel> strokes;
  final Rect bounds;
  final double midY;
}

/// Computed position and font size for a converted typed-text block.
class AlignedTextPlacement {
  const AlignedTextPlacement({
    required this.origin,
    required this.fontSize,
    required this.snappedBaselineY,
    required this.isSnappedToLine,
  });

  final Offset origin;
  final double fontSize;
  final double snappedBaselineY;
  final bool isSnappedToLine;
}

/// Recognition output for a single clustered handwritten line, including top
/// ranked ML Kit candidates for one-tap quick-fix swapping.
class LineRecognitionResult {
  const LineRecognitionResult({
    required this.lineIndex,
    required this.strokes,
    required this.bounds,
    required this.candidates,
    required this.placement,
  });

  final int lineIndex;
  final List<StrokeModel> strokes;
  final Rect bounds;
  final List<String> candidates;
  final AlignedTextPlacement placement;

  String get bestText => candidates.isNotEmpty ? candidates.first : '';
}

class PageHandwritingConversionResult {
  const PageHandwritingConversionResult({
    required this.success,
    required this.lines,
    required this.engineName,
    required this.statusMessage,
    this.modelDownloadRequired = false,
  });

  final bool success;
  final List<LineRecognitionResult> lines;
  final String engineName;
  final String statusMessage;
  final bool modelDownloadRequired;
}

/// Pure, unit-testable line-grouping and ruled-line baseline snapping math.
class HandwritingLineLayoutEngine {
  HandwritingLineLayoutEngine._();

  /// Computes ruled line spacing and first-line Y coordinate matching
  /// `PaperBackgroundPainter` so converted text baselines align accurately.
  static RuledLineMetrics computeRuledLineMetrics(
    PaperType paperType, {
    required double pageWidth,
    required double pageHeight,
  }) {
    final u = (math.min(pageWidth, pageHeight) / 794.0).clamp(0.18, 1.45);
    final mt = pageHeight * 0.028;

    switch (paperType) {
      case PaperType.ruled:
        final step = (32.0 * u).clamp(8.0, 42.0).toDouble();
        return RuledLineMetrics(
          isLined: true,
          lineHeight: step,
          firstLineY: mt + step * 0.5,
        );
      case PaperType.wideRuled:
        final step = (40.0 * u).clamp(10.0, 52.0).toDouble();
        return RuledLineMetrics(
          isLined: true,
          lineHeight: step,
          firstLineY: mt + step * 0.5,
        );
      case PaperType.collegeRuled:
        final step = (26.0 * u).clamp(7.0, 34.0).toDouble();
        return RuledLineMetrics(
          isLined: true,
          lineHeight: step,
          firstLineY: mt + step * 0.5,
        );
      case PaperType.graph:
        final step = (24.0 * u).clamp(6.0, 34.0).toDouble();
        return RuledLineMetrics(
          isLined: true,
          lineHeight: step,
          firstLineY: step,
        );
      case PaperType.cornell:
        final step = (28.0 * u).clamp(8.0, 36.0).toDouble();
        final headerH = (pageHeight * 0.046).clamp(14.0, 56.0);
        final gap = (pageHeight * 0.014).clamp(4.0, 18.0);
        final contentTop = mt + headerH + gap;
        final contentH = pageHeight - contentTop - pageHeight * 0.032;
        final headerLineY = contentTop + contentH * 0.06;
        final labelSize = (10.5 * u).clamp(4.5, 13.0);
        return RuledLineMetrics(
          isLined: true,
          lineHeight: step,
          firstLineY: headerLineY + labelSize * 2.6,
        );
      default:
        return const RuledLineMetrics(
          isLined: false,
          lineHeight: 0,
          firstLineY: 0,
        );
    }
  }

  /// Clusters strokes into horizontal writing lines by vertical midpoint `y`,
  /// sorting lines top-to-bottom and strokes left-to-right within each line.
  static List<HandwritingLineCluster> clusterStrokesIntoLines(
    List<StrokeModel> strokes, {
    double? templateLineHeight,
  }) {
    final valid = strokes.where((s) => s.points.isNotEmpty).toList();
    if (valid.isEmpty) return const [];

    double threshold;
    if (templateLineHeight != null && templateLineHeight > 0) {
      threshold = templateLineHeight * 0.65;
    } else {
      final heights = valid.map((s) => s.bounds.height).toList()..sort();
      final medianHeight = heights[heights.length ~/ 2];
      threshold = (medianHeight * 0.85).clamp(18.0, 64.0).toDouble();
    }

    // Sort all strokes by vertical midpoint first for greedy line clustering.
    final byMidY = List<StrokeModel>.from(valid)
      ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));

    final clusters = <List<StrokeModel>>[];
    final clusterMidYs = <double>[];

    for (final s in byMidY) {
      final midY = s.bounds.center.dy;
      int bestIdx = -1;
      double bestDist = double.infinity;
      for (int i = 0; i < clusterMidYs.length; i++) {
        final d = (midY - clusterMidYs[i]).abs();
        if (d <= threshold && d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      if (bestIdx >= 0) {
        clusters[bestIdx].add(s);
        // Recompute running average midpoint Y for the cluster.
        final sumY = clusters[bestIdx]
            .fold<double>(0.0, (acc, item) => acc + item.bounds.center.dy);
        clusterMidYs[bestIdx] = sumY / clusters[bestIdx].length;
      } else {
        clusters.add([s]);
        clusterMidYs.add(midY);
      }
    }

    final result = <HandwritingLineCluster>[];
    for (int i = 0; i < clusters.length; i++) {
      final lineStrokes = clusters[i]
        ..sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
      Rect union = lineStrokes.first.bounds;
      for (int j = 1; j < lineStrokes.length; j++) {
        union = union.expandToInclude(lineStrokes[j].bounds);
      }
      result.add(HandwritingLineCluster(
        strokes: lineStrokes,
        bounds: union,
        midY: clusterMidYs[i],
      ));
    }

    result.sort((a, b) => a.midY.compareTo(b.midY));
    return result;
  }

  /// Produces strictly monotonically increasing integer millisecond timestamps
  /// across a list of strokes so ML Kit Digital Ink never rejects or misreads
  /// strokes due to duplicate, zero, or out-of-order `t` values.
  static List<List<StrokePoint>> normalizeMonotonicTimestamps(
    List<StrokeModel> strokes, {
    int minPointStepMs = 2,
    int strokeGapMs = 25,
  }) {
    final normalized = <List<StrokePoint>>[];
    int lastT = 0;

    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      if (lastT > 0) {
        lastT += strokeGapMs;
      }
      final outPts = <StrokePoint>[];
      for (final pt in s.points) {
        final rawT = pt.timestampMs;
        final nextT = (rawT > lastT) ? rawT : (lastT + minPointStepMs);
        lastT = nextT;
        outPts.add(StrokePoint(
          x: pt.x.isFinite ? pt.x : 0.0,
          y: pt.y.isFinite ? pt.y : 0.0,
          pressure: pt.pressure,
          tilt: pt.tilt,
          orientation: pt.orientation,
          timestampMs: nextT,
        ));
      }
      if (outPts.isNotEmpty) {
        normalized.add(outPts);
      }
    }
    return normalized;
  }

  /// Snaps a converted text block's baseline onto the nearest ruled line on
  /// lined/grid templates with `fontSize = lineHeight * 0.65`, or places it at
  /// the original stroke bounding-box origin on blank pages.
  static AlignedTextPlacement snapTextBlockToLine({
    required Rect strokeBounds,
    required PaperType paperType,
    required double pageWidth,
    required double pageHeight,
    double defaultFontSize = 18.0,
  }) {
    final metrics = computeRuledLineMetrics(
      paperType,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
    );

    if (!metrics.isLined || metrics.lineHeight <= 0) {
      return AlignedTextPlacement(
        origin: Offset(strokeBounds.left, strokeBounds.top),
        fontSize: defaultFontSize,
        snappedBaselineY: strokeBounds.bottom,
        isSnappedToLine: false,
      );
    }

    final fontSize = (metrics.lineHeight * 0.65).clamp(11.0, 28.0).toDouble();
    // Snap the stroke's bottom (baseline proxy) to the nearest ruled line Y.
    final rawIndex =
        ((strokeBounds.bottom - metrics.firstLineY) / metrics.lineHeight).round();
    final lineIndex = math.max(0, rawIndex);
    final snappedBaselineY = metrics.firstLineY + lineIndex * metrics.lineHeight;
    // Position top of text box so baseline sits directly ON the ruled line.
    final textTopY = math.max(4.0, snappedBaselineY - fontSize * 1.12);

    return AlignedTextPlacement(
      origin: Offset(strokeBounds.left, textTopY),
      fontSize: fontSize,
      snappedBaselineY: snappedBaselineY,
      isSnappedToLine: true,
    );
  }
}

/// On-device Handwriting-to-Text, Image-OCR, and Equation-to-LaTeX recognition.
///
/// Uses Google ML Kit Digital Ink Recognition & Text Recognition on Android.
/// Reports honest status when models are not downloaded or running on desktop/CI;
/// never fabricates fake recognition results.
class HandwritingRecognitionService {
  HandwritingRecognitionService._();

  static const String defaultLanguageCode = 'en';

  static Future<bool> isLanguageModelDownloaded({
    String languageCode = defaultLanguageCode,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final manager = ml_ink.DigitalInkRecognizerModelManager();
      return await manager.isModelDownloaded(languageCode);
    } catch (_) {
      return false;
    }
  }

  static Future<({bool success, String? errorMessage})> downloadLanguageModel({
    String languageCode = defaultLanguageCode,
  }) async {
    if (!Platform.isAndroid) {
      return (
        success: false,
        errorMessage: 'On-device Digital Ink model download is only available on Android.',
      );
    }
    try {
      final manager = ml_ink.DigitalInkRecognizerModelManager();
      if (kDebugMode) {
        debugPrint('[MLKit/DigitalInk] Downloading model "$languageCode" (isWifiRequired: false)...');
      }
      final ok = await manager.downloadModel(
        languageCode,
        isWifiRequired: false,
      );
      if (kDebugMode) {
        debugPrint('[MLKit/DigitalInk] Download "$languageCode" result=$ok');
      }
      if (!ok) {
        return (
          success: false,
          errorMessage:
              'Model download did not complete. Check your internet connection and try again.',
        );
      }
      return (success: true, errorMessage: null);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[MLKit/DigitalInk] Download "$languageCode" error: $e');
      }
      return (
        success: false,
        errorMessage:
            'Could not download offline handwriting model (device may be offline): $e',
      );
    }
  }

  static Future<({bool success, String? errorMessage})> deleteLanguageModel({
    String languageCode = defaultLanguageCode,
  }) async {
    if (!Platform.isAndroid) {
      return (
        success: false,
        errorMessage: 'On-device Digital Ink model management is only available on Android.',
      );
    }
    try {
      final manager = ml_ink.DigitalInkRecognizerModelManager();
      final ok = await manager.deleteModel(languageCode);
      if (!ok) {
        return (
          success: false,
          errorMessage: 'Could not delete the offline handwriting model.',
        );
      }
      return (success: true, errorMessage: null);
    } catch (e) {
      return (
        success: false,
        errorMessage: 'Failed to delete offline handwriting model: $e',
      );
    }
  }

  /// High-accuracy line-clustered handwriting-to-text conversion using actual
  /// S Pen stroke coordinates + timestamps, returning ranked candidates and
  /// ruled-line-snapped placements for each line.
  static Future<PageHandwritingConversionResult> recognizeLinesWithAlignment({
    required List<StrokeModel> strokes,
    required PaperType paperType,
    required double pageWidth,
    required double pageHeight,
    String languageCode = defaultLanguageCode,
  }) async {
    if (strokes.isEmpty) {
      return const PageHandwritingConversionResult(
        success: false,
        lines: [],
        engineName: 'ML Kit Digital Ink',
        statusMessage: 'Select or draw handwritten strokes first.',
      );
    }

    if (!Platform.isAndroid) {
      return const PageHandwritingConversionResult(
        success: false,
        lines: [],
        engineName: 'ML Kit Digital Ink (Android Only)',
        statusMessage:
            'On-device Digital Ink recognition runs on Android devices. Original handwriting is preserved.',
      );
    }

    try {
      final downloaded = await isLanguageModelDownloaded(
        languageCode: languageCode,
      );
      if (kDebugMode) {
        debugPrint(
          '[MLKit/DigitalInk] isModelDownloaded("$languageCode")=$downloaded, '
          'inputStrokes=${strokes.length}, paperType=${paperType.name}',
        );
      }
      if (!downloaded) {
        return const PageHandwritingConversionResult(
          success: false,
          lines: [],
          engineName: 'ML Kit Digital Ink',
          statusMessage:
              'The offline English handwriting model needs a one-time download.',
          modelDownloadRequired: true,
        );
      }

      final metrics = HandwritingLineLayoutEngine.computeRuledLineMetrics(
        paperType,
        pageWidth: pageWidth,
        pageHeight: pageHeight,
      );
      final clusters = HandwritingLineLayoutEngine.clusterStrokesIntoLines(
        strokes,
        templateLineHeight: metrics.isLined ? metrics.lineHeight : null,
      );
      if (kDebugMode) {
        debugPrint(
          '[MLKit/DigitalInk] Clustered into ${clusters.length} line(s), '
          'isLined=${metrics.isLined}, lineHeight=${metrics.lineHeight.toStringAsFixed(1)}',
        );
      }

      final recognizer =
          ml_ink.DigitalInkRecognizer(languageCode: languageCode);
      final recognizedLines = <LineRecognitionResult>[];
      try {
        for (int i = 0; i < clusters.length; i++) {
          final cluster = clusters[i];
          final ink = _buildMlKitInk(cluster.strokes);
          if (ink.strokes.isEmpty) continue;
          final rawCandidates = await recognizer.recognize(ink);
          final cleaned = rawCandidates
              .map((c) => c.text.trim())
              .where((t) => t.isNotEmpty)
              .toSet()
              .take(3)
              .toList();
          if (kDebugMode) {
            debugPrint(
              '[MLKit/DigitalInk] Line $i (${cluster.strokes.length} strokes) -> $cleaned',
            );
          }
          if (cleaned.isEmpty) continue;
          final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
            strokeBounds: cluster.bounds,
            paperType: paperType,
            pageWidth: pageWidth,
            pageHeight: pageHeight,
          );
          recognizedLines.add(LineRecognitionResult(
            lineIndex: i,
            strokes: cluster.strokes,
            bounds: cluster.bounds,
            candidates: cleaned,
            placement: placement,
          ));
        }
      } finally {
        await recognizer.close();
      }

      if (recognizedLines.isEmpty) {
        return const PageHandwritingConversionResult(
          success: false,
          lines: [],
          engineName: 'ML Kit Digital Ink (On-Device)',
          statusMessage: 'Could not recognize text clearly from the strokes.',
        );
      }

      return PageHandwritingConversionResult(
        success: true,
        lines: recognizedLines,
        engineName: 'ML Kit Digital Ink (On-Device)',
        statusMessage:
            'Converted ${recognizedLines.length} line(s) offline${metrics.isLined ? " and aligned to notebook lines" : ""}.',
      );
    } catch (e) {
      return PageHandwritingConversionResult(
        success: false,
        lines: const [],
        engineName: 'ML Kit Digital Ink',
        statusMessage: 'Recognition unavailable right now: $e',
      );
    }
  }

  static ml_ink.Ink _buildMlKitInk(List<StrokeModel> strokes) {
    final ink = ml_ink.Ink();
    final normalized =
        HandwritingLineLayoutEngine.normalizeMonotonicTimestamps(strokes);
    for (final pts in normalized) {
      final mlStroke = ml_ink.Stroke();
      for (final pt in pts) {
        mlStroke.points.add(ml_ink.StrokePoint(
          x: pt.x,
          y: pt.y,
          t: pt.timestampMs,
        ));
      }
      if (mlStroke.points.isNotEmpty) {
        ink.strokes.add(mlStroke);
      }
    }
    return ink;
  }

  /// Recognizes handwritten strokes into editable text without erasing the
  /// original handwriting strokes.
  static Future<RecognitionResult> recognizeHandwriting(
    List<StrokeModel> strokes,
  ) async {
    final res = await recognizeLinesWithAlignment(
      strokes: strokes,
      paperType: PaperType.blank,
      pageWidth: 794,
      pageHeight: 1123,
    );
    if (!res.success) {
      return RecognitionResult(
        success: false,
        text: '',
        engineName: res.engineName,
        statusMessage: res.statusMessage,
      );
    }
    final joined = res.lines.map((l) => l.bestText).join('\n');
    final topCandidates = res.lines.length == 1
        ? res.lines.first.candidates
        : [joined];
    return RecognitionResult(
      success: true,
      text: joined,
      candidates: topCandidates,
      engineName: res.engineName,
      statusMessage: res.statusMessage,
    );
  }

  /// Recognizes handwritten mathematical notation and converts recognized
  /// notation into clean LaTeX. Honest about complex multi-line math limits.
  static Future<RecognitionResult> recognizeMathToLatex(
    List<StrokeModel> strokes,
  ) async {
    final base = await recognizeHandwriting(strokes);
    if (!base.success) {
      return RecognitionResult(
        success: false,
        text: '',
        latex: null,
        engineName: base.engineName,
        statusMessage:
            '${base.statusMessage} You can edit the LaTeX expression directly in the Equation Editor.',
      );
    }
    final latex = normalizeTextToLatex(base.text);
    return RecognitionResult(
      success: true,
      text: base.text,
      latex: latex,
      candidates: base.candidates,
      engineName: '${base.engineName} + LaTeX Normalizer',
      statusMessage:
          'Converted recognized expression to LaTeX. Review and refine complex multi-line fractions in the Equation Editor.',
    );
  }

  /// Converts recognized plain math text (e.g. "x^2 + sqrt(y) <= pi") into valid LaTeX.
  static String normalizeTextToLatex(String input) {
    var out = input.trim();
    out = out.replaceAll('<=', r'\leq ');
    out = out.replaceAll('>=', r'\geq ');
    out = out.replaceAll('!=', r'\neq ');
    out = out.replaceAll('+-', r'\pm ');
    out = out.replaceAll('->', r'\rightarrow ');
    out = out.replaceAll('alpha', r'\alpha');
    out = out.replaceAll('beta', r'\beta');
    out = out.replaceAll('theta', r'\theta');
    out = out.replaceAll('lambda', r'\lambda');
    out = out.replaceAll('pi', r'\pi');
    out = out.replaceAll('omega', r'\omega');
    out = out.replaceAll('Delta', r'\Delta');
    out = out.replaceAllMapped(
      RegExp(r'sqrt\(([^)]+)\)'),
      (m) => '\\sqrt{${m.group(1)!}}',
    );
    out = out.replaceAllMapped(
      RegExp(r'(\b[a-zA-Z0-9]+)\s*/\s*([a-zA-Z0-9]+\b)'),
      (m) => '\\frac{${m.group(1)!}}{${m.group(2)!}}',
    );
    return out;
  }

  /// Extracts text from an inserted image using Android ML Kit Text Recognition.
  static Future<RecognitionResult> recognizeTextInImage(String imagePath) async {
    if (!File(imagePath).existsSync()) {
      return const RecognitionResult(
        success: false,
        text: '',
        engineName: 'ML Kit Text Recognition',
        statusMessage: 'Image file not found.',
      );
    }
    if (!Platform.isAndroid) {
      return const RecognitionResult(
        success: false,
        text: '',
        engineName: 'ML Kit Text Recognition (Android Only)',
        statusMessage: 'Image OCR runs on-device on Android.',
      );
    }
    final recognizer = ml_text.TextRecognizer();
    try {
      final input = ml_text.InputImage.fromFilePath(imagePath);
      final recognized = await recognizer.processImage(input);
      return RecognitionResult(
        success: recognized.text.trim().isNotEmpty,
        text: recognized.text.trim(),
        engineName: 'ML Kit Text Recognition (On-Device)',
        statusMessage: recognized.text.trim().isNotEmpty
            ? 'Extracted text from image on device.'
            : 'No readable text detected in this image.',
      );
    } catch (e) {
      return RecognitionResult(
        success: false,
        text: '',
        engineName: 'ML Kit Text Recognition',
        statusMessage: 'Image OCR error: $e',
      );
    } finally {
      await recognizer.close();
    }
  }
}
