import 'package:flutter/widgets.dart';
import 'v3/app/web.dart' if (dart.library.io) 'v3/app/bootstrap.dart';
export 'v3/app/web.dart'
    if (dart.library.io) 'v3/app/bootstrap.dart'
    show AideaApp;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  bootstrap();
  runApp(createLaunchApp());
}
