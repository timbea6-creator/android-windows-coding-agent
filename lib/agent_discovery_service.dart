import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'agent_client.dart';

class DiscoveredAgent {
  const DiscoveredAgent({
    required this.name,
    required this.installed,
    required this.running,
    this.endpoint,
    this.models = const [],
    this.note,
  });

  final String name;
  final bool installed;
  final bool running;
  final String? endpoint;
  final List<String> models;
  final String? note;

  bool get apiAvailable => endpoint != null && models.isNotEmpty;
}

class AgentDiscoveryService {
  AgentDiscoveryService({AgentClient? client}) : _client = client ?? AgentClient();

  static const _platformChannel = MethodChannel(
    'local_coding_agent/runtime_handoff',
  );
  static const _knownApps = [
    _KnownApp(
      name: 'ChatGPT',
      aliases: ['chatgpt', 'openai'],
      androidPackage: 'com.openai.chatgpt',
    ),
    _KnownApp(
      name: 'Claude',
      aliases: ['claude', 'anthropic'],
      androidPackage: 'com.anthropic.claude',
    ),
    _KnownApp(
      name: 'Gemini',
      aliases: ['gemini', 'bard'],
      androidPackage: 'com.google.android.apps.bard',
    ),
    _KnownApp(
      name: 'Microsoft Copilot',
      aliases: ['copilot'],
      androidPackage: 'com.microsoft.copilot',
    ),
    _KnownApp(
      name: 'Perplexity',
      aliases: ['perplexity'],
      androidPackage: 'ai.perplexity.app.android',
    ),
    _KnownApp(
      name: 'Poe',
      aliases: ['poe'],
      androidPackage: 'ai.poe.android',
    ),
    _KnownApp(name: 'Ollama', aliases: ['ollama']),
    _KnownApp(name: 'LM Studio', aliases: ['lm studio', 'lmstudio']),
    _KnownApp(name: 'Jan', aliases: ['jan']),
    _KnownApp(name: 'GPT4All', aliases: ['gpt4all']),
    _KnownApp(name: 'AnythingLLM', aliases: ['anythingllm']),
  ];
  static const _localEndpoints = [
    _LocalEndpoint('Ollama', 'http://127.0.0.1:11434/v1'),
    _LocalEndpoint('LM Studio', 'http://127.0.0.1:1234/v1'),
    _LocalEndpoint('Jan', 'http://127.0.0.1:1337/v1'),
    _LocalEndpoint('GPT4All', 'http://127.0.0.1:4891/v1'),
    _LocalEndpoint('llama.cpp / LocalAI', 'http://127.0.0.1:8080/v1'),
  ];

  final AgentClient _client;

  Future<List<DiscoveredAgent>> scan() async {
    final agents = Platform.isWindows
        ? await _scanWindowsApps()
        : Platform.isAndroid
        ? await _scanAndroidApps()
        : throw UnsupportedError('Agent discovery supports Windows and Android.');
    final localEndpoints = await Future.wait(
      _localEndpoints.map(_probeLocalEndpoint),
    );
    for (final endpoint in localEndpoints.where((agent) => agent.apiAvailable)) {
      final existingIndex = agents.indexWhere(
        (agent) => agent.name.toLowerCase() == endpoint.name.toLowerCase(),
      );
      if (existingIndex < 0) {
        agents.add(endpoint);
      } else {
        final existing = agents[existingIndex];
        agents[existingIndex] = DiscoveredAgent(
          name: existing.name,
          installed: existing.installed,
          running: true,
          endpoint: endpoint.endpoint,
          models: endpoint.models,
          note: endpoint.note,
        );
      }
    }
    return agents;
  }

  Future<List<DiscoveredAgent>> _scanAndroidApps() async {
    final result = await _platformChannel.invokeListMethod<Object?>(
      'scanInstalledAgents',
    );
    final installedPackages = <String, String>{};
    for (final item in result ?? const []) {
      if (item is Map<Object?, Object?> &&
          item['package'] is String &&
          item['label'] is String) {
        installedPackages[item['package'] as String] = item['label'] as String;
      }
    }
    return [
      for (final app in _knownApps)
        if (app.androidPackage case final package?
            when installedPackages.containsKey(package))
          DiscoveredAgent(
            name: installedPackages[package]!,
            installed: true,
            running: false,
            note: 'Installed app found; direct API access is not exposed by the app scan.',
          ),
    ];
  }

