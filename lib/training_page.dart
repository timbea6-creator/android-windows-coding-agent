import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'learning_store.dart';
import 'local_model_runtime.dart';

enum ModelTrainingMode { lora, fullWeights }

class TrainingPage extends StatefulWidget {
  const TrainingPage({
    required this.store,
    required this.runtime,
    required this.onRuntimeChanged,
    required this.initialModelPath,
    super.key,
  });

  final LearningStore store;
  final LocalModelRuntime runtime;
  final ValueChanged<bool> onRuntimeChanged;
  final String? initialModelPath;

  @override
  State<TrainingPage> createState() => _TrainingPageState();
}

class _TrainingPageState extends State<TrainingPage> {
  final _pythonController = TextEditingController(text: 'python');
  final _selectedIds = <String>{};
  final _logs = <String>[];
  List<LearningRecord> _records = [];
  String? _modelPath;
  String? _outputRoot;
  String? _adapterPath;
  String? _fullModelPath;
  String? _llamaCppPath;
  String? _error;
  ModelTrainingMode _trainingMode = ModelTrainingMode.lora;
  Process? _trainingProcess;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  bool _loading = true;
  bool _training = false;
  bool _exporting = false;
  bool _startingRuntime = false;
  bool _trustCustomModelCode = false;

  bool get _hasTrainedModel =>
      _adapterPath != null || _fullModelPath != null;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_loadRecords);
    _loadRecords();
  }

  @override
  void didUpdateWidget(covariant TrainingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialModelPath != widget.initialModelPath &&
        widget.initialModelPath != null) {
      _modelPath = widget.initialModelPath;
    }
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_loadRecords);
      widget.store.addListener(_loadRecords);
      _loadRecords();
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_loadRecords);
    _pythonController.dispose();
    _trainingProcess?.kill();
    _stdoutSubscription?.cancel();
    _stderrSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadRecords() async {
    try {
      final records = await widget.store.load();
      if (!mounted) return;
      setState(() {
        _records = records
            .where(
              (record) =>
                  record.kind == 'training' ||
                  (record.kind == 'coding' &&
                      record.approvedChanges.isNotEmpty),
            )
            .toList();
        _selectedIds.removeWhere(
          (id) => !_records.any((record) => record.id == id),
        );
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load training examples: $error';
        _loading = false;
      });
    }
  }

  Future<String?> _pickDirectory(String title) async {
    final uri = await FilePicker.pickDirectory(dialogTitle: title);
    return uri?.toFilePath();
  }

  Future<bool> _hasSafetensorsWeights(Directory directory) async {
    await for (final entity in directory.list(
      followLinks: false,
      recursive: false,
    )) {
      if (entity is File && entity.path.toLowerCase().endsWith('.safetensors')) {
        return true;
      }
    }
    return false;
  }

  Future<void> _selectModel() async {
    try {
      final path = await _pickDirectory('Choose a local Hugging Face model');
      if (path == null) return;
      final directory = Directory(path);
      if (!await File(
        '${directory.path}${Platform.pathSeparator}config.json',
      ).exists()) {
        throw const FormatException(
          'The model folder must contain a Hugging Face config.json.',
        );
      }
      if (!await _hasSafetensorsWeights(directory)) {
        throw const FormatException(
          'The model folder must contain one or more .safetensors weight files.',
        );
      }
      if (!mounted) return;
      setState(() {
        if (_modelPath != path) _adapterPath = null;
        _modelPath = path;
      });
    } catch (error) {
      _showError('Could not select the model folder: $error');
    }
  }

  Future<void> _selectOutput() async {
    try {
      final path = await _pickDirectory('Choose where to save trained models');
      if (path != null && mounted) setState(() => _outputRoot = path);
    } catch (error) {
      _showError('Could not select the output folder: $error');
    }
  }

  Future<void> _selectTrainedModel() async {
    try {
      final path = await _pickDirectory(
        'Choose a trained LoRA adapter or full-weight model',
      );
      if (path == null) return;
      final directory = Directory(path);
      final isAdapter = await File(
        '${directory.path}${Platform.pathSeparator}adapter_config.json',
      ).exists();
      if (isAdapter && _modelPath == null) {
        throw const FormatException(
          'Choose the base model for this LoRA adapter before loading it.',
        );
      }
      final hasWeights = await File(
        '${directory.path}${Platform.pathSeparator}config.json',
      ).exists() &&
          await _hasSafetensorsWeights(directory);
      if (!isAdapter && !hasWeights) {
        throw const FormatException(
          'Choose a LoRA adapter with adapter_config.json or a Hugging Face model with config.json and safetensors weights.',
        );
      }
      if (mounted) {
        setState(() {
          _adapterPath = isAdapter ? path : null;
          _fullModelPath = isAdapter ? null : path;
        });
      }
    } catch (error) {
      _showError('Could not select the trained model: $error');
    }
  }

  Future<void> _selectLlamaCpp() async {
    try {
      final path = await _pickDirectory('Choose the llama.cpp folder');
      if (path != null && mounted) setState(() => _llamaCppPath = path);
    } catch (error) {
      _showError('Could not select the llama.cpp folder: $error');
    }
  }

  Future<void> _exportDataset() async {
    try {
      final jsonl = await widget.store.toJsonLines(_selectedIds);
      if (jsonl.isEmpty) {
        throw const FormatException('Select at least one approved code example.');
      }
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export selected training examples',
        fileName: 'coding-agent-training.jsonl',
        bytes: Uint8List.fromList(utf8.encode('$jsonl\n')),
      );
      if (uri != null && mounted) {
        setState(() => _error = null);
      }
    } catch (error) {
      _showError('Could not export the training dataset: $error');
    }
  }

  Future<void> _importTrainingFiles() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt', 'md', 'json', 'jsonl'],
        dialogTitle: 'Import coding references or AI training exports',
      );
      if (result.isEmpty) return;
      if (result.length > 50) {
        throw const FormatException('Choose no more than 50 files at once.');
      }
      final contents = <String, String>{};
      var totalBytes = 0;
      for (final picked in result) {
        final size = await picked.length();
        if (size == null) {
          throw FormatException(
            'Could not determine the size of "${picked.name}".',
          );
        }
        if (size > 2 * 1024 * 1024) {
          throw FormatException(
            '"${picked.name}" exceeds the 2 MiB per-file import limit.',
          );
        }
        totalBytes += size.toInt();
        if (totalBytes > 16 * 1024 * 1024) {
          throw const FormatException(
            'The selected files exceed the 16 MiB total import limit.',
          );
        }
        final bytes = await picked.readAsBytes();
        contents[_uniqueFileName(picked.name, contents.keys)] = utf8.decode(
          bytes,
        );
      }
      final importedIds = await widget.store.importTrainingFiles(contents);
      if (!mounted) return;
      setState(() => _error = null);
      await _loadRecords();
      if (mounted) {
        setState(() {
          _selectedIds.addAll(importedIds);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Imported ${contents.length} file(s). Text and Markdown are '
              'searchable memory; AI exports are training examples.',
            ),
          ),
        );
      }
    } catch (error) {
      _showError('Could not import coding examples: $error');
    }
  }

  Future<void> _train() async {
    if (!Platform.isWindows) {
      _showError('Local training runs on Windows. Android can export the dataset.');
      return;
    }
    if (_selectedIds.isEmpty || _modelPath == null || _outputRoot == null) {
      _showError('Select examples, a local model folder, and an output folder.');
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _trainingMode == ModelTrainingMode.lora
              ? 'Start local LoRA training?'
              : 'Start full-weight model training?',
        ),
        content: SelectableText(
          'Train from ${_selectedIds.length} approved code example(s) using the '
          'local model at:\n\n$_modelPath\n\n'
          '${_trainingMode == ModelTrainingMode.lora ? 'LoRA trains a separate adapter and leaves the base weights unchanged.' : 'Full-weight mode updates all trainable parameters and saves a separate complete model copy; it does not overwrite your base model. It can require very large amounts of memory and disk space.'}'
          '${_trustCustomModelCode ? '\n\nCustom Python code in this local model folder will execute as your Windows user. It may read or change files and access the network. Continue only if you trust this model code.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              _trustCustomModelCode ? 'Trust and train' : 'Train',
            ),
          ),
        ],
      ),
    );
    if (approved != true) return;

    setState(() {
      _training = true;
      _error = null;
      _logs.clear();
    });
    try {
      final supportDirectory = await getApplicationSupportDirectory();
      final dataset = File(
        '${supportDirectory.path}${Platform.pathSeparator}training-examples.jsonl',
      );
      await dataset.parent.create(recursive: true);
      await dataset.writeAsString(
        '${await widget.store.toJsonLines(_selectedIds)}\n',
        flush: true,
      );
      final script = File(
        '${supportDirectory.path}${Platform.pathSeparator}train_lora.py',
      );
      await script.writeAsString(
        await rootBundle.loadString('scripts/train_lora.py'),
        flush: true,
      );
      final outputPath = [
        _outputRoot!,
        _trainingMode == ModelTrainingMode.lora
            ? 'coding-agent-lora-${DateTime.now().millisecondsSinceEpoch}'
            : 'coding-agent-full-model-${DateTime.now().millisecondsSinceEpoch}',
      ].join(Platform.pathSeparator);
      final arguments = [
        '-u',
        script.path,
        '--model',
        _modelPath!,
        '--dataset',
        dataset.path,
        '--output',
        outputPath,
        '--mode',
        _trainingMode == ModelTrainingMode.lora ? 'lora' : 'full',
        if (_trustCustomModelCode) '--trust-remote-code',
      ];
      final process = await Process.start(
        _pythonController.text.trim(),
        arguments,
        runInShell: false,
      );
      _trainingProcess = process;
      _stdoutSubscription = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_appendLog);
      _stderrSubscription = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_appendLog);
      final exitCode = await process.exitCode;
      if (!mounted) return;
      setState(() {
        _training = false;
        _trainingProcess = null;
        if (exitCode == 0) {
          if (_trainingMode == ModelTrainingMode.lora) {
            _adapterPath = outputPath;
            _fullModelPath = null;
            _logs.add('Training completed. LoRA adapter saved to $outputPath');
          } else {
            _fullModelPath = outputPath;
            _adapterPath = null;
            _logs.add('Training completed. Full model weights saved to $outputPath');
          }
        } else {
          _error =
              'Training failed with exit code $exitCode. See training output below.';
        }
      });
    } catch (error) {
      _showError('Could not start training: $error');
    } finally {
      if (mounted) setState(() => _training = false);
    }
  }

  Future<void> _exportGguf() async {
    if (!Platform.isWindows) {
      _showError('GGUF export runs on Windows. Android can export the JSONL dataset.');
      return;
    }
    if (!_hasTrainedModel ||
        (_adapterPath != null && _modelPath == null) ||
        _llamaCppPath == null) {
      _showError('Choose a trained model and the llama.cpp folder.');
      return;
    }
    final chosenUri = await FilePicker.saveFile(
      dialogTitle: 'Save portable GGUF model',
      fileName: 'coding-agent-finetuned.gguf',
      bytes: Uint8List(0),
    );
    if (chosenUri == null) return;
    final chosenPath = chosenUri.toFilePath();
    final outputPath = chosenPath.toLowerCase().endsWith('.gguf')
        ? chosenPath
        : '$chosenPath.gguf';

    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Export a portable GGUF model?'),
        content: SelectableText(
          '${_adapterPath != null ? 'This merges the local adapter into its base model and converts it using llama.cpp.' : 'This converts the selected full-weight model using llama.cpp.'} It may need substantial disk space and memory. The resulting file can be imported into compatible tools such as Ollama or LM Studio.'
          '${_trustCustomModelCode ? '\n\nCustom Python code in the model folder will execute as your Windows user. Continue only if you trust it.' : ''}'
          '\n\n$outputPath',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              _trustCustomModelCode ? 'Trust and export' : 'Export GGUF',
            ),
          ),
        ],
      ),
    );
    if (approved != true) return;

    setState(() {
      _exporting = true;
      _error = null;
      _logs.clear();
    });
    try {
      final supportDirectory = await getApplicationSupportDirectory();
      final script = File(
        '${supportDirectory.path}${Platform.pathSeparator}export_gguf.py',
      );
      await script.parent.create(recursive: true);
      await script.writeAsString(
        await rootBundle.loadString('scripts/export_gguf.py'),
        flush: true,
      );
      final arguments = [
        '-u',
        script.path,
        if (_adapterPath != null) ...[
          '--model',
          _modelPath!,
          '--adapter',
          _adapterPath!,
        ] else ...[
          '--full-model',
          _fullModelPath!,
        ],
        '--llama-cpp',
        _llamaCppPath!,
        '--output',
        outputPath,
        if (_trustCustomModelCode) '--trust-remote-code',
      ];
      final process = await Process.start(
        _pythonController.text.trim(),
        arguments,
        runInShell: false,
      );
      _stdoutSubscription = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_appendLog);
      _stderrSubscription = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_appendLog);
      final exitCode = await process.exitCode;
      if (!mounted) return;
      if (exitCode == 0) {
        setState(() => _logs.add('Portable GGUF saved to $outputPath'));
      } else {
        _showError('GGUF export failed with exit code $exitCode. See output below.');
      }
    } catch (error) {
      _showError('Could not export the GGUF model: $error');
    } finally {
      await _stdoutSubscription?.cancel();
      await _stderrSubscription?.cancel();
      _stdoutSubscription = null;
      _stderrSubscription = null;
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _startLocalModel() async {
    if (_trustCustomModelCode) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Run custom model code for inference?'),
          content: SelectableText(
            'Python code in the selected local model folder will execute as '
            'your Windows user. It may read or change files and access the '
            'network. Continue only if you trust the model code.\n\n'
            '${_fullModelPath ?? _modelPath}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Trust and start'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
    }
    setState(() {
      _startingRuntime = true;
      _error = null;
      _logs.clear();
    });
    try {
      await widget.runtime.start(
        pythonExecutable: _pythonController.text,
        modelPath: _fullModelPath ?? _modelPath ?? '',
        adapterPath: _fullModelPath == null ? _adapterPath : null,
        trustRemoteCode: _trustCustomModelCode,
        onLog: _appendLog,
      );
      widget.onRuntimeChanged(true);
    } catch (error) {
      _showError('Could not start local inference: $error');
    } finally {
      if (mounted) setState(() => _startingRuntime = false);
    }
  }

  Future<void> _stopLocalModel() async {
    try {
      await widget.runtime.stop();
      widget.onRuntimeChanged(false);
    } catch (error) {
      _showError('Could not stop the local model: $error');
    }
  }

  Future<void> _showConnectionInfo() async {
    final endpoint = widget.runtime.endpoint;
    final token = widget.runtime.token;
    if (endpoint == null || token == null) {
      _showError('Start local inference before connecting another agent.');
      return;
    }
    final details =
        'Base URL: $endpoint\n'
        'Model ID: local-finetuned\n'
        'API key: $token';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Connect another local agent'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Use an OpenAI-compatible provider with these settings. '
              'The server accepts connections from this computer only.',
            ),
            const SizedBox(height: 12),
            SelectableText(details),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: details));
              if (!mounted) return;
              Navigator.pop(dialogContext);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Connection settings copied.')),
              );
            },
            child: const Text('Copy settings'),
          ),
        ],
      ),
    );
  }

  Future<void> _cancelTraining() async {
    final process = _trainingProcess;
    if (process == null) return;
    process.kill();
    setState(() => _logs.add('Cancellation requested.'));
  }

  void _appendLog(String line) {
    if (!mounted || line.isEmpty) return;
    setState(() {
      _logs.add(line);
      if (_logs.length > 200) _logs.removeAt(0);
    });
  }

  void _showError(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<void> _openModelPage(String url) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) _showError('Could not open the Hugging Face model page.');
    } catch (error) {
      _showError('Could not open the Hugging Face model page: $error');
    }
  }

  static String _uniqueFileName(String name, Iterable<String> existing) {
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

  @override
  Widget build(BuildContext context) {
    final canTrain = Platform.isWindows;
    final trainedModelPath = _fullModelPath ?? _adapterPath;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Import TXT/Markdown as searchable coding memory or import AI conversation '
            'exports as training examples. Train a local LoRA adapter or an opt-in '
            'full-weight model copy from selected '
            'examples; model files and training data are not uploaded.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Download a compatible model from Hugging Face, then select its complete '
            'local folder below. LoRA keeps the base weights unchanged; full-weight '
            'training saves a separate complete model folder and can require very '
            'large amounts of memory and disk space.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: () => _openModelPage(
                  'https://huggingface.co/Qwen/Qwen2.5-Coder-1.5B-Instruct',
                ),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Qwen2.5-Coder 1.5B'),
              ),
              TextButton.icon(
                onPressed: () => _openModelPage(
                  'https://huggingface.co/Qwen/Qwen2.5-Coder-3B-Instruct',
                ),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Qwen2.5-Coder 3B'),
              ),
              TextButton.icon(
                onPressed: () => _openModelPage(
                  'https://huggingface.co/deepseek-ai/deepseek-coder-1.3b-instruct',
                ),
                icon: const Icon(Icons.open_in_new),
                label: const Text('DeepSeek-Coder 1.3B'),
              ),
              TextButton.icon(
                onPressed: () => _openModelPage(
                  'https://huggingface.co/models?pipeline_tag=text-generation&sort=trending',
                ),
                icon: const Icon(Icons.search),
                label: const Text('Browse more Hugging Face models'),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (canTrain)
                SizedBox(
                  width: 210,
                  child: DropdownButtonFormField<ModelTrainingMode>(
                    initialValue: _trainingMode,
                    decoration: const InputDecoration(
                      labelText: 'Training method',
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: ModelTrainingMode.lora,
                        child: Text('LoRA adapter'),
                      ),
                      DropdownMenuItem(
                        value: ModelTrainingMode.fullWeights,
                        child: Text('Full model weights'),
                      ),
                    ],
                    onChanged:
                        _training || _exporting || widget.runtime.isRunning
                        ? null
                        : (mode) {
                            if (mode != null) {
                              setState(() => _trainingMode = mode);
                            }
                          },
                  ),
                ),
              OutlinedButton(
                onPressed: _training || _exporting ? null : _selectModel,
                child: Text(
                  _modelPath == null
                      ? 'Choose Hugging Face model'
                      : 'Model: ${_modelPath!.split(Platform.pathSeparator).last}',
                ),
              ),
              OutlinedButton(
                onPressed: _training || _exporting ? null : _selectOutput,
                child: Text(
                  _outputRoot == null
                      ? 'Choose model output folder'
                      : 'Output: ${_outputRoot!.split(Platform.pathSeparator).last}',
                ),
              ),
              if (canTrain)
                OutlinedButton(
                  onPressed: _training || _exporting ? null : _selectLlamaCpp,
                  child: Text(
                    _llamaCppPath == null
                        ? 'Choose llama.cpp folder'
                        : 'llama.cpp: ${_llamaCppPath!.split(Platform.pathSeparator).last}',
                  ),
                ),
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _pythonController,
                  enabled: !_training && !_exporting && !_startingRuntime,
                  decoration: const InputDecoration(
                    labelText: 'Python command',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          if (canTrain)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow custom Python model code'),
              subtitle: const Text(
                'Off by default. Training, inference, and export each require '
                'separate approval before this code runs as your Windows user.',
              ),
              value: _trustCustomModelCode,
              onChanged: _training || _exporting || _startingRuntime
                  ? null
                  : (enabled) =>
                        setState(() => _trustCustomModelCode = enabled),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '${_selectedIds.length} selected / ${_records.length} examples',
              ),
              const Spacer(),
              TextButton(
                onPressed: _loading || _records.isEmpty
                    ? null
                    : () => setState(() {
                        if (_selectedIds.length == _records.length) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(_records.map((record) => record.id));
                        }
                      }),
                child: Text(
                  _selectedIds.length == _records.length
                      ? 'Clear selection'
                      : 'Select all',
                ),
              ),
            ],
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _records.isEmpty
                ? const Center(
                    child: Text(
                      'Import AI conversation exports or approve code edits to build training examples.',
                    ),
                  )
                : ListView.builder(
                    itemCount: _records.length,
                    itemBuilder: (context, index) {
                      final record = _records[index];
                      return CheckboxListTile(
                        value: _selectedIds.contains(record.id),
                        onChanged: _training
                            ? null
                            : (selected) => setState(() {
                                if (selected == true) {
                                  _selectedIds.add(record.id);
                                } else {
                                  _selectedIds.remove(record.id);
                                }
                              }),
                        title: Text(
                          record.prompt,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${record.kind == 'training' ? 'Imported AI example' : record.approvedChanges.keys.join(', ')} · '
                          '${record.createdAt.toLocal()}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    },
                  ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _training || _exporting ? null : _importTrainingFiles,
                child: const Text('Import TXT / AI export'),
              ),
              OutlinedButton(
                onPressed: _selectedIds.isEmpty ? null : _exportDataset,
                child: const Text('Export selected dataset'),
              ),
              if (canTrain)
                FilledButton(
                  onPressed: _exporting ||
                          _startingRuntime ||
                          widget.runtime.isRunning
                      ? null
                      : _training
                      ? _cancelTraining
                      : _train,
                  child: Text(
                    _training
                        ? 'Cancel training'
                        : _trainingMode == ModelTrainingMode.lora
                        ? 'Train LoRA locally'
                        : 'Train full weights locally',
                  ),
                ),
              if (canTrain)
                OutlinedButton(
                  onPressed: _training ||
                          _exporting ||
                          _startingRuntime ||
                          widget.runtime.isRunning ||
                          !_hasTrainedModel ||
                          (_adapterPath != null && _modelPath == null) ||
                          _llamaCppPath == null
                      ? null
                      : _exportGguf,
                  child: Text(
                    _exporting ? 'Exporting GGUF…' : 'Export portable GGUF',
                  ),
                ),
              if (canTrain)
                OutlinedButton(
                  onPressed: _startingRuntime || _training || _exporting
                      ? null
                      : widget.runtime.isRunning
                      ? _stopLocalModel
                      : _selectTrainedModel,
                  child: Text(
                    widget.runtime.isRunning
                        ? 'Stop local model'
                        : trainedModelPath == null
                        ? 'Choose trained model'
                        : 'Model: ${trainedModelPath.split(Platform.pathSeparator).last}',
                  ),
                ),
              if (canTrain && !widget.runtime.isRunning)
                OutlinedButton(
                  onPressed: _startingRuntime ||
                          _training ||
                          _exporting ||
                          !_hasTrainedModel
                      ? null
                      : _startLocalModel,
                  child: Text(
                    _startingRuntime ? 'Loading model…' : 'Start local inference',
                  ),
                ),
              if (canTrain && widget.runtime.isRunning)
                OutlinedButton(
                  onPressed: _showConnectionInfo,
                  child: const Text('Connect another agent'),
                ),
            ],
          ),
          if (_logs.isNotEmpty)
            SizedBox(
              height: 120,
              child: Card(
                child: ListView(
                  padding: const EdgeInsets.all(8),
                  children: _logs.map((line) => SelectableText(line)).toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
