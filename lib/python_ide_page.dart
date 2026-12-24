import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'code_execution_service.dart';

class PythonIdePage extends StatefulWidget {
  const PythonIdePage({
    required this.files,
    required this.workspaceRoot,
    required this.isWindows,
    required this.executionService,
    required this.onOpenWorkspace,
    required this.onAddPython,
    required this.onSaveFile,
    required this.onAskAi,
    super.key,
  });

  final Map<String, String> files;
  final String? workspaceRoot;
  final bool isWindows;
  final CodeExecutionService executionService;
  final Future<void> Function() onOpenWorkspace;
  final Future<void> Function() onAddPython;
  final Future<void> Function(String path, String content) onSaveFile;
  final Future<void> Function() onAskAi;

  @override
  State<PythonIdePage> createState() => _PythonIdePageState();
}

class _PythonIdePageState extends State<PythonIdePage> {
  static const _editableExtensions = {
    '.c',
    '.cc',
    '.cpp',
    '.cs',
    '.css',
    '.dart',
    '.go',
    '.gradle',
    '.h',
    '.hpp',
    '.html',
    '.java',
    '.js',
    '.json',
    '.kt',
    '.kts',
    '.md',
    '.mjs',
    '.properties',
    '.py',
    '.rb',
    '.rs',
    '.sh',
    '.sql',
    '.swift',
    '.toml',
    '.ts',
    '.tsx',
    '.txt',
    '.xml',
    '.yaml',
    '.yml',
  };
  static const _maxTerminalOutput = 120000;

  final _editors = <String, TextEditingController>{};
  final _openTabs = <String>[];
  final _dirtyFiles = <String>{};
  final _terminalCommand = TextEditingController();
  String? _selectedPath;
  Process? _session;
  String _sessionLabel = 'No terminal session';
  String _terminalOutput = '';
  String? _error;
  bool _isDebugSession = false;
  bool _saving = false;
  bool _startingSession = false;
  bool _showDebugPanel = false;

  List<String> get _filePaths {
    final paths = widget.files.keys.where(_isEditable).toList()..sort();
    return paths;
  }

  bool get _hasPythonFile =>
      _selectedPath != null && _selectedPath!.toLowerCase().endsWith('.py');

  @override
  void initState() {
    super.initState();
    _syncFiles();
  }

  @override
  void didUpdateWidget(covariant PythonIdePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncFiles();
  }

  @override
  void dispose() {
    _session?.kill();
    for (final editor in _editors.values) {
      editor.dispose();
    }
    _terminalCommand.dispose();
    super.dispose();
  }

  void _syncFiles() {
    final paths = _filePaths;
    for (final path in paths) {
      final content = widget.files[path]!;
      final editor = _editors.putIfAbsent(
        path,
        () => TextEditingController(text: content),
      );
      if (!_dirtyFiles.contains(path) && editor.text != content) {
        editor.text = content;
      }
    }
    final removed = _editors.keys.where((path) => !paths.contains(path)).toList();
    for (final path in removed) {
      _editors.remove(path)?.dispose();
      _dirtyFiles.remove(path);
      _openTabs.remove(path);
    }
    if (_selectedPath == null || !paths.contains(_selectedPath)) {
      _selectedPath = paths.isEmpty ? null : paths.first;
    }
  }

  void _openFile(String path) {
    if (!_openTabs.contains(path)) _openTabs.add(path);
    setState(() {
      _selectedPath = path;
      _error = null;
    });
  }

