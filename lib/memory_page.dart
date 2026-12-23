import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'learning_store.dart';

typedef LearningProposalAction =
    Future<String> Function(Map<String, String> sourceFiles);

class MemoryPage extends StatefulWidget {
  const MemoryPage({
    required this.store,
    required this.useSavedMemory,
    required this.onUseSavedMemoryChanged,
    required this.onProposeLearning,
    required this.memoryRoot,
    required this.memorySubfolder,
    required this.onMemoryLocationChanged,
    super.key,
  });

  final LearningStore store;
  final bool useSavedMemory;
  final ValueChanged<bool> onUseSavedMemoryChanged;
  final LearningProposalAction onProposeLearning;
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
  bool _learning = false;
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

  Future<void> _learnFromFiles() async {
    setState(() {
      _learning = true;
      _error = null;
    });
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.any,
        dialogTitle: 'Choose coding examples or AI notes',
      );
      if (result.isEmpty) return;
      if (result.length > 20) {
        throw const FormatException('Choose no more than 20 files at once.');
      }

      const maxFileBytes = 64 * 1024;
      const maxTotalBytes = 512 * 1024;
      var totalBytes = 0;
      final sourceFiles = <String, String>{};
      for (final file in result) {
        final size = await file.length();
        if (size == null) {
          throw FormatException('Could not read the size of "${file.name}".');
        }
        if (size > maxFileBytes) {
          throw FormatException(
            '"${file.name}" is larger than the 64 KiB per-file limit.',
          );
        }
        totalBytes += size.toInt();
        if (totalBytes > maxTotalBytes) {
          throw const FormatException(
            'Selected learning files exceed the 512 KiB total limit.',
          );
        }
        final contents = utf8.decode(await file.readAsBytes());
        var sourceName = file.name;
        var duplicate = 1;
        while (sourceFiles.containsKey(sourceName)) {
          final dot = file.name.lastIndexOf('.');
          final stem = dot > 0 ? file.name.substring(0, dot) : file.name;
          final extension = dot > 0 ? file.name.substring(dot) : '';
          sourceName = '$stem ($duplicate)$extension';
          duplicate++;
        }
        sourceFiles[sourceName] = contents;
      }
      if (!mounted) return;
      if (!await _confirmLearningSources(sourceFiles) || !mounted) return;
      final proposal = await widget.onProposeLearning(sourceFiles);
      if (proposal.length > 64 * 1024) {
        throw const FormatException(
          'The proposed lesson is larger than the 64 KiB limit.',
        );
      }
      if (!mounted) return;
      final editedLesson = await _editLesson(
        title: 'Learned coding practices',
        content: proposal,
        acceptLabel: 'Accept lesson',
      );
      if (!mounted || editedLesson == null) return;
      await widget.store.add(
        LearningRecord(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          kind: 'lesson',
          createdAt: DateTime.now(),
          prompt: editedLesson.$1,
          response: editedLesson.$2,
          sources: [
            for (final name in sourceFiles.keys)
              {'title': name, 'type': 'user-provided learning file'},
          ],
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lesson accepted and saved to your learning memory.'),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Could not learn from the selected files: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _learning = false);
    }
  }

  Future<bool> _confirmLearningSources(Map<String, String> sourceFiles) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send selected files for a lesson draft?'),
        content: SelectableText(
          'These file contents will be sent to the active model endpoint. They '
          'stay on this device only when local inference is active:\n\n'
          '${sourceFiles.keys.join('\n')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    return approved == true;
  }

  Future<(String, String)?> _editLesson({
    required String title,
    required String content,
    required String acceptLabel,
  }) async {
    final titleController = TextEditingController(text: title);
    final contentController = TextEditingController(text: content);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Review and edit this lesson'),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(labelText: 'Lesson title'),
                  maxLength: 160,
                ),
                TextField(
                  controller: contentController,
                  decoration: const InputDecoration(
                    labelText: 'Lesson content',
                    alignLabelWithHint: true,
                  ),
                  minLines: 8,
                  maxLines: 16,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(acceptLabel),
          ),
        ],
      ),
    );
    final result = accepted == true
        ? (titleController.text.trim(), contentController.text.trim())
        : null;
    titleController.dispose();
    contentController.dispose();
    if (result != null && (result.$1.isEmpty || result.$2.isEmpty)) {
      throw const FormatException('A lesson needs a title and some content.');
    }
    return result;
  }

  Future<void> _editAcceptedLesson(LearningRecord record) async {
    try {
      final edited = await _editLesson(
        title: record.prompt,
        content: record.response,
        acceptLabel: 'Save lesson',
      );
      if (edited == null) return;
      await widget.store.updateLesson(
        id: record.id,
        title: edited.$1,
        content: edited.$2,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not update this lesson: $error');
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
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Learn from coding files or notes from another AI. The selected '
                    'model drafts a lesson; only lessons you review and accept are '
                    'saved or used as coding context. This does not train model weights.',
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: _learning ? null : _learnFromFiles,
                      icon: _learning
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.school_outlined),
                      label: Text(
                        _learning ? 'Preparing lesson…' : 'Learn from files',
                      ),
                    ),
                  ),
                ],
              ),
            ),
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
                          trailing: Wrap(
                            children: [
                              if (record.kind == 'lesson')
                                IconButton(
                                  tooltip: 'Edit accepted lesson',
                                  onPressed: () => _editAcceptedLesson(record),
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                              IconButton(
                                tooltip: 'Delete this item',
                                onPressed: () => _deleteRecord(record),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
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
