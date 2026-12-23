import 'package:material_ui/material_ui.dart';

import 'learning_store.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({
    required this.store,
    required this.useSavedMemory,
    required this.onUseSavedMemoryChanged,
    super.key,
  });

  final LearningStore store;
  final bool useSavedMemory;
  final ValueChanged<bool> onUseSavedMemoryChanged;

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  List<LearningRecord> _records = [];
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_refresh);
    _load();
  }

  @override
  void didUpdateWidget(covariant MemoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_refresh);
      widget.store.addListener(_refresh);
      _load();
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final records = await widget.store.load();
      if (!mounted) return;
      setState(() {
        _records = records;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load saved memory: $error';
        _loading = false;
      });
    }
  }

  void _refresh() => _load();

  Future<void> _deleteAll() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete all saved memory?'),
        content: const Text('This removes saved chats, edits, and research from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete all'),
          ),
        ],
      ),
    );
    if (approved != true) return;
    try {
      await widget.store.clear();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not delete saved memory: $error');
    }
  }

  Future<void> _deleteRecord(LearningRecord record) async {
    try {
      await widget.store.remove(record.id);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not delete this memory: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Chats, approved edits, and research summaries are saved in this app’s '
            'local support folder. Matching memories are included in coding requests '
            'only when enabled below.',
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Use saved memory in coding requests'),
            value: widget.useSavedMemory,
            onChanged: widget.onUseSavedMemoryChanged,
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Row(
            children: [
              Text('${_records.length} saved item(s)'),
              const Spacer(),
              TextButton(
                onPressed: _records.isEmpty ? null : _deleteAll,
                child: const Text('Delete all'),
              ),
            ],
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _records.isEmpty
                ? const Center(
                    child: Text('Saved coding chats and research will appear here.'),
                  )
                : ListView.builder(
                    itemCount: _records.length,
                    itemBuilder: (context, index) {
                      final record = _records[index];
                      return Card(
                        child: ExpansionTile(
                          title: Text(
                            record.prompt,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${record.kind} · ${record.createdAt.toLocal()}',
                          ),
                          trailing: IconButton(
                            tooltip: 'Delete this item',
                            onPressed: () => _deleteRecord(record),
                            icon: const Icon(Icons.delete_outline),
                          ),
                          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: SelectableText(record.response),
                            ),
                            for (final change in record.approvedChanges.entries)
                              ExpansionTile(
                                title: Text(change.key),
                                children: [
                                  SizedBox(
                                    height: 220,
                                    child: SingleChildScrollView(
                                      child: SelectableText(
                                        change.value,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            for (final source in record.sources)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(source['title'] ?? 'Source'),
                                subtitle: SelectableText(source['url'] ?? ''),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
