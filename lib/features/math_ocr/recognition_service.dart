import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter/material.dart' show Colors;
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
  final ui.Rect bounds;
  final double midY;
}

/// Computed position and font size for a converted typed-text block.
class AlignedTextPlacement {
  const AlignedTextPlacement({
    required this.origin,
    required this.fontSize,
    required this.snappedBaselineY,
    required this.isSnappedToLine,
    this.lineIndex,
  });

  final ui.Offset origin;
  final double fontSize;
  final double snappedBaselineY;
  final bool isSnappedToLine;
  final int? lineIndex;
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
  final ui.Rect bounds;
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
      ui.Rect union = lineStrokes.first.bounds;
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
    required ui.Rect strokeBounds,
    required PaperType paperType,
    required double pageWidth,
    required double pageHeight,
    double defaultFontSize = 18.0,
    double? overrideLineHeight,
    double? overrideFirstLineY,
  }) {
    final metrics = computeRuledLineMetrics(
      paperType,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
    );
    final isLined =
        metrics.isLined || (overrideLineHeight != null && overrideLineHeight > 0);
    final lineHeight = (overrideLineHeight != null && overrideLineHeight > 0)
        ? overrideLineHeight
        : metrics.lineHeight;
    final firstLineY = (overrideFirstLineY != null && overrideFirstLineY > 0)
        ? overrideFirstLineY
        : metrics.firstLineY;

    if (!isLined || lineHeight <= 0) {
      return AlignedTextPlacement(
        origin: ui.Offset(strokeBounds.left, strokeBounds.top),
        fontSize: defaultFontSize,
        snappedBaselineY: strokeBounds.bottom,
        isSnappedToLine: false,
        lineIndex: null,
      );
    }

    final fontSize = (lineHeight * 0.65).clamp(11.0, 28.0).toDouble();
    // Snap centerY to the nearest ruled line:
    // firstLineY + ((centerY - firstLineY) / lineHeight).round() * lineHeight
    final centerY = strokeBounds.center.dy;
    final rawIndex = ((centerY - firstLineY) / lineHeight).round();
    final lineIndex = math.max(0, rawIndex);
    final snappedBaselineY = firstLineY + lineIndex * lineHeight;
    // Position top of text box so baseline sits cleanly ON the ruled line.
    final textTopY = math.max(4.0, snappedBaselineY - fontSize * 1.12);

    return AlignedTextPlacement(
      origin: ui.Offset(strokeBounds.left, textTopY),
      fontSize: fontSize,
      snappedBaselineY: snappedBaselineY,
      isSnappedToLine: true,
      lineIndex: lineIndex,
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

  /// Renders ONLY the selected strokes onto a crisp off-screen high-resolution
  /// PNG (pure white background, uniform padding, 2x scale, bold black ink,
  /// zero template grid lines) for the bundled zero-download Latin ML Kit OCR.
  static Future<
      ({
        Uint8List pngBytes,
        ui.Rect sourceBounds,
        double effectiveScale,
        double padding,
      })?> renderStrokesToCleanPng(
    List<StrokeModel> strokes, {
    double scale = 2.0,
    double padding = 28.0,
  }) async {
    final valid = strokes.where((s) => s.points.isNotEmpty).toList();
    if (valid.isEmpty) return null;

    ui.Rect union = valid.first.bounds;
    for (int i = 1; i < valid.length; i++) {
      union = union.expandToInclude(valid[i].bounds);
    }

    final logicalW = math.max(64.0, union.width + padding * 2);
    final logicalH = math.max(48.0, union.height + padding * 2);
    final maxDim = math.max(logicalW, logicalH);
    final effectiveScale =
        (maxDim * scale > 2048.0) ? (2048.0 / maxDim) : scale;
    final pixelW = math.max(64, (logicalW * effectiveScale).ceil());
    final pixelH = math.max(48, (logicalH * effectiveScale).ceil());

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
    );

    // Pure white background with zero template grid lines.
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, pixelW.toDouble(), pixelH.toDouble()),
      ui.Paint()..color = Colors.white,
    );

    canvas.scale(effectiveScale, effectiveScale);
    canvas.translate(padding - union.left, padding - union.top);

    final inkPaint = ui.Paint()
      ..color = Colors.black
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..isAntiAlias = true;

    for (final s in valid) {
      if (s.penType == PenType.highlighter) continue;
      final pts = s.points;
      final strokeW = math.max(2.6, s.width * 1.15);
      if (pts.length == 1) {
        canvas.drawCircle(
          pts.first.offset,
          strokeW * 0.5,
          ui.Paint()..color = Colors.black,
        );
        continue;
      }
      inkPaint.strokeWidth = strokeW;
      final path = ui.Path()..moveTo(pts.first.x, pts.first.y);
      for (int i = 1; i < pts.length; i++) {
        final prev = pts[i - 1];
        final curr = pts[i];
        if (i < pts.length - 1) {
          final midX = (prev.x + curr.x) * 0.5;
          final midY = (prev.y + curr.y) * 0.5;
          path.quadraticBezierTo(prev.x, prev.y, midX, midY);
        } else {
          path.lineTo(curr.x, curr.y);
        }
      }
      canvas.drawPath(path, inkPaint);
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(pixelW, pixelH);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;
      return (
        pngBytes: byteData.buffer.asUint8List(),
        sourceBounds: union,
        effectiveScale: effectiveScale,
        padding: padding,
      );
    } finally {
      image.dispose();
    }
  }

  /// Hybrid Zero-Download Recognition Engine (v2.4.0):
  /// 1. If the optional ML Kit Digital Ink (`en`) model is already downloaded,
  ///    prefer stroke-based Digital Ink recognition first.
  /// 2. Otherwise (or as instant fallback), render ONLY the selected strokes
  ///    to a clean 2x off-screen PNG and run the **bundled** Android Latin ML
  ///    Kit Text Recognizer (`com.google.mlkit:text-recognition:16.0.1`) with
  ///    zero extra downloads required!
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
        engineName: 'Bundled ML Kit OCR',
        statusMessage: 'Select or draw handwritten strokes first.',
      );
    }

    if (!Platform.isAndroid) {
      return const PageHandwritingConversionResult(
        success: false,
        lines: [],
        engineName: 'Bundled ML Kit OCR (Android Only)',
        statusMessage:
            'On-device handwriting recognition runs on Android devices. Original handwriting is preserved.',
      );
    }

    final metrics = HandwritingLineLayoutEngine.computeRuledLineMetrics(
      paperType,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
    );

    // 1. Optional Pro Engine: If the Digital Ink model is already downloaded,
    //    try stroke-based recognition first.
    try {
      final inkModelReady = await isLanguageModelDownloaded(
        languageCode: languageCode,
      );
      if (kDebugMode) {
        debugPrint(
          '[MLKit/Hybrid] digitalInkReady=$inkModelReady, '
          'strokes=${strokes.length}, paperType=${paperType.name}',
        );
      }
      if (inkModelReady) {
        final clusters = HandwritingLineLayoutEngine.clusterStrokesIntoLines(
          strokes,
          templateLineHeight: metrics.isLined ? metrics.lineHeight : null,
        );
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
        if (recognizedLines.isNotEmpty) {
          return PageHandwritingConversionResult(
            success: true,
            lines: recognizedLines,
            engineName: 'ML Kit Digital Ink (Pro Offline)',
            statusMessage:
                'Converted ${recognizedLines.length} line(s) offline${metrics.isLined ? " and aligned to notebook lines" : ""}.',
          );
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[MLKit/Hybrid] Digital Ink fallback to bundled OCR: $e');
      }
    }

    // 2. Bundled Zero-Download Engine: Off-screen 2x clean PNG -> Latin ML Kit
    //    TextRecognizer (extracts TextBlock/TextLine words, zero downloads!).
    File? tempPng;
    final textRecognizer =
        ml_text.TextRecognizer(script: ml_text.TextRecognitionScript.latin);
    try {
      final rendered = await renderStrokesToCleanPng(strokes);
      if (rendered == null) {
        return const PageHandwritingConversionResult(
          success: false,
          lines: [],
          engineName: 'Bundled ML Kit OCR',
          statusMessage: 'Could not render selected strokes for recognition.',
        );
      }

      tempPng = File(
        '${Directory.systemTemp.path}/nbu_ocr_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await tempPng.writeAsBytes(rendered.pngBytes, flush: true);

      final inputImage = ml_text.InputImage.fromFilePath(tempPng.path);
      final recognized = await textRecognizer.processImage(inputImage);

      final recognizedLines = <LineRecognitionResult>[];
      int lineIdx = 0;

      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          final text = line.text.trim();
          if (text.isEmpty) continue;
          final box = line.boundingBox;
          final pageBounds = ui.Rect.fromLTRB(
            rendered.sourceBounds.left +
                (box.left / rendered.effectiveScale) -
                rendered.padding,
            rendered.sourceBounds.top +
                (box.top / rendered.effectiveScale) -
                rendered.padding,
            rendered.sourceBounds.left +
                (box.right / rendered.effectiveScale) -
                rendered.padding,
            rendered.sourceBounds.top +
                (box.bottom / rendered.effectiveScale) -
                rendered.padding,
          );
          final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
            strokeBounds: pageBounds,
            paperType: paperType,
            pageWidth: pageWidth,
            pageHeight: pageHeight,
          );
          recognizedLines.add(LineRecognitionResult(
            lineIndex: lineIdx++,
            strokes: strokes,
            bounds: pageBounds,
            candidates: [text],
            placement: placement,
          ));
        }
      }

      // Fallback if ML Kit returned full text without individual line boxes.
      if (recognizedLines.isEmpty && recognized.text.trim().isNotEmpty) {
        final fallbackLines = recognized.text
            .trim()
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
        final lineStep = metrics.isLined ? metrics.lineHeight : 32.0;
        for (int i = 0; i < fallbackLines.length; i++) {
          final b = ui.Rect.fromLTWH(
            rendered.sourceBounds.left,
            rendered.sourceBounds.top + i * lineStep,
            rendered.sourceBounds.width,
            lineStep,
          );
          final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
            strokeBounds: b,
            paperType: paperType,
            pageWidth: pageWidth,
            pageHeight: pageHeight,
          );
          recognizedLines.add(LineRecognitionResult(
            lineIndex: i,
            strokes: strokes,
            bounds: b,
            candidates: [fallbackLines[i]],
            placement: placement,
          ));
        }
      }

      if (recognizedLines.isEmpty) {
        return const PageHandwritingConversionResult(
          success: false,
          lines: [],
          engineName: 'Bundled ML Kit OCR (Offline)',
          statusMessage:
              'Could not read clear text from the selected handwriting. Try writing slightly larger or selecting one line at a time.',
        );
      }

      recognizedLines.sort((a, b) => a.bounds.top.compareTo(b.bounds.top));
      return PageHandwritingConversionResult(
        success: true,
        lines: recognizedLines,
        engineName: 'Bundled ML Kit OCR (Zero-Download Offline)',
        statusMessage:
            'Converted ${recognizedLines.length} line(s) offline${metrics.isLined ? " and aligned to notebook lines" : ""}.',
      );
    } catch (e) {
      return PageHandwritingConversionResult(
        success: false,
        lines: const [],
        engineName: 'Bundled ML Kit OCR',
        statusMessage: 'Offline recognition failed: $e',
      );
    } finally {
      await textRecognizer.close();
      if (tempPng != null && await tempPng.exists()) {
        try {
          await tempPng.delete();
        } catch (_) {}
      }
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
