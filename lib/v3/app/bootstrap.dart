import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:aidea_design/aidea_design.dart';
import '../ui/desktop.dart';
import 'services.dart';

Future<V3AppServices>? services;
AppLifecycleListener? _lifecycle;

void bootstrap() {
  if (!Platform.isMacOS && !Platform.isAndroid && !Platform.isIOS) return;
  services = Future<V3AppServices>.microtask(V3AppServices.bootstrap);
  services!.then<void>(
    (_) {},
    onError: (Object error, StackTrace stack) {
      if (kDebugMode) debugPrint('AIdea bootstrap failed: $error\n$stack');
    },
  );
  _lifecycle ??= AppLifecycleListener(
    onResume: () async {
      try {
        final app = await services;
        if (Platform.isMacOS) {
          app?.localSchedules?.wake();
        } else {
          app?.settings.refresh();
        }
      } catch (_) {
        debugPrint('AIdea settings unavailable on resume');
      }
    },
    onExitRequested: () async {
      try {
        await (await services)?.dispose();
      } catch (_) {
        debugPrint('AIdea service shutdown failed');
      } finally {
        _lifecycle?.dispose();
      }
      return AppExitResponse.exit;
    },
  );
}

class AideaApp extends StatefulWidget {
  const AideaApp({super.key});
  @override
  State<AideaApp> createState() => _AppState();
}

class _AppState extends State<AideaApp> {
  @override
  Widget build(BuildContext context) => _buildAttempt(services);

  Widget _buildAttempt(
    Future<V3AppServices>? attempt,
  ) => FutureBuilder<V3AppServices>(
    future: attempt,
    builder: (context, snapshot) {
      final app = snapshot.data;
      if (app == null) {
        // FutureBuilder retains the previous error while a new future waits.
        final failed =
            snapshot.hasError &&
            snapshot.connectionState == ConnectionState.done;
        final retrying = snapshot.hasError && !failed;
        ThemeData launchTheme(Brightness brightness) => AideaThemeData(
          brightness: brightness,
          density: AideaDensity.auto,
        ).toMaterialTheme();
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: snapshot.hasError ? launchTheme(Brightness.light) : null,
          darkTheme: snapshot.hasError ? launchTheme(Brightness.dark) : null,
          home: Scaffold(
            body: failed || retrying
                ? _LaunchRecovery(
                    onRetry: failed
                        ? () {
                            // Stale pointer, keyboard and semantics actions
                            // must not start another request before repaint.
                            if (!mounted || !identical(services, attempt)) {
                              return;
                            }
                            setState(bootstrap);
                          }
                        : null,
                  )
                : Center(
                    child: attempt == null
                        ? const Text('请使用 AIdea macOS 客户端')
                        : const AideaProgressRing(),
                  ),
          ),
        );
      }
      return ListenableBuilder(
        listenable: app.settings,
        builder: (context, _) {
          ThemeData theme(Brightness brightness) => AideaThemeData(
            brightness: brightness,
            density: app.capabilities.mobile
                ? AideaDensity.touch
                : AideaDensity.pointer,
            reducedTransparency: app.settings.reducedTransparency,
          ).toMaterialTheme();
          return MaterialApp(
            title: 'AIdea',
            debugShowCheckedModeBanner: false,
            theme: theme(Brightness.light),
            darkTheme: theme(Brightness.dark),
            themeMode: ThemeMode.values.byName(app.settings.appearance.name),
            // No AppBar sets this, so follow the app theme rather than the system.
            builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
              value: Theme.of(context).brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark,
              child: child!,
            ),
            home: Desktop(app),
          );
        },
      );
    },
  );
}

class _LaunchRecovery extends StatelessWidget {
  const _LaunchRecovery({required this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(AideaSpacing.s5),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: AideaSpacing.s3,
            children: [
              if (onRetry == null) const AideaProgressRing(),
              Flexible(
                child: SingleChildScrollView(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      onRetry == null ? '正在重试…' : 'AIdea 初始化失败，请重试。',
                      textAlign: TextAlign.center,
                      style: context.type.heading,
                    ),
                  ),
                ),
              ),
              if (onRetry != null) AideaButton('重试', onPressed: onRetry),
            ],
          ),
        ),
      ),
    ),
  );
}
