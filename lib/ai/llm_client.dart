import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Free-tier providers that speak the OpenAI chat-completions format.
/// Model names on free tiers change often, so the model is a setting and
/// Settings can fetch the provider's live model list.
class AiProvider {
  final String id;
  final String name;
  final String baseUrl;
  final String defaultModel;
  final String keyUrl;
  final String note;
  const AiProvider(this.id, this.name, this.baseUrl, this.defaultModel, this.keyUrl, this.note);
}

const aiProviders = [
  AiProvider(
    'groq',
    'Groq',
    'https://api.groq.com/openai/v1',
    'openai/gpt-oss-20b',
    'https://console.groq.com/keys',
    'Free plan, no card. Very fast. Around 1,000 requests a day.',
  ),
  AiProvider(
    'gemini',
    'Google Gemini',
    'https://generativelanguage.googleapis.com/v1beta/openai',
    'gemini-flash-latest',
    'https://aistudio.google.com/apikey',
    'Free tier, no card. Google may use free-tier prompts to improve its products.',
  ),
  AiProvider(
    'openrouter',
    'OpenRouter (free models)',
    'https://openrouter.ai/api/v1',
    'meta-llama/llama-3.3-70b-instruct:free',
    'https://openrouter.ai/keys',
    'Only models ending in ":free" cost nothing. About 50 requests a day.',
  ),
];

AiProvider providerById(String? id) => aiProviders.firstWhere((p) => p.id == id, orElse: () => aiProviders.first);

class AiConfig {
  final AiProvider provider;
  final String apiKey;
  final String model;
  const AiConfig({required this.provider, required this.apiKey, required this.model});
  bool get ready => apiKey.trim().isNotEmpty && model.trim().isNotEmpty;
}

enum LlmErrorKind { noKey, offline, rateLimited, badKey, badModel, server, badReply }

class LlmException implements Exception {
  final LlmErrorKind kind;
  final String detail;
  const LlmException(this.kind, [this.detail = '']);

  /// Short message for the user.
  String get friendly => switch (kind) {
        LlmErrorKind.noKey => 'Add a free AI key in Settings to use Nudge.',
        LlmErrorKind.offline => "You're offline. Nudge will work again once you're connected.",
        LlmErrorKind.rateLimited => 'The free AI limit is used up for now. Try again in a bit.',
        LlmErrorKind.badKey => 'The AI key was refused. Check it in Settings.',
        LlmErrorKind.badModel => 'That AI model is not available. Pick another one in Settings.',
        LlmErrorKind.server => 'The AI service had a problem. Try again in a moment.',
        LlmErrorKind.badReply => 'Nudge got a confusing answer. Try asking again.',
      };

  @override
  String toString() => 'LlmException($kind, $detail)';
}

class LlmClient {
  final AiConfig config;
  final http.Client _http;
  final Duration timeout;

  LlmClient(this.config, {http.Client? httpClient, this.timeout = const Duration(seconds: 45)})
      : _http = httpClient ?? http.Client();

  Map<String, String> get _headers => {
        'Authorization': 'Bearer ${config.apiKey.trim()}',
        'Content-Type': 'application/json',
        if (config.provider.id == 'openrouter') 'X-Title': 'Nudge checklist app',
      };

  /// Sends a chat request and returns the reply text. With [json], asks for a
  /// JSON object reply; if the model refuses that option, retries plainly.
  Future<String> complete(List<Map<String, String>> messages,
      {bool json = true, double temperature = 0.3, int maxTokens = 2000}) async {
    if (!config.ready) throw const LlmException(LlmErrorKind.noKey);
    final base = <String, dynamic>{
      'model': config.model.trim(),
      'messages': messages,
      'temperature': temperature,
      'max_tokens': maxTokens,
    };
    final extras = <String, dynamic>{
      if (json) 'response_format': {'type': 'json_object'},
      if (_isReasoningModel) 'reasoning_effort': 'low',
    };
    try {
      return await _post({...base, ...extras});
    } on LlmException catch (e) {
      if (extras.isNotEmpty && e.kind == LlmErrorKind.server && e.detail.startsWith('400')) {
        return _post(base); // model did not accept JSON mode / reasoning option
      }
      rethrow;
    }
  }

