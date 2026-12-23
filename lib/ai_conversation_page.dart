import 'package:material_ui/material_ui.dart';

import 'agent_client.dart';
import 'learning_store.dart';

class AiConversationPage extends StatefulWidget {
  const AiConversationPage({
    required this.client,
    required this.store,
    required this.primaryEndpoint,
    required this.primaryModel,
    required this.primaryApiKey,
    required this.primaryProvider,
    required this.secondaryEndpoint,
    required this.secondaryModel,
    required this.secondaryApiKey,
    super.key,
  });

  final AgentClient client;
  final LearningStore store;
  final String primaryEndpoint;
  final String primaryModel;
  final String primaryApiKey;
  final ModelProvider primaryProvider;
  final String secondaryEndpoint;
  final String secondaryModel;
  final String secondaryApiKey;

  @override
  State<AiConversationPage> createState() => _AiConversationPageState();
}

class _AiConversationPageState extends State<AiConversationPage> {
  final _messageController = TextEditingController();
  final _lessonController = TextEditingController();
  final _turns = <({String role, String content, String agent})>[];
  bool _usingSecondary = false;
  bool _sending = false;
  bool _savingLesson = false;
  String? _error;

  @override
  void dispose() {
    _messageController.dispose();
    _lessonController.dispose();
    super.dispose();
  }

  bool get _hasSecondary =>
      widget.secondaryEndpoint.trim().isNotEmpty &&
      widget.secondaryModel.trim().isNotEmpty;

  Future<void> _send() async {
    final prompt = _messageController.text.trim();
    if (prompt.isEmpty || _sending) return;
    if (_usingSecondary && !_hasSecondary) {
      _showError('Configure a second AI in Model settings first.');
      return;
    }

    final endpoint = _usingSecondary
        ? widget.secondaryEndpoint
        : widget.primaryEndpoint;
    final model = _usingSecondary ? widget.secondaryModel : widget.primaryModel;
    final apiKey = _usingSecondary
        ? widget.secondaryApiKey
        : widget.primaryApiKey;
    final provider = _usingSecondary
        ? ModelProvider.custom
        : widget.primaryProvider;
    final agentName = _usingSecondary
        ? 'Second AI ($model)'
        : '${provider.displayName} ($model)';
    if (endpoint.trim().isEmpty || model.trim().isEmpty) {
      _showError('Configure an endpoint and model in Model settings first.');
      return;
    }

    final firstHistoryIndex = _turns.length > 20 ? _turns.length - 20 : 0;
    final previousMessages = _turns
        .skip(firstHistoryIndex)
        .map((turn) => {'role': turn.role, 'content': turn.content})
        .toList();
    setState(() {
      _sending = true;
      _error = null;
      _turns.add((role: 'user', content: prompt, agent: agentName));
      _messageController.clear();
    });

    try {
      final response = await widget.client.converse(
        endpoint: endpoint,
        model: model,
        apiKey: apiKey,
        provider: provider,
        messages: [
          ...previousMessages,
          {'role': 'user', 'content': prompt},
        ],
      );
      if (!mounted) return;
      setState(() {
        _turns.add((role: 'assistant', content: response, agent: agentName));
        _lessonController.text = response;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _turns.removeLast();
        _messageController.text = prompt;
        _error = 'The AI conversation request failed: $error';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _saveLesson() async {
    final lesson = _lessonController.text.trim();
    final lastAssistant = _turns.lastWhere(
      (turn) => turn.role == 'assistant',
      orElse: () => (role: '', content: '', agent: ''),
    );
    if (lesson.isEmpty || lastAssistant.role.isEmpty || _savingLesson) return;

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
          kind: 'reference',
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
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Talk with a configured AI, then write the specific lesson you want '
              'the agent to remember. Lessons are saved only when you approve them; '
              'this does not train model weights. Connect your own OpenAI-compatible '
              'LLM through Model settings.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Row(
              children: [
                const Text('Talk to:'),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<bool>(
                    isExpanded: true,
                    value: _usingSecondary,
                    items: [
                      DropdownMenuItem(
                        value: false,
                        child: Text(
                          '${widget.primaryProvider.displayName} · ${widget.primaryModel}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: true,
                        enabled: _hasSecondary,
                        child: Text(
                          _hasSecondary
                              ? 'Second AI · ${widget.secondaryModel}'
                              : 'Second AI · configure in Model settings',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: _sending
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() {
                                _usingSecondary = value;
                                _error = null;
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
                        'Start a conversation. Use Model settings to connect your own LLM API.',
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
