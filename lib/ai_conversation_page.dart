import 'package:material_ui/material_ui.dart';

import 'ai_connection.dart';
import 'agent_client.dart';
import 'learning_store.dart';

class AiConversationPage extends StatefulWidget {
  const AiConversationPage({
    required this.client,
    required this.store,
    required this.connections,
    super.key,
  });

  final AgentClient client;
  final LearningStore store;
  final List<AiConnectionProfile> connections;

  @override
  State<AiConversationPage> createState() => _AiConversationPageState();
}

class _AiConversationPageState extends State<AiConversationPage> {
  final _messageController = TextEditingController();
  final _lessonController = TextEditingController();
  final _turnsBySlot =
      <int, List<({String role, String content, String agent})>>{};
  int? _selectedSlot;
  bool _sending = false;
  bool _savingLesson = false;
  String? _error;

  @override
  void dispose() {
    _messageController.dispose();
    _lessonController.dispose();
    super.dispose();
  }

  List<AiConnectionProfile> get _configuredConnections =>
      widget.connections.where((connection) => connection.isConfigured).toList();

  AiConnectionProfile? get _selectedConnection {
    final connections = _configuredConnections;
    if (connections.isEmpty) return null;
    return connections.firstWhere(
      (connection) => connection.slot == _selectedSlot,
      orElse: () => connections.first,
    );
  }

  List<({String role, String content, String agent})> get _turns {
    final slot = _selectedConnection?.slot;
    return slot == null ? const [] : _turnsBySlot[slot] ?? const [];
  }

  @override
  void didUpdateWidget(covariant AiConversationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    for (final oldConnection in oldWidget.connections) {
      AiConnectionProfile? updated;
      for (final connection in widget.connections) {
        if (connection.slot == oldConnection.slot) updated = connection;
      }
      if (updated == null ||
          updated.provider != oldConnection.provider ||
          updated.endpoint != oldConnection.endpoint ||
          updated.model != oldConnection.model ||
          updated.apiKey != oldConnection.apiKey) {
        _turnsBySlot.remove(oldConnection.slot);
      }
    }
    if (!_configuredConnections.any(
      (connection) => connection.slot == _selectedSlot,
    )) {
      final connections = _configuredConnections;
      _selectedSlot = connections.isEmpty ? null : connections.first.slot;
      _loadLessonForSelectedSlot();
    }
  }

  void _loadLessonForSelectedSlot() {
    final assistantTurns = _turns
        .where((turn) => turn.role == 'assistant')
        .toList();
    _lessonController.text =
        assistantTurns.isEmpty ? '' : assistantTurns.last.content;
  }

  Future<void> _send() async {
    final prompt = _messageController.text.trim();
    if (prompt.isEmpty || _sending) return;
    final connection = _selectedConnection;
    if (connection == null) {
      _showError('Configure at least one connection in Connections first.');
      return;
    }

    final agentName = '${connection.name} · ${connection.model}';

    final turns = _turnsBySlot.putIfAbsent(connection.slot, () => []);
    final firstHistoryIndex = turns.length > 20 ? turns.length - 20 : 0;
    final previousMessages = turns
        .skip(firstHistoryIndex)
        .map((turn) => {'role': turn.role, 'content': turn.content})
        .toList();
    setState(() {
      _sending = true;
      _error = null;
      turns.add((role: 'user', content: prompt, agent: agentName));
      _messageController.clear();
    });

    try {
      final response = await widget.client.converse(
        endpoint: connection.endpoint,
        model: connection.model,
        apiKey: connection.apiKey,
        provider: connection.provider,
        messages: [
          ...previousMessages,
          {'role': 'user', 'content': prompt},
        ],
        agentInstructions: connection.instructions,
      );
      if (!mounted) return;
      setState(() {
        turns.add((role: 'assistant', content: response, agent: agentName));
        _lessonController.text = response;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        turns.removeLast();
        _messageController.text = prompt;
        _error = 'The AI conversation request failed: $error';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _saveLesson() async {
    final lesson = _lessonController.text.trim();
    final assistantTurns = _turns
        .where((turn) => turn.role == 'assistant')
        .toList();
    if (lesson.isEmpty || assistantTurns.isEmpty || _savingLesson) return;
    final lastAssistant = assistantTurns.last;

    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save this lesson to memory?'),
        content: SingleChildScrollView(
          child: SelectableText(lesson),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save lesson'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;

    setState(() {
      _savingLesson = true;
      _error = null;
    });
    try {
      await widget.store.add(
        LearningRecord(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          kind: 'lesson',
          createdAt: DateTime.now(),
          prompt: 'User-directed lesson from ${lastAssistant.agent}',
          response: lesson,
          sources: [
            {'title': lastAssistant.agent, 'type': 'AI conversation'},
          ],
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your lesson was saved to memory.')),
      );
    } catch (error) {
      _showError('Could not save this lesson to memory: $error');
    } finally {
      if (mounted) setState(() => _savingLesson = false);
    }
  }

  void _showError(String message) {
    if (mounted) setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    final canSaveLesson = _turns.any((turn) => turn.role == 'assistant');
    final connections = _configuredConnections;
    final selected = _selectedConnection;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Talk with a configured AI, then write the specific lesson you want '
              'the agent to remember. Lessons are saved only when you approve them; '
              'this does not train model weights. Connect up to ten models or local '
              'inference endpoints plus the reserved defense-agent slot in Connections.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Row(
              children: [
                const Text('Talk to:'),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<int>(
                    isExpanded: true,
                    value: selected?.slot,
                    items: [
                      for (final connection in connections)
                        DropdownMenuItem(
                          value: connection.slot,
                          child: Text(
                            '${connection.name} · ${connection.model}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        ),
                    ],
                    onChanged: _sending
                        ? null
                        : (slot) {
                            if (slot != null) {
                              setState(() {
                                _selectedSlot = slot;
                                _error = null;
                                _loadLessonForSelectedSlot();
                              });
                            }
                          },
                  ),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: _turns.isEmpty
                  ? const Center(
                      child: Text(
                        'Start a conversation. Configure a model or inference '
                        'endpoint in Connections.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      itemCount: _turns.length,
                      itemBuilder: (context, index) {
                        final turn = _turns[index];
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  turn.role == 'user' ? 'You' : turn.agent,
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                                const SizedBox(height: 4),
                                SelectableText(turn.content),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (canSaveLesson)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('What should the agent learn from this chat?'),
                      TextField(
                        controller: _lessonController,
                        minLines: 2,
                        maxLines: 5,
                        decoration: const InputDecoration(
                          hintText: 'Edit the lesson to exactly what you want remembered.',
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.icon(
                          onPressed: _savingLesson ? null : _saveLesson,
                          icon: const Icon(Icons.psychology_outlined),
                          label: Text(
                            _savingLesson ? 'Saving…' : 'Save lesson to memory',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    enabled: !_sending,
                    minLines: 1,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: 'Ask the AI a question',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _sending ? null : _send,
                  icon: _sending
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send),
                  label: const Text('Send'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
