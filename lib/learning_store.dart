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
  File? _file;
  List<LearningRecord>? _cache;
  Future<void> _mutationQueue = Future<void>.value();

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
              record.kind == 'coding' &&
              record.approvedChanges.isNotEmpty &&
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
    final directory = await getApplicationSupportDirectory();
    _file = File('${directory.path}${Platform.pathSeparator}learning-memory.json');
    return _file!;
  }
}
