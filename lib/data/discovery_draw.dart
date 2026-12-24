import 'dart:math';

typedef DiscoveryDrawHistory = ({int count, DateTime lastDrawn});
typedef _DrawCandidate<T> = ({T value, String key, double weight});

List<T> drawDiscoveryBatch<T>(
  Iterable<T> candidates,
  Map<String, DiscoveryDrawHistory> history, {
  required String Function(T) keyOf,
  String Function(T)? uniqueKeyOf,
  required Random random,
  required DateTime now,
  int count = 12,
}) {
  final fresh = <_DrawCandidate<T>>[];
  final seen = <_DrawCandidate<T>>[];
  for (final value in candidates) {
    final key = keyOf(value);
    final previous = history[key];
    final candidate = (
      value: value,
      key: uniqueKeyOf?.call(value) ?? key,
      weight: previous == null ? 0.0 : weightForHistory(previous, now),
    );
    (previous == null ? fresh : seen).add(candidate);
  }

  final selected = <T>[];
  while (selected.length < count && (fresh.isNotEmpty || seen.isNotEmpty)) {
    final chooseFresh =
        seen.isEmpty || (fresh.isNotEmpty && random.nextDouble() < 0.8);
    final candidate = chooseFresh
        ? fresh[random.nextInt(fresh.length)]
        : _drawSeen(seen, random);
    selected.add(candidate.value);
    fresh.removeWhere((item) => item.key == candidate.key);
    seen.removeWhere((item) => item.key == candidate.key);
  }
  return selected;
}

_DrawCandidate<T> _drawSeen<T>(
  List<_DrawCandidate<T>> candidates,
  Random random,
) {
  final total = candidates.fold(0.0, (sum, item) => sum + item.weight);
  var draw = random.nextDouble() * total;
  for (final candidate in candidates) {
    draw -= candidate.weight;
    if (draw < 0) return candidate;
  }
  return candidates.last;
}

double weightForHistory(DiscoveryDrawHistory history, DateTime now) {
  final age = max(0, now.difference(history.lastDrawn).inMinutes) / 1440;
  return (0.1 + age / (age + 7)) / sqrt(history.count + 1);
}
