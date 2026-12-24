import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:android_windows_coding_agent/agent_client.dart';
import 'package:android_windows_coding_agent/agent_workspace_server.dart';
import 'package:android_windows_coding_agent/ai_connection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('agent workspace is loopback-only, token-protected, and chat-only', () async {
    final modelServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final modelRequest = Completer<Map<String, dynamic>>();
    modelServer.listen((request) async {
      modelRequest.complete(
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>,
      );
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'Hello from the configured model.'},
            },
          ],
        }),
      );
      await request.response.close();
    });

    final modelHttpClient = HttpClient();
    final bridge = AgentWorkspaceServer(
      client: AgentClient(httpClient: modelHttpClient),
    );
    final httpClient = HttpClient();
    final profile = AiConnectionProfile(
      slot: 1,
      name: 'Local test model',
      provider: ModelProvider.custom,
      endpoint: 'http://127.0.0.1:${modelServer.port}/v1',
      model: 'test-model',
      apiKey: '',
    );

    try {
      final endpoint = await bridge.start(profile);
      final token = bridge.apiKey!;
      expect(endpoint, startsWith('http://127.0.0.1:'));

      final unauthenticated = await httpClient.getUrl(
        Uri.parse('$endpoint/models'),
      );
      final unauthenticatedResponse = await unauthenticated.close();
      expect(unauthenticatedResponse.statusCode, HttpStatus.unauthorized);
      await utf8.decoder.bind(unauthenticatedResponse).join();

      final modelsRequest = await httpClient.getUrl(
        Uri.parse('$endpoint/models'),
      );
      modelsRequest.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final modelsResponse = await modelsRequest.close();
      final modelsBody = jsonDecode(
        await utf8.decoder.bind(modelsResponse).join(),
      ) as Map<String, dynamic>;
      expect(modelsResponse.statusCode, HttpStatus.ok);
      expect(
        (modelsBody['data'] as List).single['id'],
        'test-model',
      );

      final eventFuture = bridge.events.first;
      final chatRequest = await httpClient.postUrl(
        Uri.parse('$endpoint/chat/completions'),
      );
      chatRequest.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set('x-agent-name', 'Test Agent')
        ..contentType = ContentType.json;
      chatRequest.write(
        jsonEncode({
          'model': 'test-model',
          'messages': [
            {'role': 'system', 'content': 'Keep the answer concise.'},
            {'role': 'user', 'content': 'Say hello.'},
          ],
        }),
      );
      final chatResponse = await chatRequest.close();
      final chatBody = jsonDecode(
        await utf8.decoder.bind(chatResponse).join(),
      ) as Map<String, dynamic>;
      final receivedAtModel = await modelRequest.future;
      final event = await eventFuture;

      expect(chatResponse.statusCode, HttpStatus.ok);
      expect(
        ((chatBody['choices'] as List).single as Map)['message']['content'],
        'Hello from the configured model.',
      );
      expect(event.agentName, 'Test Agent');
      expect(event.prompt, contains('Say hello.'));
      expect(event.response, 'Hello from the configured model.');
      final messages = receivedAtModel['messages'] as List;
      expect(
        (messages.last as Map)['content'],
        contains('Keep the answer concise.'),
      );

      final toolsRequest = await httpClient.postUrl(
        Uri.parse('$endpoint/chat/completions'),
      );
      toolsRequest.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..contentType = ContentType.json;
      toolsRequest.write(
        jsonEncode({
          'messages': [
            {'role': 'user', 'content': 'Run a command.'},
          ],
          'tools': [],
        }),
      );
      final toolsResponse = await toolsRequest.close();
      expect(toolsResponse.statusCode, HttpStatus.badRequest);
      await utf8.decoder.bind(toolsResponse).join();
    } finally {
      await bridge.dispose();
      httpClient.close(force: true);
      modelHttpClient.close(force: true);
      await modelServer.close(force: true);
    }
  });
}
