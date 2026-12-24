import 'dart:math';
export 'src/spectrum.dart';

enum PlayMode { sequence, shuffle, listLoop, singleLoop }

enum SleepAction { pause, stop, close }

class QueueEntry<T> {
  const QueueEntry({
    required this.id,
    required this.value,
    this.groupId,
    this.groupTitle,
  });
  final String id;
  final T value;
  final String? groupId;
  final String? groupTitle;
  QueueEntry<T> ungrouped() => QueueEntry(id: id, value: value);
}

class PlaybackQueue<T> {
  PlaybackQueue({Random? random}) : _random = random ?? Random();
  static const maxEntries = 500;
  final Random _random;
  final List<QueueEntry<T>> _items = [];
  final List<String> _history = [];
  final List<String> _priority = [];
  final Set<String> _visited = {};
  int _historyIndex = -1;
  String? currentId;
  PlayMode mode = PlayMode.sequence;
  bool groupShuffle = true;
  List<QueueEntry<T>> get items => List.unmodifiable(_items);
  int get currentIndex => _items.indexWhere((entry) => entry.id == currentId);
  QueueEntry<T>? get current => currentIndex >= 0 ? _items[currentIndex] : null;

  /// Transactional proposal with the same history, priority and group policy.
  /// Committing the copy never mutates the retained queue on a preparation failure.
  PlaybackQueue<T> copy() {
    final result = PlaybackQueue<T>(random: _random)
      ..mode = mode
      ..groupShuffle = groupShuffle
      ..currentId = currentId
      .._historyIndex = _historyIndex;
    result._items.addAll(_items);
    result._history.addAll(_history);
    result._priority.addAll(_priority);
    result._visited.addAll(_visited);
    return result;
  }

  String _unit(QueueEntry<T> entry) =>
      groupShuffle ? entry.groupId ?? entry.id : entry.id;

  void replace(Iterable<QueueEntry<T>> entries) {
    final incoming = entries.toList();
    if (incoming.length > maxEntries ||
        incoming.map((entry) => entry.id).toSet().length != incoming.length) {
      throw ArgumentError('队列最多 $maxEntries 项，每项身份必须独立');
    }
    _items
      ..clear()
      ..addAll(incoming);
    currentId = null;
    _priority.clear();
    _history.clear();
    _historyIndex = -1;
    _visited.clear();
  }

  void append(Iterable<QueueEntry<T>> entries, {bool next = false}) {
    final incoming = entries.toList();
    if (_items.length + incoming.length > maxEntries) {
      throw ArgumentError('队列最多 $maxEntries 项');
    }
    final known = _items.map((entry) => entry.id).toSet();
    if (incoming.any((entry) => !known.add(entry.id))) {
      throw ArgumentError('队列项身份重复');
    }
    if (next && currentIndex >= 0) {
      _items.insertAll(currentIndex + 1, incoming);
    } else {
      _items.addAll(incoming);
    }
    if (next) {
      _priority.insertAll(0, incoming.map((entry) => entry.id));
    }
  }

  void commit(String id, {bool fromHistory = false}) {
    final index = _items.indexWhere((entry) => entry.id == id);
    if (index < 0) throw ArgumentError('队列项已不存在');
    currentId = id;
    _priority.remove(id);
    if (!fromHistory &&
        _items.every((entry) => _visited.contains(_unit(entry)))) {
      _visited.clear();
    }
    _visited.add(_unit(_items[index]));
    if (fromHistory) {
      final previous = _history.lastIndexOf(id, max(0, _historyIndex - 1));
      if (previous >= 0) _historyIndex = previous;
    } else if (_historyIndex < 0 || _history[_historyIndex] != id) {
      if (_historyIndex + 1 < _history.length) {
        _history.removeRange(_historyIndex + 1, _history.length);
      }
      _history.add(id);
      if (_history.length > 500) _history.removeAt(0);
      _historyIndex = _history.length - 1;
    }
  }

