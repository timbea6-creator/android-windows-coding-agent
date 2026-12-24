import 'dart:io';

import 'package:android_windows_coding_agent/code_execution_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('interactive Python runtime is restricted to Windows', () async {
    if (Platform.isWindows) return;

    await expectLater(
      CodeExecutionService().startPythonProcess(
        workspace: Directory.current.path,
        relativePath: 'example.py',
      ),
      throwsUnsupportedError,
    );
  });

  test('only supported interpreted source files are runnable', () {
    expect(CodeExecutionService.supports('src/example.py'), isTrue);
    expect(CodeExecutionService.supports('src/example.js'), isTrue);
    expect(CodeExecutionService.supports('src/example.mjs'), isTrue);
    expect(CodeExecutionService.supports('src/example.dart'), isTrue);
    expect(CodeExecutionService.supports('src/Example.java'), isTrue);
    expect(CodeExecutionService.supports('src/example.ps1'), isFalse);
    expect(CodeExecutionService.supports('src/example.exe'), isFalse);
    expect(CodeExecutionService.supports('src/example.bat'), isFalse);
  });
}