  Future<void> _closeTab(String path) async {
    if (_dirtyFiles.contains(path)) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard unsaved edits?'),
          content: Text('Changes to "$path" have not been saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard changes'),
            ),
          ],
        ),
      );
      if (!mounted || discard != true) return;
      _editors[path]?.text = widget.files[path] ?? '';
      _dirtyFiles.remove(path);
    }
    setState(() {
      _openTabs.remove(path);
      if (_selectedPath == path) {
        _selectedPath = _openTabs.isEmpty
            ? (_filePaths.isEmpty ? null : _filePaths.first)
            : _openTabs.last;
      }
    });
  }

  Future<void> _saveFile(String path) async {
    final editor = _editors[path];
    if (editor == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSaveFile(path, editor.text);
      if (!mounted) return;
      setState(() => _dirtyFiles.remove(path));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved $path.')),
      );
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not save $path: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAllBeforeAction() async {
    for (final path in _dirtyFiles.toList()) {
      await _saveFile(path);
      if (_dirtyFiles.contains(path)) {
        throw StateError('Save $path before continuing.');
      }
    }
  }

  Future<void> _openWorkspace() async {
    try {
      await _saveAllBeforeAction();
      await widget.onOpenWorkspace();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _askAi() async {
    try {
      await _saveAllBeforeAction();
      await widget.onAskAi();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<bool> _confirmRun({
    required String title,
    required String description,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: SelectableText(description),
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
        ) ==
        true;
  }

  Future<void> _runPython({required bool debug}) async {
    final path = _selectedPath;
    final root = widget.workspaceRoot;
    if (!widget.isWindows || root == null || path == null || !_hasPythonFile) {
      setState(() => _error = 'Open a Windows workspace and select a .py file.');
      return;
    }
    try {
      await _saveAllBeforeAction();
      if (!mounted) return;
      final approved = await _confirmRun(
        title: debug ? 'Start Python debugger?' : 'Run this Python file?',
        description:
            'This starts "$path" on Windows with your user permissions. '
            'It is not sandboxed. Run only code you trust. The AI cannot start '
            'this process.',
      );
      if (!mounted || !approved) return;
      final process = await widget.executionService.startPythonProcess(
        workspace: root,
        relativePath: path,
        debug: debug,
      );
      _attachSession(process, debug ? 'Python debugger' : 'Python process', debug);
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not start Python: $error');
    }
  }

  Future<void> _startTerminal() async {
    final root = widget.workspaceRoot;
    if (!widget.isWindows || root == null) {
      setState(() => _error = 'Open a Windows workspace to start its terminal.');
      return;
    }
    final approved = await _confirmRun(
      title: 'Start PowerShell terminal?',
      description:
          'Commands entered in this terminal run with your Windows account and '
          'permissions. This is not sandboxed. The AI cannot enter or run terminal '
          'commands for you.',
    );
    if (!mounted || !approved) return;
    setState(() {
      _startingSession = true;
      _error = null;
    });
    try {
      final process = await Process.start(
        'powershell.exe',
        [
          '-NoLogo',
          '-NoProfile',
          '-NoExit',
          '-Command',
          r'$OutputEncoding = [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()',
        ],
        workingDirectory: root,
        runInShell: false,
      );
      _attachSession(process, 'PowerShell terminal', false);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not start PowerShell: $error');
      }
    } finally {
      if (mounted) setState(() => _startingSession = false);
    }
  }

  void _attachSession(Process process, String label, bool isDebug) {
    _session?.kill();
    setState(() {
      _session = process;
      _sessionLabel = label;
      _isDebugSession = isDebug;
      _showDebugPanel = isDebug;
      _terminalOutput = '';
      _error = null;
    });
    process.stdout.listen(_appendOutput);
    process.stderr.listen(
      (chunk) => _appendOutput(chunk, prefix: '[stderr] '),
    );
    unawaited(
      process.exitCode.then((code) {
        if (mounted && identical(_session, process)) {
          setState(() {
            _session = null;
            _sessionLabel = '$label exited (code $code)';
          });
        }
      }),
    );
  }

  void _appendOutput(List<int> chunk, {String prefix = ''}) {
    if (!mounted) return;
    final output = utf8.decode(chunk, allowMalformed: true);
    setState(() {
      _terminalOutput += '$prefix$output';
      if (_terminalOutput.length > _maxTerminalOutput) {
        _terminalOutput =
            '[Earlier output trimmed]\n'
            '${_terminalOutput.substring(_terminalOutput.length - _maxTerminalOutput)}';
      }
    });
  }

  Future<void> _sendSessionInput([String? command]) async {
    final process = _session;
    final text = (command ?? _terminalCommand.text).trim();
    if (process == null || text.isEmpty) return;
    try {
      process.stdin.writeln(text);
      await process.stdin.flush();
      if (command == null) _terminalCommand.clear();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not send terminal input: $error');
    }
  }

  void _stopSession() {
    final process = _session;
    if (process == null) return;
    process.kill();
    setState(() {
      _session = null;
      _sessionLabel = 'Session stopped by user';
    });
  }

  String _extension(String path) {
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot).toLowerCase();
  }

  bool _isEditable(String path) => _editableExtensions.contains(_extension(path));

  @override
  Widget build(BuildContext context) {
    final selected = _selectedPath;
    final sourceFiles = _filePaths;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.start,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _saving ? null : _openWorkspace,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Open project'),
                ),
                OutlinedButton.icon(
                  onPressed: _saving ? null : widget.onAddPython,
                  icon: const Icon(Icons.note_add_outlined),
                  label: const Text('New / paste Python'),
                ),
                FilledButton.icon(
                  onPressed: selected == null || _saving
                      ? null
                      : () => _saveFile(selected),
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving…' : 'Save'),
                ),
                if (widget.isWindows && _hasPythonFile) ...[
                  OutlinedButton.icon(
                    onPressed: _session != null || _saving
                        ? null
                        : () => _runPython(debug: false),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Run Python'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _session != null || _saving
                        ? null
                        : () => _runPython(debug: true),
                    icon: const Icon(Icons.bug_report_outlined),
                    label: const Text('Debug'),
                  ),
                ],
                OutlinedButton.icon(
                  onPressed: _saving ? null : _askAi,
                  icon: const Icon(Icons.smart_toy_outlined),
                  label: const Text('Create / improve with AI'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Ask the agent to create programs or reusable Python modules. '
              'Approved files saved in this workspace are included in later '
              'coding requests; the agent does not execute generated code.',
            ),
            if (!widget.isWindows)
              const Text(
                'Android editor: open or paste source files, edit, then Save to '
                'export with the system file picker. Terminal and debugging run '
                'only on Windows.',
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
              child: widget.isWindows
                  ? Row(
                      children: [
                        SizedBox(
                          width: 230,
                          child: _buildFileList(sourceFiles),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: _buildEditor(selected)),
                      ],
                    )
                  : Column(
                      children: [
                        SizedBox(
                          height: 112,
                          child: _buildFileList(sourceFiles),
                        ),
                        Expanded(child: _buildEditor(selected)),
                      ],
                    ),
              ),
            if (widget.isWindows) _buildTerminalPanel(),
          ],
        ),
      ),
    );
  }

  Widget _buildFileList(List<String> paths) {
    if (paths.isEmpty) {
      return const Center(
        child: Text('Open a project folder or paste a Python source file.'),
      );
    }
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('PROJECT FILES'),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: paths.length,
              itemBuilder: (context, index) {
                final path = paths[index];
                return ListTile(
                  dense: true,
                  selected: path == _selectedPath,
                  leading: Icon(
                    path.toLowerCase().endsWith('.py')
                        ? Icons.code
                        : Icons.description_outlined,
                  ),
                  title: Text(
                    path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _openFile(path),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditor(String? selected) {
    if (selected == null || !_editors.containsKey(selected)) {
      return const Center(
        child: Text('Open a project file to start editing.'),
      );
    }
    final editor = _editors[selected]!;
    final tabs = _openTabs.contains(selected) ? _openTabs : [selected];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final path in tabs)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: InputChip(
                    label: Text(
                      '${_dirtyFiles.contains(path) ? '● ' : ''}${path.split('/').last}',
                    ),
                    selected: path == selected,
                    onPressed: () => _openFile(path),
                    onDeleted: () => _closeTab(path),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: TextField(
            key: ValueKey(selected),
            controller: editor,
            expands: true,
            minLines: null,
            maxLines: null,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
            ),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              contentPadding: const EdgeInsets.all(12),
              hintText: 'Edit $selected',
            ),
            onChanged: (_) {
              if (!_dirtyFiles.contains(selected)) {
                setState(() => _dirtyFiles.add(selected));
              }
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            '${_extension(selected).replaceFirst('.', '').toUpperCase()}'
            '  ·  ${editor.text.split('\n').length} lines'
            '  ·  ${_dirtyFiles.contains(selected) ? 'Unsaved changes' : 'Saved'}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Widget _buildTerminalPanel() {
    return SizedBox(
      height: 230,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TextButton(
                    onPressed: () => setState(() => _showDebugPanel = false),
                    child: const Text('TERMINAL'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _showDebugPanel = true),
                    child: const Text('DEBUG CONSOLE'),
                  ),
                  const Spacer(),
                  Expanded(
                    child: Text(
                      _sessionLabel,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_session == null)
                    OutlinedButton(
                      onPressed: _startingSession ? null : _startTerminal,
                      child: Text(
                        _startingSession ? 'Starting…' : 'Start PowerShell',
                      ),
                    )
                  else
                    OutlinedButton(
                      onPressed: _stopSession,
                      child: const Text('Stop'),
                    ),
                ],
              ),
              if (_showDebugPanel && _isDebugSession)
                Wrap(
                  spacing: 4,
                  children: [
                    TextButton(
                      onPressed: _session == null
                          ? null
                          : () => _sendSessionInput('s'),
                      child: const Text('Step in'),
                    ),
                    TextButton(
                      onPressed: _session == null
                          ? null
                          : () => _sendSessionInput('n'),
                      child: const Text('Next'),
                    ),
                    TextButton(
                      onPressed: _session == null
                          ? null
                          : () => _sendSessionInput('c'),
                      child: const Text('Continue'),
                    ),
                  ],
                ),
              Expanded(
                child: Container(
                  width: double.infinity,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  padding: const EdgeInsets.all(8),
                  child: SingleChildScrollView(
                    reverse: true,
                    child: SelectableText(
                      _terminalOutput.isEmpty
                          ? 'Windows PowerShell and Python pdb output appears here.'
                          : _terminalOutput,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _terminalCommand,
                      enabled: _session != null,
                      decoration: InputDecoration(
                        isDense: true,
                        border: const OutlineInputBorder(),
                        hintText: _isDebugSession
                            ? 'pdb command (n, s, c, b 12, p value)'
                            : 'PowerShell command',
                      ),
                      onSubmitted: (_) => _sendSessionInput(),
                    ),
                  ),
                  IconButton(
                    onPressed: _session == null ? null : _sendSessionInput,
                    icon: const Icon(Icons.send),
                    tooltip: 'Send terminal input',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
