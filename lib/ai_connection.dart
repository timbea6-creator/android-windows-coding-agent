import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'agent_client.dart';

class AiConnectionProfile {
  const AiConnectionProfile({
    required this.slot,
    required this.name,
    required this.provider,
    required this.endpoint,
    required this.model,
    required this.apiKey,
    this.instructions = '',
  });

  final int slot;
  final String name;
  final ModelProvider provider;
  final String endpoint;
  final String model;
  final String apiKey;
  final String instructions;

  bool get isConfigured =>
      endpoint.trim().isNotEmpty &&
      model.trim().isNotEmpty &&
      (apiKey.trim().isNotEmpty || provider == ModelProvider.custom);

  Map<String, Object> toJson() => {
    'slot': slot,
    'name': name,
    'provider': provider.storageKey,
    'endpoint': endpoint,
    'model': model,
    'apiKey': apiKey,
    'instructions': instructions,
  };

  factory AiConnectionProfile.fromJson(Map<String, dynamic> json) {
    final slot = json['slot'];
    final name = json['name'];
    final endpoint = json['endpoint'];
    final model = json['model'];
    final apiKey = json['apiKey'];
    final instructions = json['instructions'] ?? '';
    if (slot is! int ||
        slot < 1 ||
        slot > AiConnectionStore.slotCount ||
        name is! String ||
        endpoint is! String ||
        model is! String ||
        apiKey is! String ||
        instructions is! String ||
        instructions.length > 4000) {
      throw const FormatException('An AI connection profile is invalid.');
    }
    return AiConnectionProfile(
      slot: slot,
      name: name,
      provider: ModelProvider.fromStorage(json['provider'] as String?),
      endpoint: endpoint,
      model: model,
      apiKey: apiKey,
      instructions: instructions,
    );
  }
}

class AiConnectionStore {
  AiConnectionStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const defenseAgentSlot = 11;
  static const slotCount = defenseAgentSlot;
  static const _profilesKey = 'ai_connection_profiles';
  static const _activeSlotKey = 'ai_active_slot';
  static const _agentSlotKey = 'ai_agent_slot';
  static const _collaborationKey = 'ai_collaboration_enabled';

  final FlutterSecureStorage _storage;
  List<AiConnectionProfile> _profiles = _emptyProfiles();
  int _activeSlot = 1;
  int _agentSlot = 2;
  bool _collaborationEnabled = false;

  List<AiConnectionProfile> get profiles => List.unmodifiable(_profiles);
  int get activeSlot => _activeSlot;
  int get agentSlot => _agentSlot;
  bool get collaborationEnabled => _collaborationEnabled;

  AiConnectionProfile get activeProfile =>
      _profiles.firstWhere((profile) => profile.slot == _activeSlot);

  AiConnectionProfile? get agentProfile {
    for (final profile in _profiles) {
      if (profile.slot == _agentSlot && profile.isConfigured) return profile;
    }
    return null;
  }

