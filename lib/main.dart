import "v3/app/web.dart" if (dart.library.io) "v3/app/bootstrap.dart";
import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  bootstrap();
  runApp(const AideaApp());
}

class AideaApp extends StatelessWidget {
  const AideaApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
    title: 'AIdea',
    debugShowCheckedModeBanner: false,
    home: AideaDesignGallery(initialComponent: 'AideaThinkingBlock'),
  );
}
