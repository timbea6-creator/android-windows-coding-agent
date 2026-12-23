import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class AgentChange {
  const AgentChange({required this.path, required this.content});

  final String path;
  final String content;
}

class AgentReply {
  const AgentReply({required this.message, required this.changes});

  final String message;
  final List<AgentChange> changes;
}

class AgentClient {
  AgentClient({HttpClient? httpClient}) : _httpClient = httpClient;

  final HttpClient? _httpClient;

  Future<AgentReply> request({
    required String endpoint,
    required String model,
    required String apiKey,
    required String task,
    required Map<String, String> files,
  }) async {
    final uri = _completionUri(endpoint);
    final client = _httpClient ?? HttpClient();
    final ownsClient = _httpClient == null;

    try {
      final request = await client
          .postUrl(uri)
          .timeout(const Duration(seconds: 20));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $apiKey')
        ..contentType = ContentType.json;
      request.write(
        jsonEncode({
          'model': model,
          'temperature': 0.2,
          'messages': [
            {
              'role': 'system',
              'content':
                  'You are a coding agent. Use only the supplied workspace files. '
                  'Return exactly one JSON object with this shape: '
                  '{"message":"brief explanation","changes":[{"path":"relative/path","content":"complete file contents"}]}. '
                  'Do not include markdown fences. Use an empty changes array when no edits are needed. '
                  'Never request or expose secrets.',
            },
            {
              'role': 'user',
              'content': jsonEncode({'task': task, 'workspace_files': files}),
            },
          ],
        }),
      );

      final response = await request.close().timeout(
        const Duration(minutes: 2),
      );
      const maxResponseBytes = 5 * 1024 * 1024;
      if (response.contentLength > maxResponseBytes) {
        throw const FormatException('The model response is larger than 5 MiB.');
      }
      final responseBytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (responseBytes.length + chunk.length > maxResponseBytes) {
          throw const FormatException(
            'The model response is larger than 5 MiB.',
          );
        }
        responseBytes.add(chunk);
      }
      final body = utf8.decode(responseBytes.takeBytes());
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = body.length > 1000 ? body.substring(0, 1000) : body;
        throw HttpException(
          'Model service returned HTTP ${response.statusCode}: $detail',
          uri: uri,
        );
      }

      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final content =
          decoded['choices'] is List && (decoded['choices'] as List).isNotEmpty
          ? ((decoded['choices'] as List).first
                as Map<String, dynamic>)['message']
          : null;
      final text = content is Map<String, dynamic> ? content['content'] : null;
      if (text is! String || text.trim().isEmpty) {
        throw const FormatException(
          'The model response did not contain message content.',
        );
      }
      return parseReply(text);
    } finally {
      if (ownsClient) client.close(force: true);
    }
  }

  static AgentReply parseReply(String text) {
    var jsonText = text.trim();
    if (jsonText.startsWith('```')) {
      jsonText = jsonText.replaceFirst(RegExp(r'^```(?:json)?\s*'), '');
      jsonText = jsonText.replaceFirst(RegExp(r'\s*```$'), '');
    }
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The model response must be a JSON object.');
    }

    final message = decoded['message'];
    final rawChanges = decoded['changes'];
    if (message is! String || rawChanges is! List) {
      throw const FormatException(
        'The model response is missing message or changes.',
      );
    }
    if (rawChanges.length > 50) {
      throw const FormatException(
        'The model proposed more than 50 file changes.',
      );
    }

    final changes = <AgentChange>[];
    for (final item in rawChanges) {
      if (item is! Map<String, dynamic> ||
          item['path'] is! String ||
          item['content'] is! String) {
        throw const FormatException(
          'Each change must contain a path and file content.',
        );
      }
      final path = item['path'] as String;
      if (!isSafeRelativePath(path)) {
        throw FormatException(
          'The model proposed an unsafe workspace path: $path',
        );
      }
      final content = item['content'] as String;
      if (content.length > 1024 * 1024) {
        throw FormatException('The proposed file is larger than 1 MiB: $path');
      }
      changes.add(AgentChange(path: path, content: content));
    }
    return AgentReply(message: message, changes: changes);
  }

  static bool isSafeRelativePath(String path) {
    if (path.isEmpty ||
        path.contains('\u0000') ||
        path.startsWith('/') ||
        path.startsWith(r'\')) {
      return false;
    }
    if (RegExp(r'^[a-zA-Z]:').hasMatch(path)) return false;
    final segments = path.replaceAll('\\', '/').split('/');
    return segments.every((segment) {
      final windowsName = segment.split('.').first.trimRight().toLowerCase();
      return segment.isNotEmpty &&
          segment != '.' &&
          segment != '..' &&
          !segment.contains(':') &&
          !segment.contains(RegExp(r'[\x00-\x1f]')) &&
          !segment.endsWith('.') &&
          !segment.endsWith(' ') &&
          !RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$')
              .hasMatch(windowsName);
    });
  }

  static Uri _completionUri(String endpoint) {
    final base = Uri.tryParse(endpoint.trim());
    if (base == null ||
        (base.scheme != 'https' && base.scheme != 'http') ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        (base.scheme == 'http' &&
            !{
              'localhost',
              '127.0.0.1',
              '::1',
            }.contains(base.host.toLowerCase()))) {
      throw const FormatException('Enter a valid HTTP(S) model endpoint URL.');
    }
    if (base.path.endsWith('/chat/completions')) return base;
    final path =
        '${base.path.replaceFirst(RegExp(r'/$'), '')}/chat/completions';
    return base.replace(path: path);
  }
}
