import 'dart:convert';

import 'package:android_windows_coding_agent/agent_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
