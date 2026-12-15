import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'independent_905_review_test.dart' show open;
import 'review_r2_test.dart' show io, press;
import 'review_regression_test.dart' as ui;

void main() {
  testWidgets(
    'a second MCP edit, retry or disable preserves the first tool list',
    (t) async {
      final f = Fixture();
      var failure = false;
      McpServer server(String id) =>
          McpServer(id, McpType.streamableHttp, url: '${f.url}/$id');
      await io(t, () async {
        await ui.start(f);
        f.server.listen((req) async {
          final r = req.response;
          if (req.method != 'POST' || failure && req.uri.path == '/zh') {
            r.statusCode = req.method == 'POST' ? 503 : 405;
            await r.close();
            return;
          }
          final msg = jsonDecode(await utf8.decoder.bind(req).join());
          if (msg['id'] == null) {
            r.statusCode = 202;
            await r.close();
            return;
          }
          r.headers.contentType = ContentType.json;
          r.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': msg['id'],
              'result': msg['method'] == 'initialize'
                  ? {
                      'protocolVersion': '2025-06-18',
                      'capabilities': {'tools': {}},
                    }
                  : {
                      'tools': [
                        {
                          'name': 'echo',
                          'description': 'echo ${req.uri.path}',
                          'inputSchema': {'type': 'object'},
                        },
                      ],
                    },
            }),
          );
          await r.close();
        });
        await f.app.capabilities.put(server('en'));
      });
      await open(t, f, 'MCP 服务器');
      Future<void> check(String label) async {
        await press(t, '探测测试');
        await ui.flush(t, () => find.text(label).evaluate().isNotEmpty);
        expect(find.text('echo /en'), findsOneWidget);
      }

      await check('echo /en');
      final c = f.app.capabilities;
      final zh = server('zh');
      await io(t, () => c.put(zh));
      await t.pumpAndSettle();
      expect(find.text('echo /en'), findsOneWidget);
      await check('echo /zh');
      failure = true;
      await check('连接失败，请检查地址和网络');
      failure = false;
      await check('echo /zh');
      await io(t, () => c.put(zh.toggle(false)));
      await t.pumpAndSettle();
      expect(find.text('echo /en'), findsOneWidget);
      expect(find.text('echo /zh'), findsNothing);
      await io(t, () => c.put(zh));
      await t.pumpAndSettle();
      await check('echo /zh');
      await io(
        t,
        () => c.put(
          McpServer('zh', McpType.streamableHttp, url: '${f.url}/edited'),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('echo /en'), findsOneWidget);
      expect(find.text('echo /zh'), findsNothing);
      await check('echo /edited');
      await t.pumpWidget(const SizedBox());
    },
  );
}
