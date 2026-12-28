import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:aidea_design/aidea_design.dart';
import 'package:askaide/v3/account/responses.dart';
import 'package:askaide/v3/app/bootstrap.dart' as product;
import 'package:askaide/v3/app/services.dart';
import 'package:askaide/v3/pairing/pairing.dart';
import 'package:askaide/v3/pairing/phone_access_host.dart';
import 'package:askaide/v3/pairing/phone_access_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixture.dart' show Memory;

const _desktop = (subject: 'desktop', generation: '1', account: 'alice');
const _phone = (subject: 'phone', generation: '1', account: 'alice');
const _secondPhone = (subject: 'spare', generation: '1', account: 'alice');
const _otherPhone = (subject: 'spare', generation: '2', account: 'bob');

Matcher _fails(PairingError reason) => throwsA(
  isA<PairingException>().having((error) => error.reason, 'reason', reason),
);

Future<void> _openssl(Directory root, List<String> args) async {
  final result = await Process.run(
    'openssl',
    args,
    workingDirectory: root.path,
  );
  if (result.exitCode != 0) {
    throw StateError('Fixture certificate setup failed: ${result.stderr}');
  }
}

final class _Certificates {
  _Certificates(this.root);
  final Directory root;

  File _file(String name) => File('${root.path}/$name');

  Future<void> generate() async {
    await _file('extensions.cnf').writeAsString('''
[desktop]
basicConstraints=CA:FALSE
extendedKeyUsage=serverAuth
subjectAltName=IP:127.0.0.1

[phone]
basicConstraints=CA:FALSE
extendedKeyUsage=clientAuth
''');
    await _openssl(root, [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '2',
      '-subj',
      '/CN=AIdea temporary test CA',
      '-keyout',
      'ca.key',
      '-out',
      'ca.crt',
    ]);
    for (final name in [
      'desktop',
      'second-desktop',
      'phone',
      'spare',
      'unknown',
    ]) {
      await _openssl(root, [
        'req',
        '-new',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-subj',
        '/CN=$name',
        '-keyout',
        '$name.key',
        '-out',
        '$name.csr',
      ]);
      await _openssl(root, [
        'x509',
        '-req',
        '-in',
        '$name.csr',
        '-CA',
        'ca.crt',
        '-CAkey',
        'ca.key',
        '-CAcreateserial',
        '-days',
        '2',
        '-sha256',
        '-extfile',
        'extensions.cnf',
        '-extensions',
        name.endsWith('desktop') ? 'desktop' : 'phone',
        '-out',
        '$name.crt',
      ]);
    }
  }

  String id(String name) {
    final pem = _file('$name.crt').readAsStringSync();
    final content = pem
        .split('\n')
        .where((line) => !line.startsWith('---'))
        .join();
    return sha256.convert(base64.decode(content)).toString();
  }

  SecurityContext context([String? name]) {
    final ca = _file('ca.crt').path;
    final context = SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_2
      ..setTrustedCertificates(ca)
      ..setClientAuthorities(ca);
    if (name != null) {
      context
        ..useCertificateChain(_file('$name.crt').path)
        ..usePrivateKey(_file('$name.key').path);
    }
    return context;
  }
}

class _Fixture {
  _Fixture(this.certificates, this.root);

  final _Certificates certificates;
  final Directory root;
  PairingProfile owner = _desktop;
  PairingProfile phoneIdentity = _phone;
  late final peers = <String, PairingProfile>{
    certificates.id('phone'): _phone,
    certificates.id('spare'): _secondPhone,
  };
  final directoryGrants = <String, PairingDirectory>{};
  var now = DateTime.utc(2027, 1, 5, 1);
  late V3AppServices desktop;
  late V3AppServices mobile;
  late LoopbackPairingServer server;
  var offline = false;
  int requests = 0;
  Future<void> Function(String method)? beforeRequest, afterResponse;
  final _identities = <String, PairingProfile>{'spare': _secondPhone};

  LocalPairingHost get host => desktop.pairingHost!;
  LocalPairingClient get phone => mobile.pairingClient!;
  PairingAddress get address => server.address;

  Directory _directory(String name) =>
      Directory('${root.path}/$name')..createSync(recursive: true);

  Future<void> start() async {
    for (final id in ['public-project', 'private-project']) {
      directoryGrants[id] = PairingDirectory(
        id,
        _directory(id).resolveSymbolicLinksSync(),
        'resource-$id',
      );
    }
    await bootHost();
    mobile = await bootPhone();
    addTearDown(() async {
      await server.close();
      await Future.wait([desktop.dispose(), mobile.dispose()]);
      await root.delete(recursive: true);
    });
  }

  Future<void> bootHost() async {
    desktop = await V3AppServices.bootstrap(
      directory: _directory('desktop'),
      home: root,
      secrets: Memory(),
      client: MockClient(
        (request) async => fail('unexpected HTTP: ${request.url.host}'),
      ),
      pairingHost: (_, _) => PairingHostOptions(
        deviceId: certificates.id('desktop'),
        identity: () => owner,
        peerIdentity: (id) => peers[id],
        directory: (id) => directoryGrants[id],
        now: () => now,
      ),
    );
    await desktop.credentialsReady;
    server = await LoopbackPairingServer.bind(
      host,
      certificates.context('desktop'),
    );
  }

  Future<V3AppServices> bootPhone({
    String name = 'phone',
    bool verifyAppAccount = false,
    bool trusted = false,
  }) async {
    final base = _directory('mobile-$name');
    final transport = loopbackPairingTransport(certificates.context(name));
    final secrets = Memory();
    if (verifyAppAccount) {
      await secrets.write('account.session', 'isolated-session');
    }
    final app = await V3AppServices.bootstrap(
      directory: base,
      mobileBase: base,
      home: base,
      version: '2.0.0',
      secrets: secrets,
      client: MockClient((request) async {
        if (!verifyAppAccount) fail('unexpected HTTP: ${request.url.host}');
        final data = switch (request.url.path) {
          '/v1/users/current' => {
            'user': {'id': 7},
            'control': {},
          },
          '/v1/users/quota' => {'total': 0, 'details': []},
          _ => fail('Unexpected account request'),
        };
        return http.Response(jsonEncode(data), 200);
      }),
      trustedPairingComputers: trusted ? [address] : const [],
      pairingClient: (account) => PairingClientOptions(
        identity: () {
          if (verifyAppAccount &&
              (!account.signedIn || account.user?.user.id != 7)) {
            return null;
          }
          return name == 'phone' ? phoneIdentity : _identities[name];
        },
        transport: (endpoint, request) async {
          if (offline) throw const PairingException(PairingError.unavailable);
          requests++;
          final method = request['method'] as String;
          await beforeRequest?.call(method);
          final result = await transport(endpoint, request);
          await afterResponse?.call(method);
          return result;
        },
      ),
    );
    await app.credentialsReady;
    return app;
  }

  Future<V3AppServices> bootAccessSettings({bool localIdentity = false}) async {
    final app = await V3AppServices.bootstrap(
      directory: _directory('desktop-settings'),
      home: root,
      secrets: Memory(),
      client: MockClient((request) async {
        final data = switch (request.url.path) {
          '/v1/users/current' => {
            'user': {
              'id': request.headers['authorization'] == 'Bearer qa-bob' ? 8 : 7,
            },
            'control': {},
          },
          '/v1/users/quota' => {'total': 0, 'details': []},
          _ => const <Object>[],
        };
        return http.Response(jsonEncode(data), 200);
      }),
      phoneAccessHost: (account, _) => PhoneAccessHostOptions(
        pairing: PairingHostOptions(
          deviceId: certificates.id('desktop'),
          identity: () => localIdentity
              ? _desktop
              : switch (account.verifiedUserId) {
                  7 => (
                    subject: 'desktop',
                    generation: '${account.credentialRevision}',
                    account: 'alice',
                  ),
                  8 => (
                    subject: 'desktop',
                    generation: '${account.credentialRevision}',
                    account: 'bob',
                  ),
                  _ => null,
                },
          peerIdentity: (id) => peers[id],
          directory: (id) => directoryGrants[id],
          now: () => now,
        ),
        securityContext: certificates.context('desktop'),
        projectIds: () => directoryGrants.keys,
      ),
    );
    await app.credentialsReady;
    return app;
  }

  Future<PairedComputer> pair(LocalPairingClient client) async {
    host.setEnabled(true);
    final offer = host.offer(address);
    final state = await client.accept(address, code: offer.code);
    host.confirm(state.pairingId, ['public-project']);
    await client.refresh(address);
    return client.confirm(address);
  }
}

Future<void> tapSettingsLabel(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).hitTestable().last);
  await tester.pumpAndSettle();
}

Future<void> signInForAccess(V3AppServices app, String name, int id) =>
    app.account.authenticate(
      Future.value(SignInResp(id: id, name: name, token: 'qa-$name')),
    );