  Future<void> load({
    required AiConnectionProfile primary,
    AiConnectionProfile? agent,
    bool legacyCollaborationEnabled = false,
  }) async {
    final rawProfiles = await _storage.read(key: _profilesKey);
    if (rawProfiles == null || rawProfiles.isEmpty) {
      _profiles = _emptyProfiles();
      _profiles[0] = primary;
      if (agent != null) _profiles[1] = agent;
      await _saveProfiles();
    } else {
      final decoded = jsonDecode(rawProfiles);
      if (decoded is! List) {
        throw const FormatException('Saved AI connections are invalid.');
      }
      final loaded = <int, AiConnectionProfile>{};
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('A saved AI connection is invalid.');
        }
        final profile = AiConnectionProfile.fromJson(item);
        if (loaded.containsKey(profile.slot)) {
          throw const FormatException('Saved AI connection slots are duplicated.');
        }
        loaded[profile.slot] = profile;
      }
      _profiles = [
        for (var slot = 1; slot <= slotCount; slot++)
          loaded[slot] ?? _emptyProfile(slot),
      ];
    }

    _activeSlot = _parseSlot(await _storage.read(key: _activeSlotKey)) ?? 1;
    _agentSlot = _parseSlot(await _storage.read(key: _agentSlotKey)) ?? 2;
    final savedCollaboration = await _storage.read(key: _collaborationKey);
    _collaborationEnabled = savedCollaboration == null
        ? legacyCollaborationEnabled
        : savedCollaboration == 'true';
    if (savedCollaboration == null) {
      await _storage.write(
        key: _collaborationKey,
        value: _collaborationEnabled ? 'true' : 'false',
      );
    }
  }

  Future<void> saveProfiles(List<AiConnectionProfile> profiles) async {
    if (profiles.length != slotCount ||
        profiles.map((profile) => profile.slot).toSet().length != slotCount ||
        profiles.any((profile) => profile.slot < 1 || profile.slot > slotCount)) {
      throw const FormatException(
        'Exactly eleven unique connection slots are required.',
      );
    }
    for (final profile in profiles) {
      if (profile.name.trim().isEmpty) {
        throw const FormatException('Every connection slot needs a name.');
      }
      if (profile.instructions.length > 4000) {
        throw const FormatException(
          'Agent role instructions are limited to 4,000 characters.',
        );
      }
      final hasAnySetting = profile.endpoint.isNotEmpty ||
          profile.model.isNotEmpty ||
          profile.apiKey.isNotEmpty;
      if (hasAnySetting && !profile.isConfigured) {
        throw FormatException(
          'Complete the endpoint, model, and required API key for slot ${profile.slot}.',
        );
      }
    }
    final normalizedProfiles = profiles.toList()
      ..sort((left, right) => left.slot.compareTo(right.slot));
    if (!normalizedProfiles[_activeSlot - 1].isConfigured) {
      throw const FormatException(
        'The active connection must have a valid endpoint and model.',
      );
    }
    if (_collaborationEnabled &&
        !normalizedProfiles[_agentSlot - 1].isConfigured) {
      throw const FormatException(
        'The collaborating agent slot must have a valid endpoint and model.',
      );
    }
    await _writeProfiles(normalizedProfiles);
    _profiles = normalizedProfiles;
  }

  Future<void> selectActiveSlot(int slot) async {
    final profile = _profileFor(slot);
    if (!profile.isConfigured) {
      throw StateError('Configure connection slot $slot before activating it.');
    }
    if (_collaborationEnabled && slot == _agentSlot) {
      throw const FormatException(
        'The primary and collaborating agent must use different connection slots.',
      );
    }
    await _storage.write(key: _activeSlotKey, value: '$slot');
    _activeSlot = slot;
  }

  Future<void> setAgent({
    required bool enabled,
    required int slot,
  }) async {
    if (slot < 1 || slot > slotCount) {
      throw const FormatException('Choose a valid collaborating agent slot.');
    }
    if (enabled && slot == _activeSlot) {
      throw const FormatException(
        'Choose a different connection for the collaborating agent.',
      );
    }
    if (enabled && !_profileFor(slot).isConfigured) {
      throw StateError('Configure connection slot $slot before using it as an agent.');
    }
    await Future.wait([
      _storage.write(key: _agentSlotKey, value: '$slot'),
      _storage.write(
        key: _collaborationKey,
        value: enabled ? 'true' : 'false',
      ),
    ]);
    _agentSlot = slot;
    _collaborationEnabled = enabled;
  }

  Future<void> _saveProfiles() => _writeProfiles(_profiles);

  Future<void> _writeProfiles(List<AiConnectionProfile> profiles) =>
      _storage.write(
    key: _profilesKey,
    value: jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
  );

  AiConnectionProfile _profileFor(int slot) =>
      _profiles.firstWhere((profile) => profile.slot == slot);

  static int? _parseSlot(String? value) {
    final slot = int.tryParse(value ?? '');
    return slot != null && slot >= 1 && slot <= slotCount ? slot : null;
  }

  static List<AiConnectionProfile> _emptyProfiles() => [
    for (var slot = 1; slot <= slotCount; slot++) _emptyProfile(slot),
  ];

  static AiConnectionProfile _emptyProfile(int slot) => AiConnectionProfile(
    slot: slot,
    name: slot == defenseAgentSlot
        ? 'Device defense agent'
        : 'Connection $slot',
    provider: ModelProvider.custom,
    endpoint: '',
    model: '',
    apiKey: '',
    instructions: slot == defenseAgentSlot
        ? 'Review security reports provided by the user and recommend defensive, '
              'non-destructive next steps. Do not claim to scan devices, access '
              'files, run commands, or verify findings.'
        : '',
  );
}
