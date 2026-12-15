import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class BrokenMark extends CachingAssetBundle {
  BrokenMark({required this.decodeFailure});
  final bool decodeFailure;
  int attempted = 0;

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);

  @override
  Future<ui.ImmutableBuffer> loadBuffer(String key) async {
    if (key.endsWith('/providers/qwen.webp')) {
      attempted++;
      if (decodeFailure) return ui.ImmutableBuffer.fromUint8List(Uint8List.fromList([0, 1, 2]));
      throw FlutterError('Injected missing mark');
    }
    return rootBundle.loadBuffer(key);
  }
}

void main() {
  for (final (provider, decodeFailure) in [
    (AideaProvider.custom, false),
    (AideaProvider.qwen, false),
    (AideaProvider.qwen, true),
  ]) {
    testWidgets('provider fallback preserves layout and semantics: ${provider.name}/$decodeFailure', (
      t,
    ) async {
      final bundle = BrokenMark(decodeFailure: decodeFailure);
      final semantics = t.ensureSemantics();
      try {
        await t.pumpWidget(
          MaterialApp(
            theme: const AideaThemeData(
              brightness: Brightness.light,
              density: AideaDensity.pointer,
            ).toMaterialTheme(),
            home: DefaultAssetBundle(
              bundle: bundle,
              child: Scaffold(body: Center(child: AideaProviderMark(provider, size: 16))),
            ),
          ),
        );
        // The decode error completes on the engine's asset-loading path.
        for (var attempt = 0; attempt < 12; attempt++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await t.pump();
        }
        expect(bundle.attempted, provider == AideaProvider.custom ? 0 : 1);
        expect(find.byIcon(LucideIcons.server), findsOneWidget);
        expect(find.bySemanticsLabel(provider.label), findsOneWidget);
        expect(t.getSize(find.byType(AideaProviderMark)), const Size.square(16));
        expect(t.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }
  testWidgets('the provider menu accepts keyboard selection', (t) async {
    String? selected;
    await t.pumpWidget(
      MaterialApp(
        theme: const AideaThemeData(
          brightness: Brightness.light,
          density: AideaDensity.pointer,
        ).toMaterialTheme(),
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (anchor) => TextButton(
                onPressed: () async {
                  selected = await showAideaTrailingMenu(
                    anchor,
                    items: const [
                      AideaMenuEntry.header('用其他模型重试'),
                      AideaMenuEntry('Qwen', value: 'qwen'),
                      AideaMenuEntry('Custom', value: 'custom'),
                    ],
                    providers: const {'qwen': AideaProvider.qwen, 'custom': AideaProvider.custom},
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.byType(AideaProviderMark), findsNWidgets(2));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(selected, 'qwen');
    expect(find.byType(AideaProviderMark), findsNothing);
  });
}
