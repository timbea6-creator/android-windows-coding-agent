import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class LearningRecord {
  const LearningRecord({
    required this.id,
    required this.kind,
    required this.createdAt,
    required this.prompt,
    required this.response,
    this.approvedChanges = const {},
    this.sources = const [],
  });

  final String id;
  final String kind;
  final DateTime createdAt;
  final String prompt;
  final String response;
  final Map<String, String> approvedChanges;
  final List<Map<String, String>> sources;

  factory LearningRecord.fromJson(Map<String, dynamic> json) {
    final rawChanges = json['approvedChanges'];
    final rawSources = json['sources'];
    return LearningRecord(
      id: json['id'] as String,
      kind: json['kind'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      prompt: json['prompt'] as String,
      response: json['response'] as String,
      approvedChanges: rawChanges is Map
          ? rawChanges.map((key, value) => MapEntry(key.toString(), value.toString()))
          : const {},
      sources: rawSources is List
          ? rawSources
                .whereType<Map>()
                .map(
                  (source) => source.map(
                    (key, value) => MapEntry(key.toString(), value.toString()),
                  ),
                )
                .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'createdAt': createdAt.toIso8601String(),
    'prompt': prompt,
    'response': response,
    'approvedChanges': approvedChanges,
    'sources': sources,
  };

  Map<String, Object> toFineTuningExample() {
    final assistant = StringBuffer(response);
    for (final change in approvedChanges.entries) {
      assistant
        ..writeln()
        ..writeln()
        ..writeln('Updated file: ${change.key}')
        ..writeln(change.value);
    }
    return {
      'messages': [
        {'role': 'user', 'content': prompt},
        {'role': 'assistant', 'content': assistant.toString()},
      ],
    };
  }
}

class LearningStore extends ChangeNotifier {
  LearningStore({Directory? storageDirectory})
    : _storageDirectory = storageDirectory;

  final Directory? _storageDirectory;
  File? _file;
  String? _memoryRoot;
  String _memorySubfolder = '';
  List<LearningRecord>? _cache;
  Future<void> _mutationQueue = Future<void>.value();

  String? get memoryRoot => _memoryRoot;
  String get memorySubfolder => _memorySubfolder;

  Future<void> setMemoryLocation({
    required String rootPath,
    required String subfolder,
    bool copyCurrentMemory = false,
  }) => _serialize(() async {
    final normalizedRoot = Directory(rootPath).absolute.path;
    final parts = _validateSubfolder(subfolder);
    final previousRoot = _memoryRoot;
    final previousSubfolder = _memorySubfolder;
    final previousFile = _file;
    final previousCache = _cache;
    final oldRecords = (await load()).toList();
    try {
      _memoryRoot = normalizedRoot;
      _memorySubfolder = parts.join(Platform.pathSeparator);
      _file = null;
      _cache = null;
      final target = await _learningFile();
      if (!await target.exists() && copyCurrentMemory) {
        await _save(oldRecords);
      } else {
        await load();
      }
    } catch (_) {
      _memoryRoot = previousRoot;
      _memorySubfolder = previousSubfolder;
      _file = previousFile;
      _cache = previousCache;
      rethrow;
    }
    notifyListeners();
  });

  Future<List<String>> listMemoryFolders() async {
    final root = _memoryRoot;
    if (root == null) return const [];
    final folders = <String>[];
    final pending = <(Directory, String)>[(Directory(root), '')];
    while (pending.isNotEmpty) {
      final (directory, relative) = pending.removeLast();
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = entity.uri.pathSegments.isEmpty
            ? ''
            : Uri.decodeComponent(entity.uri.pathSegments.last);
        if (name.isEmpty || name.startsWith('.')) continue;
        final child = relative.isEmpty
            ? name
            : '$relative${Platform.pathSeparator}$name';
        folders.add(child);
        pending.add((entity, child));
      }
    }
    folders.sort();
    return folders;
  }

  Future<String> createMemorySubfolder(String name) async {
    final root = _memoryRoot;
    if (root == null) {
      throw StateError('Choose a memory folder before creating subfolders.');
    }
    final parts = _validateSubfolder(name);
    final path = [
      root,
      ...parts,
    ].join(Platform.pathSeparator);
    await Directory(path).create(recursive: true);
    final relative = parts.join(Platform.pathSeparator);
    if (!await listMemoryFolders().then((folders) => folders.contains(relative))) {
      throw FileSystemException('The memory subfolder was not created.', path);
    }
    return relative;
  }

  Future<List<LearningRecord>> load() async {
    if (_cache != null) return List.unmodifiable(_cache!);
    final file = await _learningFile();
    if (!await file.exists()) {
      _cache = [];
      return const [];
    }

    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) {
      throw const FormatException('Saved learning memory is not a JSON list.');
    }
    _cache = decoded
        .whereType<Map<String, dynamic>>()
        .map(LearningRecord.fromJson)
        .toList();
    return List.unmodifiable(_cache!);
  }

  Future<void> add(LearningRecord record) => _serialize(() async {
    final records = (await load()).toList()..insert(0, record);
    await _save(records);
  });

  Future<void> updateLesson({
    required String id,
    required String title,
    required String content,
  }) => _serialize(() async {
    final records = (await load()).toList();
    final index = records.indexWhere((record) => record.id == id);
    if (index < 0 || records[index].kind != 'lesson') {
      throw StateError('The approved lesson could not be found.');
    }
    final previous = records[index];
    records[index] = LearningRecord(
      id: previous.id,
      kind: previous.kind,
      createdAt: previous.createdAt,
      prompt: title,
      response: content,
      sources: previous.sources,
    );
    await _save(records);
  });

  Future<void> importMemoryJson(String contents) => _serialize(() async {
    final decoded = jsonDecode(contents);
    if (decoded is! List) {
      throw const FormatException('A memory file must contain a JSON list.');
    }
    final imported = decoded.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('A memory item must be a JSON object.');
      }
      return LearningRecord.fromJson(item);
    }).toList();
    final records = (await load()).toList();
    final existingIds = records.map((record) => record.id).toSet();
    records.insertAll(
      0,
      imported.where((record) => existingIds.add(record.id)),
    );
    await _save(records);
  });

  Future<String> exportMemoryJson() async {
    final records = await load();
    return const JsonEncoder.withIndent(
      '  ',
    ).convert(records.map((record) => record.toJson()).toList());
  }

  Future<List<String>> importTrainingFiles(Map<String, String> files) async {
    var importedIds = <String>[];
    await _serialize(() async {
      final imported = parseTrainingFiles(files);
      if (imported.isEmpty) {
        throw const FormatException(
          'No supported training examples were found.',
        );
      }
      final records = (await load()).toList();
      final existingIds = records.map((record) => record.id).toSet();
      final newRecords = imported
          .where((record) => existingIds.add(record.id))
          .toList();
      importedIds = newRecords.map((record) => record.id).toList();
      records.insertAll(0, newRecords);
      await _save(records);
    });
    return importedIds;
  }

  static List<LearningRecord> parseTrainingFiles(
    Map<String, String> files, {
    DateTime? now,
  }) {
    final timestamp = now ?? DateTime.now();
    var index = 0;
    final imported = <LearningRecord>[];
    String id() => '${timestamp.microsecondsSinceEpoch}-${index++}';

    for (final entry in files.entries) {
      final name = entry.key.split(RegExp(r'[/\\]')).last;
      final extension = name.contains('.')
          ? name.substring(name.lastIndexOf('.')).toLowerCase()
          : '';
      if (extension == '.txt' || extension == '.md') {
        final content = entry.value.trim();
        if (content.isEmpty) {
          throw FormatException('The reference file "$name" is empty.');
        }
        imported.add(
          LearningRecord(
            id: id(),
            kind: 'reference',
            createdAt: timestamp,
            prompt: 'Coding reference: $name',
            response: content,
            sources: [
              {'title': name, 'type': 'imported file'},
            ],
          ),
        );
        continue;
      }
      if (extension != '.json' && extension != '.jsonl') {
        throw FormatException(
          'Unsupported training file "$name". Choose .txt, .md, .json, or .jsonl.',
        );
      }

      final decodedRows = <dynamic>[];
      if (extension == '.jsonl') {
        final lines = entry.value.split('\n');
        for (var lineNumber = 0; lineNumber < lines.length; lineNumber++) {
          final line = lines[lineNumber].trim();
          if (line.isEmpty) continue;
          try {
            decodedRows.add(jsonDecode(line));
          } on FormatException catch (error) {
            throw FormatException(
              'Invalid JSONL in "$name" at line ${lineNumber + 1}: ${error.message}',
            );
          }
        }
      } else {
        final decoded = jsonDecode(entry.value);
        decodedRows.addAll(decoded is List ? decoded : [decoded]);
      }

      for (final row in decodedRows) {
        final pair = _trainingPair(row);
        if (pair == null) {
          throw FormatException(
            'Could not find a user/assistant example in "$name". '
            'Supported formats include OpenAI chat messages, ChatGPT mapping, '
            'ShareGPT, instruction/input/output, and prompt/completion.',
          );
        }
        imported.add(
          LearningRecord(
            id: id(),
            kind: 'training',
            createdAt: timestamp,
            prompt: pair.$1,
            response: pair.$2,
            sources: [
              {'title': name, 'type': 'imported training data'},
            ],
          ),
        );
      }
    }
    return imported;
  }

  static (String, String)? _trainingPair(dynamic row) {
    if (row is! Map) return null;
    String? text(dynamic value) {
      if (value is String && value.trim().isNotEmpty) return value.trim();
      if (value is List) {
        final parts = value
            .map((part) {
              if (part is String) return part;
              if (part is Map) return part['text'];
              return null;
            })
            .whereType<String>()
            .where((part) => part.trim().isNotEmpty);
        final joined = parts.join('\n');
        return joined.isEmpty ? null : joined;
      }
      return null;
    }

    final messages = row['messages'];
    if (messages is List) {
      final prompt = messages
          .whereType<Map>()
          .where((message) => message['role'] == 'user')
          .map((message) => text(message['content']))
          .whereType<String>()
          .join('\n');
      final response = messages
          .whereType<Map>()
          .where((message) => message['role'] == 'assistant')
          .map((message) => text(message['content']))
          .whereType<String>()
          .join('\n');
      if (prompt.isNotEmpty && response.isNotEmpty) return (prompt, response);
    }

    final mapping = row['mapping'];
    if (mapping is Map) {
      final mappedMessages = mapping.values
          .whereType<Map>()
          .map((node) => node['message'])
          .whereType<Map>();
      final prompt = mappedMessages
          .where((message) => (message['author'] as Map?)?['role'] == 'user')
          .map((message) => text((message['content'] as Map?)?['parts']))
          .whereType<String>()
          .join('\n');
      final response = mappedMessages
          .where(
            (message) => (message['author'] as Map?)?['role'] == 'assistant',
          )
          .map((message) => text((message['content'] as Map?)?['parts']))
          .whereType<String>()
          .join('\n');
      if (prompt.isNotEmpty && response.isNotEmpty) return (prompt, response);
    }

    final conversations = row['conversations'];
    if (conversations is List) {
      final prompt = conversations
          .whereType<Map>()
          .where((message) => {'human', 'user'}.contains(message['from']))
          .map((message) => text(message['value']))
          .whereType<String>()
          .join('\n');
      final response = conversations
          .whereType<Map>()
          .where((message) => {'gpt', 'assistant'}.contains(message['from']))
          .map((message) => text(message['value']))
          .whereType<String>()
          .join('\n');
      if (prompt.isNotEmpty && response.isNotEmpty) return (prompt, response);
    }

    final instruction = text(row['instruction']);
    final input = text(row['input']);
    final output = text(row['output']);
    if (instruction != null && output != null) {
      return ('${instruction}${input == null ? '' : '\n\n$input'}', output);
    }
    final prompt =
        text(row['prompt']) ??
        text(row['question']) ??
        text(row['input_text']);
    final completion =
        text(row['completion']) ??
        text(row['answer']) ??
        text(row['target_text']);
    if (prompt != null && completion != null) return (prompt, completion);
    return null;
  }

  Future<void> remove(String id) => _serialize(() async {
    final records = (await load()).where((record) => record.id != id).toList();
    await _save(records);
  });

  Future<void> clear() => _serialize(() async {
    final file = await _learningFile();
    if (await file.exists()) await file.delete();
    _cache = [];
    notifyListeners();
  });

  Future<String> relevantContext(String query, {int limit = 3}) async {
    final terms = query
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9_]+'))
        .where((term) => term.length > 2)
        .toSet();
    if (terms.isEmpty) return '';

    final candidates = (await load())
        .where(
          (record) =>
              record.kind == 'lesson' ||
              record.kind == 'reference' ||
              record.kind == 'training' ||
              (record.kind == 'coding' &&
                  record.approvedChanges.isNotEmpty),
        )
        .map((record) {
          final searchable =
              '${record.prompt}\n${record.response}\n'
              '${record.approvedChanges.keys.join(' ')}'.toLowerCase();
          final score = terms.where(searchable.contains).length;
          return (record: record, score: score);
        })
        .where((entry) => entry.score > 0)
        .toList()
      ..sort((left, right) {
        final byScore = right.score.compareTo(left.score);
        return byScore != 0
            ? byScore
            : right.record.createdAt.compareTo(left.record.createdAt);
      });

    final context = StringBuffer();
    for (final entry in candidates.take(limit)) {
      final record = entry.record;
      context
        ..writeln('Previous task: ${record.prompt}')
        ..writeln('Previous result: ${record.response}');
      for (final change in record.approvedChanges.entries) {
        final content = change.value.length > 1200
            ? '${change.value.substring(0, 1200)}…'
            : change.value;
        context
          ..writeln('Approved edit to ${change.key}:')
          ..writeln(content);
      }
      context.writeln();
    }
    final result = context.toString();
    return result.length > 12 * 1024
        ? result.substring(0, 12 * 1024)
        : result;
  }

  Future<String> toJsonLines(Iterable<String> selectedIds) async {
    final selected = selectedIds.toSet();
    final examples = (await load())
        .where(
          (record) =>
              (record.kind == 'training' ||
                  (record.kind == 'coding' &&
                      record.approvedChanges.isNotEmpty)) &&
              selected.contains(record.id),
        )
        .map((record) => jsonEncode(record.toFineTuningExample()));
    return examples.join('\n');
  }

  Future<void> _save(List<LearningRecord> records) async {
    final file = await _learningFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode(records.map((record) => record.toJson()).toList()),
      flush: true,
    );
    _cache = records;
    notifyListeners();
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue = result.catchError((Object _) {});
    return result;
  }

  Future<File> _learningFile() async {
    if (_file != null) return _file!;
    final root = _memoryRoot;
    final subfolder = _memorySubfolder;
    final directory = root == null
        ? _storageDirectory ?? await getApplicationSupportDirectory()
        : Directory(
            subfolder.isEmpty
                ? root
                : '$root${Platform.pathSeparator}$subfolder',
          );
    if (root != null) await directory.create(recursive: true);
    _file = File(
      '${directory.path}${Platform.pathSeparator}learning-memory.json',
    );
    return _file!;
  }

  static List<String> _validateSubfolder(String subfolder) {
    final trimmed = subfolder.trim();
    if (trimmed.isEmpty) return const [];
    final parts = trimmed.split(RegExp(r'[/\\]'));
    for (final part in parts) {
      if (part.isEmpty ||
          part == '.' ||
          part == '..' ||
          part.contains(':') ||
          part.contains(RegExp(r'[\x00-\x1f]'))) {
        throw const FormatException(
          'Use folder names without empty, dot, or parent path segments.',
        );
      }
    }
    return parts;
  }
}
