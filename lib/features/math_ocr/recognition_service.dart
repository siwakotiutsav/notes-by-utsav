import 'dart:io';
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
    required this.engineName,
    required this.statusMessage,
  });

  final bool success;
  final String text;
  final String? latex;
  final String engineName;
  final String statusMessage;
}

/// On-device Handwriting-to-Text, Image-OCR, and Equation-to-LaTeX recognition.
///
/// Uses Google ML Kit Digital Ink Recognition & Text Recognition on Android.
/// Reports honest status when models are not downloaded or running on desktop/CI;
/// never fabricates fake recognition results.
class HandwritingRecognitionService {
  HandwritingRecognitionService._();

  static const String _defaultLanguageTag = 'en-US';

  /// Recognizes handwritten strokes into editable text without erasing the
  /// original handwriting strokes.
  static Future<RecognitionResult> recognizeHandwriting(
    List<StrokeModel> strokes,
  ) async {
    if (strokes.isEmpty) {
      return const RecognitionResult(
        success: false,
        text: '',
        engineName: 'ML Kit Digital Ink',
        statusMessage: 'Select or draw handwritten strokes first.',
      );
    }

    if (!Platform.isAndroid) {
      return const RecognitionResult(
        success: false,
        text: '',
        engineName: 'ML Kit Digital Ink (Android Only)',
        statusMessage:
            'On-device Digital Ink recognition runs on Android devices. Original handwriting is preserved.',
      );
    }

    try {
      final manager = ml_ink.DigitalInkRecognizerModelManager();
      final downloaded = await manager.isModelDownloaded(_defaultLanguageTag);
      if (!downloaded) {
        final ok = await manager.downloadModel(_defaultLanguageTag);
        if (!ok) {
          return const RecognitionResult(
            success: false,
            text: '',
            engineName: 'ML Kit Digital Ink',
            statusMessage:
                'Offline handwriting model (en-US) requires a one-time download while online.',
          );
        }
      }

      final ink = ml_ink.Ink();
      for (final s in strokes) {
        final mlStroke = ml_ink.Stroke();
        for (final pt in s.points) {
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

      final recognizer =
          ml_ink.DigitalInkRecognizer(languageCode: _defaultLanguageTag);
      try {
        final candidates = await recognizer.recognize(ink);
        if (candidates.isEmpty) {
          return const RecognitionResult(
            success: false,
            text: '',
            engineName: 'ML Kit Digital Ink',
            statusMessage:
                'Could not recognize text clearly from the selected strokes.',
          );
        }
        return RecognitionResult(
          success: true,
          text: candidates.first.text.trim(),
          engineName: 'ML Kit Digital Ink (On-Device)',
          statusMessage: 'Recognized offline on device.',
        );
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      return RecognitionResult(
        success: false,
        text: '',
        engineName: 'ML Kit Digital Ink',
        statusMessage: 'Recognition unavailable right now: $e',
      );
    }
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
      (m) => r'\sqrt{' + m.group(1)! + '}',
    );
    out = out.replaceAllMapped(
      RegExp(r'(\b[a-zA-Z0-9]+)\s*/\s*([a-zA-Z0-9]+\b)'),
      (m) => r'\frac{' + m.group(1)! + '}{' + m.group(2)! + '}',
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
