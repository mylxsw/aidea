import 'reply_text_filter.dart';

/// Streams prose up to a possible credential. Once its introducer is seen,
/// hold the rest of that line so the Harness filter sees the complete value.
class CredentialTextStream {
  static const _headers = [
    'proxy-authorization',
    'authorization',
    'x-api-key',
    'x-auth-token',
    'set-cookie',
    'cookie',
  ];
  static const _queryNames = [
    'access_token',
    'api_key',
    'password',
    'secret',
    'signature',
  ];
  static final _headerPattern = '(?:${_headers.join('|')})';
  static final _query = '(?:${_queryNames.join('|')})';
  static final _introducer = RegExp(
    '\\b(?:proxy-)?authorization[ \\t]*:|'
    '^[ \\t]*(?:$_headerPattern[ \\t]*:|(?:bearer|basic)[ \\t]+)|'
    '://|[?&]$_query=',
    caseSensitive: false,
  );
  static final _beforeHeaderColon = RegExp(
    '\\b$_headerPattern[ \\t]*'
    r'$',
    caseSensitive: false,
  );
  static final _starts = [
    ..._headers,
    'bearer',
    'basic',
    '://',
    for (final prefix in ['?', '&'])
      for (final name in _queryNames) '$prefix$name=',
  ];
  static final _nonIndent = RegExp(r'[^ \t]');
  static final _wordEnd = RegExp(r'\w$');

  String _pending = '';
  StringBuffer? _protectedLine;
  // Preserve the start-of-line and word-boundary context after emitting prose.
  String _left = '';

  String add(String chunk) {
    final result = StringBuffer();
    var start = 0;
    for (
      var newline = chunk.indexOf(replyLineBreak);
      newline >= 0;
      newline = chunk.indexOf(replyLineBreak, start)
    ) {
      result
        ..write(_addPart(chunk.substring(start, newline)))
        ..write(flush())
        ..write(chunk[newline]);
      start = newline + 1;
    }
    result.write(_addPart(chunk.substring(start)));
    return result.toString();
  }

  String _addPart(String part) {
    if (_protectedLine case final line?) {
      line.write(part);
      return '';
    }
    final text = _pending + part;
    final context = _left + text;
    if (_introducer.firstMatch(context) case final start?) {
      final offset = (start.start - _left.length).clamp(0, text.length);
      _pending = '';
      _protectedLine = StringBuffer(text.substring(offset));
      return _publish(text.substring(0, offset));
    }
    final header = _beforeHeaderColon.firstMatch(context);
    var safeEnd = header == null ? text.length : header.start - _left.length;
    final lower = text.toLowerCase();
    for (final prefix in _starts) {
      final limit = prefix.length < lower.length ? prefix.length : lower.length;
      for (var n = limit; n > 0; n--) {
        final index = lower.length - n;
        if (index < safeEnd && lower.endsWith(prefix.substring(0, n))) {
          safeEnd = index;
          break;
        }
      }
    }
    _pending = text.substring(safeEnd);
    return _publish(text.substring(0, safeEnd));
  }

  String _publish(String text) {
    if (text.isNotEmpty) {
      final atIndent = _left.trim().isEmpty && !_nonIndent.hasMatch(text);
      _left = atIndent ? ' ' : (_wordEnd.hasMatch(text) ? '_' : '!');
    }
    return text;
  }

  String flush() {
    final text = _protectedLine?.toString() ?? _pending;
    final safe = filterReplySyntax(_left + text).substring(_left.length);
    _protectedLine = null;
    _pending = '';
    _left = '';
    return safe;
  }
}
