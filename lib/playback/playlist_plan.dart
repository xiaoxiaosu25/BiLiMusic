import 'dart:math';

import 'package:studio_player/studio_player.dart';

import 'models.dart';

/// The selection captures membership, order and pinned versions. Resolving
/// song details and audio is deferred until a window or track is needed.
typedef PlaylistOccurrence = ({
  String songId,
  String? memberId,
  String? pinnedVersionId,
});

class PlaylistPlan {
  PlaylistPlan({
    required this.title,
    required this.query,
    required this.sort,
    required this.order,
    required this.occurrences,
  });

  final String title;
  final String query;
  final String sort;
  final List<String> order;
  final Map<String, PlaylistOccurrence> occurrences;
  final List<String> _priority = [];
  final List<String> _history = [];
  int _historyIndex = -1;
  final List<String> _shuffle = [];
  final Set<String> _visited = {};
  int _shuffleCursor = 0;

  List<String> displayOrder(PlayMode mode) =>
      mode == PlayMode.shuffle ? _shuffle : order;

  void ensureShuffle(String? first) {
    if (_shuffle.isEmpty) startShuffle(first, markFirstVisited: true);
  }

  void restartFrom(String id, PlayMode mode) {
    _visited.clear();
    _shuffleCursor = 0;
    _history.clear();
    _historyIndex = -1;
    commit(id, mode, fromHistory: false);
  }

  void startShuffle(String? first, {bool markFirstVisited = false}) {
    _shuffle
      ..clear()
      ..addAll(order.where((id) => id != first))
      ..shuffle();
    if (first != null && order.contains(first)) _shuffle.insert(0, first);
    _visited.clear();
    _shuffleCursor = 0;
    if (markFirstVisited &&
        first != null &&
        _shuffle.isNotEmpty &&
        _shuffle.first == first) {
      _visited.add(first);
      _shuffleCursor = 1;
    }
  }

  List<String> window(
    String id,
    Iterable<QueueEntry<PlaybackItem>> retained,
    PlayMode mode,
  ) {
    final extraIds = retained
        .map((entry) => entry.id)
        .where((id) => !occurrences.containsKey(id))
        .toSet();
    final ordered = displayOrder(mode);
    final available = ordered
        .where((id) => occurrences.containsKey(id))
        .toList();
    final index = available.indexOf(id);
    final size = max<int>(
      0,
      min<int>(128, PlaybackQueue.maxEntries - extraIds.length),
    );
    final first = max<int>(0, index - min(16, size ~/ 4));
    final included = {...extraIds, ...available.skip(first).take(size)};
    return ordered.where(included.contains).toList();
  }

  void insert(String? after, Iterable<String> incoming, {required bool next}) {
    final ids = incoming.toList();
    final index = after == null ? -1 : order.indexOf(after);
    order.insertAll(next && index >= 0 ? index + 1 : order.length, ids);
    // Appended songs enter the remainder of this round. Play-next is a
    // separate priority and commit marks it visited in the same round.
    _shuffle.addAll(ids);
    if (next) _priority.insertAll(0, ids);
  }

  void move(String id, String? before, {required bool next}) {
    if (!order.remove(id)) return;
    final index = before == null ? -1 : order.indexOf(before);
    order.insert(index < 0 ? order.length : index, id);
    _priority.remove(id);
    if (next) _priority.insert(0, id);
  }

  void remove(String id) {
    order.remove(id);
    occurrences.remove(id);
    final index = _shuffle.indexOf(id);
    if (index >= 0) {
      _shuffle.removeAt(index);
      if (index < _shuffleCursor) _shuffleCursor--;
    }
    _visited.remove(id);
    _priority.remove(id);
  }

  String? next(
    String? current,
    PlayMode mode, {
    required bool natural,
    required Set<String> excluded,
  }) {
    for (final id in _priority) {
      if (!excluded.contains(id)) return id;
    }
    if (natural &&
        mode == PlayMode.singleLoop &&
        current != null &&
        !excluded.contains(current)) {
      return current;
    }
    if (mode == PlayMode.shuffle) {
      for (var i = _historyIndex + 1; i < _history.length; i++) {
        final id = _history[i];
        if (order.contains(id) && !excluded.contains(id)) return id;
      }
      for (var i = _shuffleCursor; i < _shuffle.length; i++) {
        final id = _shuffle[i];
        if (!_visited.contains(id) && !excluded.contains(id)) return id;
      }
      if (_shuffle.any(
        (id) => !_visited.contains(id) && !excluded.contains(id),
      )) {
        return null;
      }
      // The next round starts only once every surviving occurrence was played
      // or attempted during this advance. Keep the old round on a failed open.
      return _shuffle
              .where((id) => id != current && !excluded.contains(id))
              .firstOrNull ??
          (current != null && !excluded.contains(current) ? current : null);
    }
    for (var i = order.indexOf(current ?? '') + 1; i < order.length; i++) {
      if (!excluded.contains(order[i])) return order[i];
    }
    return mode == PlayMode.sequence
        ? null
        : order.where((id) => !excluded.contains(id)).firstOrNull;
  }

