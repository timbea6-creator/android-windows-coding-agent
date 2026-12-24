import 'package:material_ui/material_ui.dart';

import 'ai_connection.dart';
import 'agent_client.dart';

typedef ActivateConnection = Future<void> Function(int slot);

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({
    required this.store,
    required this.onActivate,
    required this.onAgentSettingsSaved,
    super.key,
  });

  final AiConnectionStore store;
  final ActivateConnection onActivate;
  final VoidCallback onAgentSettingsSaved;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage> {
  late List<_ConnectionForm> _forms;
  final _client = AgentClient();
  final Set<int> _loadingModels = {};
  final Map<int, List<String>> _modelsBySlot = {};
  final Map<int, String> _connectionStatus = {};
  bool _saving = false;
  bool _collaborating = false;
  int _agentSlot = 2;
  String? _error;

  @override
  void initState() {
    super.initState();
    _resetForms();
  }

  @override
  void didUpdateWidget(covariant ConnectionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) _resetForms();
  }

  void _resetForms() {
    _forms = widget.store.profiles.map(_ConnectionForm.new).toList();
    _collaborating = widget.store.collaborationEnabled;
    _agentSlot = widget.store.agentSlot;
    if (_agentSlot == widget.store.activeSlot) {
      _agentSlot = _forms
          .firstWhere((form) => form.slot != widget.store.activeSlot)
          .slot;
    }
  }

  @override
  void dispose() {
    for (final form in _forms) {
      form.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final profiles = _forms.map((form) => form.toProfile()).toList();
      await widget.store.saveProfiles(profiles);
      await widget.store.setAgent(enabled: _collaborating, slot: _agentSlot);
      if (!mounted) return;
      widget.onAgentSettingsSaved();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('AI connection slots saved securely.')),
      );
      setState(() {});
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not save AI connections: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _activate(_ConnectionForm form) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.saveProfiles(
        _forms.map((entry) => entry.toProfile()).toList(),
      );
      await widget.onActivate(form.slot);
      if (mounted) {
        setState(() {
          if (_agentSlot == form.slot) {
            _agentSlot = _forms
                .firstWhere((entry) => entry.slot != form.slot)
                .slot;
          }
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not activate this connection: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _loadModels(_ConnectionForm form) async {
    setState(() {
      _loadingModels.add(form.slot);
      _connectionStatus.remove(form.slot);
      _error = null;
    });
    try {
      final models = await _client.loadModels(
        endpoint: form.endpoint.text.trim(),
        apiKey: form.apiKey.text.trim(),
        provider: form.provider,
      );
      if (!mounted) return;
      setState(() {
        _modelsBySlot[form.slot] = models;
        _connectionStatus[form.slot] =
            'Connected. Found ${models.length} model IDs.';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _modelsBySlot.remove(form.slot);
          _connectionStatus[form.slot] = 'Connection failed: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingModels.remove(form.slot));
    }
  }

  @override
  Widget build(BuildContext context) {
    final otherSlots = _forms
        .where((form) => form.slot != widget.store.activeSlot)
        .toList();
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Configure up to ten model/inference endpoints and give each slot '
            'a name and reusable agent role. Slot 11 is reserved for a device '
            'defense agent that can review reports you provide; device scanning '
            'is not implemented yet. API keys are stored with platform '
            'secure storage. OpenAI-compatible endpoints include most hosted APIs '
            'and local inference servers; Anthropic uses its Messages API. Select '
            '“Test connection / load models” to verify the endpoint and retrieve '
            'model IDs. Use Agent team to run two or three configured agents in sequence.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'ChatGPT Plus/Pro is not API access. To connect OpenAI here, create an '
            'API key at platform.openai.com and ensure API billing is enabled. '
            'This app does not sign in to the ChatGPT website or app.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Training is local Hugging Face LoRA fine-tuning on Windows only. '
            'Remote model vendors do not expose their weights for this app to train.',
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          for (final form in _forms)
            Card(
              child: ExpansionTile(
                initiallyExpanded: form.slot == widget.store.activeSlot,
                title: Text('Slot ${form.slot}: ${form.name.text.trim()}'),
                subtitle: Text(
                  form.toProfile().isConfigured
                      ? '${form.provider.displayName} · ${form.model.text.trim()}'
                      : 'Not configured',
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  TextField(
                    controller: form.name,
                    decoration: const InputDecoration(labelText: 'Connection name'),
                    maxLength: 48,
                  ),
                  DropdownButtonFormField<ModelProvider>(
                    key: ValueKey(form.slot),
                    initialValue: form.provider,
                    decoration: const InputDecoration(
                      labelText: 'API protocol/provider',
                    ),
                    items: [
                      for (final provider in ModelProvider.values)
                        DropdownMenuItem(
                          value: provider,
                          child: Text(provider.displayName),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (provider) {
                            if (provider != null) {
                              setState(() => form.provider = provider);
                            }
                          },
                  ),
                  TextField(
                    controller: form.endpoint,
                    decoration: const InputDecoration(
                      labelText: 'API / inference endpoint',
                      hintText: 'https://host.example/v1 or http://127.0.0.1:8080/v1',
                    ),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                  ),
                  TextField(
                    controller: form.model,
                    decoration: const InputDecoration(labelText: 'Model ID'),
                  ),
                  TextField(
                    controller: form.instructions,
                    decoration: const InputDecoration(
                      labelText: 'Agent role and reusable instructions',
                      hintText: 'For example: review for reliability and tests.',
                      alignLabelWithHint: true,
                    ),
                    minLines: 2,
                    maxLines: 5,
                    maxLength: 4000,
                  ),
                  if (_modelsBySlot[form.slot]?.isNotEmpty ?? false)
                    DropdownButtonFormField<String>(
                      key: ValueKey(
                        '${form.slot}:${_modelsBySlot[form.slot]!.join('|')}',
                      ),
                      initialValue: _modelsBySlot[form.slot]!.contains(
                        form.model.text,
                      )
                          ? form.model.text
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Available model IDs',
                      ),
                      items: [
                        for (final model in _modelsBySlot[form.slot]!)
                          DropdownMenuItem(value: model, child: Text(model)),
                      ],
                      onChanged: _saving || _loadingModels.contains(form.slot)
                          ? null
                          : (model) {
                              if (model != null) {
                                setState(() => form.model.text = model);
                              }
                            },
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _saving ||
                              _loadingModels.contains(form.slot)
                          ? null
                          : () => _loadModels(form),
                      icon: _loadingModels.contains(form.slot)
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cloud_sync_outlined),
                      label: Text(
                        _loadingModels.contains(form.slot)
                            ? 'Testing connection…'
                            : 'Test connection / load models',
                      ),
                    ),
                  ),
                  if (_connectionStatus[form.slot] case final status?)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SelectableText(
                        status,
                        style: TextStyle(
                          color: status.startsWith('Connected.')
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  TextField(
                    controller: form.apiKey,
                    decoration: InputDecoration(
                      labelText: 'API key${form.provider == ModelProvider.custom ? ' (optional for local)' : ''}',
                    ),
                    obscureText: true,
                    autocorrect: false,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: _saving ||
                              !form.toProfile().isConfigured ||
                              (_collaborating && form.slot == _agentSlot)
                          ? null
                          : () => _activate(form),
                      icon: Icon(
                        widget.store.activeSlot == form.slot
                            ? Icons.check_circle_outline
                            : Icons.radio_button_unchecked,
                      ),
                      label: Text(
                        widget.store.activeSlot == form.slot
                            ? 'Active for coding and research'
                            : 'Use for coding and research',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Use another slot as a coding agent'),
                    subtitle: const Text(
                      'The selected agent reviews the primary coding draft; both '
                      'receive the selected task and workspace files.',
                    ),
                    value: _collaborating,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _collaborating = value),
                  ),
                  DropdownButtonFormField<int>(
                    initialValue: _agentSlot == widget.store.activeSlot
                        ? otherSlots.first.slot
                        : _agentSlot,
                    decoration: const InputDecoration(
                      labelText: 'Collaborating agent slot',
                    ),
                    items: [
                      for (final form in otherSlots)
                        DropdownMenuItem(
                          value: form.slot,
                          enabled: form.toProfile().isConfigured,
                          child: Text(
                            'Slot ${form.slot}: ${form.name.text.trim()}',
                          ),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (slot) {
                            if (slot != null) setState(() => _agentSlot = slot);
                          },
                  ),
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(_saving ? 'Saving…' : 'Save connection slots'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionForm {
  _ConnectionForm(AiConnectionProfile profile)
    : slot = profile.slot,
      name = TextEditingController(text: profile.name),
      endpoint = TextEditingController(text: profile.endpoint),
      model = TextEditingController(text: profile.model),
      apiKey = TextEditingController(text: profile.apiKey),
      instructions = TextEditingController(text: profile.instructions),
      provider = profile.provider;

  final int slot;
  final TextEditingController name;
  final TextEditingController endpoint;
  final TextEditingController model;
  final TextEditingController apiKey;
  final TextEditingController instructions;
  ModelProvider provider;

  AiConnectionProfile toProfile() => AiConnectionProfile(
    slot: slot,
    name: name.text.trim(),
    provider: provider,
    endpoint: endpoint.text.trim(),
    model: model.text.trim(),
    apiKey: apiKey.text.trim(),
    instructions: instructions.text.trim(),
  );

  void dispose() {
    name.dispose();
    endpoint.dispose();
    model.dispose();
    apiKey.dispose();
    instructions.dispose();
  }
}
