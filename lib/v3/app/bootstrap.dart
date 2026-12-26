import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:aidea_design/aidea_design.dart';
import '../ui/desktop.dart';
import '../ui/schedule_service.dart';
import 'services.dart';

Future<V3AppServices>? services;
AppLifecycleListener? _lifecycle;

void bootstrap() {
  if (!Platform.isMacOS && !Platform.isAndroid && !Platform.isIOS) return;
  services = V3AppServices.bootstrap();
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
  const AideaApp({super.key, this.schedules});
  final SchedulePageService? schedules;
  @override
  State<AideaApp> createState() => _AppState();
}

class _AppState extends State<AideaApp> {
  @override
  Widget build(BuildContext context) => FutureBuilder<V3AppServices>(
    future: services,
    builder: (context, snapshot) {
      final app = snapshot.data;
      if (app == null) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: snapshot.hasError
                  ? AideaButton(
                      '初始化失败，重试',
                      onPressed: () => setState(bootstrap),
                    )
                  : services == null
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
            home: Desktop(app, schedules: widget.schedules),
          );
        },
      );
    },
  );
}
