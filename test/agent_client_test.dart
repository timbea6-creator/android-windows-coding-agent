import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:android_windows_coding_agent/agent_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final provider in [ModelProvider.openAI, ModelProvider.deepSeek]) {
    test(
      'uses OpenAI-compatible chat completions for ${provider.displayName}',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final requestReceived = Completer<Map<String, Object?>>();
        server.listen((request) async {
          final payload =
              jsonDecode(await utf8.decoder.bind(request).join())
                  as Map<String, dynamic>;
          requestReceived.complete({
            'path': request.uri.path,
            'authorization': request.headers.value('authorization'),
            'payload': payload,
          });
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'Compatible response'},
                },
              ],
            }),
          );
          await request.response.close();
        });
        final client = HttpClient();

        try {
          final response = await AgentClient(httpClient: client).research(
            endpoint: 'http://127.0.0.1:${server.port}/v1',
            model: provider.defaultModel,
            apiKey: 'test-key',
            provider: provider,
            question: 'Research this',
            sources: const [],
          );
          final sent = await requestReceived.future;
          final payload = sent['payload']! as Map<String, dynamic>;

          expect(response, 'Compatible response');
          expect(sent['path'], '/v1/chat/completions');
          expect(sent['authorization'], 'Bearer test-key');
          expect(payload['model'], provider.defaultModel);
          expect(payload['messages'], isA<List<dynamic>>());
        } finally {
          client.close(force: true);
          await server.close(force: true);
        }
      },
    );
  }

  test('uses the Anthropic Messages API for Claude requests', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requestReceived = Completer<Map<String, Object?>>();
    server.listen((request) async {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      requestReceived.complete({
        'path': request.uri.path,
        'apiKey': request.headers.value('x-api-key'),
        'version': request.headers.value('anthropic-version'),
        'payload': payload,
      });
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'content': [
            {'type': 'text', 'text': 'Claude response'},
          ],
        }),
      );
      await request.response.close();
    });
    final client = HttpClient();

    try {
      final response = await AgentClient(httpClient: client).research(
        endpoint: 'http://127.0.0.1:${server.port}/v1',
        model: 'claude-sonnet-4-5',
        apiKey: 'test-key',
        provider: ModelProvider.anthropic,
        question: 'Research this',
        sources: const [],
      );
      final sent = await requestReceived.future;
      final payload = sent['payload']! as Map<String, dynamic>;

      expect(response, 'Claude response');
      expect(sent['path'], '/v1/messages');
      expect(sent['apiKey'], 'test-key');
      expect(sent['version'], '2023-06-01');
      expect(payload['model'], 'claude-sonnet-4-5');
      expect(payload['system'], contains('user-provided sources'));
      expect(payload['messages'], isA<List<dynamic>>());
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  group('AgentClient.parseReply', () {
    test('parses a JSON reply containing complete file content', () {
      final reply = AgentClient.parseReply(
        '{"message":"Updated the greeting.","changes":'
        '[{"path":"lib/main.dart","content":"void main() {}"}]}',
      );

      expect(reply.message, 'Updated the greeting.');
      expect(reply.changes, hasLength(1));
      expect(reply.changes.single.path, 'lib/main.dart');
      expect(reply.changes.single.content, 'void main() {}');
    });

    test('accepts a fenced JSON object and empty changes', () {
      final reply = AgentClient.parseReply(
        '```json\n{"message":"No edits needed.","changes":[]}\n```',
      );

      expect(reply.message, 'No edits needed.');
      expect(reply.changes, isEmpty);
    });

    test('rejects paths that could escape the selected workspace', () {
      for (final path in [
        '../outside.txt',
        r'..\outside.txt',
        r'C:\outside.txt',
        '/outside.txt',
        'NUL.txt',
      ]) {
        expect(AgentClient.isSafeRelativePath(path), isFalse);
      }

      expect(
        () => AgentClient.parseReply(
          jsonEncode({
            'message': 'Unsafe',
            'changes': [
              {'path': '../outside.txt', 'content': 'bad'},
            ],
          }),
        ),
        throwsFormatException,
      );
    });
  });
}
