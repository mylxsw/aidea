import 'dart:convert';

import 'package:flutter_agent_harness/credential_redaction.dart';

final replyLineBreak = RegExp(r'[\r\n\u2028\u2029]');

Set<String> replyCredentialForms(Iterable<String> values) => {
  for (final value in values.where((value) => value.isNotEmpty)) ...[
    value,
    _jsonBody(value),
  ],
};

String _jsonBody(String value) {
  final encoded = jsonEncode(value);
  return encoded.substring(1, encoded.length - 1);
}

String filterReplySyntax(String text) {
  // Use exactly the same line starts in complete and streamed prose.
  final safe = StringBuffer();
  var start = 0;
  for (final boundary in replyLineBreak.allMatches(text)) {
    safe
      ..write(redactCredentialText(text.substring(start, boundary.start)))
      ..write(boundary[0]!);
    start = boundary.end;
  }
  safe.write(redactCredentialText(text.substring(start)));
  return safe.toString();
}

String filterReplyText(String text, Iterable<String> credentials) =>
    ReplyTextFilter(credentials).prose(text);

/// Matches only the given values. Keep the original spelling of other text,
/// including JSON or Markdown escapes the model meant to show.
class ReplyTextFilter {
  ReplyTextFilter(Iterable<String> credentials) : _withheld = false {
    for (final value in credentials.toSet().where((s) => s.isNotEmpty)) {
      final spelling = value.codeUnits.map(_CredentialUnit.new).toList();
      for (final first in {value.codeUnitAt(0), 0x5c}) {
        (_byFirst[first] ??= []).add(spelling);
      }
    }
  }

  ReplyTextFilter.withheld() : _withheld = true;

  final bool _withheld;
  bool get isWithheld => _withheld;
  final _byFirst = <int, List<List<_CredentialUnit>>>{};

  String known(String text) => stream().add(text, flush: true);
  String prose(String text) => _withheld && text.isNotEmpty
      ? '回复已隐藏，无法确认已保存的凭据。'
      : known(filterReplySyntax(text));
  ReplyCredentialStream stream() => ReplyCredentialStream._(_byFirst);
}

class _CredentialUnit {
  _CredentialUnit(int unit)
    : unicode = r'\u' + unit.toRadixString(16).padLeft(4, '0'),
      literal = {
        String.fromCharCode(unit),
        _jsonBody(String.fromCharCode(unit)),
        if (unit == 0x2f) r'\/',
      };

  final String unicode;
  final Set<String> literal;

  bool matches(String text, int offset, String spelling) {
    final end = offset + spelling.length;
    return end <= text.length && text.startsWith(spelling, offset);
  }

  bool unicodePrefix(String text, int offset, int length) {
    final fragment = text.substring(offset, offset + length);
    // JSON permits either case for hex digits, and a lowercase u.
    if (length < 2) return unicode.startsWith(fragment);
    return fragment.startsWith(r'\u') &&
        unicode.startsWith(fragment.toLowerCase());
  }
}

class ReplyCredentialStream {
  ReplyCredentialStream._(this._byFirst);

  final Map<int, List<List<_CredentialUnit>>> _byFirst;
  String _pending = '';

  String add(String chunk, {bool flush = false}) {
    final text = _pending + chunk;
    _pending = '';
    final safe = StringBuffer();
    var copied = 0;
    var i = 0;
    while (i < text.length) {
      final candidates = _byFirst[text.codeUnitAt(i)];
      if (candidates == null) {
        i++;
        continue;
      }
      var end = i;
      var partial = false;
      for (final credential in candidates) {
        var positions = {i};
        for (final unit in credential) {
          final next = <int>{};
          for (final offset in positions) {
            final remaining = text.length - offset;
            for (final spelling in unit.literal) {
              if (unit.matches(text, offset, spelling)) {
                next.add(offset + spelling.length);
              } else if (remaining < spelling.length &&
                  spelling.startsWith(text.substring(offset))) {
                partial = true;
              }
            }
            final length = remaining.clamp(0, unit.unicode.length);
            if (unit.unicodePrefix(text, offset, length)) {
              if (length == unit.unicode.length) {
                next.add(offset + length);
              } else {
                partial = true;
              }
            }
          }
          positions = next;
          if (positions.isEmpty) break;
        }
        for (final position in positions) {
          if (position > end) end = position;
        }
      }
      if (partial && !flush) {
        _pending = text.substring(i);
        break;
      }
      if (end == i) {
        i++;
        continue;
      }
      safe
        ..write(text.substring(copied, i))
        ..write(redactedCredential);
      i = copied = end;
    }
    safe.write(text.substring(copied, i));
    return safe.toString();
  }
}