  bool get _isReasoningModel {
    final m = config.model.toLowerCase();
    return m.contains('gpt-oss') || (config.provider.id == 'gemini' && m.contains('2.5'));
  }

  Future<String> _post(Map<String, dynamic> body) async {
    final uri = Uri.parse('${config.provider.baseUrl}/chat/completions');
    http.Response res;
    try {
      res = await _http.post(uri, headers: _headers, body: jsonEncode(body)).timeout(timeout);
    } on SocketException catch (e) {
      throw LlmException(LlmErrorKind.offline, e.message);
    } on TimeoutException {
      throw const LlmException(LlmErrorKind.offline, 'timeout');
    } on http.ClientException catch (e) {
      throw LlmException(LlmErrorKind.offline, e.message);
    }
    _check(res);
    try {
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final choices = data['choices'] as List?;
      final msg = (choices?.first as Map?)?['message'] as Map?;
      final content = msg?['content'];
      if (content is String && content.trim().isNotEmpty) return content;
      if (content is List) {
        return content.map((p) => p is Map ? (p['text'] ?? '') : '').join();
      }
      throw const LlmException(LlmErrorKind.badReply, 'empty content');
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException(LlmErrorKind.badReply, e.toString());
    }
  }

  void _check(http.Response res) {
    final code = res.statusCode;
    if (code >= 200 && code < 300) return;
    final snippet = res.body.length > 300 ? res.body.substring(0, 300) : res.body;
    if (code == 429) throw LlmException(LlmErrorKind.rateLimited, snippet);
    if (code == 401 || code == 403) throw LlmException(LlmErrorKind.badKey, snippet);
    if (code == 404 || (code == 400 && snippet.toLowerCase().contains('model') && snippet.toLowerCase().contains('not'))) {
      throw LlmException(LlmErrorKind.badModel, snippet);
    }
    throw LlmException(LlmErrorKind.server, '$code $snippet');
  }

  /// Live list of model ids from the provider (for the Settings picker).
  /// OpenRouter is filtered to free models only.
  Future<List<String>> listModels() async {
    if (config.apiKey.trim().isEmpty) throw const LlmException(LlmErrorKind.noKey);
    final uri = Uri.parse('${config.provider.baseUrl}/models');
    http.Response res;
    try {
      res = await _http.get(uri, headers: _headers).timeout(timeout);
    } on SocketException catch (e) {
      throw LlmException(LlmErrorKind.offline, e.message);
    } on TimeoutException {
      throw const LlmException(LlmErrorKind.offline, 'timeout');
    }
    _check(res);
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final list = (data is Map ? data['data'] : data) as List? ?? const [];
    var ids = list
        .whereType<Map>()
        .map((m) => (m['id'] ?? '').toString().replaceFirst('models/', ''))
        .where((id) => id.isNotEmpty)
        .toList();
    if (config.provider.id == 'openrouter') ids = ids.where((i) => i.endsWith(':free')).toList();
    // Skip models that are not for chat.
    ids = ids.where((i) => !RegExp(r'whisper|tts|embed|guard|imagen|veo|image|audio|vision-only|moderation', caseSensitive: false).hasMatch(i)).toList();
    ids.sort();
    return ids;
  }
}

/// Pulls the first JSON object out of a model reply (handles ```json fences
/// and extra text around it).
Map<String, dynamic>? extractJsonObject(String text) {
  var t = text.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  try {
    final v = jsonDecode(t);
    if (v is Map) return Map<String, dynamic>.from(v);
  } catch (_) {}
  final start = t.indexOf('{');
  final end = t.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final v = jsonDecode(t.substring(start, end + 1));
    if (v is Map) return Map<String, dynamic>.from(v);
  } catch (_) {}
  return null;
}