  String? previous(String? current, PlayMode mode) {
    for (var i = _historyIndex - 1; i >= 0; i--) {
      if (order.contains(_history[i])) return _history[i];
    }
    final ordered = mode == PlayMode.shuffle ? _shuffle : order;
    final index = ordered.indexOf(current ?? '');
    return index > 0 ? ordered[index - 1] : null;
  }

  void commit(
    String id,
    PlayMode mode, {
    required bool fromHistory,
    Iterable<String> skipped = const [],
  }) {
    _priority.remove(id);
    final skippedSet = skipped is Set<String> ? skipped : skipped.toSet();
    if (skippedSet.isNotEmpty) {
      _priority.removeWhere(skippedSet.contains);
    }
    if (mode == PlayMode.shuffle) {
      if (skippedSet.isNotEmpty) {
        for (final item in skippedSet) {
          if (_shuffle.contains(item)) _visited.add(item);
        }
      }
      if (!fromHistory && _visited.length >= _shuffle.length) {
        // Keep the stored permutation for repeatable selection after restart.
        _visited.clear();
        _shuffleCursor = 0;
      }
      if (_shuffle.contains(id)) _visited.add(id);
      while (_shuffleCursor < _shuffle.length &&
          _visited.contains(_shuffle[_shuffleCursor])) {
        _shuffleCursor++;
      }
    }
    if (fromHistory) {
      if (_historyIndex > 0) {
        final index = _history.lastIndexOf(id, _historyIndex - 1);
        if (index >= 0) {
          _historyIndex = index;
          return;
        }
      }
      if (_history.isEmpty || _history.first != id) {
        _history.insert(0, id);
        if (_history.length > PlaybackQueue.maxEntries) _history.removeLast();
      }
      _historyIndex = 0;
      return;
    }
    if (_historyIndex >= 0 && _history[_historyIndex] == id) return;
    if (_historyIndex + 1 < _history.length &&
        _history[_historyIndex + 1] == id) {
      _historyIndex++;
      return;
    }
    _history.removeRange(_historyIndex + 1, _history.length);
    _history.add(id);
    if (_history.length > PlaybackQueue.maxEntries) _history.removeAt(0);
    _historyIndex = _history.length - 1;
  }

  Map<String, Object?> toJson(Set<String> savedIds) {
    bool keep(String id) =>
        occurrences.containsKey(id) || savedIds.contains(id);
    return {
      'version': 1,
      'title': title,
      'query': query,
      'sort': sort,
      'order': order.where(keep).map((id) {
        final ref = occurrences[id];
        return ref == null
            ? [id]
            : [id, ref.songId, ref.memberId, ref.pinnedVersionId];
      }).toList(),
      if (_shuffle.isNotEmpty) 'shuffle': _shuffle.where(keep).toList(),
      if (_visited.isNotEmpty) 'visited': _visited.where(keep).toList(),
      'history': _history.where(keep).toList(),
      'historyIndex': _history.take(_historyIndex + 1).where(keep).length - 1,
      'priority': _priority.where(keep).toList(),
    };
  }

  static PlaylistPlan fromJson(Map raw, Set<String> activeIds) {
    if (raw['version'] != 1) throw const FormatException('歌单计划版本未知');
    final order = <String>[];
    final known = <String>{};
    final occurrences = <String, PlaylistOccurrence>{};
    for (final row in raw['order'] as List) {
      final fields = row as List;
      final id = fields.first as String;
      if (!known.add(id)) throw const FormatException('歌单计划存在重复身份');
      if (fields.length == 4) {
        occurrences[id] = (
          songId: fields[1] as String,
          memberId: fields[2] as String?,
          pinnedVersionId: fields[3] as String?,
        );
      } else if (fields.length != 1 || !activeIds.contains(id)) {
        throw const FormatException('歌单计划缺少队列项');
      }
      order.add(id);
    }
    if (order.isEmpty || !known.containsAll(activeIds)) {
      throw const FormatException('歌单计划与活动队列不一致');
    }
    final plan = PlaylistPlan(
      title: raw['title'] as String,
      query: raw['query'] as String,
      sort: raw['sort'] as String,
      order: order,
      occurrences: occurrences,
    );
    List<String> ids(String key) =>
        (raw[key] as List? ?? []).cast<String>().toList();
    final shuffle = ids('shuffle');
    if (shuffle.isNotEmpty &&
        (shuffle.length != known.length ||
            shuffle.toSet().length != known.length ||
            !known.containsAll(shuffle))) {
      throw const FormatException('歌单计划随机顺序损坏');
    }
    plan._shuffle.addAll(shuffle);
    plan._priority.addAll(ids('priority').where(known.contains));
    plan._visited.addAll(ids('visited').where(known.contains));
    plan._shuffleCursor = plan._shuffle.indexWhere(
      (id) => !plan._visited.contains(id),
    );
    if (plan._shuffleCursor < 0) plan._shuffleCursor = plan._shuffle.length;
    plan._history.addAll(ids('history'));
    plan._historyIndex = (raw['historyIndex'] as int).clamp(
      -1,
      plan._history.length - 1,
    );
    return plan;
  }
}
