import 'package:askaide/v3/agent/credential_text_stream.dart';
import 'package:askaide/v3/agent/reply_text_filter.dart';
import 'package:flutter_agent_harness/credential_redaction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ordinary prose can arrive before a protected line or the terminal', () {
    final stream = CredentialTextStream();
    expect(
      stream.add('The reply can stream now. '),
      'The reply can stream now. ',
    );
    expect(
      stream.add('The basic workflow is ready.\n'),
      'The basic workflow is ready.\n',
    );
    expect(stream.add('Authoriz'), '');
    expect(stream.add('ation \t: Bearer synthetic-fragment'), '');
    expect(
      stream.add('-only\r\nMore safe prose.'),
      'Authorization \t: Bearer [redacted]\r\nMore safe prose.',
    );
    expect(stream.flush(), '');
  });

  test('every fragment boundary matches the whole-text credential filter', () {
    const inputs = [
      'See Authorization: Bearer synthetic-token\nnext',
      '  Proxy-Authorization\t: Basic synthetic-token',
      'X-Auth-Token: synthetic-token with spaces',
      'Cookies are normal.\rCookie: id=synthetic-token',
      'Public prose.\u2028X-Api-Key: synthetic-token',
      'Public prose.\u2029  Cookie: id=synthetic-token',
      'https://example.invalid/?api_key=synthetic-token&public=1',
      'https://sample:synthetic-token@example.invalid/path',
      'https://example.invalid/?public=1&access_token=synthetic-token#anchor',
      'Basic synthetic-token\nThis basic workflow stays readable.',
      'This authorization: explanation stays readable. https://example.invalid/',
    ];
    for (final input in inputs) {
      final expected = redactCredentialText(input.replaceAll('\r', '\n'));
      for (var i = 0; i <= input.length; i++) {
        final stream = CredentialTextStream();
        final actual =
            stream.add(input.substring(0, i)) +
            stream.add(input.substring(i)) +
            stream.flush();
        expect(actual.replaceAll('\r', '\n'), expected, reason: 'boundary $i');
      }
      final stream = CredentialTextStream();
      final actual = input.split('').map(stream.add).join() + stream.flush();
      expect(
        actual.replaceAll('\r', '\n'),
        expected,
        reason: 'single-character fragments',
      );
    }
  });

  test(
    'mixed credential escapes are masked without decoding adjacent JSON',
    () {
      const known = r'pelican\/"key';
      const mixed = r'pel\u0069can\\\/\u0022k\u0065y';
      const before = r'{"body":"untouched\u0020value","credential":"';
      const after = r'","other":"\u0041"}';
      final matcher = ReplyTextFilter([known, 'pelican']);
      final input = '$before$mixed$after';
    const expected = '$before[redacted]$after';
      expect(filterReplyText(input, [known, 'pelican']), expected);
      for (var i = 0; i <= input.length; i++) {
        final stream = matcher.stream();
        expect(
          stream.add(input.substring(0, i)) +
              stream.add(input.substring(i), flush: true),
          expected,
          reason: 'boundary $i',
        );
      }
      final stream = matcher.stream();
      expect(stream.add(before), before);
      expect(stream.add(mixed.substring(0, mixed.length - 1)), '');
      expect(
        stream.add(mixed[mixed.length - 1] + after, flush: true),
        '[redacted]$after',
      );
    },
  );
}
