import 'package:android_windows_coding_agent/learning_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fine-tuning examples contain only approved edits', () {
    final record = LearningRecord(
      id: 'one',
      kind: 'coding',
      createdAt: DateTime.utc(2025),
      prompt: 'Add a greeting.',
      response: 'Updated the greeting.',
      approvedChanges: const {'lib/main.dart': 'void main() {}'},
    );

    expect(record.toFineTuningExample(), {
      'messages': [
        {'role': 'user', 'content': 'Add a greeting.'},
        {
          'role': 'assistant',
          'content':
              'Updated the greeting.\n\nUpdated file: lib/main.dart\nvoid main() {}',
        },
      ],
    });
  });

  test('imports plain text as coding reference memory', () {
    final records = LearningStore.parseTrainingFiles(
      const {'flutter-notes.txt': 'Use const widgets where possible.'},
      now: DateTime.utc(2025),
    );

    expect(records, hasLength(1));
    expect(records.single.kind, 'reference');
    expect(records.single.prompt, 'Coding reference: flutter-notes.txt');
    expect(records.single.response, 'Use const widgets where possible.');
  });

  test('imports OpenAI and ShareGPT conversation examples', () {
    final records = LearningStore.parseTrainingFiles(
      {
        'openai.jsonl':
            '{"messages":[{"role":"user","content":"Fix a bug"},{"role":"assistant","content":"Check the null case."}]}',
        'sharegpt.json':
            '[{"conversations":[{"from":"human","value":"Add a test"},{"from":"gpt","value":"Write a focused unit test."}]}]',
        'chatgpt.json':
            '[{"mapping":{"u":{"message":{"author":{"role":"user"},"content":{"parts":["Fix null input."]}}},"a":{"message":{"author":{"role":"assistant"},"content":{"parts":["Add a null guard."]}}}}}]',
      },
      now: DateTime.utc(2025),
    );

    expect(records, hasLength(3));
    expect(records.map((record) => record.kind), everyElement('training'));
    expect(records.map((record) => record.prompt), [
      'Fix a bug',
      'Add a test',
      'Fix null input.',
    ]);
    expect(records.map((record) => record.response), [
      'Check the null case.',
      'Write a focused unit test.',
      'Add a null guard.',
    ]);
  });

  test('rejects unsupported AI training record formats', () {
    expect(
      () => LearningStore.parseTrainingFiles(
        const {
          'unknown.json': '{"input_text":"question","target_text":"answer"}',
        },
      ),
      throwsFormatException,
    );
  });
}
