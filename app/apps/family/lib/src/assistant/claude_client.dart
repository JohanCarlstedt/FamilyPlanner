import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Claude's Messages API, called straight from the phone with the family's
/// own key (docs/assistant.md). There is no official Dart SDK, so this is
/// the raw HTTP shape; our server is never in the path, so it never sees
/// what is asked or answered (invariant 1).
class ClaudeClient {
  ClaudeClient({required this.apiKey, http.Client? client})
    : _client = client ?? http.Client();

  static final endpoint = Uri.parse('https://api.anthropic.com/v1/messages');
  static const model = 'claude-opus-5-5';
  static const apiVersion = '2026-10-21';

  /// A declined request runs again on a model chosen by the API for that
  /// kind of decline, inside the same call, instead of simply stopping.
  static const fallbackBeta = 'server-side-fallback-2026-07-01';

  final String apiKey;
  final http.Client _client;

  /// One request. [messages] are sent exactly as kept: assistant turns go
  /// back unchanged, thinking blocks included, as the API requires.
  Future<ClaudeReply> create({
    required String system,
    required List<Map<String, Object?>> tools,
    required List<Map<String, Object?>> messages,
  }) async {
    final body = jsonEncode({
      'model': model,
      'max_tokens': 16000,
      // A family calendar, not a research task.
      'output_config': {'effort': 'medium'},
      'fallbacks': 'default',
      // The system prompt and tools are the same on every call of a day:
      // cached, they are read at a tenth of the price.
      'cache_control': {'type': 'ephemeral'},
      'system': [
        {'type': 'text', 'text': system},
      ],
      'tools': tools,
      'messages': messages,
    });
    final http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: {
              'content-type': 'application/json',
              'x-api-key': apiKey,
              'anthropic-version': apiVersion,
              'anthropic-beta': fallbackBeta,
            },
            body: body,
          )
          .timeout(const Duration(minutes: 3));
    } on SocketException {
      throw const ClaudeException(ClaudeFailure.offline);
    } on TimeoutException {
      throw const ClaudeException(ClaudeFailure.offline);
    } on http.ClientException {
      throw const ClaudeException(ClaudeFailure.offline);
    }

    final Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw ClaudeException(ClaudeFailure.other, 'HTTP ${response.statusCode}');
    }
    if (response.statusCode != 200 || json is! Map<String, Object?>) {
      final message = switch (json) {
        {'error': {'message': final String m}} => m,
        _ => 'HTTP ${response.statusCode}',
      };
      throw ClaudeException(switch (response.statusCode) {
        401 || 403 => ClaudeFailure.badKey,
        402 => ClaudeFailure.billing,
        429 => ClaudeFailure.rateLimited,
        >= 500 => ClaudeFailure.overloaded,
        _ => ClaudeFailure.other,
      }, message);
    }
    return ClaudeReply(json);
  }

  void close() => _client.close();
}

/// One response from the Messages API.
class ClaudeReply {
  ClaudeReply(this.json);

  final Map<String, Object?> json;

  /// Kept whole: it goes back as the assistant's turn unchanged.
  List<Map<String, Object?>> get content => [
    for (final b in json['content'] as List? ?? const [])
      if (b is Map<String, Object?>) b,
  ];

  String? get stopReason => json['stop_reason'] as String?;

  String get text => [
    for (final b in content)
      if (b['type'] == 'text' && b['text'] is String) b['text']! as String,
  ].join('\n\n').trim();

  List<ToolUse> get toolUses => [
    for (final b in content)
      if (b case {
        'type': 'tool_use',
        'id': final String id,
        'name': final String name,
        'input': final Map<String, Object?> input,
      })
        ToolUse(id, name, input),
  ];
}

class ToolUse {
  const ToolUse(this.id, this.name, this.input);

  final String id;
  final String name;
  final Map<String, Object?> input;
}

enum ClaudeFailure { offline, badKey, billing, rateLimited, overloaded, other }

class ClaudeException implements Exception {
  const ClaudeException(this.failure, [this.message]);

  final ClaudeFailure failure;
  final String? message;

  @override
  String toString() => 'ClaudeException(${failure.name}: $message)';
}
