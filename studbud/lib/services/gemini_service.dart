import 'dart:convert';

import 'package:http/http.dart' as http;

class GeminiService {
  static const String _apiKey =
      String.fromEnvironment('GEMINI_API_KEY');

  static const String _endpoint =
      'https://generativelanguage.googleapis.com/v1beta/interactions';

  static const String _model = 'gemini-3.8-flash';

  Future<String> generateStudyPlan({
    required List<Map<String, dynamic>> sessionHistory,
    String? subjectFocus,
  }) async {
    if (_apiKey.isEmpty) {
      throw StateError('Gemini API key is not configured.');
    }

    final subjectLine = subjectFocus != null && subjectFocus.isNotEmpty
        ? 'They are currently studying: $subjectFocus\n'
        : '';

    final prompt = '''
You are StudBud, an AI study mentor.

Below is a JSON array of the learner's recent study sessions.
Each session contains engagement information such as focusScore,
attentionPercentage, engagementLevel, fatigueLevel, eyesClosed,
and lookingAway readings.

Based on this behavioral history, generate:

1. A short 2-3 sentence summary of their recent focus/fatigue pattern.
2. A personalized study schedule recommendation.
3. One concrete revision or quiz suggestion.
4. A short, genuine motivational note.

$subjectLine

Session history JSON:
${jsonEncode(sessionHistory)}

Keep the whole response under 150 words.
Use plain text.
Do not use markdown headers.
''';

    final response = await http.post(
      Uri.parse(_endpoint),
      headers: {
        'x-goog-api-key': _apiKey,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': _model,
        'input': prompt,
      }),
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Gemini API error ${response.statusCode}: ${response.body}',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;

    final steps = body['steps'];

    if (steps is! List) {
      throw const FormatException(
        'Gemini returned no response steps.',
      );
    }

    for (final step in steps) {
      if (step is! Map<String, dynamic>) continue;

      if (step['type'] != 'model_output') continue;

      final content = step['content'];

      if (content is! List) continue;

      for (final block in content) {
        if (block is! Map<String, dynamic>) continue;

        if (block['type'] == 'text' && block['text'] is String) {
          final text = (block['text'] as String).trim();

          if (text.isNotEmpty) {
            return text;
          }
        }
      }
    }

    throw const FormatException(
      'Gemini returned no text output.',
    );
  }
}