  Future<List<DiscoveredAgent>> _scanWindowsApps() async {
    final result = await Process.run(
      'tasklist.exe',
      const ['/FO', 'CSV', '/NH'],
      runInShell: false,
    );
    if (result.exitCode != 0) {
      throw ProcessException(
        'tasklist.exe',
        const ['/FO', 'CSV', '/NH'],
        result.stderr.toString(),
        result.exitCode,
      );
    }
    final processNames = <String>{};
    for (final line in result.stdout.toString().split(RegExp(r'\r?\n'))) {
      final match = RegExp(r'^"([^"]+)"').firstMatch(line.trim());
      if (match != null) processNames.add(match.group(1)!.toLowerCase());
    }

    final shortcutNames = await _startMenuShortcuts();
    return [
      for (final app in _knownApps)
        if (app.aliases.any(
          (alias) =>
              processNames.contains('$alias.exe') ||
              processNames.contains('$alias.exe'.replaceAll(' ', '')),
        ) ||
            shortcutNames.any(
              (shortcut) => app.aliases.any(shortcut.contains),
            ))
          DiscoveredAgent(
            name: app.name,
            installed: shortcutNames.any(
              (shortcut) => app.aliases.any(shortcut.contains),
            ),
            running: app.aliases.any(
              (alias) =>
                  processNames.contains('$alias.exe') ||
                  processNames.contains('$alias.exe'.replaceAll(' ', '')),
            ),
            note: 'Detected by matching known app names in the process list or Start menu.',
          ),
    ];
  }

  Future<Set<String>> _startMenuShortcuts() async {
    final roots = <String?>[
      Platform.environment['ProgramData'] == null
          ? null
          : '${Platform.environment['ProgramData']}'
                r'\Microsoft\Windows\Start Menu\Programs',
      Platform.environment['APPDATA'] == null
          ? null
          : '${Platform.environment['APPDATA']}'
                r'\Microsoft\Windows\Start Menu\Programs',
    ];
    final matches = <String>{};
    for (final path in roots.whereType<String>()) {
      final directory = Directory(path);
      if (!await directory.exists()) continue;
      var inspected = 0;
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (++inspected > 4000) break;
        if (entity is File && entity.path.toLowerCase().endsWith('.lnk')) {
          matches.add(entity.uri.pathSegments.last.toLowerCase());
        }
      }
    }
    return matches;
  }

  Future<DiscoveredAgent> _probeLocalEndpoint(_LocalEndpoint endpoint) async {
    try {
      final models = await _client
          .loadModels(
            endpoint: endpoint.url,
            apiKey: '',
            provider: ModelProvider.custom,
            timeout: const Duration(seconds: 2),
          )
          .timeout(const Duration(seconds: 3));
      return DiscoveredAgent(
        name: endpoint.name,
        installed: false,
        running: true,
        endpoint: endpoint.url,
        models: models,
        note: 'OpenAI-compatible model API responding on this device.',
      );
    } on SocketException {
      return DiscoveredAgent(
        name: endpoint.name,
        installed: false,
        running: false,
      );
    } on HttpException {
      return DiscoveredAgent(
        name: endpoint.name,
        installed: false,
        running: false,
        endpoint: endpoint.url,
        note: 'A service answered, but did not accept the model-list request.',
      );
    } on FormatException {
      return DiscoveredAgent(
        name: endpoint.name,
        installed: false,
        running: false,
        endpoint: endpoint.url,
        note: 'A service answered, but its model list was not compatible.',
      );
    } on TimeoutException {
      return DiscoveredAgent(
        name: endpoint.name,
        installed: false,
        running: false,
        note: 'No compatible response was received on the known local endpoint.',
      );
    }
  }
}

class _KnownApp {
  const _KnownApp({
    required this.name,
    required this.aliases,
    this.androidPackage,
  });

  final String name;
  final List<String> aliases;
  final String? androidPackage;
}

class _LocalEndpoint {
  const _LocalEndpoint(this.name, this.url);

  final String name;
  final String url;
}
