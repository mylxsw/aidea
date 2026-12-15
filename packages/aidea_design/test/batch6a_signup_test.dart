import 'package:aidea_design/aidea_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('signup explains the password policy and links back to login ($brightness)', (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: AideaThemeData(brightness: brightness, density: AideaDensity.pointer).toMaterialTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: AideaAuthCard(
                initialMode: AideaAuthMode.signup,
                onSendCode: (_, _) {},
                onSubmit: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('设置密码（8–20 位，含字母和数字）'), findsOneWidget);
      final fields = find.byType(EditableText);
      await t.enterText(fields.first, 'person@example.org');
      await t.enterText(fields.at(1), '123456');
      await t.enterText(fields.at(2), 'example123');
      await t.tap(find.text('已有账号？直接登录'));
      await t.pumpAndSettle();
      expect(find.text('登录 AIdea'), findsOneWidget);
      expect(t.widget<EditableText>(fields).controller.text, 'person@example.org');
      await t.tap(find.text('创建账号'));
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(fields.at(1)).controller.text, isEmpty);
      expect(t.widget<EditableText>(fields.at(2)).controller.text, isEmpty);
    });
  }
}
