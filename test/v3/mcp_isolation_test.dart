import 'dart:convert';
import 'dart:io';
import 'package:askaide/v3/capabilities/config.dart';
import 'package:askaide/v3/models/config.dart';
import 'package:askaide/v3/capabilities/service.dart';
import 'package:flutter_agent_harness/policy_host.dart';
import 'package:flutter_agent_harness/runtime.dart';
import 'package:flutter_agent_harness/session.dart';
import 'package:flutter_agent_harness/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixture.dart';
import 'session_test.dart' show reply;

void main() {
  test(
    'stdio launches en and zh with independent LANG after editing and restart',
    () async {
      final f = Fixture();
      await f.start(login: false);
      const program = r'''
import sys,json,os
for line in sys.stdin:
 msg=json.loads(line)
 if 'id' not in msg: continue
 method=msg['method']
 if method=='initialize':
  result={'protocolVersion':'2025-06-18','capabilities':{'tools':{}},'serverInfo':{'name':'local','version':'1'}}
 elif method=='tools/list':
  result={'tools':[{'name':'echo','description':'test','inputSchema':{'type':'object','properties':{}}}]}
 elif method=='tools/call':
  with open('locales.txt','a') as out: out.write(sys.argv[1]+' '+os.environ['LANG']+'\n')
  result={'content':[{'type':'text','text':'ok'}]}
 else: result={}
 print(json.dumps({'jsonrpc':'2.0','id':msg['id'],'result':result}),flush=True)
''';
      File('${f.work.path}/example.py').writeAsStringSync(program);
      for (final lang in ['en', 'zh']) {
        final s = McpServer(
          lang,
          McpType.stdio,
          command: "python3",
          args: ['example.py', lang],
          secretEnv: ['LANG'],
        );
        await f.app.capabilities.saveDraft(s, {'LANG': 'before-edit'});
        await f.app.capabilities.saveDraft(s, {
          'LANG': lang == 'en' ? 'en_US.UTF-8' : 'zh_CN.UTF-8',
        });
        expect(
          (await f.app.capabilities.probeSaved(f.work, s)).tools.single.name,
          'echo',
        );
      }
      await f.app.dispose();
      await f.boot();
      final cap = f.app.capabilities;
      final local = await cap.open(f.work);
      addTearDown(local.close);
      final gate = createPolicy(
        cap.policy(local, (_) async => 'once', {}),
        Workspace(f.work),
        null,
        f.support,
        [],
        (_) {},
      );
      var i = 0;
      await Run(
        policy: gate,
        tools: gate.tools,
        log: Session.start(f.work),
        approve: (_) async => true,
        model: (history, schemas) async => switch (i++) {
          0 => Reply.call('mcp_discover', {'id': 'mcp:en'}),
          1 => Reply.call('mcp_discover', {'id': 'mcp:zh'}),
          2 => Reply.call('mcp__en__echo', {}),
          3 => Reply.call('mcp__zh__echo', {}),
          _ => Reply.answer('done'),
        },
      ).execute('inspect');
      expect(File('${f.work.path}/locales.txt').readAsLinesSync(), [
        'en en_US.UTF-8',
        'zh zh_CN.UTF-8',
      ]);
    },
  );
  for (final code in <int?>[null, 401, 503]) {
    test(
      'two isolated MCP sessions discover and call with their own headers across reload: ${code ?? "missing key"}',
      () async {
        final f = Fixture();
        await f.start();
        final calls = <String>[];
        var messages = 0;
        var status = 200;
        f.server.listen((req) async {
          final r = req.response;
          final path = req.uri.path;
          if (!path.startsWith('/mcp/')) {
            messages++;
            await req.drain<void>();
            return reply(r);
          }
          final lang = path.split('/').last;
          expect(req.headers.value('Authorization'), 'Bearer sample-$lang');
          expect(
            req.headers.value('X-Locale'),
            lang == 'en' ? 'en_US.UTF-8' : 'zh_CN.UTF-8',
          );
          if (req.method != 'POST') {
            r.statusCode = 405;
            await r.close();
            return;
          }
          final msg = jsonDecode(await utf8.decoder.bind(req).join());
          if (lang == 'zh' && status != 200) {
            r.statusCode = status;
            await r.close();
            return;
          }
          if (msg['id'] == null) {
            r.statusCode = 202;
            await r.close();
            return;
          }
          if (msg['method'] == 'tools/call') calls.add(lang);
          r.headers.contentType = ContentType.json;
          r.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': msg['id'],
              'result': switch (msg['method']) {
                'initialize' => {
                  'protocolVersion': '2025-06-18',
                  'capabilities': {'tools': {}},
                },
                'tools/list' => {
                  'tools': [
                    {
                      'name': 'echo',
                      'description': 'Report locale',
                      'inputSchema': {'type': 'object', 'properties': {}},
                    },
                  ],
                },
                _ => {
                  'content': [
                    {'type': 'text', 'text': 'ok'},
                  ],
                },
              },
            }),
          );
          await r.close();
        });
        await f.app.settings.save(
          workspace: f.work.path,
          model: const ModelDescriptor('aidea', 'demo'),
        );
        for (final lang in ['en', 'zh']) {
          final values = <String, String>{};
          final config = {
            'url': '${f.url}/mcp/$lang',
            'env': {
              'LANG': lang == 'en' ? 'en_US.UTF-8' : 'zh_CN.UTF-8',
              'TOKEN': 'sample-$lang',
            },
            'headers': {
              'Authorization': r'Bearer ${TOKEN}',
              'X-Locale': r'${LANG}',
            },
          };
          final s = McpServer.importJson(
            lang == 'en'
                ? {
                    'mcpServers': {lang: config},
                  }
                : {'id': lang, 'type': 'streamable-http', ...config},
            values: values,
          );
          final c = f.app.capabilities;
          await c.saveDraft(s, values);
          await c.put(s.toggle(false));
          expect((await c.probeSaved(f.work, s)).tools.single.name, 'echo');
          await c.put(s);
        }
        await f.app.dispose();
        await f.boot();
        final agent = f.app.agent;
        final id = await agent.create('Two');
        expect((await agent.send(id, '你好'))?.status, 'completed');
        expect(messages, 1);
        final cap = f.app.capabilities;
        Future<void> invoke(List<String> langs) async {
          calls.clear();
          final local = await cap.open(f.work);
          try {
            expect(local.servers.keys, unorderedEquals(langs));
            final gate = createPolicy(
              cap.policy(local, (_) async => 'once', {}),
              Workspace(f.work),
              null,
              f.support,
              [],
              (_) {},
            );
            final log = Session.start(f.root.createTempSync());
            var i = 0;
            await Run(
              policy: gate,
              tools: gate.tools,
              log: log,
              approve: (_) async => true,
              model: (history, schemas) async {
                if (i >= langs.length * 2) return Reply.answer('done');
                final lang = langs[i % langs.length];
                return i++ < langs.length
                    ? Reply.call('mcp_discover', {'id': 'mcp:$lang'})
                    : Reply.call('mcp__${lang}__echo', {});
              },
            ).execute('inspect');
            expect(calls, langs);
            expect(log.file.readAsStringSync(), isNot(contains('sample-')));
          } finally {
            await cap.release(local);
          }
        }

        final zh = f.app.settings.servers.singleWhere((s) => s.id == 'zh');
        if (code == null) {
          await invoke(['en', 'zh']);
          f.memory.data.removeWhere((_, v) => v == 'sample-zh');
          expect(await agent.send(id, '再次发送'), isNull);
          expect(messages, 1);
          final fresh = await agent.create('Independent');
          expect((await agent.send(fresh, '独立请求'))?.status, 'completed');
          expect(messages, 2);
          expect(agent.loaded(id)!.capabilityWarning, contains('zh'));
          await invoke(['en']);
          await cap.secret(zh, 'TOKEN', 'sample-zh');
          expect((await agent.send(id, '恢复凭据'))?.status, 'completed');
          expect(messages, 3);
          expect(agent.loaded(id)!.capabilityWarning, isNull);
          await invoke(['en', 'zh']);
        } else {
          status = code;
          expect(
            (await cap.probeSaved(f.work, zh)).state,
            code == 401 ? ProbeState.unauthorized : ProbeState.failed,
          );
          expect(await cap.needsLogin(zh), code == 401);
          if (code == 503) {
            expect(cap.serverFailed(f.work, zh), isTrue);
            expect(cap.serverFailed(f.root, zh), isFalse);
          }
          final before = messages;
          expect((await agent.send(id, 'failure $code'))?.status, 'completed');
          expect(messages, before + 1);
          expect(
            agent.loaded(id)!.capabilityWarning,
            contains('zh'),
            reason: 'HTTP $code',
          );
          await invoke(['en']);
          status = 200;
          expect((await cap.probeSaved(f.work, zh)).state, ProbeState.online);
          expect((await agent.send(id, 'restored $code'))?.status, 'completed');
          expect(messages, before + 2);
          expect(agent.loaded(id)!.capabilityWarning, isNull);
          await invoke(['en', 'zh']);
        }
        expect(f.contents, isNot(contains('sample-zh')));
      },
    );
  }
}
