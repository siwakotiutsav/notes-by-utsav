import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/models/models.dart';

enum AiTaskType {
  summarize('Summarize Notes', 'Create a concise structured summary of these notes.'),
  explain('Explain Content', 'Explain the concepts clearly with intuition and examples.'),
  studyQuestions(
    'Generate Study Questions',
    'Create 5 thoughtful review questions with brief answers based on these notes.',
  ),
  organizeResearch(
    'Organize Research Notes',
    'Reorganize these notes into Problem, Key Findings, Open Questions, and Next Steps.',
  ),
  explainMath(
    'Explain Mathematics',
    'Walk through the mathematical expression step-by-step and explain physical/mathematical meaning.',
  ),
  pdfKeyPoints(
    'Extract PDF Key Points',
    'Extract the main thesis, methodology, key results, and citations from this excerpt.',
  );

  const AiTaskType(this.label, this.systemInstruction);
  final String label;
  final String systemInstruction;
}

class AiResponse {
  const AiResponse({required this.success, required this.output});
  final bool success;
  final String output;
}

/// Optional, privacy-first AI Assistant adapter.
///
/// - Disabled by default; main application works 100% offline without AI.
/// - Never hardcodes API keys inside the APK.
/// - Never sends private notes without explicit user opt-in and per-request trigger.
/// - Works with any user-supplied OpenAI-compatible chat completions endpoint.
class AiAssistantService {
  AiAssistantService._();

  static const String privacyAndCostNotice =
      'AI Assistant is completely optional. Notes are NEVER sent to any external '
      'service unless you enable AI in Settings, supply your own API endpoint/key, '
      'and explicitly tap an AI action. External AI providers may bill you directly '
      'per token according to your own API account plan.';

  static Future<AiResponse> runTask({
    required AppSettings settings,
    required AiTaskType task,
    required String userContent,
    http.Client? client,
  }) async {
    if (!settings.aiAssistantEnabled) {
      return const AiResponse(
        success: false,
        output:
            'AI Assistant is currently disabled. Enable it in Settings → Optional AI Assistant and configure your own API endpoint/key.',
      );
    }
    if (settings.aiEndpointUrl.trim().isEmpty ||
        settings.aiApiKey.trim().isEmpty) {
      return const AiResponse(
        success: false,
        output:
            'No external AI endpoint or API key is configured. Notes by Utsav does not ship hardcoded API secrets. Add your own endpoint, model name, and API key in Settings → Optional AI Assistant.',
      );
    }
    if (userContent.trim().isEmpty) {
      return const AiResponse(
        success: false,
        output:
            'No text or recognized handwriting content was found on this page to analyze.',
      );
    }

    final httpClient = client ?? http.Client();
    try {
      final uri = Uri.parse(settings.aiEndpointUrl.trim());
      final response = await httpClient.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${settings.aiApiKey.trim()}',
        },
        body: jsonEncode({
          'model': settings.aiModelName.trim().isEmpty
              ? 'gpt-4o-mini'
              : settings.aiModelName.trim(),
          'messages': [
            {'role': 'system', 'content': task.systemInstruction},
            {'role': 'user', 'content': userContent},
          ],
        }),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return AiResponse(
          success: false,
          output:
              'External AI endpoint returned HTTP ${response.statusCode}: ${response.body}',
        );
      }

      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final choices = decoded['choices'] as List<dynamic>?;
      final content = choices != null && choices.isNotEmpty
          ? (choices.first['message']?['content']?.toString() ?? '')
          : decoded['output']?.toString() ?? response.body;
      return AiResponse(success: true, output: content.trim());
    } catch (e) {
      return AiResponse(
        success: false,
        output: 'Could not reach configured AI endpoint: $e',
      );
    } finally {
      if (client == null) httpClient.close();
    }
  }
}
