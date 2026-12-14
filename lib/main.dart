import 'package:aidea_design/gallery.dart';
import 'package:flutter/material.dart';

void main() => runApp(const AideaApp());

class AideaApp extends StatelessWidget {
  const AideaApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
    title: 'AIdea',
    debugShowCheckedModeBanner: false,
    home: AideaDesignGallery(initialComponent: 'AideaThinkingBlock'),
  );
}
