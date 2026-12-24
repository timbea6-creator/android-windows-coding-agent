import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'ai_conversation_page.dart';
import 'ai_connection.dart';
import 'agent_client.dart';
import 'agent_discovery_service.dart';
import 'agent_hub_page.dart';
import 'agent_team_page.dart';
import 'code_execution_service.dart';
import 'connections_page.dart';
import 'learning_store.dart';
import 'local_model_discovery_service.dart';
import 'local_model_runtime.dart';
import 'memory_page.dart';
import 'python_ide_page.dart';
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
  static const _runtimeHandoff = MethodChannel(
    'local_coding_agent/runtime_handoff',
  );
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

  final _storage = FlutterSecureStorage();
  final _agent = AgentClient();
  final _agentDiscovery = AgentDiscoveryService();
  final _connectionStore = AiConnectionStore();
  final _codeExecution = CodeExecutionService();
  final _learningStore = LearningStore();
  final _localRuntime = LocalModelRuntime();
  final _localModelDiscovery = LocalModelDiscoveryService();
  final _promptController = TextEditingController();
  final _commandController = TextEditingController();
  final _messages = <_ChatMessage>[];
  final _workspaceFiles = <String, String>{};
  final _changedFiles = <String>{};
  final _connectionHealth = <int, String>{};
  final _workspaceLoadIssues = <String>[];
  List<DiscoveredAgent> _startupAgents = [];
  List<String> _modelSearchRoots = [];
  List<String> _localModelFolders = [];
  List<String> _modelScanIssues = [];

  String _endpoint = 'https://api.openai.com/v1';
  String _model = 'gpt-4o-mini';
  String _apiKey = '';
  String _reviewEndpoint = '';
  String _reviewModel = '';
  String _reviewApiKey = '';
  ModelProvider _reviewProvider = ModelProvider.custom;
  ModelProvider _provider = ModelProvider.openAI;
  String? _workspaceRoot;
  String? _workspaceRestoreStatus;
  String? _startupDiscoveryError;
  String? _pendingTrainingModelPath;
  String? _error;
  String? _commandOutput;
  String? _executionOutput;
  String? _executionPath;
  bool _useSavedMemory = false;
  bool _useCollaborator = false;
  bool _useLocalModel = false;
  String? _memoryRoot;
  String _memorySubfolder = '';
  bool _memoryLocationMigrated = false;
  bool _hasWorkspace = false;
  bool _settingsLoaded = false;
  bool _startupChecksRunning = false;
  int _autoLoadedLocalModels = 0;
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
        _storage.read(key: 'model_search_roots'),
      ]);
      final provider = ModelProvider.fromStorage(values[4]);
      final providerValues = await Future.wait([
        _storage.read(key: '${provider.storageKey}_endpoint'),
        _storage.read(key: '${provider.storageKey}_model'),
        _storage.read(key: '${provider.storageKey}_api_key'),
      ]);
      if (!mounted) return;
      final primaryProfile = AiConnectionProfile(
        slot: 1,
        name: provider.displayName,
        provider: provider,
        endpoint:
            providerValues[0] ?? values[0] ?? provider.defaultEndpoint,
        model: providerValues[1] ?? values[1] ?? provider.defaultModel,
        apiKey: providerValues[2] ?? values[2] ?? '',
      );
      final reviewEndpoint = values[5] ?? '';
      final reviewProfile = reviewEndpoint.isEmpty
          ? null
          : AiConnectionProfile(
              slot: 2,
              name: 'Collaborating agent',
              provider: ModelProvider.custom,
              endpoint: reviewEndpoint,
              model: values[6] ?? '',
              apiKey: values[7] ?? '',
            );
      await _connectionStore.load(
        primary: primaryProfile,
        agent: reviewProfile,
        legacyCollaborationEnabled: values[8] == 'true',
      );
      final searchRoots = <String>[];
      if (values[12] != null && values[12]!.isNotEmpty) {
        final decodedRoots = jsonDecode(values[12]!);
        if (decodedRoots is! List ||
            decodedRoots.any((root) => root is! String)) {
          throw const FormatException('Saved model search folders are invalid.');
        }
        searchRoots.addAll(decodedRoots.cast<String>());
      }
      final activeProfile = _connectionStore.activeProfile;
      final agentProfile = _connectionStore.agentProfile;
      final configuredMemoryRoot = values[9];
      final memoryRoot = configuredMemoryRoot == null ||
              configuredMemoryRoot.isEmpty
          ? '${(await getApplicationSupportDirectory()).path}'
                '${Platform.pathSeparator}memory'
          : configuredMemoryRoot;
      final memorySubfolder = values[10] ?? '';
      await _learningStore.setMemoryLocation(
        rootPath: memoryRoot,
        subfolder: memorySubfolder,
        copyCurrentMemory: values[11] != 'true',
      );
      _memoryLocationMigrated = true;
      if (configuredMemoryRoot == null ||
          configuredMemoryRoot.isEmpty ||
          values[11] != 'true') {
        await Future.wait([
          _storage.write(key: 'memory_root', value: memoryRoot),
          _storage.write(key: 'memory_subfolder', value: memorySubfolder),
          _storage.write(key: 'memory_location_migrated', value: 'true'),
        ]);
      }
      setState(() {
        _endpoint = activeProfile.endpoint;
        _model = activeProfile.model;
        _apiKey = activeProfile.apiKey;
        _useSavedMemory = values[3] == 'true';
        _provider = activeProfile.provider;
        _reviewEndpoint = agentProfile?.endpoint ?? '';
        _reviewModel = agentProfile?.model ?? '';
        _reviewApiKey = agentProfile?.apiKey ?? '';
        _reviewProvider = agentProfile?.provider ?? ModelProvider.custom;
        _useCollaborator = _connectionStore.collaborationEnabled;
        _memoryRoot = memoryRoot;
        _memorySubfolder = memorySubfolder;
        _modelSearchRoots = searchRoots;
        _settingsLoaded = true;
      });
      try {
        await _restorePendingAndroidChanges();
      } catch (error) {
        _showError('Could not restore pending Android file saves: $error');
      }
      if (Platform.isWindows) {
        await _restoreLastWorkspace();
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
      unawaited(_runStartupDiagnostics());
    } catch (error) {
      _showError('Could not read saved settings: $error');
    }
  }

  Future<void> _restoreLastWorkspace() async {
    try {
      final root = await _storage.read(key: 'last_workspace_path');
      if (root == null || root.isEmpty) {
        _workspaceRestoreStatus = 'No Windows workspace has been opened yet.';
        return;
      }
      final issues = <String>[];
      final files = await _readWorkspace(root, issues: issues);
      if (!mounted) return;
      setState(() {
        _workspaceRoot = root;
        _hasWorkspace = true;
        _executionPath = _firstRunnableFile(files.keys);
        _workspaceFiles
          ..clear()
          ..addAll(files);
        _workspaceLoadIssues
          ..clear()
          ..addAll(issues);
        _workspaceRestoreStatus = 'Restored ${files.length} files from $root.';
      });
    } on Exception catch (error) {
      _workspaceRestoreStatus = 'Could not restore the last workspace: $error';
    }
  }

  Future<void> _runStartupDiagnostics() async {
    if (!mounted || !_settingsLoaded) return;
    setState(() {
      _startupChecksRunning = true;
      _startupDiscoveryError = null;
      _modelScanIssues = [];
      _connectionHealth.clear();
      _autoLoadedLocalModels = 0;
    });
    final profiles = _connectionStore.profiles
        .where((profile) => profile.isConfigured)
        .toList();
    for (var start = 0; start < profiles.length; start += 3) {
      final batch = profiles.skip(start).take(3);
      final results = await Future.wait(
        batch.map((profile) async {
          try {
            final models = await _agent.loadModels(
              endpoint: profile.endpoint,
              apiKey: profile.apiKey,
              provider: profile.provider,
              timeout: const Duration(seconds: 8),
            );
            final configuredModelAvailable = models.contains(profile.model);
            return MapEntry(
              profile.slot,
              configuredModelAvailable
                  ? 'Connected; configured model is available (${models.length} model(s)).'
                  : 'Connected, but configured model "${profile.model}" was not listed.',
            );
          } catch (error) {
            return MapEntry(profile.slot, 'Connection check failed: $error');
          }
        }),
      );
      if (!mounted) return;
      setState(() {
        for (final result in results) {
          _connectionHealth[result.key] = result.value;
        }
      });
    }

    try {
      final discovered = await _agentDiscovery.scan();
      if (!mounted) return;
      setState(() {
        _startupAgents = discovered;
      });
    } catch (error) {
      if (mounted) setState(() => _startupDiscoveryError = '$error');
    }

    try {
      final localModels = await _localModelDiscovery.scan(
        additionalRoots: _modelSearchRoots,
      );
      if (!mounted) return;
      setState(() {
        _localModelFolders = localModels;
        _modelScanIssues = _localModelDiscovery.issues;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          final priorError = _startupDiscoveryError;
          _startupDiscoveryError = priorError == null
              ? 'Local model scan failed: $error'
              : '$priorError\nLocal model scan failed: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _startupChecksRunning = false);
    }
  }

  Future<int> _registerDiscoveredModels(
    List<DiscoveredAgent> discovered,
  ) async {
    final profiles = _connectionStore.profiles.toList();
    var changed = false;
    var loaded = 0;
    for (final agent in discovered.where((agent) => agent.apiAvailable)) {
      for (final model in agent.models) {
        final duplicate = profiles.any(
          (profile) =>
              profile.provider == ModelProvider.custom &&
              profile.endpoint == agent.endpoint &&
              profile.model == model,
        );
        if (duplicate) continue;

        final activeProfile = profiles[_connectionStore.activeSlot - 1];
        int? targetSlot;
        if (!activeProfile.isConfigured) {
          targetSlot = activeProfile.slot;
        } else {
          for (final profile in profiles) {
            if (!profile.isConfigured &&
                profile.slot != AiConnectionStore.defenseAgentSlot &&
                (!_connectionStore.collaborationEnabled ||
                    profile.slot != _connectionStore.agentSlot)) {
              targetSlot = profile.slot;
              break;
            }
          }
        }
        if (targetSlot == null) break;

        profiles[targetSlot - 1] = AiConnectionProfile(
          slot: targetSlot,
          name: '${agent.name}: $model',
          provider: ModelProvider.custom,
          endpoint: agent.endpoint!,
          model: model,
          apiKey: '',
        );
        changed = true;
        loaded++;
      }
    }
    if (changed) {
      await _connectionStore.saveProfiles(profiles);
      _refreshConnectionState();
    }
    if (mounted) setState(() => _autoLoadedLocalModels = loaded);
    return loaded;
  }

  Future<void> _addModelSearchRoot() async {
    if (!Platform.isWindows) {
      throw UnsupportedError(
        'Choose additional local model folders from Windows.',
      );
    }
    final selected = await FilePicker.pickDirectory(
      dialogTitle: 'Choose a folder to search for local models',
    );
    if (selected == null) return;
    final root = selected.toFilePath();
    if (!await Directory(root).exists()) {
      throw FileSystemException('The selected model search folder is unavailable.', root);
    }
    final roots = [..._modelSearchRoots];
    if (!roots.contains(root)) {
      if (roots.length >= 20) {
        throw const FormatException(
          'You can add up to 20 local model search folders.',
        );
      }
      roots.add(root);
    }
    await _storage.write(
      key: 'model_search_roots',
      value: jsonEncode(roots),
    );
    if (!mounted) return;
    setState(() {
      _modelSearchRoots = roots;
      _startupChecksRunning = true;
      _startupDiscoveryError = null;
    });
    try {
      final found = await _localModelDiscovery.scan(additionalRoots: roots);
      if (mounted) {
        setState(() {
          _localModelFolders = found;
          _modelScanIssues = _localModelDiscovery.issues;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _startupDiscoveryError = '$error');
      rethrow;
    } finally {
      if (mounted) setState(() => _startupChecksRunning = false);
    }
  }

  Future<void> _removeModelSearchRoot(String root) async {
    final roots = _modelSearchRoots.where((path) => path != root).toList();
    await _storage.write(
      key: 'model_search_roots',
      value: jsonEncode(roots),
    );
    if (!mounted) return;
    setState(() {
      _modelSearchRoots = roots;
      _startupChecksRunning = true;
    });
    try {
      final found = await _localModelDiscovery.scan(additionalRoots: roots);
      if (mounted) {
        setState(() {
          _localModelFolders = found;
          _modelScanIssues = _localModelDiscovery.issues;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _startupDiscoveryError = '$error');
      rethrow;
    } finally {
      if (mounted) setState(() => _startupChecksRunning = false);
    }
  }

  void _selectDiscoveredLocalModel(String path) {
    setState(() {
      _pendingTrainingModelPath = path;
      _selectedPage = 1;
    });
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
    if (mounted) setState(() => _selectedPage = 6);
  }

  Future<void> _activateConnection(int slot) async {
    await _connectionStore.selectActiveSlot(slot);
    _refreshConnectionState();
  }

  void _refreshConnectionState() {
    final activeProfile = _connectionStore.activeProfile;
    final agentProfile = _connectionStore.agentProfile;
    if (!mounted) return;
    setState(() {
      _endpoint = activeProfile.endpoint;
      _model = activeProfile.model;
      _apiKey = activeProfile.apiKey;
      _provider = activeProfile.provider;
      _reviewEndpoint = agentProfile?.endpoint ?? '';
      _reviewModel = agentProfile?.model ?? '';
      _reviewApiKey = agentProfile?.apiKey ?? '';
      _reviewProvider = agentProfile?.provider ?? ModelProvider.custom;
      _useCollaborator = _connectionStore.collaborationEnabled;
    });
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
        final issues = <String>[];
        final files = await _readWorkspace(root, issues: issues);
        await _storage.write(key: 'last_workspace_path', value: root);
        if (!mounted) return;
        setState(() {
          _workspaceRoot = root;
          _hasWorkspace = true;
          _executionPath = _firstRunnableFile(files.keys);
          _workspaceLoadIssues
            ..clear()
            ..addAll(issues);
          _workspaceRestoreStatus = 'Loaded ${files.length} workspace files.';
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
        final issues = <String>[];
        if (result.length > _maxWorkspaceFiles) {
          issues.add(
            'Only the first $_maxWorkspaceFiles selected files were checked.',
          );
        }
        for (final picked in result.take(_maxWorkspaceFiles)) {
          final length = await picked.length();
          if (length == null || length > _maxFileBytes) {
            issues.add('${picked.name}: skipped (file is larger than 64 KiB).');
            continue;
          }
          try {
            final bytes = await picked.readAsBytes();
            files[_uniqueName(picked.name, files.keys)] = utf8.decode(bytes);
          } on FormatException {
            issues.add('${picked.name}: skipped (not valid UTF-8 text).');
          } on FileSystemException catch (error) {
            issues.add('${picked.name}: could not read (${error.message}).');
          }
        }
        if (files.isEmpty) {
          throw const FormatException('No supported text files were selected.');
        }
        if (!mounted) return;
        setState(() {
          _workspaceRoot = null;
          _hasWorkspace = true;
          _executionPath = _firstRunnableFile(files.keys);
          _workspaceLoadIssues
            ..clear()
            ..addAll(issues);
          _workspaceRestoreStatus = 'Loaded ${files.length} Android file(s).';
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

  Future<Map<String, String>> _readWorkspace(
    String rootPath, {
    required List<String> issues,
  }) async {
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
        final relativePath = entity.path
            .substring(root.path.length)
            .replaceFirst(RegExp(r'^[\\/]'), '')
            .replaceAll('\\', '/');
        try {
          final bytes = await entity.readAsBytes();
          if (bytes.length > _maxFileBytes) {
            issues.add('$relativePath: skipped (file is larger than 64 KiB).');
            continue;
          }
          files[relativePath] = utf8.decode(bytes);
        } on FormatException {
          issues.add('$relativePath: skipped (not valid UTF-8 text).');
        } on FileSystemException catch (error) {
          issues.add('$relativePath: could not read (${error.message}).');
          continue;
        }
        if (files.length >= _maxWorkspaceFiles) break;
      }
    }
    if (files.length >= _maxWorkspaceFiles) {
      issues.add(
        'Stopped after loading $_maxWorkspaceFiles files; other files were not checked.',
      );
    }
    if (files.isEmpty) {
      throw const FormatException(
        'No small text source files were found in that folder.',
      );
    }
    return files;
  }

  Future<void> _addPastedPython() async {
    final root = _workspaceRoot;
    if (Platform.isWindows && root == null) {
      _showError('Open a Windows workspace folder before adding Python code.');
      return;
    }
    final filenameController = TextEditingController(text: 'main.py');
    final codeController = TextEditingController();
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Paste Python source code'),
          content: SizedBox(
            width: 680,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: filenameController,
                  decoration: const InputDecoration(
                    labelText: 'Workspace-relative file path',
                    hintText: 'src/main.py',
                  ),
                  autocorrect: false,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: codeController,
                  minLines: 8,
                  maxLines: 14,
                  keyboardType: TextInputType.multiline,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(fontFamily: 'monospace'),
                  decoration: const InputDecoration(
                    labelText: 'Python code',
                    hintText: 'Paste or type Python source here',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'The code is added as a workspace file for the AI to read. '
                  'It will not run unless you explicitly choose Run on Windows.',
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
              child: const Text('Add Python file'),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return;

      final path = filenameController.text.trim().replaceAll('\\', '/');
      final content = codeController.text;
      if (!AgentClient.isSafeRelativePath(path) ||
          !path.toLowerCase().endsWith('.py')) {
        _showError('Enter a safe workspace-relative path ending in .py.');
        return;
      }
      if (utf8.encode(content).length > _maxFileBytes) {
        _showError('Pasted Python files are limited to 64 KiB.');
        return;
      }
      if (!_workspaceFiles.containsKey(path) &&
          _workspaceFiles.length >= _maxWorkspaceFiles) {
        _showError('A workspace can contain at most 50 source files.');
        return;
      }
      if (_workspaceFiles.containsKey(path)) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Replace this workspace file?'),
            content: Text('The existing "$path" file will be replaced.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep existing file'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace file'),
              ),
            ],
          ),
        );
        if (!mounted || replace != true) return;
      }
      if (Platform.isWindows) {
        await _writeWorkspaceFile(
          root!,
          AgentChange(path: path, content: content),
        );
      }
      if (!mounted) return;
      setState(() {
        _workspaceFiles[path] = content;
        _changedFiles.add(path);
        _hasWorkspace = true;
        _executionPath ??= CodeExecutionService.supports(path) ? path : null;
        _error = null;
      });
      if (Platform.isAndroid) {
        try {
          await _persistPendingAndroidChanges();
        } catch (error) {
          _showError('The pasted Python file could not be staged for saving: $error');
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added $path to the coding workspace.')),
      );
    } catch (error) {
      if (mounted) _showError('Could not add the pasted Python file: $error');
    } finally {
      filenameController.dispose();
      codeController.dispose();
    }
  }

  Future<void> _saveIdeFile(String path, String content) async {
    if (!AgentClient.isSafeRelativePath(path) ||
        !_textExtensions.contains(_extension(path))) {
      throw const FormatException('Choose a supported source file path.');
    }
    if (utf8.encode(content).length > _maxFileBytes) {
      throw const FormatException('Workspace source files are limited to 64 KiB.');
    }
    final root = _workspaceRoot;
    if (Platform.isWindows) {
      if (root == null) {
        throw StateError('Open a Windows workspace folder before saving.');
      }
      await _writeWorkspaceFile(root, AgentChange(path: path, content: content));
    }
    if (!mounted) return;
    setState(() {
      _workspaceFiles[path] = content;
      _changedFiles.add(path);
      _hasWorkspace = true;
    });
    if (Platform.isAndroid) {
      await _persistPendingAndroidChanges();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save $path',
        fileName: path.split('/').last,
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      if (savedUri == null) {
        throw StateError('Save was canceled; this edit remains queued.');
      }
      _changedFiles.remove(path);
      await _persistPendingAndroidChanges();
      if (mounted) setState(() {});
    }
  }

  Future<void> _openCodingAssistant() async {
    if (!mounted) return;
    if (_promptController.text.trim().isEmpty) {
      _promptController.text =
          'Create or improve a Python program or reusable module for this '
          'workspace. Reuse suitable existing modules and propose new .py files '
          'when needed.';
    }
    setState(() => _selectedPage = 3);
  }

  Future<void> _registerDiscoveredAgent(DiscoveredAgent agent) async {
    final endpoint = agent.endpoint;
    if (!agent.apiAvailable || endpoint == null) {
      throw StateError('This app did not expose a compatible local API.');
    }
    final profiles = _connectionStore.profiles.toList();
    final model = agent.models.first;
    for (final profile in profiles) {
      if (profile.provider == ModelProvider.custom &&
          profile.endpoint == endpoint &&
          profile.model == model) {
        return;
      }
    }
    int? targetSlot;
    final activeProfile = profiles[_connectionStore.activeSlot - 1];
    if (!activeProfile.isConfigured) {
      targetSlot = activeProfile.slot;
    } else {
      for (final profile in profiles) {
        if (!profile.isConfigured &&
            profile.slot != AiConnectionStore.defenseAgentSlot &&
            (!_connectionStore.collaborationEnabled ||
                profile.slot != _connectionStore.agentSlot)) {
          targetSlot = profile.slot;
          break;
        }
      }
    }
    if (targetSlot == null) {
      throw StateError(
        'All connection slots are in use. Free a slot in Connections first.',
      );
    }
    profiles[targetSlot - 1] = AiConnectionProfile(
      slot: targetSlot,
      name: agent.name,
      provider: ModelProvider.custom,
      endpoint: endpoint,
      model: model,
      apiKey: '',
    );
    await _connectionStore.saveProfiles(profiles);
    if (!profiles[_connectionStore.activeSlot - 1].isConfigured) {
      await _connectionStore.selectActiveSlot(targetSlot);
    }
    _refreshConnectionState();
  }

  Future<void> _askAgent() async {
    final task = _promptController.text.trim();
    if (task.isEmpty || !_hasWorkspace || _workspaceFiles.isEmpty) return;
    final useLocal = _useLocalModel && _localRuntime.isRunning;
    if (!useLocal &&
        _provider != ModelProvider.custom &&
        _apiKey.trim().isEmpty) {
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
        agentInstructions: _connectionStore.activeProfile.instructions,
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
            provider: _reviewProvider,
            task: task,
            files: Map.unmodifiable(_workspaceFiles),
            draft: reply,
            agentInstructions:
                _connectionStore.agentProfile?.instructions ?? '',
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

  Future<String> _runAgentTeam(
    List<AiConnectionProfile> agents,
    String task,
    ValueChanged<String> onProgress,
  ) async {
    if (_busy) throw StateError('Another coding task is already running.');
    if (!_hasWorkspace || _workspaceFiles.isEmpty) {
      throw StateError('Open a workspace and load source files first.');
    }
    if (agents.length < 2 || agents.length > 3) {
      throw const FormatException('Choose a team of two or three agents.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final memoryContext = _useSavedMemory
          ? await _learningStore.relevantContext(task)
          : '';
      final firstAgent = agents.first;
      onProgress('${firstAgent.name} is creating the first coding draft…');
      var reply = await _agent.request(
        endpoint: firstAgent.endpoint,
        model: firstAgent.model,
        apiKey: firstAgent.apiKey,
        provider: firstAgent.provider,
        task: task,
        files: Map.unmodifiable(_workspaceFiles),
        memoryContext: memoryContext,
        agentInstructions: firstAgent.instructions,
      );
      for (final agent in agents.skip(1)) {
        onProgress('${agent.name} is reviewing the prior agent draft…');
        reply = await _agent.collaborate(
          endpoint: agent.endpoint,
          model: agent.model,
          apiKey: agent.apiKey,
          provider: agent.provider,
          task: task,
          files: Map.unmodifiable(_workspaceFiles),
          draft: reply,
          agentInstructions: agent.instructions,
        );
      }

      var approvedChanges = <String, String>{};
      if (reply.changes.isNotEmpty) {
        onProgress('Review the final proposed changes.');
        if (await _confirmChanges(reply)) {
          await _applyChanges(reply.changes);
          if (Platform.isAndroid) await _exportAndroidChanges();
          approvedChanges = {
            for (final change in reply.changes) change.path: change.content,
          };
        }
      }
      if (mounted) {
        setState(() {
          _messages
            ..add(_ChatMessage('You', task))
            ..add(_ChatMessage('Agent team', reply.message));
        });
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
        _showError('The agent-team result could not be saved to memory: $error');
      }
      return reply.message;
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

  List<String> get _runnableFiles =>
      _workspaceFiles.keys.where(CodeExecutionService.supports).toList();

  String? get _selectedExecutionPath {
    final files = _runnableFiles;
    if (files.contains(_executionPath)) return _executionPath;
    return files.isEmpty ? null : files.first;
  }

  Future<void> _runSelectedCode() async {
    final root = _workspaceRoot;
    final path = _selectedExecutionPath;
    if (root == null || path == null) {
      _showError('Choose a supported source file from the Windows workspace.');
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Run this source file?'),
        content: SelectableText(
          'This runs "$path" with your Windows account and the permissions of '
          'your user. It is not sandboxed. Only run code you trust. Neither this '
          'AI agent nor a collaborating agent can start it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Run file'),
          ),
        ],
      ),
    );
    if (approved != true) return;

    setState(() {
      _busy = true;
      _error = null;
      _executionOutput = null;
    });
    try {
      final result = await _codeExecution.run(
        workspace: root,
        relativePath: path,
      );
      if (!mounted) return;
      setState(() {
        _executionOutput =
            '${result.timedOut ? 'Timed out after two minutes.\n' : ''}'
            'Exit code: ${result.exitCode}\n\n'
            'STDOUT:\n${result.stdout}\n\nSTDERR:\n${result.stderr}';
      });
    } catch (error) {
      _showError('Could not run the selected source file: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handoffAndroidCode() async {
    final path = _selectedExecutionPath;
    if (path == null || !Platform.isAndroid) {
      _showError('Choose a supported source file to hand off.');
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share this file with another app?'),
        content: Text(
          'Android will show its app chooser for "$path". The app you choose '
          'receives only this file. The coding agent does not execute it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Choose app'),
          ),
        ],
      ),
    );
    if (approved != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final directory = await getTemporaryDirectory();
      final fileName = path.split(RegExp(r'[/\\]')).last;
      final sharedFile = File(
        '${directory.path}${Platform.pathSeparator}$fileName',
      );
      await sharedFile.writeAsString(_workspaceFiles[path]!, flush: true);
      await _runtimeHandoff.invokeMethod<bool>(
        'handoffCodeFile',
        {
          'path': sharedFile.path,
          'mimeType': _mimeType(path),
        },
      );
    } on PlatformException catch (error) {
      _showError('Could not open the Android app chooser: ${error.message}');
    } catch (error) {
      _showError('Could not hand off the selected file: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _mimeType(String path) => switch (_extension(path)) {
    '.py' => 'text/x-python',
    '.js' || '.mjs' => 'text/javascript',
    '.java' => 'text/x-java-source',
    _ => 'text/plain',
  };

  static String? _firstRunnableFile(Iterable<String> files) {
    for (final file in files) {
      if (CodeExecutionService.supports(file)) return file;
    }
    return null;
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
      _hasWorkspace = pending.isNotEmpty;
      _workspaceRestoreStatus = 'Restored ${pending.length} pending Android file(s).';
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
    if (!useLocal &&
        _provider != ModelProvider.custom &&
        _apiKey.trim().isEmpty) {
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
    if (!useLocal &&
        _provider != ModelProvider.custom &&
        _apiKey.trim().isEmpty) {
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
      'Python IDE',
      'AI conversations',
      'AI connections',
      'Agent team',
      'Agent workspace',
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_selectedPage]),
        actions: [
          if (_selectedPage == 3 ||
              _selectedPage == 5 ||
              _selectedPage == 7 ||
              _selectedPage == 8)
            IconButton(
              tooltip: 'AI connections',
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
            initialModelPath: _pendingTrainingModelPath,
          ),
          ResearchPage(
            store: _learningStore,
            onResearch: _researchSources,
          ),
          _buildCodingPage(),
          PythonIdePage(
            files: Map.unmodifiable(_workspaceFiles),
            workspaceRoot: _workspaceRoot,
            isWindows: Platform.isWindows,
            executionService: _codeExecution,
            onOpenWorkspace: _chooseWorkspace,
            onAddPython: _addPastedPython,
            onSaveFile: _saveIdeFile,
            onAskAi: _openCodingAssistant,
          ),
          AiConversationPage(
            client: _agent,
            store: _learningStore,
            connections: [
              ..._connectionStore.profiles.where(
                (profile) => profile.isConfigured,
              ),
              if (_localRuntime.isRunning)
                AiConnectionProfile(
                  slot: 0,
                  name: 'Local inference',
                  provider: ModelProvider.custom,
                  endpoint: _localRuntime.endpoint!,
                  model: 'local-finetuned',
                  apiKey: _localRuntime.token!,
                ),
            ],
          ),
          ConnectionsPage(
            key: ValueKey(_settingsLoaded),
            store: _connectionStore,
            onActivate: _activateConnection,
            onAgentSettingsSaved: _refreshConnectionState,
          ),
          AgentTeamPage(
            connections: _connectionStore.profiles,
            activeSlot: _connectionStore.activeSlot,
            workspaceFileCount: _workspaceFiles.length,
            hasWorkspace: _hasWorkspace && _workspaceFiles.isNotEmpty,
            onRunTeam: _runAgentTeam,
          ),
          AgentHubPage(
            connections: _connectionStore.profiles,
            activeSlot: _connectionStore.activeSlot,
            onRegisterDiscoveredAgent: _registerDiscoveredAgent,
            onLoadDiscoveredModels: _registerDiscoveredModels,
            connectionHealth: Map.unmodifiable(_connectionHealth),
            startupChecksRunning: _startupChecksRunning,
            startupAgents: _startupAgents,
            workspaceStatus:
                _workspaceRestoreStatus ??
                (_hasWorkspace
                    ? 'Loaded ${_workspaceFiles.length} workspace file(s).'
                    : 'No workspace files are loaded.'),
            workspaceIssues: List.unmodifiable(_workspaceLoadIssues),
            loadedLocalModelCount: _autoLoadedLocalModels,
            discoveryError: _startupDiscoveryError,
            localModelFolders: _localModelFolders,
            modelScanIssues: List.unmodifiable(_modelScanIssues),
            modelSearchRoots: _modelSearchRoots,
            onAddModelSearchRoot: _addModelSearchRoot,
            onRemoveModelSearchRoot: _removeModelSearchRoot,
            onSelectLocalModel: _selectDiscoveredLocalModel,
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
            icon: Icon(Icons.terminal),
            label: 'Python IDE',
          ),
          NavigationDestination(
            icon: Icon(Icons.forum_outlined),
            label: 'AI chat',
          ),
          NavigationDestination(
            icon: Icon(Icons.hub_outlined),
            label: 'Connections',
          ),
          NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            label: 'Agent team',
          ),
          NavigationDestination(
            icon: Icon(Icons.devices_other_outlined),
            label: 'Agent hub',
          ),
        ],
      ),
    );
  }

  Widget _buildCodingPage() {
    final isWindows = Platform.isWindows;
    final localReady = _localRuntime.isRunning;
    final runnableFiles = _runnableFiles;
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
              if (_startupChecksRunning ||
                  _connectionHealth.isNotEmpty ||
                  _startupAgents.isNotEmpty ||
                  _startupDiscoveryError != null)
                Card(
                  child: ListTile(
                    leading: Icon(
                      _startupChecksRunning
                          ? Icons.sync
                          : _connectionHealth.values.any(
                              (status) => !status.startsWith('Connected;'),
                            ) ||
                                  _workspaceLoadIssues.isNotEmpty ||
                                  _startupDiscoveryError != null
                          ? Icons.warning_amber_outlined
                          : Icons.check_circle_outline,
                    ),
                    title: const Text('Startup diagnostics'),
                    subtitle: Text(
                      _startupChecksRunning
                          ? 'Checking configured connections and local models…'
                          : '${_connectionHealth.length} connection(s) checked; '
                                '${_connectionHealth.values.where((status) => !status.startsWith('Connected;')).length} issue(s), '
                                '${_startupAgents.where((agent) => agent.apiAvailable).fold<int>(0, (count, agent) => count + agent.models.length)} local model(s) found, '
                                '${_localModelFolders.length} model folder(s) found, '
                                '${_workspaceLoadIssues.length} file-loading issue(s), '
                                '${_modelScanIssues.length} model-scan note(s).',
                    ),
                    trailing: TextButton(
                      onPressed: () => setState(() => _selectedPage = 8),
                      child: const Text('Details'),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _addPastedPython,
                  icon: const Icon(Icons.content_paste_go_outlined),
                  label: const Text('Paste Python code'),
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
              if (runnableFiles.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(_selectedExecutionPath),
                        initialValue: _selectedExecutionPath,
                        decoration: const InputDecoration(
                          labelText: 'User-selected code file',
                        ),
                        items: [
                          for (final path in runnableFiles)
                            DropdownMenuItem(
                              value: path,
                              child: Text(
                                path,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _busy
                            ? null
                            : (path) => setState(() => _executionPath = path),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : isWindows
                          ? _runSelectedCode
                          : _handoffAndroidCode,
                      icon: Icon(
                        isWindows ? Icons.play_arrow : Icons.open_in_new,
                      ),
                      label: Text(isWindows ? 'Run' : 'Open with app'),
                    ),
                  ],
                ),
              if (isWindows)
                Text(
                  'Supported files: Python, JavaScript/Node, Dart, and Java. '
                  'Runs as your Windows user after confirmation; this is not a sandbox.',
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else
                Text(
                  'Android does not execute code in this app. Open with app hands '
                  'the selected file to an app you choose.',
                  style: Theme.of(context).textTheme.bodySmall,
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
              if (_executionOutput != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(
                      _executionOutput!.trim().isEmpty
                          ? '(no output)'
                          : _executionOutput!,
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
