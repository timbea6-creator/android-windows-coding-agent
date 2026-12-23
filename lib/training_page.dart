import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'learning_store.dart';
import 'local_model_runtime.dart';

class TrainingPage extends StatefulWidget {
  const TrainingPage({
    required this.store,
    required this.runtime,
    required this.onRuntimeChanged,
    super.key,
  });

  final LearningStore store;
  final LocalModelRuntime runtime;
  final ValueChanged<bool> onRuntimeChanged;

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
  String? _error;
  Process? _trainingProcess;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  bool _loading = true;
  bool _training = false;
  bool _startingRuntime = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_loadRecords);
    _loadRecords();
  }

  @override
  void didUpdateWidget(covariant TrainingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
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
                  record.kind == 'coding' &&
                  record.approvedChanges.isNotEmpty,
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

  Future<void> _selectModel() async {
    try {
      final path = await _pickDirectory('Choose a local Hugging Face model');
      if (path != null && mounted) setState(() => _modelPath = path);
    } catch (error) {
      _showError('Could not select the model folder: $error');
    }
  }

  Future<void> _selectOutput() async {
    try {
      final path = await _pickDirectory('Choose where to save LoRA adapters');
      if (path != null && mounted) setState(() => _outputRoot = path);
    } catch (error) {
      _showError('Could not select the output folder: $error');
    }
  }

  Future<void> _selectAdapter() async {
    try {
      final path = await _pickDirectory('Choose a trained LoRA adapter');
      if (path != null && mounted) setState(() => _adapterPath = path);
    } catch (error) {
      _showError('Could not select the adapter folder: $error');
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
        title: const Text('Start local LoRA training?'),
        content: Text(
          'Train from ${_selectedIds.length} approved code example(s) using the '
          'local model at:\n\n$_modelPath\n\nTraining runs on this Windows device '
          'and may use substantial memory.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Train'),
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
      final adapterPath = [
        _outputRoot!,
        'coding-agent-lora-${DateTime.now().millisecondsSinceEpoch}',
      ].join(Platform.pathSeparator);
      final process = await Process.start(
        _pythonController.text.trim(),
        [
          '-u',
          script.path,
          '--model',
          _modelPath!,
          '--dataset',
          dataset.path,
          '--output',
          adapterPath,
        ],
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
          _adapterPath = adapterPath;
          _logs.add('Training completed. Adapter saved to $adapterPath');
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

  Future<void> _startLocalModel() async {
    setState(() {
      _startingRuntime = true;
      _error = null;
      _logs.clear();
    });
    try {
      await widget.runtime.start(
        pythonExecutable: _pythonController.text,
        modelPath: _modelPath ?? '',
        adapterPath: _adapterPath ?? '',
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

  @override
  Widget build(BuildContext context) {
    final canTrain = Platform.isWindows;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Choose approved coding examples, then create a local LoRA adapter. '
            'The selected examples and model files are not uploaded for training.',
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
              OutlinedButton(
                onPressed: _training ? null : _selectModel,
                child: Text(
                  _modelPath == null
                      ? 'Choose Hugging Face model'
                      : 'Model: ${_modelPath!.split(Platform.pathSeparator).last}',
                ),
              ),
              OutlinedButton(
                onPressed: _training ? null : _selectOutput,
                child: Text(
                  _outputRoot == null
                      ? 'Choose adapter output folder'
                      : 'Output: ${_outputRoot!.split(Platform.pathSeparator).last}',
                ),
              ),
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _pythonController,
                  enabled: !_training && !_startingRuntime,
                  decoration: const InputDecoration(
                    labelText: 'Python command',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '${_selectedIds.length} selected / ${_records.length} approved examples',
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
                      'Approved code edits will appear here as training examples.',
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
                        title: Text(record.prompt, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '${record.approvedChanges.keys.join(', ')} · '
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
                onPressed: _selectedIds.isEmpty ? null : _exportDataset,
                child: const Text('Export selected dataset'),
              ),
              if (canTrain)
                FilledButton(
                  onPressed: _training ? _cancelTraining : _train,
                  child: Text(_training ? 'Cancel training' : 'Train LoRA locally'),
                ),
              if (canTrain)
                OutlinedButton(
                  onPressed: _startingRuntime || _training
                      ? null
                      : widget.runtime.isRunning
                      ? _stopLocalModel
                      : _selectAdapter,
                  child: Text(
                    widget.runtime.isRunning
                        ? 'Stop local model'
                        : _adapterPath == null
                        ? 'Choose trained adapter'
                        : 'Adapter: ${_adapterPath!.split(Platform.pathSeparator).last}',
                  ),
                ),
              if (canTrain && !widget.runtime.isRunning)
                OutlinedButton(
                  onPressed: _startingRuntime || _training ? null : _startLocalModel,
                  child: Text(
                    _startingRuntime ? 'Loading model…' : 'Start local inference',
                  ),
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
