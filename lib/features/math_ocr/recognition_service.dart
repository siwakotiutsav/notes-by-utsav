import 'dart:async';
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

/// Identifies which offline engine was chosen by the Hybrid Recognizer.
enum ActiveRecognitionEngine {
  digitalInk,
  bundledLatinOcr,
}

/// Extensible descriptor for supported Digital Ink handwriting languages.
/// Currently verified for English (`en`); additional BCP-47 languages can be
/// appended once their ML Kit Digital Ink models are verified.
class HandwritingLanguageOption {
  const HandwritingLanguageOption({
    required this.bcp47Tag,
    required this.displayName,
  });

  final String bcp47Tag;
  final String displayName;

  static const HandwritingLanguageOption english = HandwritingLanguageOption(
    bcp47Tag: 'en',
    displayName: 'English',
  );

  static const List<HandwritingLanguageOption> supported = [english];
}

/// Privacy-safe developer diagnostic record for handwriting recognition.
/// Never stores private note contents in production builds.
class RecognitionDiagnosticEntry {
  const RecognitionDiagnosticEntry({
    required this.timestamp,
    required this.languageCode,
    required this.modelStatus,
    required this.engineName,
    required this.strokeCount,
    required this.pointCount,
    required this.durationMs,
    required this.success,
    required this.textInsertionStatus,
    this.errorSummary,
  });

  final DateTime timestamp;
  final String languageCode;
  final String modelStatus;
  final String engineName;
  final int strokeCount;
  final int pointCount;
  final int durationMs;
  final bool success;
  final String textInsertionStatus;
  final String? errorSummary;
}

/// Bounded in-memory diagnostic ring buffer accessible in Settings → Diagnostics.
class RecognitionDiagnosticsStore {
  RecognitionDiagnosticsStore._();

  static const int maxEntries = 40;
  static final List<RecognitionDiagnosticEntry> _entries = [];

  static List<RecognitionDiagnosticEntry> get entries =>
      List.unmodifiable(_entries);

  static void record(RecognitionDiagnosticEntry entry) {
    _entries.insert(0, entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
  }

  static void clear() => _entries.clear();
}

/// Normalized local-coordinate representation of handwriting strokes prepared
/// specifically for ML Kit Digital Ink Recognition, WITHOUT modifying the
/// stored page geometry.
class NormalizedRecognitionInk {
  const NormalizedRecognitionInk({
    required this.strokes,
    required this.sourceBounds,
    required this.writingAreaWidth,
    required this.writingAreaHeight,
    required this.totalPoints,
  });

  final List<List<StrokePoint>> strokes;
  final ui.Rect sourceBounds;
  final double writingAreaWidth;
  final double writingAreaHeight;
  final int totalPoints;
}

/// Injectable backend seam so unit tests can exercise the full recognition
/// pipeline deterministically with mocked results, while Android production
/// runs Google ML Kit Digital Ink Recognition + bundled Latin OCR fallback.
abstract class HandwritingRecognitionBackend {
  Future<bool> isModelDownloaded(String languageCode);
  Future<({bool success, String? errorMessage})> downloadModel(
    String languageCode,
  );
  Future<({bool success, String? errorMessage})> deleteModel(
    String languageCode,
  );
  Future<List<String>> recognizeDigitalInk({
    required NormalizedRecognitionInk normalizedInk,
    required String languageCode,
    String preContext = '',
  });
  Future<List<String>> recognizeBundledLatinOcr({
    required List<StrokeModel> strokes,
  });
}

class _AndroidMlKitRecognitionBackend implements HandwritingRecognitionBackend {
  const _AndroidMlKitRecognitionBackend();

  // Reuse DigitalInkRecognizer instances per languageCode and avoid awaiting
  // `recognizer.close()` in the recognition hot path: google_mlkit_digital_ink_recognition
  // 0.13.0 omits `result.success(null)` in `DigitalInkRecognizer.java#closeDetector`,
  // which causes `await recognizer.close()` to hang forever on Android.
  static final Map<String, ml_ink.DigitalInkRecognizer> _cachedRecognizers = {};

  static ml_ink.DigitalInkRecognizer _getRecognizer(String languageCode) {
    return _cachedRecognizers.putIfAbsent(
      languageCode,
      () => ml_ink.DigitalInkRecognizer(languageCode: languageCode),
    );
  }

