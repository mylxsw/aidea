import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_agent_harness/harness.dart' show newId;

import '../models/config.dart';
import 'services.dart';

// Opt in with --dart-define=AIDEA_MOBILE_SAMPLE=true on a disposable simulator.
// Keep the sample out of normal provider settings and account sessions.
const mobileSample = kDebugMode && bool.fromEnvironment('AIDEA_MOBILE_SAMPLE');

// Only exact user commands can propose a write. Neither the path nor the
// payload is taken from the prompt. The Agent owns approval and file access.
const _artifacts = {
  '/sample-code': (
    'sample.py',
    '''def totals(rows):
    result = {}
    for name, amount in rows:
        result[name] = result.get(name, 0) + amount
    return result

sales = [("春季", 18), ("夏季", 24), ("春季", 6)]
print(totals(sales))''',
  ),
  '/sample-table': (
    'sample.md',
    '''| 季度 | 销量 | 收入 |
| --- | ---: | ---: |
| 一季度 | 18 | 360 |
| 二季度 | 24 | 336 |
| 三季度 | 21 | 420 |''',
  ),
};

Future<HttpServer> startSample(V3AppServices app) async {
  if (!kDebugMode || !app.capabilities.mobile) {
    throw StateError('仅限移动端调试样例');
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  try {
    final provider = ModelProviderConfig(
      'sample',
      'http://127.0.0.1:${server.port}',
    );
    const models = [
      ModelDescriptor(
        'sample',
        'sample-chat',
        name: '本地样例',
        supportReasoning: true,
      ),
      ModelDescriptor('sample', 'sample-fast', name: '快速样例'),
    ];
    for (final old in app.settings.providers) {
      if (old.id == provider.id) await app.models.forget(old);
    }
    await app.models.credentials(provider, key: '');
    await app.settings.save(
      providers: [provider],
      customModels: models,
      model: app.settings.model ?? models.first,
    );
    var failNext = true;
    server.listen((request) async {
      final response = request.response;
      try {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        final last = body['messages'].last;
        final message = last['content'].toString();
        final artifact = last['role'] == 'user' ? _artifacts[message] : null;
        if (message.contains('失败') || message.toLowerCase() == 'fail') {
          failNext = !failNext;
          if (!failNext) {
            response.statusCode = 400;
            return;
          }
        }
        response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        response.bufferOutput = false;
        Future<void> frame(Map<String, dynamic> delta, [String? finish]) async {
          final choice = {'index': 0, 'delta': delta, 'finish_reason': finish};
          response.write(
            'data: ${jsonEncode({
              'choices': [choice],
            })}\n\n',
          );
          await response.flush();
        }

        if (artifact != null) {
          final (path, content) = artifact;
          await frame({
            'role': 'assistant',
            'tool_calls': [
              {
                'index': 0,
                'id': newId(),
                'type': 'function',
                'function': {
                  'name': 'write_file',
                  'arguments': jsonEncode({'path': path, 'content': content}),
                },
              },
            ],
          });
          await frame({}, 'tool_calls');
        } else {
          for (final part in ['这是本地样例。', '正在逐段返回内容，', '可以随时停止。', '本次对话已完成。']) {
            await frame({'content': part});
            await Future<void>.delayed(
              Duration(milliseconds: body['model'] == 'sample-fast' ? 80 : 950),
            );
          }
          await frame({}, 'stop');
        }
        response.write('data: [DONE]\n\n');
      } on IOException {
        // The user stopped this stream.
      } catch (_) {
        if (!response.headers.chunkedTransferEncoding) {
          response.statusCode = 400;
        }
      } finally {
        await response.close().catchError((_) => response);
      }
    });
    return server;
  } catch (_) {
    await server.close(force: true);
    rethrow;
  }
}
