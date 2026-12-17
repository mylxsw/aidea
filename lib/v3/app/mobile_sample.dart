import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/config.dart';
import 'services.dart';

// Opt in with --dart-define=AIDEA_MOBILE_SAMPLE=true on a disposable simulator.
// Keep the sample out of normal provider settings and account sessions.
const mobileSample = kDebugMode && bool.fromEnvironment('AIDEA_MOBILE_SAMPLE');

Future<HttpServer> startSample(V3AppServices app) async {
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
        final message = body['messages'].last['content'].toString();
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
        for (final part in [
          '这是本地样例。',
          '正在逐段返回内容，',
          '可以随时停止。',
          '本次对话已完成。',
          '',
        ]) {
          final choice = {
            'index': 0,
            'delta': {'content': part},
            'finish_reason': part.isEmpty ? 'stop' : null,
          };
          response.write(
            'data: ${jsonEncode({
              'choices': [choice],
            })}\n\n',
          );
          await response.flush();
          if (part.isNotEmpty) {
            await Future<void>.delayed(
              Duration(milliseconds: body['model'] == 'sample-fast' ? 80 : 950),
            );
          }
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
