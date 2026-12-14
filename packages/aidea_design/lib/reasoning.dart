enum AideaReasoning {
  off('关闭', 0),
  minimal('最少', .5),
  low('低', 1),
  auto('自动', 1.5),
  medium('中', 2),
  enabled('开启', 2),
  high('高', 3),
  always('始终开启', 2);

  const AideaReasoning(this.label, this.weight);
  final String label;
  final double weight;
}

extension AideaReasoningLevels on List<AideaReasoning> {
  AideaReasoning? nearest(AideaReasoning? requested) {
    if (isEmpty) return null;
    if (contains(requested)) return requested;
    final weight = requested?.weight ?? AideaReasoning.medium.weight;
    double distance(AideaReasoning x) => (x.weight - weight).abs();
    return reduce((a, b) => distance(a) <= distance(b) ? a : b);
  }
}
