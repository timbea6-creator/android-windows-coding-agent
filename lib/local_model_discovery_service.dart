import 'dart:io';

class LocalModelDiscoveryService {
  static const _maxDirectories = 5000;
  static const _maxDepth = 8;
  static const _maxResults = 100;
  final _issues = <String>[];

  List<String> get issues => List.unmodifiable(_issues);

  Future<List<String>> scan({Iterable<String> additionalRoots = const []}) async {
    _issues.clear();
    if (!Platform.isWindows) return const [];
    final roots = <String>{
      ..._huggingFaceCacheRoots(),
      ...additionalRoots.map((path) => path.trim()).where((path) => path.isNotEmpty),
    };
    final pending = <({Directory directory, int depth})>[];
    for (final path in roots) {
      final directory = Directory(path);
      try {
        if (await directory.exists()) {
          pending.add((directory: directory, depth: 0));
        }
      } on FileSystemException catch (error) {
        _issues.add('$path: could not inspect folder (${error.message}).');
      }
    }

    final found = <String>{};
    var inspectedDirectories = 0;
    while (pending.isNotEmpty &&
        inspectedDirectories < _maxDirectories &&
        found.length < _maxResults) {
      final current = pending.removeLast();
      inspectedDirectories++;
      try {
        if (await _isModelDirectory(current.directory)) {
          found.add(await current.directory.resolveSymbolicLinks());
          continue;
        }
        if (current.depth >= _maxDepth) continue;

        await for (final entity in current.directory.list(
          followLinks: false,
          recursive: false,
        )) {
          if (entity is Directory) {
            pending.add((directory: entity, depth: current.depth + 1));
          }
        }
      } on FileSystemException catch (error) {
        _issues.add(
          '${current.directory.path}: could not inspect folder (${error.message}).',
        );
      }
    }
    if (pending.isNotEmpty && inspectedDirectories >= _maxDirectories) {
      _issues.add('Stopped after checking $_maxDirectories directories.');
    } else if (pending.isNotEmpty && found.length >= _maxResults) {
      _issues.add('Stopped after finding $_maxResults model folders.');
    }
    return found.toList()..sort();
  }

  List<String> _huggingFaceCacheRoots() {
    final roots = <String>[];
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'];
    final hfHome = Platform.environment['HF_HOME'];
    if (hfHome != null && hfHome.trim().isNotEmpty) {
      roots.add('${hfHome.trim()}${Platform.pathSeparator}hub');
      roots.add(hfHome.trim());
    }
    if (home != null && home.trim().isNotEmpty) {
      roots.add(
        '${home.trim()}${Platform.pathSeparator}.cache'
        '${Platform.pathSeparator}huggingface'
        '${Platform.pathSeparator}hub',
      );
    }
    return roots;
  }

  Future<bool> _isModelDirectory(Directory directory) async {
    if (!await File(
      '${directory.path}${Platform.pathSeparator}config.json',
    ).exists()) {
      return false;
    }
    await for (final entity in directory.list(
      followLinks: false,
      recursive: false,
    )) {
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last.toLowerCase();
      if ((name.endsWith('.safetensors') || name.endsWith('.bin')) &&
          await File(entity.path).exists()) {
        return true;
      }
    }
    return false;
  }
}
