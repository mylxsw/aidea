import 'package:flutter/widgets.dart';

class AideaGlassScope extends InheritedWidget {
  const AideaGlassScope({super.key, required super.child});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AideaGlassScope>() != null;
  @override
  bool updateShouldNotify(AideaGlassScope oldWidget) => false;
}
