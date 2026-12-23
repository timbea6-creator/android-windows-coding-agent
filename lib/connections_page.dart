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
            'Configure up to ten model or inference endpoints. API keys are stored '
            'with platform secure storage. OpenAI-compatible endpoints include '
            'most hosted APIs and local inference servers; Anthropic uses its '
            'Messages API. Each connection is available in AI chat.',
            style: Theme.of(context).textTheme.bodyMedium,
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
      provider = profile.provider;

  final int slot;
  final TextEditingController name;
  final TextEditingController endpoint;
  final TextEditingController model;
  final TextEditingController apiKey;
  ModelProvider provider;

  AiConnectionProfile toProfile() => AiConnectionProfile(
    slot: slot,
    name: name.text.trim(),
    provider: provider,
    endpoint: endpoint.text.trim(),
    model: model.text.trim(),
    apiKey: apiKey.text.trim(),
  );

  void dispose() {
    name.dispose();
    endpoint.dispose();
    model.dispose();
    apiKey.dispose();
  }
}