  static void _evictRecognizer(String languageCode) {
    final existing = _cachedRecognizers.remove(languageCode);
    if (existing != null) {
      unawaited(existing.close().catchError((_) {}));
    }
  }

  @override
  Future<bool> isModelDownloaded(String languageCode) async {
    if (!Platform.isAndroid) return false;
    final manager = ml_ink.DigitalInkRecognizerModelManager();
    return manager.isModelDownloaded(languageCode).timeout(
          const Duration(seconds: 6),
        );
  }

  @override
  Future<({bool success, String? errorMessage})> downloadModel(
    String languageCode,
  ) async {
    if (!Platform.isAndroid) {
      return (
        success: false,
        errorMessage:
            'On-device Digital Ink model download is only available on Android.',
      );
    }
    try {
      final manager = ml_ink.DigitalInkRecognizerModelManager();
      final ok = await manager.downloadModel(
        languageCode,
        isWifiRequired: false,
      );
      if (!ok) {
        return (
          success: false,
          errorMessage:
              'Model download did not complete. Check your internet connection and retry.',
        );
      }
      return (success: true, errorMessage: null);
    } catch (e) {
      return (
        success: false,
        errorMessage:
            'Could not download offline handwriting model (device may be offline): $e',
      );
    }
  }

  @override
  Future<({bool success, String? errorMessage})> deleteModel(
    String languageCode,
  ) async {
    if (!Platform.isAndroid) {
      return (
        success: false,
        errorMessage:
            'On-device Digital Ink model management is only available on Android.',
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
      _evictRecognizer(languageCode);
      return (success: true, errorMessage: null);
    } catch (e) {
      return (
        success: false,
        errorMessage: 'Failed to delete offline handwriting model: $e',
      );
    }
  }

  @override
  Future<List<String>> recognizeDigitalInk({
    required NormalizedRecognitionInk normalizedInk,
    required String languageCode,
    String preContext = '',
  }) async {
    if (!Platform.isAndroid || normalizedInk.strokes.isEmpty) return const [];
    final ink = ml_ink.Ink();
    for (final pts in normalizedInk.strokes) {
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
    if (ink.strokes.isEmpty) return const [];

    final recognizer = _getRecognizer(languageCode);
    final context = ml_ink.DigitalInkRecognitionContext(
      preContext: preContext,
      writingArea: ml_ink.WritingArea(
        width: normalizedInk.writingAreaWidth,
        height: normalizedInk.writingAreaHeight,
      ),
    );
    final rawCandidates = await recognizer
        .recognize(ink, context: context)
        .timeout(const Duration(seconds: 12));
    return rawCandidates
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  }

  @override
  Future<List<String>> recognizeBundledLatinOcr({
    required List<StrokeModel> strokes,
  }) async {
    if (!Platform.isAndroid || strokes.isEmpty) return const [];
    final rendered =
        await HandwritingRecognitionService.renderStrokesToCleanPng(strokes);
    if (rendered == null) return const [];

    final textRecognizer =
        ml_text.TextRecognizer(script: ml_text.TextRecognitionScript.latin);
    File? tempPng;
    try {
      tempPng = File(
        '${Directory.systemTemp.path}/nbu_ocr_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await tempPng.writeAsBytes(rendered.pngBytes, flush: true);
      final recognized = await textRecognizer.processImage(
        ml_text.InputImage.fromFilePath(tempPng.path),
      );
      final lineTexts = <String>[];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          final t = line.text.trim();
          if (t.isNotEmpty) lineTexts.add(t);
        }
      }
      final merged =
          lineTexts.isNotEmpty ? lineTexts.join(' ') : recognized.text.trim();
      return merged.isEmpty ? const [] : [merged];
    } finally {
      await textRecognizer.close();
      if (tempPng != null && await tempPng.exists()) {
        try {
          await tempPng.delete();
        } catch (_) {}
      }
    }
  }
}

/// Fast, 0 MB offline English OCR spellcheck & normalization pass.
/// Fixes common 1-character OCR slips (`rn` -> `m`, `cl` -> `d`, `0` -> `O`,
/// `1` -> `l`, `vv` -> `w`) when the corrected word matches a high-frequency
/// English word, preserving original capitalization and surrounding punctuation.
class OfflineOcrSpellchecker {
  OfflineOcrSpellchecker._();

