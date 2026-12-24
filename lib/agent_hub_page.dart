import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'agent_discovery_service.dart';
import 'agent_workspace_server.dart';
import 'ai_connection.dart';

class AgentHubPage extends StatefulWidget {
  const AgentHubPage({
    required this.connections,
    required this.activeSlot,
    required this.onRegisterDiscoveredAgent,
    super.key,
  });

  final List<AiConnectionProfile> connections;
  final int activeSlot;
  final Future<void> Function(DiscoveredAgent agent) onRegisterDiscoveredAgent;

  @override
  State<AgentHubPage> createState() => _AgentHubPageState();
}

class _AgentHubPageState extends State<AgentHubPage> {
  final _discovery = AgentDiscoveryService();
  final _server = AgentWorkspaceServer();
  final _events = <AgentWorkspaceEvent>[];
  StreamSubscription<AgentWorkspaceEvent>? _eventSubscription;
  List<DiscoveredAgent> _discovered = [];
  int? _selectedSlot;
  String? _error;
  bool _scanning = false;
  bool _starting = false;

  List<AiConnectionProfile> get _configuredConnections =>
      widget.connections.where((profile) => profile.isConfigured).toList();

  AiConnectionProfile? get _selectedProfile {
    for (final profile in _configuredConnections) {
      if (profile.slot == _selectedSlot) return profile;
    }
    for (final profile in _configuredConnections) {
      if (profile.slot == widget.activeSlot) return profile;
    }
    return _configuredConnections.isEmpty ? null : _configuredConnections.first;
  }

  @override
  void initState() {
    super.initState();
    _selectedSlot = widget.activeSlot;
    _eventSubscription = _server.events.listen((event) {
      if (!mounted) return;
      setState(() {
        _events.add(event);
        if (_events.length > 50) _events.removeAt(0);
      });
    });
  }

  @override
  void didUpdateWidget(covariant AgentHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_configuredConnections.any(
      (profile) => profile.slot == _selectedSlot,
    )) {
      _selectedSlot = widget.activeSlot;
    }
  }

  @override
  void dispose() {
    unawaited(_eventSubscription?.cancel());
    unawaited(_server.dispose());
    super.dispose();
  }

  Future<void> _scan() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Scan this device for known agents?'),
        content: const Text(
          'This checks a limited list of installed or running AI apps and only '
          'these local API endpoints on this device: Ollama, LM Studio, Jan, '
          'GPT4All, llama.cpp, and LocalAI. It does not scan other devices or '
          'read project files.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Scan device'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final result = await _discovery.scan();
      if (!mounted) return;
      setState(() => _discovered = result);
    } catch (error) {
      if (mounted) setState(() => _error = 'Device scan failed: $error');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _register(DiscoveredAgent agent) async {
    try {
      await widget.onRegisterDiscoveredAgent(agent);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${agent.name} was added to Connections. Select its slot to use it.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not add ${agent.name}: $error');
    }
  }

  Future<void> _startWorkspace() async {
    final profile = _selectedProfile;
    if (profile == null) {
      setState(() => _error = 'Configure a model in Connections first.');
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start the local agent workspace?'),
        content: SelectableText(
          'This starts an OpenAI-compatible chat endpoint on this device only. '
          'Anyone on this device with the temporary API key can send chat requests '
          'to ${profile.name}. Requests may incur provider charges. The hub does '
          'not expose file tools or run commands, and it is not reachable over Wi-Fi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Start local hub'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      await _server.start(profile);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not start the agent workspace: $error');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$label copied.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final profiles = _configuredConnections;
    final selected = _selectedProfile;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Find known on-device AI apps and local model servers, then connect '
            'compatible agents through a private chat-only hub. Discovery is '
            'user-started and limited to this device.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: _scanning ? null : _scan,
              icon: _scanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.radar),
              label: Text(_scanning ? 'Scanning…' : 'Scan this device'),
            ),
          ),
          if (_discovered.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Known agents found: ${_discovered.length}'),
            for (final agent in _discovered)
              Card(
                child: ListTile(
                  leading: Icon(
                    agent.apiAvailable
                        ? Icons.cloud_done_outlined
                        : agent.installed
                        ? Icons.check_circle_outline
                        : Icons.smart_toy_outlined,
                  ),
                  title: Text(agent.name),
                  subtitle: Text(
                    agent.apiAvailable
                        ? '${agent.endpoint}\n${agent.models.length} model(s) available'
                        : '${agent.running ? 'Running' : agent.installed ? 'Installed' : 'Not detected'}'
                              '${agent.note == null ? '' : ' · ${agent.note}'}',
                  ),
                  isThreeLine: true,
                  trailing: agent.apiAvailable
                      ? IconButton(
                          tooltip: 'Add this endpoint to Connections',
                          onPressed: () => _register(agent),
                          icon: const Icon(Icons.add_link),
                        )
                      : null,
                ),
              ),
          ] else if (!_scanning)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Run a scan to see installed apps and compatible local model APIs.',
              ),
            ),
          const Divider(height: 32),
          Text(
            'Dock an agent',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          const Text(
            'Start a loopback-only OpenAI-compatible chat API. In another agent '
            'on this same device, choose a custom OpenAI-compatible provider and '
            'enter the displayed URL, model ID, and temporary key.',
          ),
          if (profiles.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Set up a model or inference connection before starting the hub.'),
            )
          else
            DropdownButtonFormField<int>(
              initialValue: selected?.slot,
              decoration: const InputDecoration(
                labelText: 'AI model to serve to docked agents',
              ),
              items: [
                for (final profile in profiles)
                  DropdownMenuItem(
                    value: profile.slot,
                    child: Text('${profile.name} · ${profile.model}'),
                  ),
              ],
              onChanged: _server.isRunning || _starting
                  ? null
                  : (slot) => setState(() => _selectedSlot = slot),
            ),
          const SizedBox(height: 8),
          if (!_server.isRunning)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _starting || selected == null
                    ? null
                    : _startWorkspace,
                icon: _starting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.hub_outlined),
                label: Text(_starting ? 'Starting…' : 'Start local agent workspace'),
              ),
            )
          else ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('RUNNING — THIS DEVICE ONLY'),
                    const SizedBox(height: 8),
                    const Text('Base URL'),
                    SelectableText(_server.endpoint!),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => _copy(_server.endpoint!, 'Endpoint'),
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy URL'),
                      ),
                    ),
                    const Text('Temporary API key'),
                    SelectableText(_server.apiKey!),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => _copy(_server.apiKey!, 'API key'),
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy key'),
                      ),
                    ),
                    const Text(
                      'The configured provider key stays in this app. The temporary '
                      'key is required by connected agents; stop the hub to revoke it.',
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton(
                        onPressed: () async {
                          await _server.stop();
                          if (mounted) setState(() {});
                        },
                        child: const Text('Stop hub'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Text(
              'Incoming chat (${_events.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (_events.isEmpty)
              const Text('Waiting for an agent to connect and send a chat request.')
            else
              for (final event in _events.reversed)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${event.agentName} · ${event.createdAt.toLocal()}',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 4),
                        const Text('Agent message'),
                        SelectableText(event.prompt),
                        const SizedBox(height: 8),
                        const Text('AI response'),
                        SelectableText(event.response),
                      ],
                    ),
                  ),
                ),
          ],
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