  /// Proposes a candidate without changing the committed selection or history.
  /// A host may skip unavailable entries for one resolution pass using excluded
  /// and continue from afterId; failed priority entries cannot block that pass.
  String? next({
    bool natural = false,
    Set<String> excluded = const {},
    String? afterId,
  }) {
    if (_items.isEmpty) return null;
    final available = _items
        .where((entry) => !excluded.contains(entry.id))
        .toList();
    if (available.isEmpty) return null;
    final priority = _priority.where(
      (id) => !excluded.contains(id) && _items.any((entry) => entry.id == id),
    );
    if (priority.isNotEmpty) return priority.first;
    final cursor = afterId ?? currentId;
    final cursorIndex = _items.indexWhere((entry) => entry.id == cursor);
    if (cursorIndex < 0) return available.first.id;
    if (natural && mode == PlayMode.singleLoop && !excluded.contains(cursor)) {
      return cursor;
    }
    if (mode != PlayMode.shuffle) {
      for (var index = cursorIndex + 1; index < _items.length; index++) {
        if (!excluded.contains(_items[index].id)) return _items[index].id;
      }
      return [PlayMode.listLoop, PlayMode.singleLoop].contains(mode)
          ? available.first.id
          : null;
    }
    for (var index = _historyIndex + 1; index < _history.length; index++) {
      final id = _history[index];
      if (!excluded.contains(id) && _items.any((entry) => entry.id == id)) {
        return id;
      }
    }
    final active = _items[cursorIndex];
    if (groupShuffle && active.groupId != null) {
      final group = _items
          .where((entry) => entry.groupId == active.groupId)
          .toList();
      final index = group.indexWhere((entry) => entry.id == cursor);
      for (var next = index + 1; next < group.length; next++) {
        if (!excluded.contains(group[next].id)) return group[next].id;
      }
    }
    var candidates = available
        .where(
          (entry) =>
              !_visited.contains(_unit(entry)) && _unit(entry) != _unit(active),
        )
        .toList();
    if (candidates.isEmpty) {
      candidates = available
          .where((entry) => _unit(entry) != _unit(active))
          .toList();
    }
    if (candidates.isEmpty) return available.first.id;
    final units = candidates.map(_unit).toSet().toList();
    final unit = units[_random.nextInt(units.length)];
    return candidates.firstWhere((entry) => _unit(entry) == unit).id;
  }

  String? previous() {
    for (var index = _historyIndex - 1; index >= 0; index--) {
      if (_items.any((entry) => entry.id == _history[index])) {
        return _history[index];
      }
    }
    if (currentIndex > 0) return _items[currentIndex - 1].id;
    return null;
  }

  void move(String id, int newIndex, {bool next = false}) {
    final old = _items.indexWhere((entry) => entry.id == id);
    if (old < 0) return;
    final item = _items.removeAt(old).ungrouped();
    _items.insert(newIndex.clamp(0, _items.length), item);
    _priority.remove(id);
    if (next) _priority.insert(0, id);
  }

  void remove(String id) {
    _items.removeWhere((entry) => entry.id == id);
    _priority.remove(id);
    if (currentId == id) currentId = null;
  }

  void replaceValue(String id, T value) {
    final index = _items.indexWhere((entry) => entry.id == id);
    if (index < 0) return;
    final old = _items[index];
    _items[index] = QueueEntry(
      id: id,
      value: value,
      groupId: old.groupId,
      groupTitle: old.groupTitle,
    );
  }
}

class SleepPolicy {
  Duration? deadline;
  int? remainingTracks;
  bool currentTrack = false;
  Duration? durationRule;
  int? trackRule;
  SleepAction action = SleepAction.pause;
  bool get active => deadline != null || remainingTracks != null;
  void cancel() {
    deadline = null;
    remainingTracks = null;
    currentTrack = false;
    durationRule = null;
    trackRule = null;
  }

  void after(Duration duration, Duration monotonicNow, SleepAction chosen) {
    if (duration <= Duration.zero) throw ArgumentError('时长必须为正');
    deadline = monotonicNow + duration;
    remainingTracks = null;
    currentTrack = false;
    action = chosen;
    durationRule = duration;
    trackRule = null;
  }

  void afterTracks(int count, SleepAction chosen) {
    if (count < 1) throw ArgumentError('曲数必须为正');
    remainingTracks = count;
    deadline = null;
    currentTrack = false;
    action = chosen;
    durationRule = null;
    trackRule = count;
  }

  /// Follows the host's current item after manual selections; each natural
  /// completion still belongs to one independently identified queue member.
  void afterCurrent(SleepAction chosen) {
    afterTracks(1, chosen);
    currentTrack = true;
  }

  SleepAction? tick(Duration monotonicNow) {
    if (deadline != null && monotonicNow >= deadline!) {
      final selected = action;
      cancel();
      return selected;
    }
    return null;
  }

  SleepAction? completed({required bool natural}) {
    if (!natural || remainingTracks == null) return null;
    remainingTracks = remainingTracks! - 1;
    if (remainingTracks! <= 0) {
      final selected = action;
      cancel();
      return selected;
    }
    return null;
  }
}
