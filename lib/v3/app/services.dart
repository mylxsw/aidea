import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:flutter_agent_harness/http_io.dart';
import 'package:path/path.dart' as p;
import '../account/controller.dart';
import '../agent/service.dart';
import '../capabilities/service.dart';
import '../models/router.dart';
import '../security/secret_store.dart';
import '../settings/store.dart';

class V3AppServices {
  V3AppServices._(
    this._native,
    this._http,
    this.settings,
    this.account,
    this.models,
    this.capabilities,
    this.agent,
  );
  final bool _native;
  final http.Client _http;
  final V3SettingsStore settings;
  final AccountController account;
  final ModelRouter models;
  final CapabilityService capabilities;
  final AgentService agent;

  static Future<V3AppServices> bootstrap({
    Directory? directory,
    Directory? home,
    http.Client? client,
    SecretStore? secrets,
    String apiBaseUrl = const String.fromEnvironment(
      'AIDEA_API_BASE_URL',
      defaultValue: 'https://ai-api.aicode.cc',
    ),
    String version = '2.0.0',
  }) async {
    // Apply the same HTTPS or loopback-only rule before restoring a login.
    ioTransport(apiBaseUrl);
    final root =
        directory ??
        Directory(
          p.join(
            (await MacSecretStore.channel.invokeMethod<String>('support'))!,
            'AIdea',
            'V3',
          ),
        );
    await root.create(recursive: true);
    final settings = V3SettingsStore(File(p.join(root.path, 'settings.json')));
    final store = secrets ?? MacSecretStore();
    final transport = client ?? http.Client();
    final account = AccountController(
      store,
      transport,
      Uri.parse(apiBaseUrl),
      version: version,
    );
    final models = ModelRouter(account, settings, store);
    final capabilities = CapabilityService(
      settings,
      store,
      home ?? Directory(Platform.environment['HOME']!),
      root,
    );
    final agent = AgentService(root, models, capabilities);
    if (directory == null) {
      // Keep background runs authorized until their last operation finishes.
      Future<void> sync() => MacSecretStore.channel.invokeMethod<void>(
        'directories',
        {
          ?settings.workspace,
          ...settings.skillDirectories,
          if (agent.selected case final String id) agent.info(id).workspace,
          ...agent.busyWorkspaces,
        }.toList(),
      );
      await sync();
      settings.addListener(sync);
      agent.addListener(sync);
    }
    await account.restore();
    return V3AppServices._(
      directory == null,
      transport,
      settings,
      account,
      models,
      capabilities,
      agent,
    );
  }

  Future<void>? _closing;
  Future<void> dispose() => _closing ??= _dispose();
  Future<void> _dispose() async {
    try {
      await Future.wait([
        agent.close(),
        capabilities.dispose(),
        settings.close(),
      ]);
    } finally {
      account.dispose();
      _http.close();
      if (_native) {
        await MacSecretStore.channel.invokeMethod<void>(
          'directories',
          <String>[],
        );
      }
    }
  }
}