  static const Set<String> _commonWords = {
    'the', 'be', 'to', 'of', 'and', 'a', 'in', 'that', 'have', 'it', 'for',
    'not', 'on', 'with', 'he', 'as', 'you', 'do', 'at', 'this', 'but', 'his',
    'by', 'from', 'they', 'we', 'say', 'her', 'she', 'or', 'an', 'will', 'my',
    'one', 'all', 'would', 'there', 'their', 'what', 'so', 'up', 'out', 'if',
    'about', 'who', 'get', 'which', 'go', 'me', 'when', 'make', 'can', 'like',
    'time', 'no', 'just', 'him', 'know', 'take', 'people', 'into', 'year',
    'your', 'good', 'some', 'could', 'them', 'see', 'other', 'than', 'then',
    'now', 'look', 'only', 'come', 'its', 'over', 'think', 'also', 'back',
    'after', 'use', 'two', 'how', 'our', 'work', 'first', 'well', 'way',
    'even', 'new', 'want', 'because', 'any', 'these', 'give', 'day', 'most',
    'us', 'note', 'notes', 'meeting', 'summary', 'chapter', 'lecture', 'exam',
    'study', 'project', 'review', 'plan', 'planner', 'today', 'tomorrow',
    'morning', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday',
    'saturday', 'sunday', 'week', 'month', 'date', 'title', 'topic', 'idea',
    'ideas', 'todo', 'task', 'tasks', 'done', 'important', 'remember',
    'formula', 'equation', 'math', 'physics', 'chemistry', 'biology',
    'history', 'science', 'computer', 'code', 'system', 'design', 'model',
    'data', 'class', 'hello', 'world', 'name', 'home', 'more', 'made',
    'mode', 'modern', 'memory', 'method', 'problem', 'solution', 'answer',
    'question', 'example', 'definition', 'theorem', 'proof', 'graph', 'line',
    'point', 'circle', 'square', 'matrix', 'vector', 'energy', 'force',
    'power', 'speed', 'velocity', 'mass', 'volume', 'number', 'total',
    'email', 'phone', 'address', 'school', 'college', 'university', 'book',
    'page', 'paper', 'pen', 'write', 'writing', 'read', 'reading', 'test',
    'check', 'list', 'goal', 'goals', 'focus', 'daily', 'weekly', 'monthly',
  };

  static const List<(String, String)> _substitutions = [
    ('rn', 'm'),
    ('cl', 'd'),
    ('vv', 'w'),
    ('0', 'o'),
    ('1', 'l'),
    ('5', 's'),
  ];

  /// Detects mathematical expressions so we NEVER silently mutate math symbols
  /// or digits (`0`, `1`, `5`, `x1 + 2y = 0`, `a^2 + b^2 = c^2`, etc.).
  static bool looksLikeMathExpression(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return false;
    return RegExp(r'[=+\-*/^√∫∑π≤≥≠±÷×]').hasMatch(trimmed) ||
        RegExp(r'\b[a-zA-Z]\d+\b').hasMatch(trimmed) ||
        RegExp(r'\b\d+[a-zA-Z]\b').hasMatch(trimmed);
  }

  static String normalizeText(String input) {
    if (input.trim().isEmpty) return input;
    if (looksLikeMathExpression(input)) return input.trim();
    return input
        .split(RegExp(r'(\s+)'))
        .map((token) => _normalizeWord(token))
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _normalizeWord(String raw) {
    final match = RegExp(r'^([^A-Za-z0-9]*)([A-Za-z0-9]+)([^A-Za-z0-9]*)$')
        .firstMatch(raw);
    if (match == null) return raw;
    final prefix = match.group(1)!;
    final core = match.group(2)!;
    final suffix = match.group(3)!;

    // Leave pure numbers (e.g., "2026", "100") untouched.
    if (RegExp(r'^\d+$').hasMatch(core)) return raw;

    final lower = core.toLowerCase();
    if (_commonWords.contains(lower)) return raw;

    for (final (from, to) in _substitutions) {
      if (!lower.contains(from)) continue;
      // Try replacing each individual occurrence first (e.g., "rnorning" -> "morning").
      int searchFrom = 0;
      while (true) {
        final idx = lower.indexOf(from, searchFrom);
        if (idx < 0) break;
        final single = lower.replaceRange(idx, idx + from.length, to);
        if (_commonWords.contains(single)) {
          return '$prefix${_applyCase(core, single)}$suffix';
        }
        searchFrom = idx + 1;
      }
      final all = lower.replaceAll(from, to);
      if (_commonWords.contains(all)) {
        return '$prefix${_applyCase(core, all)}$suffix';
      }
    }
    return raw;
  }

  static String _applyCase(String original, String correctedLower) {
    if (original.isEmpty) return correctedLower;
    if (original == original.toUpperCase() && original.length > 1) {
      return correctedLower.toUpperCase();
    }
    final first = original[0];
    if (first == first.toUpperCase() && first != first.toLowerCase()) {
      return correctedLower[0].toUpperCase() + correctedLower.substring(1);
    }
    return correctedLower;
  }
}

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

