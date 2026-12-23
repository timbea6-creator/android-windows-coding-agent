import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'agent_client.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CodingAgentApp());
}

class CodingAgentApp extends StatelessWidget {
  const CodingAgentApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Local Coding Agent',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: const AgentHomePage(),
    );
  }
}

class AgentHomePage extends StatefulWidget {
  const AgentHomePage({super.key});

  @override
  State<AgentHomePage> createState() => _AgentHomePageState();
}

class _AgentHomePageState extends State<AgentHomePage> {
  static const _maxFileBytes = 64 * 1024;
  static const _maxWorkspaceFiles = 50;
  static const _ignoredDirectories = {
    '.git',
    '.dart_tool',
    '.gradle',
    'build',
    'node_modules',
    'vendor',
  };
  static const _textExtensions = {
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

  final _storage = FlutterSecureStorage();
  final _agent = AgentClient();
  final _promptController = TextEditingController();
  final _commandController = TextEditingController();
  final _messages = <_ChatMessage>[];
  final _workspaceFiles = <String, String>{};
  final _changedFiles = <String>{};

  String _endpoint = 'https://api.openai.com/v1';
  String _model = 'gpt-4o-mini';
  String _apiKey = '';
  String? _workspaceRoot;
  String? _error;
  String? _commandOutput;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _promptController.dispose();
    _commandController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final values = await Future.wait([
        _storage.read(key: 'endpoint'),
        _storage.read(key: 'model'),
        _storage.read(key: 'api_key'),
      ]);
      if (!mounted) return;
      setState(() {
        _endpoint = values[0] ?? _endpoint;
        _model = values[1] ?? _model;
        _apiKey = values[2] ?? '';
      });
    } catch (error) {
      _showError('Could not read saved settings: $error');
    }
  }

  Future<void> _configure() async {
    final endpointController = TextEditingController(text: _endpoint);
    final modelController = TextEditingController(text: _model);
    final keyController = TextEditingController(text: _apiKey);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Model settings'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: endpointController,
                decoration: const InputDecoration(
                  labelText: 'OpenAI-compatible endpoint',
                  hintText: 'https://api.openai.com/v1',
                ),
                keyboardType: TextInputType.url,
              ),
              TextField(
                controller: modelController,
                decoration: const InputDecoration(labelText: 'Model'),
              ),
              TextField(
                controller: keyController,
                decoration: const InputDecoration(labelText: 'API key'),
                obscureText: true,
                autocorrect: false,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved == true) {
      try {
        final endpoint = endpointController.text.trim();
        final model = modelController.text.trim();
        final key = keyController.text.trim();
        if (endpoint.isEmpty || model.isEmpty || key.isEmpty) {
          throw const FormatException(
            'Endpoint, model and API key are required.',
          );
        }
        await Future.wait([
          _storage.write(key: 'endpoint', value: endpoint),
          _storage.write(key: 'model', value: model),
          _storage.write(key: 'api_key', value: key),
        ]);
        if (!mounted) return;
        setState(() {
          _endpoint = endpoint;
          _model = model;
          _apiKey = key;
          _error = null;
        });
      } catch (error) {
        _showError('Could not save model settings: $error');
      }
    }
    endpointController.dispose();
    modelController.dispose();
    keyController.dispose();
  }

  Future<void> _chooseWorkspace() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (Platform.isWindows) {
        final directoryUri = await FilePicker.pickDirectory(
          dialogTitle: 'Choose a code workspace',
        );
        if (directoryUri == null) return;
        final root = directoryUri.toFilePath();
        final files = await _readWorkspace(root);
        if (!mounted) return;
        setState(() {
          _workspaceRoot = root;
          _workspaceFiles
            ..clear()
            ..addAll(files);
          _changedFiles.clear();
          _commandOutput = null;
        });
      } else if (Platform.isAndroid) {
        final result = await FilePicker.pickFiles(
          type: FileType.any,
          dialogTitle: 'Choose source files',
        );
        if (result.isEmpty) return;
        final files = <String, String>{};
        for (final picked in result.take(_maxWorkspaceFiles)) {
          final length = await picked.length();
          if (length == null || length > _maxFileBytes) continue;
          final bytes = await picked.readAsBytes();
          try {
            files[_uniqueName(picked.name, files.keys)] = utf8.decode(bytes);
          } on FormatException {
            continue;
          }
        }
        if (files.isEmpty) {
          throw const FormatException('No supported text files were selected.');
        }
        if (!mounted) return;
        setState(() {
          _workspaceRoot = null;
          _workspaceFiles
            ..clear()
            ..addAll(files);
          _changedFiles.clear();
          _commandOutput = null;
        });
      } else {
        throw UnsupportedError('This app supports Android and Windows.');
      }
    } catch (error) {
      _showError('Could not open the workspace: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Map<String, String>> _readWorkspace(String rootPath) async {
    final root = Directory(rootPath);
    final files = <String, String>{};
    final pending = <Directory>[root];

    while (pending.isNotEmpty && files.length < _maxWorkspaceFiles) {
      final directory = pending.removeLast();
      await for (final entity in directory.list(followLinks: false)) {
        final name = entity.uri.pathSegments.isEmpty
            ? ''
            : Uri.decodeComponent(entity.uri.pathSegments.last);
        if (entity is Directory) {
          if (name.isNotEmpty &&
              !name.startsWith('.') &&
              !_ignoredDirectories.contains(name)) {
            pending.add(entity);
          }
          continue;
        }
        if (entity is! File) continue;
        final extension = _extension(name);
        if (!_textExtensions.contains(extension)) continue;
        try {
          final bytes = await entity.readAsBytes();
          if (bytes.length > _maxFileBytes) continue;
          final relativePath = entity.path
              .substring(root.path.length)
              .replaceFirst(RegExp(r'^[\\/]'), '');
          files[relativePath.replaceAll('\\', '/')] = utf8.decode(bytes);
        } on FormatException {
          continue;
        }
        if (files.length >= _maxWorkspaceFiles) break;
      }
    }
    if (files.isEmpty) {
      throw const FormatException(
        'No small text source files were found in that folder.',
      );
    }
    return files;
  }

  Future<void> _askAgent() async {
    final task = _promptController.text.trim();
    if (task.isEmpty || _workspaceFiles.isEmpty) return;
    if (_apiKey.isEmpty) {
      _showError('Configure a model endpoint and API key first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _messages.add(_ChatMessage('You', task));
      _promptController.clear();
    });
    try {
      final reply = await _agent.request(
        endpoint: _endpoint,
        model: _model,
        apiKey: _apiKey,
        task: task,
        files: Map.unmodifiable(_workspaceFiles),
      );
      if (!mounted) return;
      setState(() => _messages.add(_ChatMessage('Agent', reply.message)));
      if (reply.changes.isNotEmpty && await _confirmChanges(reply)) {
        await _applyChanges(reply.changes);
      }
    } catch (error) {
      _showError('The coding request failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmChanges(AgentReply reply) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Review ${reply.changes.length} proposed file change(s)'),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: reply.changes.map((change) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        change.path,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        height: 220,
                        child: SingleChildScrollView(
                          child: SelectableText(
                            change.content,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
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
            child: const Text('Approve changes'),
          ),
        ],
      ),
    );
    return approved == true;
  }

  Future<void> _applyChanges(List<AgentChange> changes) async {
    if (Platform.isWindows && _workspaceRoot != null) {
      for (final change in changes) {
        await _writeWorkspaceFile(_workspaceRoot!, change);
      }
    }
    if (!mounted) return;
    setState(() {
      for (final change in changes) {
        _workspaceFiles[change.path] = change.content;
        _changedFiles.add(change.path);
      }
    });
  }

  Future<void> _writeWorkspaceFile(String rootPath, AgentChange change) async {
    final root = Directory(rootPath).resolveSymbolicLinksSync();
    final segments = change.path.replaceAll('\\', '/').split('/');
    var current = root;
    for (final segment in segments.take(segments.length - 1)) {
      current = '$current${Platform.pathSeparator}$segment';
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type == FileSystemEntityType.link) {
        throw FileSystemException(
          'Refusing to write through a symbolic link.',
          current,
        );
      }
      if (type == FileSystemEntityType.notFound) {
        await Directory(current).create();
      } else if (type != FileSystemEntityType.directory) {
        throw FileSystemException(
          'A path component is not a directory.',
          current,
        );
      }
    }

    final parent = Directory(current);
    final resolvedParent = parent.resolveSymbolicLinksSync();
    if (resolvedParent != root &&
        !resolvedParent.startsWith('$root${Platform.pathSeparator}')) {
      throw FileSystemException(
        'The proposed path escapes the selected workspace.',
        change.path,
      );
    }
    final target = '$current${Platform.pathSeparator}${segments.last}';
    if (FileSystemEntity.typeSync(target, followLinks: false) ==
        FileSystemEntityType.link) {
      throw FileSystemException('Refusing to replace a symbolic link.', target);
    }
    await File(target).writeAsString(change.content, flush: true);
  }

  Future<void> _exportAndroidChanges() async {
    try {
      for (final path in _changedFiles.toList()) {
        final bytes = Uint8List.fromList(utf8.encode(_workspaceFiles[path]!));
        final savedUri = await FilePicker.saveFile(
          dialogTitle: 'Export $path',
          fileName: path.split('/').last,
          bytes: bytes,
        );
        if (savedUri != null) _changedFiles.remove(path);
      }
      if (mounted) setState(() {});
    } catch (error) {
      _showError('Could not export changed files: $error');
    }
  }

  Future<void> _runCommand() async {
    final command = _commandController.text.trim();
    final root = _workspaceRoot;
    if (command.isEmpty || root == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Run command?'),
        content: SelectableText(
          'This runs in the selected workspace with your Windows account:\n\n$command',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Run'),
          ),
        ],
      ),
    );
    if (approved != true) return;

    setState(() {
      _busy = true;
      _commandOutput = null;
      _error = null;
    });
    try {
      final process = await Process.start(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-Command', command],
        workingDirectory: root,
        runInShell: false,
      );
      final stdout = _readProcessOutput(process.stdout);
      final stderr = _readProcessOutput(process.stderr);
      var timedOut = false;
      final exitCode = await process.exitCode.timeout(
        const Duration(minutes: 2),
        onTimeout: () async {
          timedOut = true;
          process.kill();
          return process.exitCode;
        },
      );
      final output = await Future.wait([stdout, stderr]);
      if (!mounted) return;
      setState(
        () => _commandOutput =
            '${timedOut ? 'Timed out after two minutes.\n' : ''}'
                    'Exit code: $exitCode\n\nSTDOUT:\n${output[0]}\n\nSTDERR:\n${output[1]}'
                .trim(),
      );
    } catch (error) {
      _showError('Could not run the command: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<String> _readProcessOutput(Stream<List<int>> stream) async {
    const maxOutputBytes = 512 * 1024;
    final output = BytesBuilder(copy: false);
    var truncated = false;
    await for (final chunk in stream) {
      final remaining = maxOutputBytes - output.length;
      if (remaining > 0) {
        output.add(
          chunk.length > remaining ? chunk.sublist(0, remaining) : chunk,
        );
      }
      if (chunk.length > remaining) truncated = true;
    }
    final text = utf8.decode(output.takeBytes(), allowMalformed: true);
    return truncated ? '$text\n[output truncated]' : text;
  }

  @override
  Widget build(BuildContext context) {
    final isWindows = Platform.isWindows;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Local Coding Agent'),
        actions: [
          IconButton(
            tooltip: 'Model settings',
            onPressed: _busy ? null : _configure,
            icon: const Icon(Icons.settings),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_open),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _workspaceRoot ??
                              (_workspaceFiles.isEmpty
                                  ? 'No workspace selected'
                                  : '${_workspaceFiles.length} Android file(s) selected'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text('${_workspaceFiles.length} files'),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _busy ? null : _chooseWorkspace,
                        child: Text(isWindows ? 'Open folder' : 'Select files'),
                      ),
                    ],
                  ),
                ),
              ),
              if (_error != null)
                MaterialBanner(
                  content: Text(_error!),
                  leading: const Icon(Icons.error_outline),
                  actions: [
                    TextButton(
                      onPressed: () => setState(() => _error = null),
                      child: const Text('Dismiss'),
                    ),
                  ],
                ),
              Expanded(
                child: _messages.isEmpty
                    ? const Center(
                        child: Text(
                          'Choose a workspace, configure a model, and describe a coding task.',
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.builder(
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          final message = _messages[index];
                          return ListTile(
                            leading: Icon(
                              message.author == 'You'
                                  ? Icons.person
                                  : Icons.smart_toy,
                            ),
                            title: Text(message.author),
                            subtitle: SelectableText(message.text),
                          );
                        },
                      ),
              ),
              if (_commandOutput != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(
                      _commandOutput!.isEmpty ? '(no output)' : _commandOutput!,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                ),
              if (isWindows && _workspaceRoot != null)
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _commandController,
                        enabled: !_busy,
                        decoration: const InputDecoration(
                          labelText: 'Windows PowerShell command',
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _runCommand(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _busy ? null : _runCommand,
                      child: const Text('Run'),
                    ),
                  ],
                ),
              if (!isWindows && _changedFiles.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _exportAndroidChanges,
                    icon: const Icon(Icons.download),
                    label: Text(
                      'Export ${_changedFiles.length} changed file(s)',
                    ),
                  ),
                ),
              Text(
                'Your prompt and selected file contents are sent to the configured model endpoint.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _promptController,
                      enabled: !_busy,
                      minLines: 2,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        hintText: 'Describe a change or ask a coding question',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _busy || _workspaceFiles.isEmpty
                        ? null
                        : _askAgent,
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                    label: const Text('Ask'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _extension(String name) {
    final separator = name.lastIndexOf('.');
    return separator < 0 ? '' : name.substring(separator).toLowerCase();
  }

  static String _uniqueName(String name, Iterable<String> existing) {
    if (!existing.contains(name)) return name;
    final dot = name.lastIndexOf('.');
    final stem = dot <= 0 ? name : name.substring(0, dot);
    final extension = dot <= 0 ? '' : name.substring(dot);
    var index = 2;
    while (existing.contains('$stem-$index$extension')) {
      index++;
    }
    return '$stem-$index$extension';
  }
}

class _ChatMessage {
  const _ChatMessage(this.author, this.text);

  final String author;
  final String text;
}
