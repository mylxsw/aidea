part of 'client.dart';

Json _object(Object? value) => value is Json ? value : const {};
List<dynamic> _array(Object? value) => value is List ? value : const [];
String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

typedef LocalAcpChoice = ({
  String id,
  String name,
  String? description,
  String? group,
});

class LocalAcpSelect {
  LocalAcpSelect._(this.id, this.current, List<LocalAcpChoice> choices)
    : choices = List.unmodifiable(choices);

  final String id, current;
  final List<LocalAcpChoice> choices;

  static LocalAcpSelect? _read(Json row) {
    final id = _text(row['id']);
    final current = _text(row['currentValue']);
    if (row['type'] != 'select' || id == null || current == null) return null;

    LocalAcpChoice? choice(Object? item, [String? group]) {
      if (item case {
        'value': String id,
        'name': String name,
      } when id.isNotEmpty) {
        return (
          id: id,
          name: name,
          description: _text(_object(item)['description']),
          group: group,
        );
      }
      return null;
    }

    final choices = <LocalAcpChoice>[];
    for (final item in _array(row['options'])) {
      if (item case {'name': String name, 'options': List children}) {
        choices.addAll(children.map((child) => choice(child, name)).nonNulls);
      } else if (choice(item) case final value?) {
        choices.add(value);
      }
    }
    return choices.isEmpty ? null : LocalAcpSelect._(id, current, choices);
  }
}

/// Only these standard ACP categories are model controls. A missing category
/// means the Agent owns its default and the Work composer hides that control.
class LocalAcpOptions {
  const LocalAcpOptions._({this.model, this.thoughtLevel, LocalAcpSelect? mode})
    : _mode = mode;

  final LocalAcpSelect? model, thoughtLevel;
  final LocalAcpSelect? _mode;

  static LocalAcpOptions _read(Object? raw) {
    LocalAcpSelect? model, thoughtLevel, mode;
    for (final row in _array(raw).whereType<Json>()) {
      switch (row['category']) {
        case 'model':
          model ??= LocalAcpSelect._read(row);
        case 'thought_level':
          thoughtLevel ??= LocalAcpSelect._read(row);
        case 'mode':
          mode ??= LocalAcpSelect._read(row);
      }
    }
    return LocalAcpOptions._(
      model: model,
      thoughtLevel: thoughtLevel,
      mode: mode,
    );
  }
}
