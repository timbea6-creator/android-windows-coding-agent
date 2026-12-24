import 'package:android_windows_coding_agent/agent_client.dart';
import 'package:android_windows_coding_agent/ai_connection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('connection store reserves an additional defense-agent slot', () {
    expect(AiConnectionStore.slotCount, 11);
    expect(AiConnectionStore.defenseAgentSlot, 11);
  });

  test('connection profile round-trips endpoint, provider, and key data', () {
    const profile = AiConnectionProfile(
      slot: 4,
      name: 'Local inference',
      provider: ModelProvider.custom,
      endpoint: 'http://127.0.0.1:8080/v1',
      model: 'local-coder',
      apiKey: 'local-token',
      instructions: 'Review code for correctness.',
    );

    final restored = AiConnectionProfile.fromJson(profile.toJson());

    expect(restored.slot, 4);
    expect(restored.name, 'Local inference');
    expect(restored.provider, ModelProvider.custom);
    expect(restored.endpoint, profile.endpoint);
    expect(restored.model, profile.model);
    expect(restored.apiKey, profile.apiKey);
    expect(restored.instructions, profile.instructions);
    expect(restored.isConfigured, isTrue);
  });

  test('connection profiles created before agent instructions still load', () {
    final restored = AiConnectionProfile.fromJson({
      'slot': 1,
      'name': 'Old connection',
      'provider': 'custom',
      'endpoint': 'http://127.0.0.1:8080/v1',
      'model': 'local-coder',
      'apiKey': '',
    });

    expect(restored.instructions, isEmpty);
  });

  test('hosted slots require a key while custom inference may omit it', () {
    const hosted = AiConnectionProfile(
      slot: 1,
      name: 'Hosted',
      provider: ModelProvider.anthropic,
      endpoint: 'https://api.anthropic.com/v1',
      model: 'claude-model',
      apiKey: '',
    );
    const local = AiConnectionProfile(
      slot: 2,
      name: 'Local',
      provider: ModelProvider.custom,
      endpoint: 'http://127.0.0.1:8080/v1',
      model: 'local-model',
      apiKey: '',
    );

    expect(hosted.isConfigured, isFalse);
    expect(local.isConfigured, isTrue);
  });

  test('connection profile rejects a slot outside the eleven available slots', () {
    expect(
      () => AiConnectionProfile.fromJson({
        'slot': 12,
        'name': 'Out of range',
        'provider': 'custom',
        'endpoint': 'http://127.0.0.1/v1',
        'model': 'local',
        'apiKey': '',
      }),
      throwsFormatException,
    );
  });
}