    final fontSize = (lineHeight * 0.65).clamp(12.0, 36.0).toDouble();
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

/// Hybrid Offline Handwriting-to-Text Engine (v3.1.0):
/// 1. Primary Engine: Google ML Kit Digital Ink (`en`) when downloaded in Settings.
/// 2. Automatic Fallback: Bundled Android Latin ML Kit Text Recognition
///    (`com.google.mlkit:text-recognition:16.0.1`) over a 2x normalized clean PNG.
class HandwritingRecognitionService {
  HandwritingRecognitionService._();

  static const String defaultLanguageCode = 'en';
  static const HandwritingRecognitionBackend _defaultBackend =
      _AndroidMlKitRecognitionBackend();
  static HandwritingRecognitionBackend? testBackendOverride;
  static final Map<String, bool> _modelStatusCache = {};

  static HandwritingRecognitionBackend get _backend =>
      testBackendOverride ?? _defaultBackend;

  static void clearModelStatusCache() => _modelStatusCache.clear();

  /// Pure, unit-testable engine selector used by the Hybrid Recognizer.
  static ActiveRecognitionEngine selectActiveEngine({
    required bool isDigitalInkModelDownloaded,
  }) {
    return isDigitalInkModelDownloaded
        ? ActiveRecognitionEngine.digitalInk
        : ActiveRecognitionEngine.bundledLatinOcr;
  }

  /// Checks whether the Digital Ink language model is installed locally,
  /// caching positive checks to avoid repeated redundant platform calls.
  static Future<bool> isLanguageModelDownloaded({
    String languageCode = defaultLanguageCode,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _modelStatusCache[languageCode] == true) {
      return true;
    }
    try {
      final downloaded = await _backend.isModelDownloaded(languageCode);
      _modelStatusCache[languageCode] = downloaded;
      return downloaded;
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[HandwritingRecognition] isModelDownloaded($languageCode) failed: $e',
        );
      }
      return false;
    }
  }

  static Future<({bool success, String? errorMessage})> downloadLanguageModel({
    String languageCode = defaultLanguageCode,
  }) async {
    final res = await _backend.downloadModel(languageCode);
    if (res.success) {
      _modelStatusCache[languageCode] = true;
    }
    return res;
  }

  static Future<({bool success, String? errorMessage})> deleteLanguageModel({
    String languageCode = defaultLanguageCode,
  }) async {
    final res = await _backend.deleteModel(languageCode);
    if (res.success) {
      _modelStatusCache[languageCode] = false;
    }
    return res;
  }

  /// Creates a clean, recognition-only local coordinate representation of
  /// [strokes] WITHOUT modifying the stored page geometry:
  /// - Translates strokes into a positive local writing area `(padding, padding)`
  ///   so coordinates near page edges or deep down a scrolled page stay well-conditioned.
  /// - Synthesizes strictly monotonically increasing integer millisecond timestamps.
  /// - Preserves original stroke order and computes `WritingArea` dimensions.
  static NormalizedRecognitionInk buildNormalizedRecognitionInk(
    List<StrokeModel> strokes, {
    double padding = 16.0,
  }) {
    final valid = strokes.where((s) => s.points.isNotEmpty).toList();
    if (valid.isEmpty) {
      return const NormalizedRecognitionInk(
        strokes: [],
        sourceBounds: ui.Rect.zero,
        writingAreaWidth: 100.0,
        writingAreaHeight: 60.0,
        totalPoints: 0,
      );
    }

    ui.Rect union = valid.first.bounds;
    for (int i = 1; i < valid.length; i++) {
      union = union.expandToInclude(valid[i].bounds);
    }

    final monotonic =
        HandwritingLineLayoutEngine.normalizeMonotonicTimestamps(valid);
    final shifted = <List<StrokePoint>>[];
    int totalPts = 0;

    for (final pts in monotonic) {
      final out = <StrokePoint>[];
      for (final pt in pts) {
        out.add(StrokePoint(
          x: (pt.x - union.left) + padding,
          y: (pt.y - union.top) + padding,
          pressure: pt.pressure,
          tilt: pt.tilt,
          orientation: pt.orientation,
          timestampMs: pt.timestampMs,
        ));
        totalPts++;
      }
      if (out.isNotEmpty) shifted.add(out);
    }

    return NormalizedRecognitionInk(
      strokes: shifted,
      sourceBounds: union,
      writingAreaWidth: math.max(80.0, union.width + padding * 2),
      writingAreaHeight: math.max(48.0, union.height + padding * 2),
      totalPoints: totalPts,
    );
  }

