import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/aidea_theme.dart';

enum AideaProvider {
  claude('Claude'),
  gpt('GPT'),
  gemini('Gemini'),
  grok('Grok'),
  deepSeek('DeepSeek'),
  qwen('Qwen'),
  kimi('Kimi'),
  glm('GLM'),
  doubao('豆包'),
  miniMax('MiniMax'),
  openRouter('OpenRouter'),
  custom('Custom');

  const AideaProvider(this.label);
  // The offline V3 prototype supplies eleven marks. Rasterized SVGs use
  // a 192 px source so package consumers need no SVG runtime.
  String? get asset => switch (this) {
    gpt => 'openai.png',
    deepSeek => 'deepseek.png',
    glm => 'zai.png',
    doubao => 'doubao.png',
    custom => null,
    _ => '${name.toLowerCase()}.webp',
  };
  bool get padded => switch (this) {
    claude || gemini || deepSeek || qwen => true,
    _ => false,
  };
  final String label;
}

class AideaProviderMark extends StatelessWidget {
  const AideaProviderMark(this.provider, {super.key, this.size});
  final AideaProvider provider;
  final double? size;
  @override
  Widget build(BuildContext context) {
    final side = size ?? (context.aidea.touch ? 24 : 20);
    final radius = BorderRadius.circular(side * .29);
    final file = provider.asset;
    final fallback = Icon(LucideIcons.server, size: side * .62, color: context.colors.labelSecondary);
    return Semantics(
      excludeSemantics: true,
      image: true,
      label: provider.label,
      child: Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          color: context.colors.fill,
          borderRadius: radius,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: const Color.fromRGBO(0, 0, 0, .12), width: .5),
        ),
        clipBehavior: Clip.antiAlias,
        child: file == null
            ? fallback
            : Image.asset(
                'assets/providers/$file',
                package: 'aidea_design',
                fit: provider.padded ? BoxFit.contain : BoxFit.cover,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, _, _) => fallback,
                frameBuilder: (_, image, frame, _) => frame == null
                    ? fallback
                    : ColoredBox(
                        color: Colors.white,
                        child: Padding(
                          padding: EdgeInsets.all(provider.padded ? side * .13 : 0),
                          child: image,
                        ),
                      ),
              ),
      ),
    );
  }
}
