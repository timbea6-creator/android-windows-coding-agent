import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class LocalModelRuntime {
  Process? _process;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  String? _endpoint;
  String? _token;

  bool get isRunning => _process != null && _endpoint != null;
  String? get endpoint => _endpoint;
  String? get token => _token;

  Future<void> start({
    required String pythonExecutable,
    required String modelPath,
    String? adapterPath,
    bool trustRemoteCode = false,
    required void Function(String) onLog,
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('Local model inference is available on Windows only.');
    }
    if (pythonExecutable.trim().isEmpty || modelPath.trim().isEmpty) {
      throw const FormatException(
        'Select the Python executable and a trained model folder.',
      );
    }
    if (adapterPath != null && adapterPath.trim().isEmpty) {
      adapterPath = null;
    }
    await stop();

    final supportDirectory = await getApplicationSupportDirectory();
    final scriptFile = File(
      '${supportDirectory.path}${Platform.pathSeparator}local_model_server.py',
    );
    await scriptFile.parent.create(recursive: true);
    await scriptFile.writeAsString(
      await rootBundle.loadString('scripts/local_model_server.py'),
      flush: true,
    );
    final port = await _reserveLoopbackPort();
    final token = base64UrlEncode(
      List<int>.generate(32, (_) => Random.secure().nextInt(256)),
    );
    final arguments = [
      '-u',
      scriptFile.path,
      '--model',
      modelPath.trim(),
      '--port',
      '$port',
      if (adapterPath != null) ...['--adapter', adapterPath.trim()],
      if (trustRemoteCode) '--trust-remote-code',
    ];
    final process = await Process.start(
      pythonExecutable.trim(),
      arguments,
      environment: {'LOCAL_AGENT_TOKEN': token},
      includeParentEnvironment: true,
      runInShell: false,
    );
    _process = process;

    final ready = Completer<void>();
    _stdoutSubscription = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          onLog(line);
          if (ready.isCompleted) return;
          try {
            final event = jsonDecode(line);
            if (event is Map && event['ready'] == true) {
              _endpoint = 'http://127.0.0.1:$port/v1';
              _token = token;
              ready.complete();
            }
          } on FormatException {
            return;
          }
        });
    _stderrSubscription = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(onLog);
    process.exitCode.then((code) {
      if (identical(_process, process)) {
        _process = null;
        _endpoint = null;
        _token = null;
        onLog('Local model process exited with code $code.');
      }
      if (!ready.isCompleted) {
        ready.completeError(
          ProcessException(
            pythonExecutable,
            const [],
            'Local model server exited before it became ready (code $code).',
          ),
        );
      }
    });

    try {
      await ready.future.timeout(const Duration(minutes: 10));
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  Future<void> stop() async {
    final process = _process;
    _process = null;
    _endpoint = null;
    _token = null;
    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;
    if (process != null) {
      process.kill();
      await process.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () => -1,
      );
    }
  }

  static Future<int> _reserveLoopbackPort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }
}