Future<void> waitForListenerToClose(PairingAddress address) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 5)) {
    try {
      final socket = await Socket.connect(
        address.host,
        address.port,
        timeout: const Duration(seconds: 1),
      );
      socket.destroy();
    } on SocketException {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('The previous account loopback listener remained open');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Certificates certificates;
  late _Fixture fixture;

  setUpAll(() async {
    final directory = await Directory.systemTemp.createTemp(
      'aidea-pair-certs-',
    );
    addTearDown(() => directory.delete(recursive: true));
    certificates = _Certificates(directory);
    await certificates.generate();
  });

  setUp(() async {
    fixture = _Fixture(
      certificates,
      await Directory.systemTemp.createTemp('aidea-local-pair-'),
    );
    await fixture.start();
  });

  testWidgets(
    'desktop settings require explicit sharing after account changes',
    (tester) async {
      fixture.now = DateTime.now().toUtc();
      final app = (await tester.runAsync(fixture.bootAccessSettings))!;
      final access = app.phoneAccessHost!;
      final originalServices = product.services;
      product.services = Future.value(app);
      addTearDown(() {
        product.services = originalServices;
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1240, 820);
      addTearDown(tester.view.reset);

      try {
        await tester.runAsync(() => signInForAccess(app, 'alice', 7));
        expect(app.account.verifiedUserId, 7);
        await tester.pumpWidget(const product.AideaApp());
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('设置').hitTestable().first);
        await tester.pumpAndSettle();
        await tapSettingsLabel(tester, '手机访问');
        final toggle = find.byWidgetPredicate(
          (widget) => widget is AideaSwitch && widget.label == '允许手机访问',
        );
        final qr = find.byWidgetPredicate(
          (widget) => widget is Image && widget.semanticLabel == '配对二维码',
        );

        Future<void> waitForInvite() async {
          for (var i = 0; i < 100 && access.invitation?.offer == null; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          await tester.pumpAndSettle();
          expect(qr, findsOneWidget);
        }

        await tester.runAsync(() => tester.tap(toggle));
        await waitForInvite();
        final offer = access.invitation!.offer!;
        await tester.runAsync(
          () => fixture.phone.accept(offer.address, code: offer.code),
        );
        await tester.pumpAndSettle();
        expect(find.text('待确认的手机'), findsOneWidget);
        final confirm = find.widgetWithText(AideaButton, '确认配对');
        expect(tester.widget<AideaButton>(confirm).onPressed, isNull);
        await tester.tap(
          find.byWidgetPredicate(
            (widget) =>
                widget is AideaCheckbox && widget.label == 'public-project',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(find.text('等待手机确认…'), findsOneWidget);
        await tester.runAsync(() async {
          final status = await fixture.phone.refresh(offer.address);
          expect(status.phase, PairingPhase.ready);
        });
        await tapSettingsLabel(tester, '取消配对');
        expect(access.invitation!.phase, PairingInvitationPhase.cancelled);
        expect(qr, findsNothing);
        await tester.runAsync(() async {
          await expectLater(
            fixture.phone.refresh(offer.address),
            _fails(PairingError.cancelled),
          );
        });
        await tapSettingsLabel(tester, '生成配对码');
        final expiring = access.invitation!.offer!;
        fixture.now = fixture.now.add(const Duration(minutes: 5));
        app.pairingHost!.refreshInvitation();
        await tester.pumpAndSettle();
        expect(find.text('配对二维码已过期'), findsOneWidget);
        final staleToggle = tester.widget<AideaSwitch>(toggle).onChanged!;
        final heldToggle = await tester.startGesture(
          tester.getCenter(toggle),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 120));

        await tester.runAsync(app.account.logout);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.widget<AideaSwitch>(toggle).value, isFalse);
        expect(tester.widget<AideaSwitch>(toggle).onChanged, isNull);
        expect(access.invitation, isNull);
        expect(qr, findsNothing);
        await tester.runAsync(() => waitForListenerToClose(offer.address));

        await tester.runAsync(() => signInForAccess(app, 'bob', 8));
        await tester.pumpAndSettle();
        expect(app.account.verifiedUserId, 8);
        await tester.runAsync(heldToggle.up);
        await tester.pumpAndSettle();
        expect(access.sharing, isFalse);
        expect(access.invitation, isNull);
        expect(tester.widget<AideaSwitch>(toggle).onChanged, isNotNull);
        staleToggle(true);
        await tester.pumpAndSettle();
        expect(tester.widget<AideaSwitch>(toggle).value, isFalse);
        expect(find.text('配对二维码已过期'), findsNothing);
        expect(access.invitation, isNull);
        await tester.runAsync(() => tester.tap(toggle));
        await waitForInvite();
        final replacement = access.invitation!.offer!;
        expect(replacement.id, isNot(expiring.id));
        expect(access.devices, isEmpty);
        await tester.runAsync(() => tester.tap(toggle));
        await tester.runAsync(
          () => waitForListenerToClose(replacement.address),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<AideaSwitch>(toggle).value, isFalse);
        expect(access.invitation, isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        var disposed = false;
        final closing = app.dispose().whenComplete(() => disposed = true);
        for (var i = 0; i < 100 && !disposed; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(disposed, isTrue);
        await closing;
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'account change and close invalidate queued or binding sharing calls',
    () async {
      final app = await fixture.bootAccessSettings(localIdentity: true);
      addTearDown(app.dispose);
      final access = app.phoneAccessHost!;
      await signInForAccess(app, 'alice', 7);
      await access.setSharing(true);
      await access.createInvite();
      final address = access.invitation!.offer!.address;
      final scope = access.scope;
      final disabling = expectLater(
        access.setSharing(false),
        _fails(PairingError.cancelled),
      );
      final enabling = expectLater(
        access.setSharing(true),
        _fails(PairingError.cancelled),
      );
      final logout = app.account.logout();
      expect(access.scope, isNot(same(scope)));
      expect(access.sharing, isFalse);
      expect(access.invitation, isNull);
      await Future.wait([logout, disabling, enabling]);
      await waitForListenerToClose(address);

      await signInForAccess(app, 'bob', 8);
      expect(access.sharing, isFalse);
      final pending = expectLater(
        access.setSharing(true),
        _fails(PairingError.cancelled),
      );
      // Let the queued enable begin opening the listener.
      await Future<void>.value();
      final closing = access.close();
      expect(access.close(), same(closing));
      await Future.wait([pending, closing]);
      expect(access.sharing, isFalse);
      expect(access.invitation, isNull);
    },
  );

  testWidgets('unconfigured mobile pairing is disabled in settings', (
    tester,
  ) async {
    final originalServices = product.services;
    product.services = Future.value(fixture.mobile);
    addTearDown(() => product.services = originalServices);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1240, 820);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const product.AideaApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置').hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('电脑').hitTestable().last);
    await tester.pumpAndSettle();

    expect(find.text('当前环境暂不可用'), findsOneWidget);
    await tester.tap(find.text('添加电脑').hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.byType(AideaSheet), findsNothing);
    expect(fixture.requests, 0);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> openPhoneSettings(WidgetTester tester) async {
    final settings = find.byTooltip('设置').hitTestable();
    if (settings.evaluate().isEmpty) {
      await tester.tap(find.byTooltip('打开侧栏').hitTestable().first);
      await tester.pumpAndSettle();
    }
    await tester.tap(settings.first);
    await tester.pumpAndSettle();
    await tapSettingsLabel(tester, '电脑');
  }

  Future<void> openConfiguredPhone(
    WidgetTester tester, {
    Size size = const Size(1240, 820),
  }) async {
    final f = fixture;
    final originalServices = product.services;
    f.mobile = (await tester.runAsync(() async {
      await f.mobile.dispose();
      return f.bootPhone(verifyAppAccount: true, trusted: true);
    }))!;
    product.services = Future.value(f.mobile);
    addTearDown(() => product.services = originalServices);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const product.AideaApp());
    await tester.pumpAndSettle();
    await openPhoneSettings(tester);
  }

  Future<LocalPhoneAccessClient> openPairingForm(
    WidgetTester tester, {
    Size size = const Size(1240, 820),
  }) async {
    final f = fixture;
    await openConfiguredPhone(tester, size: size);
    await tapSettingsLabel(tester, '添加电脑');
    await tapSettingsLabel(tester, '输入地址');
    final fields = find.descendant(
      of: find.byType(AideaSheet).last,
      matching: find.byType(TextField),
    );
    final offer = (await tester.runAsync(() async {
      f.host.setEnabled(true);
      return f.host.offer(f.address);
    }))!;
    await tester.enterText(fields.first, f.address.host);
    await tester.enterText(fields.last, offer.code);
    return f.mobile.phoneAccessClient!;
  }

  testWidgets(
    'tablet pairing survives keyboard inset undershoot and removes an orphan sheet',
    (tester) async {
      await openConfiguredPhone(tester, size: const Size(820, 1180));
      addTearDown(tester.view.resetViewInsets);
      final category = find.widgetWithText(AideaNavItem, '电脑');
      final settings = ModalRoute.of(tester.element(category))!;
      await tapSettingsLabel(tester, '添加电脑');
      await tapSettingsLabel(tester, '输入地址');
      final sheet = find.byType(AideaSheet);
      final fields = find.descendant(
        of: sheet,
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, '127.0.0.1');

      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: -0.25);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        tester.widget<TextField>(fields.first).controller!.text,
        '127.0.0.1',
      );
      await tester.enterText(fields.first, '127.0.0.2');
      expect(
        tester.widget<TextField>(fields.first).controller!.text,
        '127.0.0.2',
      );

      settings.navigator!.removeRoute(settings);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(sheet, findsNothing);
      expect(category, findsNothing);

      await openPhoneSettings(tester);
      await tapSettingsLabel(tester, '添加电脑');
      await tapSettingsLabel(tester, '输入地址');
      expect(fields, findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final scale in [1.0, 1.6, 1.94]) {
    testWidgets('tablet settings navigation spacing at $scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openConfiguredPhone(tester, size: const Size(820, 1180));
      final short = find.widgetWithText(AideaNavItem, '电脑');
      final long = find.widgetWithText(AideaNavItem, '模型与服务商');
      final longTitle = find.text('模型与服务商').last;
      final shortTitle = find.text('电脑').first;
      await tester.ensureVisible(long);
      await tester.pumpAndSettle();
      final paragraph = tester.renderObject<RenderParagraph>(longTitle);
      expect(paragraph.didExceedMaxLines, isFalse);
      final longRow = tester.getRect(long);
      final longText = tester.getRect(longTitle);
      final shortRow = tester.getRect(short);
      if (scale == 1.0) {
        expect(longRow.height, shortRow.height);
      } else {
        expect(longText.top - longRow.top, closeTo(7, .1));
        expect(longRow.bottom - longText.bottom, closeTo(7, .1));
        expect(longText.height, greaterThan(tester.getSize(shortTitle).height));
        expect(shortRow.height, lessThan(longRow.height));
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  Future<void> waitForPairing(bool Function() condition) async {
    final timer = Stopwatch()..start();
    while (!condition() && timer.elapsed < const Duration(seconds: 8)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      condition(),
      isTrue,
      reason: 'Expected pairing state was not reached',
    );
  }

  for (final (name, initial, resized) in [
    ('phone portrait to landscape', const Size(393, 852), const Size(852, 393)),
    ('phone landscape to portrait', const Size(852, 393), const Size(393, 852)),
    ('tablet split view', const Size(820, 1180), const Size(500, 1180)),
  ]) {
    testWidgets('$name keeps the pairing form and approval', (tester) async {
      final f = fixture;
      final access = await openPairingForm(
        tester,
        size: Size(initial.width, initial.height.clamp(550.0, double.infinity)),
      );
      tester.view.physicalSize = initial;
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(AideaSheet).last,
        matching: find.byType(TextField),
      );
      final enteredAddress = tester
          .widget<TextField>(fields.first)
          .controller!
          .text;
      final enteredCode = tester
          .widget<TextField>(fields.last)
          .controller!
          .text;
      var withdrawals = 0;
      var confirmations = 0;
      f.beforeRequest = (method) async {
        if (method == 'cancel') withdrawals++;
        if (method == 'finish') confirmations++;
      };
      try {
        tester.view.physicalSize = resized;
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(fields.first).controller!.text,
          enteredAddress,
        );
        expect(
          tester.widget<TextField>(fields.last).controller!.text,
          enteredCode,
        );

        await tester.runAsync(() async {
          final submit = find.text('配对').last;
          await tester.ensureVisible(submit);
          await tester.tap(submit);
          await waitForPairing(
            () => access.display.value.phase == PairingPhase.awaitingComputer,
          );
          f.host.confirm(access.display.value.attemptId!, ['public-project']);
          await waitForPairing(
            () =>
                access.display.value.phase == PairingPhase.ready &&
                !access.display.value.busy,
          );
        });
        await tester.pumpAndSettle();
        expect(find.text('确认配对'), findsOneWidget);

        tester.view.physicalSize = initial;
        await tester.pumpAndSettle();
        tester.view.physicalSize = resized;
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final confirm = find.text('确认配对');
          await tester.ensureVisible(confirm);
          await tester.tap(confirm);
          await waitForPairing(
            () => access.display.value.phase == PairingPhase.paired,
          );
        });
        await tester.pumpAndSettle();
        expect(find.text('查看已授权项目'), findsOneWidget);
        expect(withdrawals, 0);
        expect(confirmations, 1);
        expect(f.host.listDevices(), hasLength(1));
      } finally {
        await tester.runAsync(access.cancel);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('removing settings also removes its project sheet', (
    tester,
  ) async {
    final f = fixture;
    final access = await openPairingForm(tester);
    await tester.runAsync(() async {
      await tester.tap(find.text('配对').hitTestable().last);
      await waitForPairing(
        () => access.display.value.phase == PairingPhase.awaitingComputer,
      );
      f.host.confirm(access.display.value.attemptId!, ['public-project']);
      await waitForPairing(
        () =>
            access.display.value.phase == PairingPhase.ready &&
            !access.display.value.busy,
      );
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('确认配对').hitTestable());
      await waitForPairing(
        () => access.display.value.phase == PairingPhase.paired,
      );
    });
    await tester.pumpAndSettle();
    await tapSettingsLabel(tester, '查看已授权项目');
    expect(find.text('选择项目'), findsOneWidget);

    final settings = ModalRoute.of(
      tester.element(find.widgetWithText(AideaNavItem, '电脑')),
    )!;
    settings.navigator!.removeRoute(settings);
    await tester.pumpAndSettle();
    expect(find.text('选择项目'), findsNothing);
    expect(f.host.listDevices(), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  for (final expires in [false, true]) {
    testWidgets(
      expires
          ? 'mobile settings preserves expiry while confirmation waits for a status poll'
          : 'mobile settings confirms once after an in-flight status poll',
      (tester) async {
        final f = fixture;
        final access = await openPairingForm(tester);
        await tester.runAsync(() async {
          await tester.tap(find.text('配对').hitTestable().last);
          await waitForPairing(
            () => access.display.value.phase == PairingPhase.awaitingComputer,
          );
          f.host.confirm(access.display.value.attemptId!, ['public-project']);
          await waitForPairing(
            () =>
                access.display.value.phase == PairingPhase.ready &&
                !access.display.value.busy,
          );
        });
        await tester.pumpAndSettle();

        if (expires) f.now = f.now.add(const Duration(minutes: 6));
        final release = Completer<void>.sync();
        var held = false;
        var finishes = 0;
        f.beforeRequest = (method) async {
          if (method == 'status' && !held) {
            held = true;
            await release.future;
          }
        };
        f.afterResponse = (method) async {
          if (method == 'finish') finishes++;
        };
        try {
          await tester.runAsync(() => waitForPairing(() => held));
          final confirm = find.widgetWithText(AideaButton, '确认配对');
          final onPressed = tester.widget<AideaButton>(confirm).onPressed!;
          await tester.runAsync(() async {
            await tester.tap(confirm);
            onPressed();
          });
          await tester.pumpAndSettle();
          expect(find.text('正在确认配对…'), findsOneWidget);
          expect(finishes, 0);

          await tester.runAsync(() async {
            release.complete();
            await waitForPairing(
              () => expires
                  ? access.display.value.problem == PairingError.expired
                  : access.display.value.phase == PairingPhase.paired,
            );
          });
          await tester.pumpAndSettle();
          expect(finishes, expires ? 0 : 1);
          expect(
            find.text(expires ? '配对码已过期，请在电脑上生成新配对码' : '查看已授权项目'),
            findsOneWidget,
          );
          expect(f.host.listDevices(), hasLength(expires ? 0 : 1));
        } finally {
          await tester.runAsync(() async {
            if (!release.isCompleted) release.complete();
            await access.cancel();
          });
          await tester.pumpWidget(const SizedBox());
        }
      },
    );
  }

  testWidgets('mobile settings retries an offline removal while still open', (
    tester,
  ) async {
    final f = fixture;
    await openConfiguredPhone(tester);
    await tester.runAsync(() => f.pair(f.phone));
    await tester.pumpAndSettle();

    try {
      f.offline = true;
      await tester.runAsync(() => tester.tap(find.text('移除').hitTestable()));
      await tester.pumpAndSettle();
      final remove = find.descendant(
        of: find.byType(AideaDialog),
        matching: find.text('移除'),
      );
      expect(remove, findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(remove);
        await waitForPairing(
          () =>
              f.phone.listDevices().single.phase ==
              PairingPhase.revocationPending,
        );
      });
      await tester.pumpAndSettle();
      expect(find.text('撤销待同步'), findsOneWidget);
      expect(f.host.listDevices(), hasLength(1));

      var withdrawals = 0;
      f.afterResponse = (method) async {
        if (method == 'cancel') withdrawals++;
      };
      f.offline = false;
      await tester.runAsync(
        () => waitForPairing(() => f.phone.listDevices().isEmpty),
      );
      await tester.pumpAndSettle();
      expect(withdrawals, 1);
      expect(f.host.listDevices(), isEmpty);
      expect(find.text('撤销待同步'), findsNothing);
      expect(find.text('添加电脑'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'mobile settings uses configured pairing and invalidates on logout',
    (tester) async {
      final f = fixture;
      await openConfiguredPhone(tester);
      await tapSettingsLabel(tester, '添加电脑');
      await tapSettingsLabel(tester, '输入地址');
      final fields = find.descendant(
        of: find.byType(AideaSheet).last,
        matching: find.byType(TextField),
      );
      final offer = (await tester.runAsync(() async {
        f.host.setEnabled(true);
        return f.host.offer(f.address);
      }))!;
      await tester.enterText(fields.first, '127.0.0.2');
      await tester.enterText(fields.last, offer.code);
      await tapSettingsLabel(tester, '配对');
      expect(find.text('找不到设备，请检查地址和连接后重试'), findsOneWidget);
      expect(f.requests, 0);

      await tester.enterText(
        fields.first,
        '${f.address.host}:${f.address.port}',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('配对').hitTestable().last);
        for (var i = 0; f.host.incomingAttempt == null && i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(f.host.incomingAttempt, isNotNull);
      await tester.runAsync(f.mobile.account.logout);
      await tester.pumpAndSettle();
      expect(find.text('账户或设备访问已变更，请关闭后重试'), findsOneWidget);
      expect(find.text('确认配对'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<String> ready(
    LocalPhoneAccessClient access,
    LocalPairingHost host,
    PairingAddress address,
  ) async {
    host.setEnabled(true);
    final offer = host.offer(address);
    await access.accept(address, code: offer.code, offerId: offer.id);
    final attempt = access.display.value.attemptId!;
    expect(access.display.value.phase, PairingPhase.awaitingComputer);
    host.confirm(attempt, ['public-project']);
    await access.resume(address);
    expect(access.display.value.phase, PairingPhase.ready);
    return attempt;
  }

  for (final losesReply in [false, true]) {
    test('pairing cancellation shares its in-flight request with refresh '
        '(lost reply: $losesReply)', () async {
      final f = fixture;
      final service = f.mobile.phoneAccessClient!;
      final attempt = await ready(service, f.host, f.address);
      final arrived = Completer<void>(), release = Completer<void>();
      var cancels = 0;
      f.beforeRequest = (method) async {
        if (method == 'cancel') cancels++;
      };
      f.afterResponse = (method) async {
        if (method != 'cancel' || arrived.isCompleted) return;
        arrived.complete();
        await release.future;
        if (losesReply) throw const PairingException(PairingError.unavailable);
      };

      final first = service.cancel();
      try {
        await arrived.future.timeout(const Duration(seconds: 5));
        expect(
          f.phone.listDevices().single.phase,
          PairingPhase.revocationPending,
        );
        final refresh = expectLater(
          f.phone.refresh(f.address, expectedAttempt: attempt),
          _fails(PairingError.revoked),
        );
        await Future<void>.delayed(Duration.zero);
        final beforeReply = cancels;
        release.complete();
        await Future.wait([first, refresh]);
        expect(beforeReply, 1);
        expect(cancels, 1);

        if (losesReply) {
          expect(
            f.phone.listDevices().single.phase,
            PairingPhase.revocationPending,
          );
          await expectLater(
            f.phone.refresh(f.address, expectedAttempt: attempt),
            _fails(PairingError.revoked),
          );
          expect(cancels, 2);
        }
        expect(f.phone.listDevices(), isEmpty);
        expect(f.host.pendingAttempt, isNull);
        expect(f.host.listDevices(), isEmpty);
      } finally {
        if (!release.isCompleted) release.complete();
        await first;
      }
    });
  }

  Future<LocalPhoneAccessClient> reopenMobileAccess() async {
    final f = fixture;
    await f.mobile.dispose();
    f.mobile = await f.bootPhone(verifyAppAccount: true);
    expect(f.mobile.account.user?.user.id, 7);
    return f.mobile.phoneAccessClient!;
  }

  for (final restoredAttempt in [false, true]) {
    test(
      'mobile app cancels a held finish after signing out (restored: $restoredAttempt)',
      () async {
        final f = fixture;
        var access = await reopenMobileAccess();
        final id = await ready(access, f.host, f.address);
        if (restoredAttempt) {
          access = await reopenMobileAccess();
          await access.resume(f.address);
        }
        final arrived = Completer<void>(), release = Completer<void>();
        f.afterResponse = (method) async {
          if (method != 'finish') return;
          arrived.complete();
          await release.future;
        };
        final finish = access.confirm();
        try {
          await arrived.future.timeout(const Duration(seconds: 5));
          expect(f.host.listDevices().single.pairingId, id);
          await f.mobile.account.logout();
          expect(access.display.value.attemptId, isNull);
          final before = f.requests;
          await access.cancel();
          release.complete();
          await finish;
          expect(access.display.value.problem, PairingError.cancelled);
          expect(f.requests, before);
          expect(f.phone.listDevices(), isEmpty);
          expect(f.host.listDevices().single.pairingId, id);

          final reopened = await reopenMobileAccess();
          final pending = f.phone.listDevices().single;
          expect(pending.pairingId, id);
          expect(pending.phase, PairingPhase.revocationPending);
          final methods = <String>[];
          f.afterResponse = (method) async => methods.add(method);
          await reopened.resume(f.address);
          expect(methods, ['cancel']);
          expect(reopened.display.value.phase, isNull);
          expect(f.phone.listDevices(), isEmpty);
          expect(f.host.listDevices(), isEmpty);
        } finally {
          if (!release.isCompleted) release.complete();
          await finish;
        }
      },
    );
  }

  for (final qr in [false, true]) {
    test(
      'mobile app can cancel after a duplicate submission (QR: $qr)',
      () async {
        final f = fixture;
        final access = await reopenMobileAccess();
        f.host.setEnabled(true);
        final offer = f.host.offer(f.address);
        Future<void> submit() => access.accept(
          f.address,
          code: offer.code,
          offerId: qr ? offer.id : null,
        );
        final arrived = Completer<void>(), release = Completer<void>();
        f.afterResponse = (method) async {
          if (method != 'accept') return;
          arrived.complete();
          await release.future;
        };
        final first = submit();
        try {
          await arrived.future.timeout(const Duration(seconds: 5));
          expect(f.host.pendingAttempt, isNotNull);
          await submit();
          expect(access.display.value.problem, PairingError.occupied);
          final before = f.requests;
          await access.cancel();
          release.complete();
          await first;
          expect(f.requests, before + 1);
          expect(access.display.value.problem, PairingError.cancelled);
          expect(f.host.pendingAttempt, isNull);
          expect(f.phone.listDevices(), isEmpty);
        } finally {
          if (!release.isCompleted) release.complete();
          await first;
        }
      },
    );
  }

  test('mobile app can cancel after an offline manual retry', () async {
    final f = fixture;
    final access = await reopenMobileAccess();
    f.host.setEnabled(true);
    final offer = f.host.offer(f.address);
    f.afterResponse = (method) async {
      if (method == 'accept') {
        throw const PairingException(PairingError.unavailable);
      }
    };
    await access.accept(f.address, code: offer.code);
    expect(access.display.value.problem, PairingError.unavailable);
    expect(f.host.pendingAttempt, f.phone.listDevices().single.pairingId);
    f.offline = true;
    await access.accept(f.address, code: offer.code);
    expect(access.display.value.problem, PairingError.unavailable);
    f.offline = false;
    final methods = <String>[];
    f.afterResponse = (method) async => methods.add(method);
    await access.cancel();
    expect(methods, ['cancel']);
    expect(access.display.value.problem, PairingError.cancelled);
    expect(f.host.pendingAttempt, isNull);
    expect(f.phone.listDevices(), isEmpty);
  });

  for (final expires in [false, true]) {
    test(
      expires
          ? 'mobile app preserves expiry after a different desktop finishes successfully'
          : 'mobile app preserves the newer confirmation while a different desktop finishes successfully',
      () async {
        final f = fixture;
        await f.mobile.dispose();
        f.mobile = await f.bootPhone(verifyAppAccount: true);
        expect(f.mobile.account.user?.user.id, 7);
        final access = f.mobile.phoneAccessClient!;
        final other = LocalPairingHost(
          File('${f.root.path}/mobile-display-other/phones.json'),
          PairingHostOptions(
            deviceId: certificates.id('second-desktop'),
            identity: () => _desktop,
            peerIdentity: (id) => f.peers[id],
            directory: (id) => f.directoryGrants[id],
            now: () => f.now,
          ),
        );
        addTearDown(other.close);
        final second = await LoopbackPairingServer.bind(
          other,
          certificates.context('second-desktop'),
        );
        addTearDown(second.close);

        final firstId = await ready(access, f.host, f.address);
        final arrived = [Completer<void>(), Completer<void>()];
        final release = [Completer<void>(), Completer<void>()];
        var finishes = 0;
        f.afterResponse = (method) async {
          if (method != 'finish') return;
          final i = finishes++;
          arrived[i].complete();
          await release[i].future;
        };
        final old = access.confirm();
        try {
          await arrived.first.future.timeout(const Duration(seconds: 3));
          // The success was issued by the actual TLS host, before delaying
          // delivery to the application adapter.
          expect(f.host.listDevices().single.pairingId, firstId);
          final secondId = await ready(access, other, second.address);
          if (expires) {
            f.now = other.invitation!.expiresAt;
            other.refreshInvitation();
            await access.resume(second.address);
            final ended = access.display.value;
            expect(ended.problem, PairingError.expired);
            expect(ended.deviceId, second.address.deviceId);
            expect(ended.busy, isFalse);
            expect(ended.phase, isNull);
            release.first.complete();
            await old;
            expect(access.display.value, ended);
            final requests = f.requests;
            await expectLater(access.confirm(), _fails(PairingError.expired));
            expect(f.requests, requests);
            expect(other.listDevices(), isEmpty);
          } else {
            final next = access.confirm();
            try {
              await arrived.last.future.timeout(const Duration(seconds: 3));
              final confirming = access.display.value;
              expect(confirming.deviceId, second.address.deviceId);
              expect(confirming.attemptId, secondId);
              expect(confirming.phase, PairingPhase.ready);
              expect(confirming.busy, isTrue);
              release.first.complete();
              await old;
              expect(access.display.value, confirming);
            } finally {
              release.last.complete();
              await next;
            }
            expect(access.display.value.deviceId, second.address.deviceId);
            expect(access.display.value.phase, PairingPhase.paired);
            expect(other.listDevices().single.pairingId, secondId);
          }
          expect(
            f.phone.listDevices().any(
              (d) => d.pairingId == firstId && d.phase == PairingPhase.paired,
            ),
            isTrue,
          );
        } finally {
          if (!release.first.isCompleted) release.first.complete();
          await old;
        }
      },
    );
  }

  test(
    'mobile app restores a persisted attempt and retries a lost real confirmation',
    () async {
      final f = fixture;
      await f.mobile.dispose();
      f.mobile = await f.bootPhone(verifyAppAccount: true);
      final attempt = await ready(
        f.mobile.phoneAccessClient!,
        f.host,
        f.address,
      );
      await f.mobile.dispose();
      f.mobile = await f.bootPhone(verifyAppAccount: true);
      final access = f.mobile.phoneAccessClient!;
      await access.resume(f.address);
      expect(access.display.value.attemptId, attempt);
      expect(access.display.value.phase, PairingPhase.ready);
      f.offline = true;
      await access.confirm();
      expect(access.display.value.problem, PairingError.unavailable);
      expect(access.display.value.phase, PairingPhase.ready);
      expect(f.host.listDevices(), isEmpty);
      f.offline = false;
      f.afterResponse = (method) async {
        if (method == 'finish') {
          throw const PairingException(PairingError.unavailable);
        }
      };
      await access.confirm();
      expect(access.display.value.problem, PairingError.unavailable);
      expect(access.display.value.attemptId, attempt);
      expect(f.host.listDevices().single.pairingId, attempt);
      f.afterResponse = null;
      await access.confirm();
      expect(access.display.value.problem, isNull);
      expect(access.display.value.phase, PairingPhase.paired);
      expect(access.display.value.attemptId, attempt);
      expect(f.host.listDevices(), hasLength(1));
    },
  );

  test(
    'application host publishes real peer withdrawal and replaces the invite immediately',
    () async {
      final f = fixture;
      f.phoneIdentity = (subject: 'entry-phone', generation: '1', account: '7');
      final secrets = Memory();
      await secrets.write('account.session', 'isolated-session');
      final app = await V3AppServices.bootstrap(
        directory: Directory('${f.root.path}/entry'),
        home: f.root,
        secrets: secrets,
        client: MockClient((request) async {
          final data = switch (request.url.path) {
            '/v1/users/current' => {
              'user': {'id': 7},
              'control': {},
            },
            '/v1/users/quota' => {'total': 0, 'details': []},
            _ => fail('Unexpected account request'),
          };
          return http.Response(jsonEncode(data), 200);
        }),
        phoneAccessHost: (account, _) => PhoneAccessHostOptions(
          pairing: PairingHostOptions(
            deviceId: certificates.id('desktop'),
            identity: () => account.signedIn && account.user?.user.id == 7
                ? (
                    subject: 'desktop',
                    generation: '${account.sessionEpoch}',
                    account: '7',
                  )
                : null,
            peerIdentity: (id) =>
                id == certificates.id('phone') ? f.phoneIdentity : null,
            directory: (id) => f.directoryGrants[id],
            now: () => f.now,
          ),
          projectIds: () => ['public-project', 'missing-project'],
          securityContext: certificates.context('desktop'),
        ),
      );
      addTearDown(app.dispose);
      await app.credentialsReady;
      expect(app.account.user?.user.id, 7);
      final service = app.phoneAccessHost!;
      final changes = <PairingInvitationPhase?>[];
      service.addListener(() => changes.add(service.invitation?.phase));
      expect(service.sharing, isFalse);
      await service.setSharing(true);
      await service.createInvite();
      final offer = service.invitation!.offer!;
      expect(service.projects.map((p) => p.id), ['public-project']);
      final pending = await f.phone.accept(
        offer.address,
        code: offer.code,
        offerId: offer.id,
      );
      expect(service.invitation?.attempt?.pairingId, pending.pairingId);
      await service.confirmRequest(pending.pairingId, {'public-project'});
      expect(service.invitation?.phase, PairingInvitationPhase.awaitingPhone);
      await f.phone.cancel(offer.address.deviceId);
      expect(service.invitation?.phase, PairingInvitationPhase.cancelled);
      expect(service.invitation?.offer, isNull);
      expect(service.invitation?.attempt, isNull);
      expect(service.devices, isEmpty);
      await expectLater(
        f.phone.accept(offer.address, code: offer.code, offerId: offer.id),
        _fails(PairingError.cancelled),
      );

      await service.createInvite();
      final next = service.invitation!.offer!;
      expect(next.id, isNot(offer.id));
      await expectLater(
        f.phone.accept(next.address, code: offer.code, offerId: offer.id),
        _fails(PairingError.expired),
      );
      await expectLater(
        f.phone.accept(next.address, code: offer.code),
        _fails(PairingError.wrongCode),
      );
      final received = await f.phone.accept(
        next.address,
        code: next.code,
        offerId: next.id,
      );
      expect(service.invitation?.attempt?.pairingId, received.pairingId);
      f.now = next.expiresAt;
      expect(service.invitation?.phase, PairingInvitationPhase.expired);
      expect(service.invitation?.offer, isNull);
      await expectLater(
        service.confirmRequest(received.pairingId, {'public-project'}),
        _fails(PairingError.expired),
      );
      app.pairingHost!.refreshInvitation();
      expect(
        changes,
        containsAllInOrder([
          PairingInvitationPhase.available,
          PairingInvitationPhase.awaitingComputer,
          PairingInvitationPhase.awaitingPhone,
          PairingInvitationPhase.cancelled,
          PairingInvitationPhase.available,
          PairingInvitationPhase.awaitingComputer,
          PairingInvitationPhase.expired,
        ]),
      );
      await service.createInvite();
      final address = service.invitation!.offer!.address;
      final scope = service.scope;
      await app.account.logout();
      expect(service.scope, isNot(scope));
      expect(service.sharing, isFalse);
      expect(service.invitation, isNull);
      await waitForListenerToClose(address);
    },
  );

  for (final ended in ['phone', 'desktop', 'expired']) {
    for (final action in ['confirm', 'cancel']) {
      test(
        'review: $ended then replace, late $action must not affect the new invitation',
        () async {
          final f = fixture;
          f.phoneIdentity = (
            subject: 'entry-phone',
            generation: '1',
            account: '7',
          );
          final secrets = Memory();
          await secrets.write('account.session', 'isolated-session');
          final app = await V3AppServices.bootstrap(
            directory: Directory('${f.root.path}/entry'),
            home: f.root,
            secrets: secrets,
            client: MockClient((request) async {
              final data = switch (request.url.path) {
                '/v1/users/current' => {
                  'user': {'id': 7},
                  'control': {},
                },
                '/v1/users/quota' => {'total': 0, 'details': []},
                _ => fail('Unexpected account request'),
              };
              return http.Response(jsonEncode(data), 200);
            }),
            phoneAccessHost: (account, _) => PhoneAccessHostOptions(
              pairing: PairingHostOptions(
                deviceId: certificates.id('desktop'),
                identity: () => account.signedIn && account.user?.user.id == 7
                    ? (
                        subject: 'desktop',
                        generation: '${account.sessionEpoch}',
                        account: '7',
                      )
                    : null,
                peerIdentity: (id) =>
                    id == certificates.id('phone') ? f.phoneIdentity : null,
                directory: (id) => f.directoryGrants[id],
                now: () => f.now,
              ),
              projectIds: () => ['public-project', 'missing-project'],
              securityContext: certificates.context('desktop'),
            ),
          );
          addTearDown(app.dispose);
          await app.credentialsReady;
          expect(app.account.user?.user.id, 7);
          final service = app.phoneAccessHost!;
          expect(service.sharing, isFalse);
          await service.setSharing(true);
          await service.createInvite();
          final offer = service.invitation!.offer!;
          expect(service.projects.map((p) => p.id), ['public-project']);

          final previous = f.phone.beginAccept(
            offer.address,
            code: offer.code,
            offerId: offer.id,
          );
          await previous.result;
          final capturedRequest = service.invitation!.attempt!.pairingId;
          if (ended == 'phone') {
            await previous.cancel();
          } else if (ended == 'desktop') {
            await service.cancelInvite();
          } else {
            f.now = offer.expiresAt;
            app.pairingHost!.refreshInvitation();
          }
          expect(service.invitation!.attempt, isNull);
          expect(service.invitation!.offer, isNull);
          await service.createInvite();
          final next = service.invitation!.offer!;
          expect(next.id != offer.id && next.code != offer.code, isTrue);
          // The peer has not polled since the desktop retired the first invite.
          final replacement = f.phone.beginAccept(
            next.address,
            code: next.code,
            offerId: next.id,
          );
          await replacement.result;
          expect(replacement.id, isNot(previous.id));
          await expectLater(
            f.phone.accept(offer.address, code: offer.code, offerId: offer.id),
            _fails(PairingError.expired),
          );
          expect(f.phone.listDevices().single.pairingId, replacement.id);
          expect(
            service.invitation!.phase,
            PairingInvitationPhase.awaitingComputer,
          );
          if (action == 'cancel') {
            await previous.cancel();
          } else {
            await expectLater(
              service.confirmRequest(capturedRequest, {'public-project'}),
              _fails(PairingError.unauthorized),
            );
          }
          expect(
            service.invitation!.phase,
            PairingInvitationPhase.awaitingComputer,
          );
          expect(service.invitation!.attempt!.pairingId, replacement.id);
          expect(service.devices, isEmpty);
          await replacement.cancel();
        },
      );
    }
  }

  test('manual entry recovers the same invitation after reopening', () async {
    final f = fixture;
    f.host.setEnabled(true);
    final offer = f.host.offer(f.address);
    f.afterResponse = (method) async {
      if (method == 'accept') {
        throw const PairingException(PairingError.unavailable);
      }
    };
    final first = f.phone.beginAccept(f.address, code: offer.code);
    await expectLater(first.result, _fails(PairingError.unavailable));
    expect(f.host.pendingAttempt, first.id);
    await f.mobile.dispose();
    f.mobile = await f.bootPhone();
    f.afterResponse = null;

    final wrong = offer.code == '000000' ? '000001' : '000000';
    await expectLater(
      f.phone.accept(f.address, code: wrong),
      _fails(PairingError.wrongCode),
    );
    expect(f.phone.listDevices().single.pairingId, first.id);
    final retry = await f.phone.accept(f.address, code: offer.code);
    expect(retry.pairingId, first.id);
    expect(f.host.pendingAttempt, first.id);
  });

  test(
    'manual lookup cannot submit against an invitation that rotated',
    () async {
      final f = fixture;
      f.host.setEnabled(true);
      final offer = f.host.offer(f.address);
      f.afterResponse = (method) async {
        if (method == 'invitation') f.host.offer(f.address);
      };
      await expectLater(
        f.phone.accept(f.address, code: offer.code),
        _fails(PairingError.expired),
      );
      expect(f.host.invitation!.phase, PairingInvitationPhase.available);
      expect(f.phone.listDevices(), isEmpty);
    },
  );

  test('manual entry replaces an old invitation after reopening', () async {
    final f = fixture;
    f.host.setEnabled(true);
    final offer = f.host.offer(f.address);
    final first = await f.phone.accept(f.address, code: offer.code);
    await f.host.cancel(offer.id);
    await f.mobile.dispose();
    f.mobile = await f.bootPhone();
    final next = f.host.offer(f.address);
    final transport = loopbackPairingTransport(certificates.context('phone'));
    await expectLater(
      transport(f.address, {
        'v': 1,
        'method': 'accept',
        'attempt': first.pairingId,
        'offer': next.id,
        'code': next.code,
      }),
      _fails(PairingError.invalidRequest),
    );
    final replacement = await f.phone.accept(f.address, code: next.code);
    expect(replacement.pairingId, isNot(first.pairingId));
    expect(
      () => f.host.confirm(first.pairingId, ['public-project']),
      _fails(PairingError.unauthorized),
    );
    await transport(f.address, {
      'v': 1,
      'method': 'cancel',
      'attempt': first.pairingId,
    });
    expect(f.host.pendingAttempt, replacement.pairingId);
    expect(f.host.invitation!.phase, PairingInvitationPhase.awaitingComputer);
    expect(f.host.listDevices(), isEmpty);
  });

  for (final restart in [false, true]) {
    test(
      restart
          ? 'account-switch cancellation survives reopening and retries until the original peer returns'
          : 'account-switch cancellation rejects a finish delivered after the original owner returns',
      () async {
        final f = fixture;
        f.host.setEnabled(true);
        final offer = f.host.offer(f.address);
        final attempt = f.phone.beginAccept(f.address, code: offer.code);
        await attempt.result;
        f.host.confirm(attempt.id, ['public-project']);
        await f.phone.refresh(f.address);

        final arrived = Completer<void>();
        final release = Completer<void>();
        final replies = <String>[];
        f.afterResponse = (method) async {
          replies.add(method);
          if (method == 'finish') {
            arrived.complete();
            await release.future;
          }
        };
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        final result = expectLater(
          f.phone.confirm(f.address),
          _fails(restart ? PairingError.unauthorized : PairingError.cancelled),
        );
        await arrived.future;
        expect(f.host.listDevices().single.pairingId, attempt.id);
        final requests = f.requests;
        f.phoneIdentity = _otherPhone;
        f.peers[f.certificates.id('phone')] = _otherPhone;
        await attempt.cancel();
        await attempt.cancel();
        expect(f.requests, requests);
        expect(f.phone.listDevices(), isEmpty);

        if (restart) {
          release.complete();
          await result;
          await f.mobile.dispose();
          f.mobile = await f.bootPhone();
          expect(f.phone.listDevices(), isEmpty);
          await f.server.close();
          await f.desktop.dispose();
          await f.bootHost();
          f.host.setEnabled(true);
        }

        f.phoneIdentity = _phone;
        expect(f.phone.listDevices().single.pairingId, attempt.id);
        expect(
          f.phone.listDevices().single.phase,
          PairingPhase.revocationPending,
        );
        if (!restart) {
          release.complete();
          await result;
        }
        await expectLater(
          f.phone.confirm(f.address),
          _fails(PairingError.cancelled),
        );
        await expectLater(
          f.phone.listProjects(f.address),
          _fails(PairingError.unauthorized),
        );

        if (restart) {
          f.offline = true;
          await expectLater(
            f.phone.refresh(f.address),
            _fails(PairingError.revoked),
          );
          f.offline = false;
          // The server still sees a different generation of the same account.
          // It cannot acknowledge removal of the original grant.
          f.peers[f.certificates.id('phone')] = (
            subject: 'phone',
            generation: '2',
            account: 'alice',
          );
          await expectLater(
            f.phone.refresh(f.address),
            _fails(PairingError.revoked),
          );
          expect(
            f.phone.listDevices().single.phase,
            PairingPhase.revocationPending,
          );
          expect(f.host.listDevices().single.pairingId, attempt.id);
        }

        f.peers[f.certificates.id('phone')] = _phone;
        await expectLater(
          f.phone.refresh(f.address),
          _fails(PairingError.revoked),
        );
        expect(replies, ['finish', 'cancel']);
        expect(f.host.listDevices(), isEmpty);
        expect(f.phone.listDevices(), isEmpty);
        await expectLater(
          f.phone.listProjects(f.address),
          _fails(PairingError.revoked),
        );

        f.afterResponse = null;
        final fresh = await f.pair(f.phone);
        await attempt.cancel();
        expect(f.host.listDevices().single.pairingId, fresh.pairingId);
        expect(f.phone.listDevices().single, fresh);
      },
    );
  }

  test(
    'the original handle cancels an in-flight retry after switching identities',
    () async {
      final f = fixture;
      f.host.setEnabled(true);
      final offer = f.host.offer(f.address);
      f.afterResponse = (method) async {
        if (method == 'accept') {
          throw const PairingException(PairingError.unavailable);
        }
      };
      final original = f.phone.beginAccept(f.address, code: offer.code);
      await expectLater(original.result, _fails(PairingError.unavailable));
      final arrived = Completer<void>();
      final release = Completer<void>();
      f.afterResponse = (method) async {
        if (method == 'accept') {
          arrived.complete();
          await release.future;
        }
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final attempt = f.phone.beginAccept(f.address, code: offer.code);
      final result = expectLater(
        attempt.result,
        _fails(PairingError.cancelled),
      );
      await arrived.future;
      expect(attempt.id, original.id);
      final requests = f.requests;
      f.phoneIdentity = _otherPhone;
      f.peers[f.certificates.id('phone')] = _otherPhone;
      await original.cancel();
      expect(f.requests, requests);
      expect(f.phone.listDevices(), isEmpty);
      f.phoneIdentity = _phone;
      f.peers[f.certificates.id('phone')] = _phone;
      expect(
        f.phone.listDevices().single.phase,
        PairingPhase.revocationPending,
      );
      await expectLater(
        f.phone.refresh(f.address),
        _fails(PairingError.revoked),
      );
      expect(f.requests, requests);
      expect(f.host.pendingAttempt, attempt.id);
      release.complete();
      await result;
      expect(f.host.pendingAttempt, isNull);
      expect(f.host.listDevices(), isEmpty);
      expect(f.phone.listDevices(), isEmpty);
    },
  );

  test(
    'QR and explicit desktop approval reach only selected projects, including after reopening both apps',
    () async {
      final f = fixture;
      expect(f.host.enabled, isFalse);
      expect(() => f.host.offer(f.address), _fails(PairingError.disabled));
      expect(f.desktop.pairingClient, isNull);
      expect(f.mobile.pairingHost, isNull);
      f.host.setEnabled(true);
      final offer = f.host.offer(f.address);
      final scanned = PairingOffer.fromQr(offer.qr);
      expect(scanned.address, f.address);
      expect(scanned.expiresAt, f.now.add(const Duration(minutes: 5)));
      final attempt = f.phone.beginAccept(
        scanned.address,
        code: scanned.code,
        offerId: scanned.id,
      );
      final pending = await attempt.result;
      expect(pending.phase, PairingPhase.awaitingComputer);
      expect(f.host.pendingAttempt, pending.pairingId);
      expect(f.host.listDevices(), isEmpty);
      await expectLater(
        f.phone.confirm(f.address),
        _fails(PairingError.awaitingConfirmation),
      );
      await expectLater(
        f.phone.listProjects(f.address),
        _fails(PairingError.unauthorized),
      );
      expect(
        () => f.host.confirm(pending.pairingId, ['unknown']),
        _fails(PairingError.unauthorized),
      );
      f.host.confirm(pending.pairingId, ['public-project']);
      expect((await f.phone.refresh(f.address)).phase, PairingPhase.ready);
      expect(f.host.listDevices(), isEmpty);
      final paired = await f.phone.confirm(f.address);
      expect(paired.phase, PairingPhase.paired);
      expect(f.host.listDevices().single.pairingId, paired.pairingId);
      expect(await f.phone.listProjects(f.address), [
        (id: 'public-project', name: 'public-project'),
      ]);
      await attempt.cancel();
      expect((await f.phone.confirm(f.address)).pairingId, paired.pairingId);
      await f.server.close();
      await f.desktop.dispose();
      await f.mobile.dispose();
      await f.bootHost();
      f.mobile = await f.bootPhone();
      expect(f.host.enabled, isFalse);
      expect(f.host.listDevices().single.pairingId, paired.pairingId);
      await expectLater(
        f.phone.listProjects(f.address),
        _fails(PairingError.disabled),
      );
      f.host.setEnabled(true);
      expect((await f.phone.refresh(f.address)).pairingId, paired.pairingId);
      expect(
        (await f.phone.listProjects(f.address)).single.id,
        'public-project',
      );
    },
  );

  test(
    'manual entry bounds wrong codes and expires or consumes an invite',
    () async {
      final f = fixture;
      f.host.setEnabled(true);
      final offer = f.host.offer(f.address);
      final wrong = offer.code == '000000' ? '000001' : '000000';
      for (var i = 0; i < 4; i++) {
        await expectLater(
          f.phone.accept(f.address, code: wrong),
          _fails(PairingError.wrongCode),
        );
      }
      await expectLater(
        f.phone.accept(f.address, code: wrong),
        _fails(PairingError.attemptsExhausted),
      );
      await expectLater(
        f.phone.accept(f.address, code: offer.code),
        _fails(PairingError.attemptsExhausted),
      );
      expect(f.host.pendingAttempt, isNull);
      final next = f.host.offer(f.address);
      f.now = next.expiresAt;
      await expectLater(
        f.phone.accept(f.address, code: next.code, offerId: next.id),
        _fails(PairingError.expired),
      );
      final spare = await f.bootPhone(name: 'spare');
      addTearDown(spare.dispose);
      final fresh = f.host.offer(f.address);
      final pending = await f.phone.accept(f.address, code: fresh.code);
      await expectLater(
        spare.pairingClient!.accept(f.address, code: fresh.code),
        _fails(PairingError.occupied),
      );
      f.host.confirm(pending.pairingId, ['public-project']);
      await f.phone.refresh(f.address);
      await f.phone.confirm(f.address);
      await expectLater(
        spare.pairingClient!.accept(f.address, code: fresh.code),
        _fails(PairingError.cancelled),
      );
      expect(
        () => PairingOffer.fromQr(
          fresh.qr.replace(query: '${fresh.qr.query}&code=000000'),
        ),
        _fails(PairingError.invalidRequest),
      );
    },
  );

  test(
    'desktop cancellation, share-off and phone cancellation reject late results',
    () async {
      final f = fixture;
      f.host.setEnabled(true);
      final first = f.host.offer(f.address);
      await f.phone.accept(f.address, code: first.code);
      await f.host.cancel(first.id);
      await expectLater(
        f.phone.refresh(f.address),
        _fails(PairingError.cancelled),
      );

      final second = f.host.offer(f.address);
      await f.phone.accept(f.address, code: second.code);
      f.host.setEnabled(false);
      await expectLater(
        f.phone.refresh(f.address),
        _fails(PairingError.disabled),
      );
      f.host.setEnabled(true);
      await expectLater(
        f.phone.refresh(f.address),
        _fails(PairingError.cancelled),
      );

      final early = f.host.offer(f.address);
      final requests = f.requests;
      final immediate = f.phone.beginAccept(f.address, code: early.code);
      final earlyRejection = expectLater(
        immediate.result,
        _fails(PairingError.cancelled),
      );
      await immediate.cancel();
      await earlyRejection;
      expect(f.requests, requests);
      expect(f.host.pendingAttempt, isNull);

      final third = f.host.offer(f.address);
      final received = Completer<void>();
      final release = Completer<void>();
      f.afterResponse = (method) async {
        if (method == 'accept') {
          received.complete();
          await release.future;
        }
      };
      final accept = f.phone.beginAccept(f.address, code: third.code);
      final rejected = expectLater(
        accept.result,
        _fails(PairingError.cancelled),
      );
      await received.future;
      expect(f.host.incomingAttempt?.pairingId, accept.id);
      await accept.cancel();
      release.complete();
      await rejected;
      expect(f.phone.listDevices(), isEmpty);
      expect(f.host.pendingAttempt, isNull);
      expect(f.host.listDevices(), isEmpty);
    },
  );

  test(
    'lost confirmation replay reconciles the same grant and cancellation revokes a late finish',
    () async {
      final f = fixture;
      f.host.setEnabled(true);
      final invite = f.host.offer(f.address);
      final pending = await f.phone.accept(f.address, code: invite.code);
      f.host.confirm(pending.pairingId, ['public-project']);
      await f.phone.refresh(f.address);
      f.afterResponse = (method) async {
        if (method == 'finish') {
          throw const PairingException(PairingError.unavailable);
        }
      };
      await expectLater(
        f.phone.confirm(f.address),
        _fails(PairingError.unavailable),
      );
      expect(f.host.listDevices().single.pairingId, pending.pairingId);
      expect(f.phone.listDevices().single.phase, PairingPhase.ready);
      f.afterResponse = null;
      expect((await f.phone.confirm(f.address)).pairingId, pending.pairingId);
      await f.phone.revoke(f.address.deviceId);

      final next = f.host.offer(f.address);
      final nextPending = await f.phone.accept(f.address, code: next.code);
      f.host.confirm(nextPending.pairingId, ['public-project']);
      await f.phone.refresh(f.address);
      final finished = Completer<void>();
      final release = Completer<void>();
      f.afterResponse = (method) async {
        if (method == 'finish') {
          finished.complete();
          await release.future;
        }
      };
      final result = f.phone.confirm(f.address);
      final rejected = expectLater(result, _fails(PairingError.cancelled));
      await finished.future;
      await f.phone.cancel(f.address.deviceId);
      release.complete();
      await rejected;
      expect(f.host.listDevices(), isEmpty);
      expect(f.phone.listDevices(), isEmpty);
    },
  );

  test(
    'offline removal persists and synchronizes, desktop revocation affects only the selected phone',
    () async {
      final f = fixture;
      final spare = await f.bootPhone(name: 'spare');
      addTearDown(spare.dispose);
      final a = await f.pair(f.phone);
      final b = await f.pair(spare.pairingClient!);
      f.offline = true;
      await f.phone.revoke(f.address.deviceId);
      expect(
        f.phone.listDevices().single.phase,
        PairingPhase.revocationPending,
      );
      await f.mobile.dispose();
      f.mobile = await f.bootPhone();
      await expectLater(
        f.phone.listProjects(f.address),
        _fails(PairingError.unauthorized),
      );
      expect(f.host.listDevices().length, 2);
      f.offline = false;
      await expectLater(
        f.phone.refresh(f.address),
        _fails(PairingError.revoked),
      );
      expect(f.phone.listDevices(), isEmpty);
      expect(f.host.listDevices().single.pairingId, b.pairingId);
      expect(
        (await spare.pairingClient!.listProjects(f.address)).single.id,
        'public-project',
      );
      final pairedAgain = await f.pair(f.phone);
      expect(pairedAgain.pairingId, isNot(a.pairingId));
      await f.host.revoke(b.pairingId);
      await expectLater(
        spare.pairingClient!.listProjects(f.address),
        _fails(PairingError.revoked),
      );
      expect(f.host.listDevices().single.pairingId, pairedAgain.pairingId);
    },
  );

  test(
    'per-request project binding rejects revoked grants, resource replacement and a symlink',
    () async {
      final f = fixture;
      await f.pair(f.phone);
      final original = f.directoryGrants.remove('public-project')!;
      expect(await f.phone.listProjects(f.address), isEmpty);
      f.directoryGrants['public-project'] = PairingDirectory(
        original.name,
        original.canonicalPath,
        'replacement',
      );
      expect(await f.phone.listProjects(f.address), isEmpty);
      f.directoryGrants['public-project'] = original;
      final directory = Directory(original.canonicalPath);
      final moved = await directory.rename('${directory.path}-old');
      final shortcut = await Link(directory.path).create(moved.path);
      expect(await f.phone.listProjects(f.address), isEmpty);
      await shortcut.delete();
      await moved.rename(directory.path);
      expect(
        (await f.phone.listProjects(f.address)).single.id,
        'public-project',
      );
    },
  );

  test(
    'trusted TLS binds device and account, pin mismatch and missing client certificates fail',
    () async {
      final f = fixture;
      f.host.setEnabled(true);
      final invite = f.host.offer(f.address);
      final wrongPin = (
        host: f.address.host,
        port: f.address.port,
        deviceId: certificates.id('spare'),
      );
      await expectLater(
        f.phone.accept(wrongPin, code: invite.code),
        _fails(PairingError.unauthorized),
      );
      final request = {
        'v': 1,
        'method': 'accept',
        'attempt': 'fixture',
        'offer': invite.id,
        'code': invite.code,
      };
      await expectLater(
        loopbackPairingTransport(certificates.context('unknown'))(
          f.address,
          request,
        ),
        _fails(PairingError.unauthorized),
      );
      await expectLater(
        loopbackPairingTransport(certificates.context())(f.address, request),
        throwsA(isA<PairingException>()),
      );
      f.peers[certificates.id('spare')] = _otherPhone;
      await expectLater(
        loopbackPairingTransport(certificates.context('spare'))(
          f.address,
          request,
        ),
        _fails(PairingError.unauthorized),
      );
      expect(f.host.pendingAttempt, isNull);
      await f.pair(f.phone);
      final current = f.phone.listDevices().single;
      final impostor = loopbackPairingTransport(certificates.context('spare'));
      await expectLater(
        impostor(f.address, {
          'v': 1,
          'method': 'projects',
          'attempt': current.pairingId,
          'device': certificates.id('phone'),
        }),
        _fails(PairingError.unauthorized),
      );

      f.peers[certificates.id('spare')] = _secondPhone;
      await expectLater(
        impostor(f.address, {
          'v': 1,
          'method': 'projects',
          'attempt': current.pairingId,
        }),
        _fails(PairingError.revoked),
      );
      f.peers[certificates.id('phone')] = (
        subject: 'phone',
        generation: 'different',
        account: 'alice',
      );
      await expectLater(
        f.phone.listProjects(f.address),
        _fails(PairingError.revoked),
      );
      f.phoneIdentity = (
        subject: 'phone',
        generation: 'different',
        account: 'alice',
      );
      expect(f.phone.listDevices(), isEmpty);
      f.owner = (subject: 'desktop', generation: '2', account: 'alice');
      expect(f.host.listDevices(), isEmpty);
    },
  );

  test(
    'offline attempt retries with the same ID and drops a late project result after account switch',
    () async {
      final f = fixture;
      f.host.setEnabled(true);
      final invite = f.host.offer(f.address);
      f.offline = true;
      final first = f.phone.beginAccept(
        f.address,
        code: invite.code,
        offerId: invite.id,
      );
      await expectLater(first.result, _fails(PairingError.unavailable));
      f.offline = false;
      final retry = f.phone.beginAccept(
        f.address,
        code: invite.code,
        offerId: invite.id,
      );
      expect(retry.id, first.id);
      final pending = await retry.result;
      f.host.confirm(pending.pairingId, ['public-project']);
      await f.phone.refresh(f.address);
      await f.phone.confirm(f.address);
      final received = Completer<void>();
      final release = Completer<void>();
      f.afterResponse = (method) async {
        if (method == 'projects') {
          received.complete();
          await release.future;
        }
      };
      final query = f.phone.listProjects(f.address);
      final rejected = expectLater(query, _fails(PairingError.unauthorized));
      await received.future;
      f.phoneIdentity = _otherPhone;
      release.complete();
      await rejected;
      expect(f.phone.listDevices(), isEmpty);
    },
  );

  test(
    'removing one computer preserves a second computer under the same login',
    () async {
      final f = fixture;
      final a = await f.pair(f.phone);
      final other = LocalPairingHost(
        File('${f.root.path}/other/phones.json'),
        PairingHostOptions(
          deviceId: certificates.id('second-desktop'),
          identity: () => _desktop,
          peerIdentity: (id) => f.peers[id],
          directory: (_) => f.directoryGrants['private-project'],
          now: () => f.now,
        ),
      );
      addTearDown(other.close);
      final second = await LoopbackPairingServer.bind(
        other,
        certificates.context('second-desktop'),
      );
      addTearDown(second.close);
      other.setEnabled(true);
      final invite = other.offer(second.address);
      final b = await f.phone.accept(second.address, code: invite.code);
      other.confirm(b.pairingId, ['other-project']);
      await f.phone.refresh(second.address);
      await f.phone.confirm(second.address);
      expect(
        f.phone.listDevices().map((item) => item.pairingId),
        unorderedEquals([a.pairingId, b.pairingId]),
      );
      await f.phone.revoke(f.address.deviceId);
      expect(f.host.listDevices(), isEmpty);
      expect(f.phone.listDevices().single.address, second.address);
      expect(await f.phone.listProjects(second.address), [
        (id: 'other-project', name: 'private-project'),
      ]);
    },
  );

  test('verified local profiles can pair without account access', () async {
    final f = fixture;
    f.owner = (subject: 'desktop-local', generation: '1', account: null);
    f.phoneIdentity = (subject: 'phone-local', generation: '1', account: null);
    f.peers[certificates.id('phone')] = f.phoneIdentity;
    final private = f.directoryGrants['private-project']!;
    f.directoryGrants['private-project'] = PairingDirectory(
      private.name,
      private.canonicalPath,
      private.resourceId,
      account: 'alice',
    );
    f.host.setEnabled(true);
    final invite = f.host.offer(f.address);
    final pending = await f.phone.accept(f.address, code: invite.code);
    expect(
      () => f.host.confirm(pending.pairingId, ['private-project']),
      _fails(PairingError.unauthorized),
    );
    await f.phone.cancel(f.address.deviceId);
    await f.pair(f.phone);
    expect((await f.phone.listProjects(f.address)).single.id, 'public-project');
    f.owner = _desktop;
    expect(f.host.listDevices(), isEmpty);
    await expectLater(
      f.phone.listProjects(f.address),
      _fails(PairingError.unauthorized),
    );
  });
}
