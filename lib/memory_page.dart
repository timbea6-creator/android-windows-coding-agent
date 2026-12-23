import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'learning_store.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({
    required this.store,
    required this.useSavedMemory,
    required this.onUseSavedMemoryChanged,
    required this.memoryRoot,
    required this.memorySubfolder,
    required this.onMemoryLocationChanged,
    super.key,
  });

  final LearningStore store;
  final bool useSavedMemory;
  final ValueChanged<bool> onUseSavedMemoryChanged;
  final String? memoryRoot;
  final String memorySubfolder;
  final Future<void> Function(String, String) onMemoryLocationChanged;

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  List<LearningRecord> _records = [];
  String? _error;
  bool _loading = true;
  List<String> _folders = [];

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
      final folders = await widget.store.listMemoryFolders();
      if (!mounted) return;
      setState(() {
        _records = records;
        _folders = folders;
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

  Future<void> _chooseMemoryFolder() async {
    try {
      final selected = await FilePicker.pickDirectory(
        dialogTitle: 'Choose the main memory folder',
      );
      if (selected == null) return;
      await widget.onMemoryLocationChanged(selected.toFilePath(), '');
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not set the memory folder: $error');
      }
    }
  }

  Future<void> _selectMemorySubfolder(String? folder) async {
    if (folder == null || widget.memoryRoot == null) return;
    try {
      await widget.onMemoryLocationChanged(widget.memoryRoot!, folder);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not open memory subfolder: $error');
      }
    }
  }

  Future<void> _createMemorySubfolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create memory subfolder'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Folder name',
            hintText: 'For example: Projects',
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || widget.memoryRoot == null) return;
    try {
      final parent = widget.memorySubfolder;
      final subfolder = parent.isEmpty
          ? name.trim()
          : '$parent${Platform.pathSeparator}${name.trim()}';
      final created = await widget.store.createMemorySubfolder(subfolder);
      await widget.onMemoryLocationChanged(widget.memoryRoot!, created);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not create memory subfolder: $error');
      }
    }
  }

  Future<void> _deleteAll() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete all saved memory?'),
        content: const Text(
          'This removes saved chats, edits, and research from the active memory folder.',
        ),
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
      if (mounted) {
        setState(() => _error = 'Could not delete saved memory: $error');
      }
    }
  }

  Future<void> _deleteRecord(LearningRecord record) async {
    try {
      await widget.store.remove(record.id);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not delete this memory: $error');
      }
    }
  }

  Future<void> _saveMemoryFile() async {
    try {
      final contents = await widget.store.exportMemoryJson();
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Save memory file',
        fileName: 'coding-agent-memory.json',
        bytes: Uint8List.fromList(utf8.encode(contents)),
      );
      if (uri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Memory file saved.')),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not save memory file: $error');
      }
    }
  }

  Future<void> _importMemoryFile() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        dialogTitle: 'Import a saved memory file',
      );
      if (result.isEmpty) return;
      final file = result.single;
      final size = await file.length();
      if (size == null) {
        throw const FormatException(
          'Could not determine the selected memory file size.',
        );
      }
      if (size > 10 * 1024 * 1024) {
        throw const FormatException('Memory files are limited to 10 MiB.');
      }
      final bytes = await file.readAsBytes();
      await widget.store.importMemoryJson(utf8.decode(bytes));
      if (!mounted) return;
      setState(() => _error = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Memory file imported.')),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not import memory file: $error');
      }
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
            'Chats, approved edits, and research summaries are saved in the selected '
            'memory folder, or in this app’s private storage until you choose one. '
            'Matching memories are included in coding requests only when enabled.',
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.memoryRoot == null
                        ? 'Memory is in the app’s private storage.'
                        : 'Memory folder: ${widget.memoryRoot}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      if (widget.memoryRoot != null)
                        DropdownButton<String>(
                          value: widget.memorySubfolder.isEmpty ||
                                  _folders.contains(widget.memorySubfolder)
                              ? widget.memorySubfolder
                              : '',
                          hint: const Text('Main folder'),
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('Main folder'),
                            ),
                            for (final folder in _folders)
                              DropdownMenuItem(
                                value: folder,
                                child: Text(folder),
                              ),
                          ],
                          onChanged: _selectMemorySubfolder,
                        ),
                      OutlinedButton.icon(
                        onPressed: _chooseMemoryFolder,
                        icon: const Icon(Icons.folder_open),
                        label: Text(
                          widget.memoryRoot == null
                              ? 'Choose memory folder'
                              : 'Change folder',
                        ),
                      ),
                      if (widget.memoryRoot != null)
                        IconButton(
                          tooltip: 'Create a subfolder here',
                          onPressed: _createMemorySubfolder,
                          icon: const Icon(Icons.create_new_folder_outlined),
                        ),
                    ],
                  ),
                ],
              ),
            ),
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
              IconButton(
                tooltip: 'Import memory file',
                onPressed: _loading ? null : _importMemoryFile,
                icon: const Icon(Icons.upload_file),
              ),
              IconButton(
                tooltip: 'Save memory file to a folder',
                onPressed: _loading ? null : _saveMemoryFile,
                icon: const Icon(Icons.save_alt),
              ),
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
                    child: Text(
                      'Saved coding chats and research will appear here.',
                    ),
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