  /// Renders ONLY the selected strokes onto a crisp off-screen high-resolution
  /// PNG (pure white background, generous padding, 2x scale, normalized thicker
  /// solid-black ink `4–6px`, zero template grid lines) for bundled OCR fallback.
  static Future<
      ({
        Uint8List pngBytes,
        ui.Rect sourceBounds,
        double effectiveScale,
        double padding,
      })?> renderStrokesToCleanPng(
    List<StrokeModel> strokes, {
    double scale = 2.0,
    double padding = 32.0,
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
      final strokeW = s.width.clamp(4.0, 6.0).toDouble();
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

  /// Primary Digital Ink Recognition Pipeline (with optional bundled Latin OCR fallback):
  /// 1. Validates non-empty strokes and computes `PageCoordinateSpace` grid metrics.
  /// 2. Checks Digital Ink model availability; if missing and [promptDownloadIfMissing]
  ///    is true, returns `modelDownloadRequired: true` so the user can download
  ///    the ~20 MB Digital Ink model in one tap (or explicitly choose offline fallback).
  /// 3. Normalizes strokes into local `NormalizedRecognitionInk` with monotonic
  ///    integer ms timestamps and `WritingArea` context (never altering stored strokes).
  /// 4. Records privacy-safe diagnostics into [RecognitionDiagnosticsStore].
  static Future<PageHandwritingConversionResult> recognizeLinesWithAlignment({
    required List<StrokeModel> strokes,
    required PaperType paperType,
    required double pageWidth,
    required double pageHeight,
    PageCoordinateSpace? coordinateSpace,
    bool singleWordMode = false,
    bool promptDownloadIfMissing = false,
    bool allowOcrFallback = true,
    String preContext = '',
    String languageCode = defaultLanguageCode,
  }) async {
    final startedAt = DateTime.now();
    if (strokes.isEmpty) {
      RecognitionDiagnosticsStore.record(RecognitionDiagnosticEntry(
        timestamp: startedAt,
        languageCode: languageCode,
        modelStatus: 'n/a',
        engineName: 'ML Kit Digital Ink',
        strokeCount: 0,
        pointCount: 0,
        durationMs: 0,
        success: false,
        textInsertionStatus: 'skipped_empty',
        errorSummary: 'No strokes submitted.',
      ));
      return const PageHandwritingConversionResult(
        success: false,
        lines: [],
        engineName: 'ML Kit Digital Ink',
        statusMessage: 'Select or draw handwritten strokes first.',
      );
    }

    final totalPoints =
        strokes.fold<int>(0, (sum, s) => sum + s.points.length);
    ui.Rect? totalBounds;
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      totalBounds = totalBounds == null
          ? s.bounds
          : totalBounds.expandToInclude(s.bounds);
    }

    if (testBackendOverride == null && !Platform.isAndroid) {
      return const PageHandwritingConversionResult(
        success: false,
        lines: [],
        engineName: 'ML Kit Digital Ink (Android Only)',
        statusMessage:
            'On-device handwriting recognition runs on Android devices. Original handwriting is preserved.',
      );
    }

    final effectiveWidth = coordinateSpace?.pageWidth ?? pageWidth;
    final effectiveHeight = coordinateSpace?.pageHeight ?? pageHeight;
    final metrics = coordinateSpace != null
        ? RuledLineMetrics(
            isLined: coordinateSpace.isLined,
            lineHeight: coordinateSpace.lineHeight,
            firstLineY: coordinateSpace.firstLineY,
          )
        : HandwritingLineLayoutEngine.computeRuledLineMetrics(
            paperType,
            pageWidth: effectiveWidth,
            pageHeight: effectiveHeight,
          );

    final List<HandwritingLineCluster> clusters;
    if (singleWordMode && totalBounds != null) {
      final valid = strokes.where((s) => s.points.isNotEmpty).toList();
      clusters = valid.isEmpty
          ? const []
          : [
              HandwritingLineCluster(
                strokes: valid,
                bounds: totalBounds,
                midY: totalBounds.center.dy,
              ),
            ];
    } else {
      clusters = HandwritingLineLayoutEngine.clusterStrokesIntoLines(
        strokes,
        templateLineHeight: metrics.isLined ? metrics.lineHeight : null,
      );
    }

    bool inkDownloaded = false;
    String? modelCheckError;
    try {
      inkDownloaded = await isLanguageModelDownloaded(
        languageCode: languageCode,
      );
    } catch (e) {
      modelCheckError = e.toString();
    }

    final modelStatusLabel = modelCheckError != null
        ? 'check_error'
        : (inkDownloaded ? 'installed' : 'not_installed');

    if (kDebugMode) {
      debugPrint(
        '[HandwritingRecognition] strokes=${strokes.length}, points=$totalPoints, '
        'lines=${clusters.length}, lang=$languageCode, model=$modelStatusLabel',
      );
    }

    if (!inkDownloaded && promptDownloadIfMissing) {
      final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
      RecognitionDiagnosticsStore.record(RecognitionDiagnosticEntry(
        timestamp: startedAt,
        languageCode: languageCode,
        modelStatus: modelStatusLabel,
        engineName: 'ML Kit Digital Ink',
        strokeCount: strokes.length,
        pointCount: totalPoints,
        durationMs: elapsed,
        success: false,
        textInsertionStatus: 'awaiting_model_download',
        errorSummary: modelCheckError ?? 'Digital Ink ($languageCode) model not downloaded.',
      ));
      return const PageHandwritingConversionResult(
        success: false,
        lines: [],
        engineName: 'ML Kit Digital Ink',
        statusMessage:
            'Install the offline English handwriting model (~20 MB) for accurate S Pen recognition.',
        modelDownloadRequired: true,
      );
    }

    String? digitalInkError;
    // 1. Primary Engine: ML Kit Digital Ink (en) when installed
    if (inkDownloaded) {
      final recognizedLines = <LineRecognitionResult>[];
      try {
        for (int i = 0; i < clusters.length; i++) {
          final cluster = clusters[i];
          final normalizedInk = buildNormalizedRecognitionInk(cluster.strokes);
          if (normalizedInk.strokes.isEmpty) continue;
          final rawCandidates = await _backend.recognizeDigitalInk(
            normalizedInk: normalizedInk,
            languageCode: languageCode,
            preContext: i == 0 ? preContext : '',
          );
          final cleaned = rawCandidates
              .map((c) => OfflineOcrSpellchecker.normalizeText(c.trim()))
              .where((t) => t.isNotEmpty)
              .toSet()
              .take(3)
              .toList();
          if (cleaned.isEmpty) continue;
          final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
            strokeBounds: cluster.bounds,
            paperType: paperType,
            pageWidth: effectiveWidth,
            pageHeight: effectiveHeight,
            overrideLineHeight: metrics.isLined ? metrics.lineHeight : null,
            overrideFirstLineY: metrics.isLined ? metrics.firstLineY : null,
          );
          recognizedLines.add(LineRecognitionResult(
            lineIndex: i,
            strokes: cluster.strokes,
            bounds: cluster.bounds,
            candidates: cleaned,
            placement: placement,
          ));
        }

        if (recognizedLines.isNotEmpty) {
          final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
          RecognitionDiagnosticsStore.record(RecognitionDiagnosticEntry(
            timestamp: startedAt,
            languageCode: languageCode,
            modelStatus: 'installed',
            engineName: 'ML Kit Digital Ink (Offline)',
            strokeCount: strokes.length,
            pointCount: totalPoints,
            durationMs: elapsed,
            success: true,
            textInsertionStatus: 'recognized_${recognizedLines.length}_lines',
          ));
          return PageHandwritingConversionResult(
            success: true,
            lines: recognizedLines,
            engineName: 'ML Kit Digital Ink (Offline)',
            statusMessage:
                'Converted ${recognizedLines.length} line(s) offline${metrics.isLined ? " and aligned to notebook lines" : ""}.',
          );
        }
      } catch (e) {
        digitalInkError = e.toString();
        if (kDebugMode) {
          debugPrint('[HandwritingRecognition/DigitalInk] Error: $e');
        }
      }
    }

    // 2. Automatic Fallback: Bundled Latin ML Kit OCR per clustered line
    if (allowOcrFallback) {
      try {
        final recognizedLines = <LineRecognitionResult>[];
        for (int i = 0; i < clusters.length; i++) {
          final cluster = clusters[i];
          final rawTexts =
              await _backend.recognizeBundledLatinOcr(strokes: cluster.strokes);
          final cleaned = rawTexts
              .map((t) => OfflineOcrSpellchecker.normalizeText(t.trim()))
              .where((t) => t.isNotEmpty)
              .toSet()
              .take(3)
              .toList();
          if (cleaned.isEmpty) continue;
          final placement = HandwritingLineLayoutEngine.snapTextBlockToLine(
            strokeBounds: cluster.bounds,
            paperType: paperType,
            pageWidth: effectiveWidth,
            pageHeight: effectiveHeight,
            overrideLineHeight: metrics.isLined ? metrics.lineHeight : null,
            overrideFirstLineY: metrics.isLined ? metrics.firstLineY : null,
          );
          recognizedLines.add(LineRecognitionResult(
            lineIndex: i,
            strokes: cluster.strokes,
            bounds: cluster.bounds,
            candidates: cleaned,
            placement: placement,
          ));
        }

        if (recognizedLines.isNotEmpty) {
          final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
          RecognitionDiagnosticsStore.record(RecognitionDiagnosticEntry(
            timestamp: startedAt,
            languageCode: languageCode,
            modelStatus: modelStatusLabel,
            engineName: 'Bundled ML Kit OCR (Fallback)',
            strokeCount: strokes.length,
            pointCount: totalPoints,
            durationMs: elapsed,
            success: true,
            textInsertionStatus: 'recognized_${recognizedLines.length}_lines',
          ));
          return PageHandwritingConversionResult(
            success: true,
            lines: recognizedLines,
            engineName: 'Bundled ML Kit OCR (Fallback Offline)',
            statusMessage:
                'Converted ${recognizedLines.length} line(s) offline${metrics.isLined ? " and aligned to notebook lines" : ""}.',
          );
        }
      } catch (e) {
        final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
        RecognitionDiagnosticsStore.record(RecognitionDiagnosticEntry(
          timestamp: startedAt,
          languageCode: languageCode,
          modelStatus: modelStatusLabel,
          engineName: 'Bundled ML Kit OCR',
          strokeCount: strokes.length,
          pointCount: totalPoints,
          durationMs: elapsed,
          success: false,
          textInsertionStatus: 'failed_preserved_ink',
          errorSummary: e.toString(),
        ));
        return PageHandwritingConversionResult(
          success: false,
          lines: const [],
          engineName: 'Bundled ML Kit OCR',
          statusMessage: 'Offline recognition error: $e',
        );
      }
    }

    final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
    final reason = digitalInkError != null
        ? 'Digital Ink error: $digitalInkError'
        : (!inkDownloaded
            ? 'No text recognized. Install the offline English Digital Ink model in Settings for cursive S Pen handwriting.'
            : 'No text recognized from the selected handwriting. Original strokes were kept intact.');
    RecognitionDiagnosticsStore.record(RecognitionDiagnosticEntry(
      timestamp: startedAt,
      languageCode: languageCode,
      modelStatus: modelStatusLabel,
      engineName: inkDownloaded ? 'ML Kit Digital Ink' : 'Bundled ML Kit OCR',
      strokeCount: strokes.length,
      pointCount: totalPoints,
      durationMs: elapsed,
      success: false,
      textInsertionStatus: 'no_text_preserved_ink',
      errorSummary: reason,
    ));
    return PageHandwritingConversionResult(
      success: false,
      lines: const [],
      engineName: inkDownloaded ? 'ML Kit Digital Ink' : 'Bundled ML Kit OCR',
      statusMessage: reason,
      modelDownloadRequired: !inkDownloaded,
    );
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
