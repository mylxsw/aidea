import 'package:flutter/material.dart';

void bootstrap() {}

Widget createLaunchApp() => const AideaApp();

class AideaApp extends StatelessWidget {
  const AideaApp({super.key});
  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(body: Center(child: Text('请使用 AIdea macOS 客户端'))),
  );
}
