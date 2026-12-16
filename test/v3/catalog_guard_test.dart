import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/models/router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';

void main() {
  test('pre-filter settings cannot route an embedding after restart', () async {
    final f = Fixture();
    await f.start(login: false);
    const bad = ModelDescriptor('custom', 'text-embedding-3-small');
    const alias = ModelDescriptor('custom', 'internal-embedding-chat');
    await f.app.settings.save(
      providers: [ModelProviderConfig('custom', f.url)],
      customModels: [bad, alias],
      model: bad,
    );
    await f.app.dispose();
    await f.boot();
    expect(f.app.settings.model, isNull);
    expect(f.app.settings.customModels.single.id, alias.id);
    expect(
      () => f.app.models.requireAvailable(bad),
      throwsA(isA<ModelUnavailable>()),
    );
    expect(f.app.models.requireAvailable(alias)?.id, 'custom');
  });
  test('canonical non-chat IDs and conflicting declarations stay excluded', () {
    final directory = chatDirectory([
      {'id': 'openai/text-embedding-3-large', 'is_chat': true},
      {'id': 'voice', 'is_chat': false},
      {'id': 'voice', 'is_chat': true},
      {'id': 'whisper-1'},
      {'id': 'private'},
    ], gemini: false);
    expect(directory.ids, ['private']);
    expect(directory.confirmed, isEmpty);
  });
}
