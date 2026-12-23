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
}
