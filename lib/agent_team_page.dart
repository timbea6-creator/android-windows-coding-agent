import 'package:material_ui/material_ui.dart';

import 'ai_connection.dart';

class AgentTeamPage extends StatefulWidget {
  const AgentTeamPage({
    required this.connections,
    required this.activeSlot,
    required this.workspaceFileCount,
    required this.hasWorkspace,
    required this.onRunTeam,
    super.key,
  });

  final List<AiConnectionProfile> connections;
  final int activeSlot;
  final int workspaceFileCount;
  final bool hasWorkspace;
  final Future<String> Function(
    List<AiConnectionProfile> agents,
    String task,
    ValueChanged<String> onProgress,
  )
  onRunTeam;

  @override
  State<AgentTeamPage> createState() => _AgentTeamPageState();
}

class _AgentTeamPageState extends State<AgentTeamPage> {
  static const _maxTeamSize = 3;

  final _taskController = TextEditingController();
  final _selectedSlots = <int>{};
  String? _progress;
  String? _result;
  String? _error;
  bool _running = false;

  List<AiConnectionProfile> get _configuredAgents {
    final agents = widget.connections
        .where(
          (profile) =>
              profile.isConfigured &&
              profile.slot != AiConnectionStore.defenseAgentSlot,
        )
        .toList();
    agents.sort((left, right) {
      if (left.slot == widget.activeSlot) return -1;
      if (right.slot == widget.activeSlot) return 1;
      return left.slot.compareTo(right.slot);
    });
    return agents;
  }

  @override
  void initState() {
    super.initState();
    _selectDefaults();
  }

  @override
  void didUpdateWidget(covariant AgentTeamPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final configuredSlots = _configuredAgents.map((profile) => profile.slot).toSet();
    _selectedSlots.removeWhere((slot) => !configuredSlots.contains(slot));
    if (_selectedSlots.isEmpty) _selectDefaults();
  }

  void _selectDefaults() {
    _selectedSlots.clear();
    final agents = _configuredAgents;
    if (agents.isEmpty) return;
    _selectedSlots.add(
      agents.any((profile) => profile.slot == widget.activeSlot)
          ? widget.activeSlot
          : agents.first.slot,
    );
    final secondAgent = agents.where(
      (profile) => !_selectedSlots.contains(profile.slot),
    );
    if (secondAgent.isNotEmpty) _selectedSlots.add(secondAgent.first.slot);
  }

  @override
  void dispose() {
    _taskController.dispose();
    super.dispose();
  }

  Future<void> _runTeam() async {
    final task = _taskController.text.trim();
    final agents = [
      for (final profile in _configuredAgents)
        if (_selectedSlots.contains(profile.slot)) profile,
    ];
    if (!widget.hasWorkspace) {
      setState(() => _error = 'Open a workspace and load source files first.');
      return;
    }
    if (task.isEmpty) {
      setState(() => _error = 'Describe the coding goal for the team.');
      return;
    }
    if (agents.length < 2) {
      setState(() => _error = 'Select at least two configured agents.');
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Run this agent team?'),
        content: SelectableText(
          'Each selected agent will receive your goal and the '
          '${widget.workspaceFileCount} loaded workspace file(s). Agents run '
          'sequentially; each reviewer receives the prior draft. Provider charges '
          'may apply. No file changes are applied without a separate approval.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Run team'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;

    setState(() {
      _running = true;
      _error = null;
      _result = null;
      _progress = 'Starting the team…';
    });
    try {
      final result = await widget.onRunTeam(agents, task, (progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (mounted) setState(() => _error = 'The agent team failed: $error');
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final agents = _configuredAgents;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Create named agents in Connections by giving each configured model '
            'a name and reusable role instructions. Select two or three agents '
            'below to plan, code, and review a goal in sequence. The active agent '
            'runs first, then remaining agents run in slot order.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          Text(
            widget.hasWorkspace
                ? 'Workspace ready: ${widget.workspaceFileCount} file(s).'
                : 'No workspace files are loaded. Open a project in Code or Python IDE first.',
          ),
          const SizedBox(height: 12),
          if (agents.length < 2)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Configure at least two model connections to create an agent team.',
                ),
              ),
            )
          else ...[
            Text(
              'Choose up to $_maxTeamSize agents (${_selectedSlots.length} selected)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final agent in agents)
              Card(
                child: CheckboxListTile(
                  value: _selectedSlots.contains(agent.slot),
                  onChanged: _running
                      ? null
                      : (selected) {
                          setState(() {
                            if (selected == true) {
                              if (_selectedSlots.length < _maxTeamSize) {
                                _selectedSlots.add(agent.slot);
                              }
                            } else {
                              _selectedSlots.remove(agent.slot);
                            }
                          });
                        },
                  title: Text('${agent.name} · ${agent.model}'),
                  subtitle: Text(
                    agent.instructions.isEmpty
                        ? '${agent.provider.displayName} · no custom role instructions'
                        : '${agent.provider.displayName}\n${agent.instructions}',
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _taskController,
              minLines: 3,
              maxLines: 7,
              enabled: !_running,
              decoration: const InputDecoration(
                labelText: 'Coding goal',
                hintText: 'Describe the software change the team should make.',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _running ? null : _runTeam,
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.groups_outlined),
                label: Text(_running ? 'Agents working…' : 'Run agent team'),
              ),
            ),
          ],
          if (_progress != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_progress!),
            ),
          if (_result != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(_result!),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }
}
