import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'agent_client.dart';

class CodeExecutionResult {
  const CodeExecutionResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.timedOut,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
}

class CodeExecutionService {
  static const maxOutputBytes = 512 * 1024;
  static const timeout = Duration(minutes: 2);

  static bool supports(String path) => _argumentsFor(path) != null;

  Future<CodeExecutionResult> run({
    required String workspace,
    required String relativePath,
  }) async {
    final resolved = await _resolveSource(workspace, relativePath);
    final command = _argumentsFor(relativePath);
    if (command == null) {
      throw FormatException(
        'Unsupported runtime for "$relativePath". Supported types: .py, .js, '
        '.mjs, .dart, and Java source files.',
      );
    }
    final process = await Process.start(
      command.executable,
      [...command.arguments, resolved.target],
      workingDirectory: resolved.root,
      runInShell: false,
    );
    final stdout = _readOutput(process.stdout);
    final stderr = _readOutput(process.stderr);
    var timedOut = false;
    final exitCode = await process.exitCode.timeout(
      timeout,
      onTimeout: () async {
        timedOut = true;
        process.kill();
        return process.exitCode;
      },
    );
    final output = await Future.wait([stdout, stderr]);
    return CodeExecutionResult(
      exitCode: exitCode,
      stdout: output[0],
      stderr: output[1],
      timedOut: timedOut,
    );
  }

  Future<Process> startPythonProcess({
    required String workspace,
    required String relativePath,
    bool debug = false,
  }) async {
    final resolved = await _resolveSource(workspace, relativePath);
    if (_extension(relativePath) != '.py') {
      throw const FormatException('Choose a Python (.py) file to run or debug.');
    }
    return Process.start(
      'python',
      debug
          ? ['-m', 'pdb', resolved.target]
          : [resolved.target],
      workingDirectory: resolved.root,
      runInShell: false,
    );
  }

  Future<({String root, String target})> _resolveSource(
    String workspace,
    String relativePath,
  ) async {
    if (!Platform.isWindows) {
      throw UnsupportedError(
        'Direct code execution and debugging are available on Windows only.',
      );
    }
    if (!AgentClient.isSafeRelativePath(relativePath)) {
      throw const FormatException('Choose a file inside the selected workspace.');
    }
    final root = await Directory(workspace).resolveSymbolicLinks();
    final segments = relativePath.replaceAll('\\', '/').split('/');
    final candidate = [root, ...segments].join(Platform.pathSeparator);
    final type = await FileSystemEntity.type(candidate, followLinks: false);
    if (type != FileSystemEntityType.file) {
      throw FileSystemException(
        'The selected source file does not exist.',
        candidate,
      );
    }
    final target = File(candidate);
    final resolvedTarget = await target.resolveSymbolicLinks();
    final rootPrefix = root.endsWith(Platform.pathSeparator)
        ? root
        : '$root${Platform.pathSeparator}';
    if (!resolvedTarget.toLowerCase().startsWith(rootPrefix.toLowerCase())) {
      throw FileSystemException(
        'The selected source file escapes the workspace.',
        relativePath,
      );
    }
    if (await target.length() > 1024 * 1024) {
      throw const FormatException('Runnable source files are limited to 1 MiB.');
    }
    return (root: root, target: resolvedTarget);
  }

  static String _extension(String path) {
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot).toLowerCase();
  }

  static ({String executable, List<String> arguments})? _argumentsFor(
    String path,
  ) {
    return switch (_extension(path)) {
      '.py' => (executable: 'python', arguments: const []),
      '.js' || '.mjs' => (executable: 'node', arguments: const []),
      '.dart' => (executable: 'dart', arguments: const ['run']),
      '.java' => (executable: 'java', arguments: const []),
      _ => null,
    };
  }

  static Future<String> _readOutput(Stream<List<int>> stream) async {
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
}
