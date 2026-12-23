import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ai_conversation_page.dart';
import 'agent_client.dart';
import 'learning_store.dart';
import 'local_model_runtime.dart';
import 'memory_page.dart';
import 'research_page.dart';
import 'research_service.dart';
import 'training_page.dart';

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
  final _learningStore = LearningStore();
  final _localRuntime = LocalModelRuntime();
  final _promptController = TextEditingController();
  final _commandController = TextEditingController();
  final _messages = <_ChatMessage>[];
  final _workspaceFiles = <String, String>{};
  final _changedFiles = <String>{};

  String _endpoint = 'https://api.openai.com/v1';
  String _model = 'gpt-4o-mini';
  String _apiKey = '';
  String _reviewEndpoint = '';
  String _reviewModel = '';
  String _reviewApiKey = '';
  ModelProvider _provider = ModelProvider.openAI;
  String? _workspaceRoot;
  String? _error;
  String? _commandOutput;
  bool _useSavedMemory = false;
  bool _useCollaborator = false;
  bool _useLocalModel = false;
  String? _memoryRoot;
  String _memorySubfolder = '';
  bool _memoryLocationMigrated = false;
  bool _hasWorkspace = false;
  int _selectedPage = 3;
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
    _learningStore.dispose();
    unawaited(_localRuntime.stop());
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final values = await Future.wait([
        _storage.read(key: 'endpoint'),
        _storage.read(key: 'model'),
        _storage.read(key: 'api_key'),
        _storage.read(key: 'use_saved_memory'),
        _storage.read(key: 'provider'),
        _storage.read(key: 'review_endpoint'),
        _storage.read(key: 'review_model'),
        _storage.read(key: 'review_api_key'),
        _storage.read(key: 'use_collaborator'),
        _storage.read(key: 'memory_root'),
        _storage.read(key: 'memory_subfolder'),
        _storage.read(key: 'memory_location_migrated'),
      ]);
      final provider = ModelProvider.fromStorage(values[4]);
      final providerValues = await Future.wait([
        _storage.read(key: '${provider.storageKey}_endpoint'),
        _storage.read(key: '${provider.storageKey}_model'),
        _storage.read(key: '${provider.storageKey}_api_key'),
      ]);
      if (!mounted) return;
      final memoryRoot = values[9];
      final memorySubfolder = values[10] ?? '';
      if (memoryRoot != null && memoryRoot.isNotEmpty) {
        await _learningStore.setMemoryLocation(
          rootPath: memoryRoot,
          subfolder: memorySubfolder,
          copyCurrentMemory: values[11] != 'true',
        );
        _memoryLocationMigrated = true;
        if (values[11] != 'true') {
          await _storage.write(key: 'memory_location_migrated', value: 'true');
        }
      }
      setState(() {
        _endpoint =
            providerValues[0] ?? values[0] ?? provider.defaultEndpoint;
        _model = providerValues[1] ?? values[1] ?? provider.defaultModel;
        _apiKey = providerValues[2] ?? values[2] ?? '';
        _useSavedMemory = values[3] == 'true';
        _provider = provider;
        _reviewEndpoint = values[5] ?? '';
        _reviewModel = values[6] ?? '';
        _reviewApiKey = values[7] ?? '';
        _useCollaborator = values[8] == 'true';
        _memoryRoot = memoryRoot;
        _memorySubfolder = memorySubfolder;
      });
      try {
        await _restorePendingAndroidChanges();
      } catch (error) {
        _showError('Could not restore pending Android file saves: $error');
      }
      try {
        final records = await _learningStore.load();
        if (!mounted) return;
        setState(() {
          for (final record in records.reversed) {
            if (record.kind == 'coding') {
              _messages
                ..add(_ChatMessage('You', record.prompt))
                ..add(_ChatMessage('Agent', record.response));
            }
          }
        });
      } catch (error) {
        _showError('Could not load saved coding history: $error');
      }
    } catch (error) {
      _showError('Could not read saved settings: $error');
    }
  }

  Future<void> _setMemoryLocation(String root, String subfolder) async {
    await _learningStore.setMemoryLocation(
      rootPath: root,
      subfolder: subfolder,
      copyCurrentMemory: _memoryRoot == null
          ? !_memoryLocationMigrated
          : _memoryRoot != root,
    );
    await Future.wait([
      _storage.write(key: 'memory_root', value: root),
      _storage.write(key: 'memory_subfolder', value: subfolder),
      _storage.write(key: 'memory_location_migrated', value: 'true'),
    ]);
    if (!mounted) return;
    setState(() {
      _memoryRoot = root;
      _memorySubfolder = subfolder;
      _memoryLocationMigrated = true;
      _error = null;
    });
  }

  Future<void> _configure() async {
    var dialogProvider = _provider;
    final endpointController = TextEditingController(text: _endpoint);
    final modelController = TextEditingController(text: _model);
    final keyController = TextEditingController(text: _apiKey);
    final reviewEndpointController = TextEditingController(
      text: _reviewEndpoint,
    );
    final reviewModelController = TextEditingController(text: _reviewModel);
    final reviewKeyController = TextEditingController(text: _reviewApiKey);
    var enableCollaborator = _useCollaborator;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Model settings'),
        content: StatefulBuilder(
          builder: (context, setDialogState) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<ModelProvider>(
                  key: ValueKey(dialogProvider),
                  initialValue: dialogProvider,
                  decoration: const InputDecoration(labelText: 'Provider'),
                  items: [
                    for (final provider in ModelProvider.values)
                      DropdownMenuItem(
                        value: provider,
                        child: Text(provider.displayName),
                      ),
                  ],
                  onChanged: (provider) async {
                    if (provider == null) return;
                    setDialogState(() {
                      dialogProvider = provider;
                      endpointController.text = provider.defaultEndpoint;
                      modelController.text = provider.defaultModel;
                      keyController.clear();
                    });
                    try {
                      final values = await Future.wait([
                        _storage.read(
                          key: '${provider.storageKey}_endpoint',
                        ),
                        _storage.read(key: '${provider.storageKey}_model'),
                        _storage.read(
                          key: '${provider.storageKey}_api_key',
                        ),
                      ]);
                      if (!context.mounted || dialogProvider != provider) {
                        return;
                      }
                      final isCurrentProvider = provider == _provider;
                      setDialogState(() {
                        endpointController.text =
                            values[0] ??
                            (isCurrentProvider
                                ? _endpoint
                                : provider.defaultEndpoint);
                        modelController.text =
                            values[1] ??
                            (isCurrentProvider ? _model : provider.defaultModel);
                        keyController.text =
                            values[2] ?? (isCurrentProvider ? _apiKey : '');
                      });
                    } catch (error) {
                      if (context.mounted && dialogProvider == provider) {
                        _showError(
                          'Could not load saved ${provider.displayName} settings: $error',
                        );
                      }
                    }
                  },
                ),
                TextField(
                  controller: endpointController,
                  decoration: InputDecoration(
                    labelText: 'API endpoint',
                    hintText: dialogProvider.defaultEndpoint.isEmpty
                        ? 'https://your-provider.example/v1'
                        : dialogProvider.defaultEndpoint,
                  ),
                  keyboardType: TextInputType.url,
                ),
                TextField(
                  controller: modelController,
                  decoration: InputDecoration(
                    labelText: 'Model ID',
                    hintText: dialogProvider.defaultModel,
                  ),
                ),
                TextField(
                  controller: keyController,
                  decoration: InputDecoration(
                    labelText: '${dialogProvider.displayName} API key',
                  ),
                  obscureText: true,
                  autocorrect: false,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: () => _openProviderAccess(
                          'https://platform.openai.com/api-keys',
                        ),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Get GPT / OpenAI API key'),
                      ),
                      TextButton.icon(
                        onPressed: () => _openProviderAccess(
                          'https://platform.deepseek.com/api_keys',
                        ),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Get DeepSeek API key'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 28),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Collaborate with a second agent'),
                  subtitle: const Text(
                    'A second OpenAI-compatible agent reviews and refines each coding result.',
                  ),
                  value: enableCollaborator,
                  onChanged: (enabled) => setDialogState(
                    () => enableCollaborator = enabled,
                  ),
                ),
                if (enableCollaborator) ...[
                  TextField(
                    controller: reviewEndpointController,
                    decoration: const InputDecoration(
                      labelText: 'Second agent API endpoint',
                      hintText: 'https://agent.example/v1',
                    ),
                    keyboardType: TextInputType.url,
                  ),
                  TextField(
                    controller: reviewModelController,
                    decoration: const InputDecoration(
                      labelText: 'Second agent model ID',
                    ),
                  ),
                  TextField(
                    controller: reviewKeyController,
                    decoration: const InputDecoration(
                      labelText:
                          'Second agent API key (optional for local servers)',
                    ),
                    obscureText: true,
                    autocorrect: false,
                  ),
                  const Text(
                    'The task, selected files, and first agent draft are sent to both agents.',
                  ),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Choose a source workspace to edit. Proposed changes are '
                  'previewed and only written after you approve them.',
                ),
              ],
            ),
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
        if (endpoint.isEmpty ||
            model.isEmpty ||
            (key.isEmpty && dialogProvider != ModelProvider.custom)) {
          throw const FormatException(
            'Endpoint and model are required. Providers other than Custom also require an API key.',
          );
        }
        final reviewEndpoint = reviewEndpointController.text.trim();
        final reviewModel = reviewModelController.text.trim();
        if (enableCollaborator &&
            (reviewEndpoint.isEmpty || reviewModel.isEmpty)) {
          throw const FormatException(
            'Enter the second agent endpoint and model ID, or turn off collaboration.',
          );
        }
        await Future.wait([
          _storage.write(key: 'endpoint', value: endpoint),
          _storage.write(key: 'model', value: model),
          _storage.write(key: 'api_key', value: key),
          _storage.write(key: 'provider', value: dialogProvider.storageKey),
          _storage.write(
            key: '${dialogProvider.storageKey}_endpoint',
            value: endpoint,
          ),
          _storage.write(
            key: '${dialogProvider.storageKey}_model',
            value: model,
          ),
          _storage.write(
            key: '${dialogProvider.storageKey}_api_key',
            value: key,
          ),
          _storage.write(key: 'review_endpoint', value: reviewEndpoint),
          _storage.write(key: 'review_model', value: reviewModel),
          _storage.write(
            key: 'review_api_key',
            value: reviewKeyController.text.trim(),
          ),
          _storage.write(
            key: 'use_collaborator',
            value: enableCollaborator.toString(),
          ),
        ]);
        if (!mounted) return;
        setState(() {
          _endpoint = endpoint;
          _model = model;
          _apiKey = key;
          _provider = dialogProvider;
          _reviewEndpoint = reviewEndpoint;
          _reviewModel = reviewModel;
          _reviewApiKey = reviewKeyController.text.trim();
          _useCollaborator = enableCollaborator;
          _error = null;
        });
      } catch (error) {
        _showError('Could not save model settings: $error');
      }
    }
    endpointController.dispose();
    modelController.dispose();
    keyController.dispose();
    reviewEndpointController.dispose();
    reviewModelController.dispose();
    reviewKeyController.dispose();
  }

  Future<void> _openProviderAccess(String url) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('The link could not be opened.');
    } catch (error) {
      _showError('Could not open provider access link: $error');
    }
  }

  Future<void> _chooseWorkspace() async {
    if (Platform.isAndroid && _changedFiles.isNotEmpty) {
      await _exportAndroidChanges();
      if (_changedFiles.isNotEmpty) return;
    }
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
          _hasWorkspace = true;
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
          _hasWorkspace = true;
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
    if (task.isEmpty || !_hasWorkspace || _workspaceFiles.isEmpty) return;
    final useLocal = _useLocalModel && _localRuntime.isRunning;
    if (!useLocal && _apiKey.isEmpty) {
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
      final memoryContext = _useSavedMemory
          ? await _learningStore.relevantContext(task)
          : '';
      var reply = await _agent.request(
        endpoint: useLocal ? _localRuntime.endpoint! : _endpoint,
        model: useLocal ? 'local-finetuned' : _model,
        apiKey: useLocal ? _localRuntime.token! : _apiKey,
        provider: useLocal ? ModelProvider.openAI : _provider,
        task: task,
        files: Map.unmodifiable(_workspaceFiles),
        memoryContext: memoryContext,
      );
      if (!mounted) return;
      final firstAgentReply = reply;
      var collaboratorMessage = '';
      if (_useCollaborator) {
        try {
          final reviewed = await _agent.collaborate(
            endpoint: _reviewEndpoint,
            model: _reviewModel,
            apiKey: _reviewApiKey,
            task: task,
            files: Map.unmodifiable(_workspaceFiles),
            draft: reply,
          );
          reply = reviewed;
          collaboratorMessage = reviewed.message;
        } catch (error) {
          _showError(
            'The first agent completed, but the second-agent review failed: $error',
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _messages.add(_ChatMessage('Agent', firstAgentReply.message));
        if (collaboratorMessage.isNotEmpty) {
          _messages.add(
            _ChatMessage('Collaborating Agent', collaboratorMessage),
          );
        }
      });
      var approvedChanges = <String, String>{};
      if (reply.changes.isNotEmpty && await _confirmChanges(reply)) {
        await _applyChanges(reply.changes);
        if (Platform.isAndroid) await _exportAndroidChanges();
        approvedChanges = {
          for (final change in reply.changes) change.path: change.content,
        };
      }
      try {
        await _learningStore.add(
          LearningRecord(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            kind: 'coding',
            createdAt: DateTime.now(),
            prompt: task,
            response: reply.message,
            approvedChanges: approvedChanges,
          ),
        );
      } catch (error) {
        _showError('The coding result could not be saved to memory: $error');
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
    if (Platform.isAndroid) {
      try {
        await _persistPendingAndroidChanges();
      } catch (error) {
        _showError('Approved files could not be staged before export: $error');
      }
    }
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
    var exported = 0;
    try {
      for (final path in _changedFiles.toList()) {
        final bytes = Uint8List.fromList(utf8.encode(_workspaceFiles[path]!));
        final savedUri = await FilePicker.saveFile(
          dialogTitle: 'Export $path',
          fileName: path.split('/').last,
          bytes: bytes,
        );
        if (savedUri == null) break;
        _changedFiles.remove(path);
        exported++;
        await _persistPendingAndroidChanges();
      }
      if (!mounted) return;
      setState(() {});
      if (exported > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$exported file(s) saved. '
              '${_changedFiles.length} file(s) still need saving.',
            ),
          ),
        );
      } else if (_changedFiles.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No files were saved. Approved edits remain queued.'),
          ),
        );
      }
    } catch (error) {
      _showError('Could not export changed files: $error');
    }
  }

  Future<void> _restorePendingAndroidChanges() async {
    if (!Platform.isAndroid) return;
    final file = await _pendingAndroidChangesFile();
    if (!await file.exists()) return;
    if (await file.length() > 10 * 1024 * 1024) {
      throw const FormatException('The pending file queue is too large.');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic> ||
        decoded.length > _maxWorkspaceFiles) {
      throw const FormatException('The pending file queue is invalid.');
    }
    final pending = <String, String>{};
    for (final entry in decoded.entries) {
      if (!AgentClient.isSafeRelativePath(entry.key) ||
          entry.value is! String ||
          (entry.value as String).length > 1024 * 1024) {
        throw const FormatException('The pending file queue is invalid.');
      }
      pending[entry.key] = entry.value as String;
    }
    if (!mounted) return;
    setState(() {
      _workspaceFiles.addAll(pending);
      _changedFiles.addAll(pending.keys);
    });
  }

  Future<void> _persistPendingAndroidChanges() async {
    final file = await _pendingAndroidChangesFile();
    if (_changedFiles.isEmpty) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    final pending = <String, String>{
      for (final path in _changedFiles)
        if (_workspaceFiles.containsKey(path)) path: _workspaceFiles[path]!,
    };
    await file.writeAsString(jsonEncode(pending), flush: true);
  }

  Future<File> _pendingAndroidChangesFile() async {
    final directory = await getApplicationSupportDirectory();
    return File(
      '${directory.path}${Platform.pathSeparator}pending-android-changes.json',
    );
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

  Future<void> _setUseSavedMemory(bool enabled) async {
    try {
      await _storage.write(
        key: 'use_saved_memory',
        value: enabled ? 'true' : 'false',
      );
      if (mounted) setState(() => _useSavedMemory = enabled);
    } catch (error) {
      _showError('Could not save the memory setting: $error');
    }
  }

  void _onRuntimeChanged(bool running) {
    if (!mounted) return;
    setState(() => _useLocalModel = running);
  }

  Future<String> _researchSources(
    String question,
    List<ResearchSource> sources,
  ) {
    final useLocal = _useLocalModel && _localRuntime.isRunning;
    if (!useLocal && _apiKey.isEmpty) {
      throw const FormatException(
        'Configure a model endpoint and API key before researching.',
      );
    }
    return _agent.research(
      endpoint: useLocal ? _localRuntime.endpoint! : _endpoint,
      model: useLocal ? 'local-finetuned' : _model,
      apiKey: useLocal ? _localRuntime.token! : _apiKey,
      provider: useLocal ? ModelProvider.openAI : _provider,
      question: question,
      sources: [
        for (var index = 0; index < sources.length; index++)
          {
            'number': '${index + 1}',
            'title': sources[index].title,
            'url': sources[index].url.toString(),
            'text': sources[index].content,
          },
      ],
    );
  }

  Future<String> _proposeLearning(Map<String, String> sourceFiles) {
    final useLocal = _useLocalModel && _localRuntime.isRunning;
    if (!useLocal && _apiKey.isEmpty) {
      throw const FormatException(
        'Configure a model endpoint and API key before learning from files.',
      );
    }
    return _agent.proposeLearning(
      endpoint: useLocal ? _localRuntime.endpoint! : _endpoint,
      model: useLocal ? 'local-finetuned' : _model,
      apiKey: useLocal ? _localRuntime.token! : _apiKey,
      provider: useLocal ? ModelProvider.openAI : _provider,
      files: Map.unmodifiable(sourceFiles),
    );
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
    const titles = [
      'Persistent memory',
      'Train or fine-tune',
      'On-demand research',
      'Coding agent',
      'AI conversations',
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_selectedPage]),
        actions: [
          if (_selectedPage == 3 || _selectedPage == 4)
            IconButton(
              tooltip: 'Model settings',
              onPressed: _busy ? null : _configure,
              icon: const Icon(Icons.settings),
            ),
        ],
      ),
      body: IndexedStack(
        index: _selectedPage,
        children: [
          MemoryPage(
            store: _learningStore,
            useSavedMemory: _useSavedMemory,
            onUseSavedMemoryChanged: _setUseSavedMemory,
            onProposeLearning: _proposeLearning,
            memoryRoot: _memoryRoot,
            memorySubfolder: _memorySubfolder,
            onMemoryLocationChanged: _setMemoryLocation,
          ),
          TrainingPage(
            store: _learningStore,
            runtime: _localRuntime,
            onRuntimeChanged: _onRuntimeChanged,
          ),
          ResearchPage(
            store: _learningStore,
            onResearch: _researchSources,
          ),
          _buildCodingPage(),
          AiConversationPage(
            client: _agent,
            store: _learningStore,
            primaryEndpoint: _endpoint,
            primaryModel: _model,
            primaryApiKey: _apiKey,
            primaryProvider: _provider,
            secondaryEndpoint: _reviewEndpoint,
            secondaryModel: _reviewModel,
            secondaryApiKey: _reviewApiKey,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedPage,
        onDestinationSelected: (index) {
          setState(() {
            _selectedPage = index;
            _error = null;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.psychology_outlined),
            label: 'Memory',
          ),
          NavigationDestination(
            icon: Icon(Icons.school_outlined),
            label: 'Train',
          ),
          NavigationDestination(
            icon: Icon(Icons.travel_explore),
            label: 'Research',
          ),
          NavigationDestination(
            icon: Icon(Icons.code),
            label: 'Code',
          ),
          NavigationDestination(
            icon: Icon(Icons.forum_outlined),
            label: 'AI chat',
          ),
        ],
      ),
    );
  }

  Widget _buildCodingPage() {
    final isWindows = Platform.isWindows;
    final localReady = _localRuntime.isRunning;
    return SafeArea(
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
                              (_hasWorkspace
                                  ? '${_workspaceFiles.length} Android file(s) selected'
                                  : _changedFiles.isNotEmpty
                                                  ? 'Pending Android edits need saving'
                                                  : 'No workspace selected'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        _hasWorkspace
                            ? '${_workspaceFiles.length} files'
                            : '${_changedFiles.length} pending',
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _busy ? null : _chooseWorkspace,
                        child: Text(isWindows ? 'Open folder' : 'Select files'),
                      ),
                    ],
                  ),
                ),
              ),
              Text(
                'To edit this app, open its source project as the workspace. '
                'Every change needs your approval; Android edits are saved through '
                'the system save dialog and must be rebuilt manually.',
                style: Theme.of(context).textTheme.bodySmall,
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
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use the local fine-tuned model'),
                subtitle: Text(
                  localReady
                      ? 'Requests use the model running on this device.'
                      : 'Start local inference from Train to enable this option.',
                ),
                value: _useLocalModel && localReady,
                onChanged: localReady
                    ? (enabled) => setState(() => _useLocalModel = enabled)
                    : null,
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
                _useLocalModel && localReady
                    ? 'Your prompt and selected file contents are sent to the local model on this device.'
                    : 'Your prompt and selected file contents are sent to the configured model endpoint.',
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
                        : (_hasWorkspace ? _askAgent : null),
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
