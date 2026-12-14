import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/widgets.dart';
import 'services.dart';

Future<V3AppServices>? services;
AppLifecycleListener? _lifecycle;

void bootstrap() {
  if (!Platform.isMacOS) return;
  services = V3AppServices.bootstrap();
  services!.ignore();
  _lifecycle = AppLifecycleListener(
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
