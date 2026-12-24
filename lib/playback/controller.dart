import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import '../data/library_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import 'audio_engine.dart';
import 'audio_focus.dart';
import 'models.dart';
import 'playlist_plan.dart';
import 'resolver.dart';
import 'playback_source.dart';
import 'startup_trace.dart';

class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required this.engine,
    required this.resolver,
    this.library,
    this.focus,
    this.startupBudget = const Duration(seconds: 36),
    this.onStartup,
    @visibleForTesting this.playbackElapsed,
  }) {
    _subscriptions.addAll([
      engine.positions.listen((value) {
        if (_transitioning || _seeking) return;
        final seekTarget = _pendingSeekPosition;
        if (seekTarget != null) {
          // Paused native seeks can emit both the old position and an earlier
          // packet. Keep the requested sample until decoding resumes past it.
          if (!wantsPlaying || value < seekTarget) return;
          _pendingSeekPosition = null;
        }
        final previousPosition = position;
        if (_awaitingProgress &&
            wantsPlaying &&
            _opened &&
            !_completed &&
            value > Duration.zero &&
            value > previousPosition) {
          _finishProgress();
        }
        position = value;
        if (_canWatchPlayback && value > previousPosition) {
          _observePlaybackProgress();
        }
        if (playing && buffering && value > previousPosition) {
          // Some backends (notably libmpv on remote streams) can emit a stale
          // buffering=true without a matching false once playback resumes.
          buffering = false;
          _changed();
        }
        if (committed != null && _opened && !auditioning && !_completed) {
          _recordResumeForLease(committed!, value, duration);
        }
        if ((value - _lastReported).inMilliseconds.abs() >= 120) {
          _lastReported = value;
          _progressChanged();
        }
      }),
      engine.durations.listen((value) {
        if (_transitioning) {
          _transitionDuration = value;
          return;
        }
        duration = value;
        _progressChanged();
      }),
      engine.bufferedPositions.listen((value) {
        if (_transitioning) {
          _transitionBuffer = value;
          return;
        }
        if (bufferedPosition == value) return;
        bufferedPosition = value;
        _progressChanged();
      }),
      engine.playing.listen((value) {
        if (playing == value) return;
        playing = value;
        _changed();
      }),
      engine.buffering.listen((value) {
        if (buffering == value) return;
        buffering = value;
        _changed();
      }),
      engine.completed.listen((value) {
        if (value &&
            !_transitioning &&
            !_disposed &&
            _opened &&
            wantsPlaying &&
            !_completed) {
          if (engine is NativeAudioEngine &&
              _remoteLease &&
              !_seeking &&
              !_manualEnd &&
              duration - position > const Duration(seconds: 4)) {
            _onPlaybackFailure(
              const SourceException('transport', '音频传输提前结束，请重试当前版本'),
            );
            return;
          }
          _completed = true;
          unawaited(_naturalCompletion(natural: !_manualEnd && !_seeking));
        }
      }),
      if (engine is AudioFailureEvents)
        (engine as AudioFailureEvents).runtimeFailures.listen(
          _onPlaybackFailure,
        )
      else
        engine.errors.where((value) => value.isNotEmpty).listen((_) {
          _onPlaybackFailure(const SourceException('transport', '音频传输中断'));
        }),
      if (focus != null) ...[
        focus!.interruptions.listen(_onFocusInterruption),
        focus!.becomingNoisy.listen((_) => _onBecomingNoisy()),
      ],
    ]);
    volume =
        library?.preference<num>('volume', 0.8).toDouble().clamp(0, 1) ?? 0.8;
    rate = library?.preference<num>('rate', 1).toDouble().clamp(0.5, 2) ?? 1;
    reloadPreferences(notify: false);
    _loadResumeState();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final action = sleep.tick(_clock.elapsed);
      if (action != null) unawaited(_sleepAction(action));
      if (sleep.deadline != null && sleepRemaining!.inSeconds != _sleepSecond) {
        _sleepSecond = sleepRemaining!.inSeconds;
        _sleepChanged();
      }
      _checkPlaybackProgress();
    });
  }
  final AudioEngine engine;
  // 12s for lookup, 6s for prefix and the original 18s native allowance.
  // Unused time is shared, including with the first progress observation.
  final Duration startupBudget;
  final void Function(StartupTrace)? onStartup;
  StartupTrace? lastStartup;
  Timer? _progressDeadline;
  bool get _awaitingProgress => _progressDeadline != null;
  String get preparationLabel => lastStartup?.step.label ?? '准备播放';
  void _finishProgress({
    bool cancelled = false,
    bool paused = false,
    Object? failure,
  }) {
    if (!_awaitingProgress) return;
    _progressDeadline?.cancel();
    _progressDeadline = null;
    lastStartup?.finish(cancelled: cancelled, paused: paused, failure: failure);
  }

  PlaybackSource? get _online {
    final device = resolver;
    if (device is DevicePlaybackResolver && device.source is PlaybackSource) {
      return device.source as PlaybackSource;
    }
    return null;
  }

  final ChangeNotifier _progress = ChangeNotifier();
  Listenable get progress => _progress;
  final ChangeNotifier _sleepProgress = ChangeNotifier();
  Listenable get sleepProgress => _sleepProgress;
  Future<void> Function()? onSleepExit;
  bool sleepActionPending = false;
  String? sleepError;
  SleepAction? lastSleepAction;
  final PlaybackResolver resolver;
  final LibraryStore? library;
  final AudioFocusClient? focus;
  PlaybackQueue<PlaybackItem> queue = PlaybackQueue();
  PlaybackQueue<PlaybackItem>? _replacementQueue;
  PlaylistPlan? _plan;
  PlaylistPlan? _replacementPlan;

  ({String title, int first, int last, int total, int loaded, int? current})?
  get playlistWindow {
    final plan = _plan;
    if (plan == null) return null;
    final ids = queue.items.map((entry) => entry.id).toSet();
    final ordered = plan
        .displayOrder(queue.mode)
        .where(plan.occurrences.containsKey)
        .toList();
    final first = ordered.indexWhere(ids.contains);
    if (first < 0) return null;
    final current = ordered.indexOf(queue.currentId ?? '');
    return (
      title: plan.title,
      first: first + 1,
      last: ordered.lastIndexWhere(ids.contains) + 1,
      total: ordered.length,
      loaded: ordered.where(ids.contains).length,
      current: current < 0 ? null : current + 1,
    );
  }

  Map<String, Object?>? savePlaylistPlan(Set<String> savedIds) =>
      _plan?.toJson(savedIds);

  void restorePlaylistPlan(Map raw) {
    final plan = PlaylistPlan.fromJson(
      raw,
      queue.items.map((entry) => entry.id).toSet(),
    );
    plan.ensureShuffle(queue.currentId);
    _plan = plan;
  }

  bool restoreQueue(
    List<QueueEntry<PlaybackItem>> entries, {
    required String? current,
    required PlayMode mode,
    required bool groupShuffle,
    Map? playlistPlan,
  }) {
    queue.replace(entries);
    _plan = null;
    if (current != null && entries.any((entry) => entry.id == current)) {
      queue.commit(current);
    }
    queue
      ..mode = mode
      ..groupShuffle = groupShuffle;
    var planRestored = true;
    if (playlistPlan != null) {
      try {
        restorePlaylistPlan(playlistPlan);
      } on Object {
        planRestored = false;
      }
    }
    _queueChanged();
    restoreCurrentResumePreview(notify: false);
    _changed();
    _progressChanged();
    return planRestored;
  }

  final SleepPolicy sleep = SleepPolicy();
  final Stopwatch _clock = Stopwatch()..start();
  final Duration Function()? playbackElapsed;
  Duration get _playbackNow => playbackElapsed?.call() ?? _clock.elapsed;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _timer;
  int _sleepSecond = -1;
  CancelToken? _cancel;
  Future<void> _serial = Future.value();
  Future<void>? _closing;
  int _generation = 0;
  int _queueRevision = 0;
  int get queueRevision => _queueRevision;
  int _queueContentsRevision = 0;
  int get queueContentsRevision => _queueContentsRevision;
  int _mediaRevision = 0;
  int get mediaRevision => _mediaRevision;
  ({int media, bool natural})? _deferredEnd;
  bool _refreshingMedia = false;
  bool _restoring = false;
  Future<bool> Function()? _retry;
  bool get canRetry => !preparing && error != null && _retry != null;

  Future<bool> retryFailed() async {
    if (!canRetry || _disposed) return false;
    if (_online?.restriction != null &&
        ['restricted', 'rate-limited'].contains(errorKind)) {
      return false;
    }
    final retry = _retry!;
    _retry = null;
    return retry();
  }

  void _queueChanged({bool contents = true}) {
    ++_queueRevision;
    if (contents) ++_queueContentsRevision;
    if (_retry != null) {
      _retry = null;
      error = errorKind = null;
      failedItem = null;
    }
  }

  int _intentRevision = 0;
  int _playbackControlRevision = 0;
  bool _focusInterrupted = false;
  int? _resumeOnFocusRevision;
  bool _focusDucked = false;
  bool? _rollbackIntention;
  int _rollbackRevision = 0;
  bool _disposed = false;
  bool _transitioning = false;
  bool _seeking = false;
  Duration? _pendingSeekPosition;
  ({String queueId, String selectionKey, Duration position})? _initialSeek;
  bool _stopRequested = false;
  bool _opened = false;
  bool _completed = false;
  bool _manualEnd = false;
  int _recoveries = 0;
  bool _recoveredThisInterruption = false;
  bool _automaticRecovery = false;
  bool _needsRefresh = false;
  Duration? _lastPlaybackProgress;
  Duration? _stablePlaybackSince;
  ({
    int media,
    int control,
    Duration position,
    Duration verifyAt,
    SourceException failure,
  })?
  _outputFailure;
  Duration _lastReported = Duration.zero;
  Duration? _transitionDuration;
  Duration? _transitionBuffer;
  AudioLease? committed;
  PlaybackItem? failedItem;
  String? pendingId;
  String? error;
  String? errorKind;
  final List<({String title, String kind})> skippedItems = [];
  bool preparing = false;
  bool playing = false;
  bool buffering = false;
  bool wantsPlaying = false;
  bool auditioning = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Duration bufferedPosition = Duration.zero;
  double volume = 0.8;
  double? _audibleVolume;
  double get _effectiveVolume =>
      _focusDucked ? (volume * 0.25).clamp(0.0, 1.0) : volume;
  double rate = 1;
  AudioQuality quality = AudioQuality.automatic;
  static const Duration _resumeEndMargin = Duration(seconds: 3);
  static const Duration _resumeSaveInterval = Duration(seconds: 5);
  static const int _maxResumeRecords = 300;
  bool resumePlaybackEnabled = defaultResumePlaybackEnabled;
  int resumePlaybackThresholdSeconds = defaultResumePlaybackThresholdSeconds;
  Duration get resumePlaybackThreshold =>
      Duration(seconds: resumePlaybackThresholdSeconds);
  final Map<String, _ResumeRecord> _resumePositions = {};
  final Map<String, String> _resumeAliases = {};
  ({AudioLease lease, int revision, String key, String? alias})? _resumeBinding;
  Duration _lastPersistedElapsed = Duration.zero;
  String? _lastPersistedKey;
  Duration _lastPersistedPosition = Duration.zero;
  int get resumePositionCount => _resumePositions.length;
  int get preparationRevision => _generation;
  bool get hasActiveAudio => _opened;
  Map<String, Object?> get decodedAudio => engine is NativeAudioEngine
      ? (engine as NativeAudioEngine).decodedAudio
      : const {};
  String get title =>
      committed?.entry?.title ??
      committed?.item.title ??
      queue.current?.value.title ??
      '开始聆听';
  List<String> get artists =>
      committed?.entry?.artists ??
      committed?.item.artists ??
      queue.current?.value.artists ??
      const [];
  String? get artwork =>
      committed?.entry?.artwork ??
      committed?.item.artwork ??
      queue.current?.value.artwork;
  Duration? get sleepRemaining => sleep.deadline == null
      ? null
      : (sleep.deadline! - _clock.elapsed > Duration.zero
            ? sleep.deadline! - _clock.elapsed
            : Duration.zero);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Updates only the displayed artwork for an already-committed source without reopening audio.
  bool updateArtworkForRef(String refKey, String artworkUrl) {
    if (_disposed || artworkUrl.isEmpty) return false;
    var updated = false;
    for (final item in queue.items) {
      final entry = item.value.entry;
      if (entry?.ref.key == refKey) {
        queue.replaceValue(
          item.id,
          PlaybackItem(
            title: item.value.title,
            artists: item.value.artists,
            artwork: artworkUrl,
            entry: entry!.withTitle(
              entry.title,
              singers: entry.artists,
              artwork: artworkUrl,
            ),
            songId: item.value.songId,
            pinnedVersionId: item.value.pinnedVersionId,
            explicitVersionId: item.value.explicitVersionId,
            playlistMemberId: item.value.playlistMemberId,
            catalogue: item.value.catalogue,
            localPath: item.value.localPath,
          ),
        );
        updated = true;
      }
    }
    if (updated) ++_queueContentsRevision;
    final lease = committed;
    if (lease?.entry != null && lease!.entry!.ref.key == refKey) {
      committed = AudioLease(
        item: PlaybackItem(
          title: lease.item.title,
          artists: lease.item.artists,
          artwork: artworkUrl,
          entry: lease.item.entry?.withTitle(
            lease.item.entry!.title,
            singers: lease.item.entry!.artists,
            artwork: artworkUrl,
          ),
          songId: lease.item.songId,
          pinnedVersionId: lease.item.pinnedVersionId,
          explicitVersionId: lease.item.explicitVersionId,
          playlistMemberId: lease.item.playlistMemberId,
          catalogue: lease.item.catalogue,
          localPath: lease.item.localPath,
        ),
        uri: lease.uri,
        headers: lease.headers,
        entry: lease.entry!.withTitle(
          lease.entry!.title,
          singers: lease.entry!.artists,
          artwork: artworkUrl,
        ),
        track: lease.track,
        expiresAt: lease.expiresAt,
        quality: lease.quality,
        selectedFormatId: lease.selectedFormatId,
        inferred: lease.inferred,
      );
      updated = true;
    }
    if (updated) _changed();
    return updated;
  }

  void _progressChanged() {
    if (!_disposed) _progress.notifyListeners();
  }

  void _sleepChanged() {
    if (!_disposed) _sleepProgress.notifyListeners();
  }

  Future<T> _native<T>(Future<T> Function() operation) {
    final result = _serial.then((_) => operation());
    _serial = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  List<QueueEntry<PlaybackItem>> entries(
    Iterable<PlaybackItem> items, {
    String? groupTitle,
  }) {
    final incoming = items.toList();
    final groupId =
        groupTitle == null ||
            incoming.length < 2 ||
            incoming.any(
              (item) =>
                  item.songId != null ||
                  item.catalogue != null ||
                  item.entry?.ref.cid == null ||
                  item.entry?.ref.bvid != incoming.first.entry?.ref.bvid,
            )
        ? null
        : newId('group');
    return incoming
        .map(
          (item) => QueueEntry(
            id: newId('queue'),
            value: item,
            groupId: groupId,
            groupTitle: groupTitle,
          ),
        )
        .toList();
  }

  String _selectionKey(PlaybackItem item) {
    final catalogue = item.catalogue;
    final songId =
        item.songId ??
        (catalogue == null ? null : library?.findCatalogueSong(catalogue)?.id);
    if (songId != null && library != null) {
      final song = library!.song(library!.resolveSongId(songId));
      final versionId =
          item.explicitVersionId ??
          item.pinnedVersionId ??
          song?.defaultVersionId ??
          (song == null ? null : library!.versions(song.id).firstOrNull?.id);
      final version = versionId == null ? null : library!.version(versionId);
      if (version != null && version.songId == song?.id) {
        return 'source:${version.sourceKey}';
      }
      if (versionId != null) return 'song:$songId:$versionId';
    }
    if (item.entry != null) return 'source:${item.entry!.ref.key}';
    if (catalogue != null) {
      return 'catalogue:${catalogue.provider}:${catalogue.id}';
    }
    return 'local:${item.localPath ?? item.songId ?? item.title}';
  }

  static const capacity = PlaybackQueue.maxEntries;
  int _roomIn(PlaybackQueue<PlaybackItem> candidate, PlaylistPlan? plan) {
    final items = candidate.items;
    final reserve =
        plan != null &&
        plan.occurrences.isNotEmpty &&
        !items.any((entry) => plan.occurrences.containsKey(entry.id));
    return capacity - items.length - (reserve ? 1 : 0);
  }

  int get appendCapacity {
    final available = _roomIn(queue, _plan);
    final replacement = _replacementQueue;
    if (replacement == null) return available;
    final pending = _roomIn(replacement, _replacementPlan);
    return pending < available ? pending : available;
  }

  void _requireRoom(int count, int available) {
    if (count > available) {
      throw LibraryException(
        '请求 $count 项，队列上限 $capacity 项，当前可加入 $available 项。请选择范围或整理队列',
      );
    }
  }

  void updateQueueItem(String id, PlaybackItem value) {
    queue.replaceValue(id, value);
    _replacementQueue?.replaceValue(id, value);
    _queueChanged();
    _changed();
  }

  QueueEntry<PlaybackItem>? _existingItem(PlaybackItem item) {
    bool matches(QueueEntry<PlaybackItem> entry) {
      final stored = entry.value;
      if (item.playlistMemberId != null &&
          stored.playlistMemberId != item.playlistMemberId) {
        return false;
      }
      if (stored.songId != null && item.songId != null) {
        final oldId = library?.resolveSongId(stored.songId!) ?? stored.songId;
        final newId = library?.resolveSongId(item.songId!) ?? item.songId;
        return oldId == newId &&
            stored.pinnedVersionId == item.pinnedVersionId &&
            stored.explicitVersionId == item.explicitVersionId;
      }
      if (item.entry != null &&
          entry.id == queue.currentId &&
          committed?.entry?.ref == item.entry!.ref) {
        return true;
      }
      return _selectionKey(stored) == _selectionKey(item);
    }

    final current = queue.current;
    return current != null && matches(current)
        ? current
        : queue.items.where(matches).firstOrNull;
  }

  bool canPlayOne(PlaybackItem item) =>
      _roomIn(queue, _plan) > 0 || _existingItem(item) != null;

  /// A single request preserves the queue and prefers its current occurrence.
  /// Batch entry points keep every independent playlist/member occurrence.
  Future<bool> playOne(PlaybackItem item) {
    final reused = _existingItem(item);
    if (reused != null) {
      return select(
        reused.id,
        play: true,
        resolutionItem: item,
        audition:
            item.entry != null &&
            auditioning &&
            queue.currentId == reused.id &&
            committed?.entry?.ref == item.entry!.ref,
      );
    }
    _requireRoom(1, _roomIn(queue, _plan));
    final inserted = entries([item]).single;
    final candidate = queue.copy()..append([inserted], next: true);
    return select(
      inserted.id,
      candidateQueue: candidate,
      candidatePlan: _plan,
      play: true,
    );
  }

  Future<bool> playPlaylist(
    List<PlaylistOccurrence> occurrences, {
    required String title,
    required String query,
    required String sort,
    int start = 0,
  }) async {
    if (occurrences.isEmpty) return false;
    final prefix = newId('plan');
    final members = {
      for (var i = 0; i < occurrences.length; i++) '$prefix/$i': occurrences[i],
    };
    final plan = PlaylistPlan(
      title: title,
      query: query,
      sort: sort,
      order: members.keys.toList(),
      occurrences: members,
    );
    final id = plan.order[start.clamp(0, occurrences.length - 1)];
    plan.startShuffle(id);
    final result = await _selectAvailable(id, plan: plan);
    return result.success;
  }

  PlaybackQueue<PlaybackItem>? _playlistWindowFor(
    PlaylistPlan plan,
    String id, {
    PlaybackQueue<PlaybackItem>? previousCandidate,
  }) {
    final isCurrentPlan = identical(_plan, plan);
    final retained = isCurrentPlan
        ? queue.items
        : identical(_replacementPlan, plan) && _replacementQueue != null
        ? _replacementQueue!.items
        : (previousCandidate?.items ?? const <QueueEntry<PlaybackItem>>[]);
    if (isCurrentPlan && retained.any((entry) => entry.id == id)) return null;
    if (!isCurrentPlan &&
        previousCandidate != null &&
        previousCandidate.items.any((entry) => entry.id == id)) {
      return previousCandidate;
    }
    final existing = {for (final entry in retained) entry.id: entry};
    final window = plan.window(id, retained, queue.mode).map((id) {
      final stored = existing[id];
      if (stored != null) return stored;
      final ref = plan.occurrences[id]!;
      final song = library?.song(library!.resolveSongId(ref.songId));
      return QueueEntry(
        id: id,
        value: PlaybackItem(
          title: song?.title ?? '已移除的歌曲',
          artists: song?.artists ?? const [],
          artwork: song?.artwork,
          songId: ref.songId,
          pinnedVersionId: ref.pinnedVersionId,
          playlistMemberId: ref.memberId,
          catalogue: song == null ? null : library?.catalogueForSong(song.id),
        ),
      );
    });
    return PlaybackQueue<PlaybackItem>()
      ..mode = queue.mode
      ..groupShuffle = queue.groupShuffle
      ..replace(window);
  }

  Future<void> restartPlaylist() async {
    final plan = _plan;
    if (plan == null || plan.order.isEmpty) return;
    final result = await _selectAvailable(
      plan.displayOrder(queue.mode).first,
      plan: plan,
    );
    final id = queue.currentId;
    if (!result.success || !identical(plan, _plan) || id == null) return;
    plan.restartFrom(id, queue.mode);
    _queueChanged(contents: false);
    _changed();
  }

  Future<bool> playItems(
    List<PlaybackItem> items, {
    int start = 0,
    String? groupTitle,
  }) async {
    if (items.isEmpty) return false;
    _requireRoom(items.length, capacity);
    final candidate = PlaybackQueue<PlaybackItem>()
      ..mode = queue.mode
      ..groupShuffle = queue.groupShuffle;
    candidate.replace(entries(items, groupTitle: groupTitle));
    final requestedIntention = _intentRevision;
    for (
      var index = start.clamp(0, items.length - 1);
      index < candidate.items.length;
      index++
    ) {
      final generation = _generation + 1;
      final success = await select(
        candidate.items[index].id,
        candidateQueue: candidate,
        play: _intentRevision == requestedIntention ? true : wantsPlaying,
      );
      if (success) return true;
      if (_generation != generation ||
          items.length == 1 ||
          candidate.items[index].value.catalogue == null &&
              errorKind != 'source-disabled' ||
          ![
            'not-found',
            'unsupported',
            'needs-selection',
            'source-disabled',
          ].contains(errorKind)) {
        return false;
      }
      skippedItems.add((
        title: candidate.items[index].value.title,
        kind: errorKind!,
      ));
      if (skippedItems.length > 100) skippedItems.removeAt(0);
    }
    return false;
  }

  void addItems(
    List<PlaybackItem> items, {
    bool next = false,
    String? groupTitle,
  }) {
    if (items.isEmpty) return;
    _requireRoom(items.length, appendCapacity);
    final incoming = entries(items, groupTitle: groupTitle);
    final replacement = _replacementQueue;
    queue.append(incoming, next: next);
    replacement?.append(incoming, next: next);
    final ids = incoming.map((entry) => entry.id);
    _plan?.insert(queue.currentId, ids, next: next);
    if (_replacementPlan != null && !identical(_replacementPlan, _plan)) {
      _replacementPlan!.insert(replacement?.currentId, ids, next: next);
    }
    _queueChanged();
    _changed();
  }

  Future<bool> select(
    String id, {
    PlaybackQueue<PlaybackItem>? candidateQueue,
    PlaylistPlan? candidatePlan,
    bool? play,
    bool fromHistory = false,
    MediaEntry? exactEntry,
    String? formatId,
    Duration? resumeAt,
    bool recovery = false,
    PlaybackItem? resolutionItem,
    Future<PlaybackItem?> Function(CancelToken)? prepareItem,
    bool audition = false,
    bool retainPosition = false,
    AudioQuality? audioQuality,
    bool? retryInference,
    bool automaticRecovery = false,
    Set<String> skipped = const {},
  }) async {
    final targetQueue = candidateQueue ?? queue;
    final targetPlan = candidateQueue == null ? _plan : candidatePlan;
    final target = targetQueue.items.where((item) => item.id == id).firstOrNull;
    if (target == null || _disposed) return false;
    final generation = ++_generation;
    _finishProgress(cancelled: true);
    lastStartup?.finish(cancelled: true);
    final trace = lastStartup = StartupTrace(
      audioQuality ?? quality,
      startupBudget,
      onFinish: onStartup,
      onStep: () {
        if (generation == _generation && !_disposed && preparing) _changed();
      },
    );
    final intentionAtStart = _intentRevision;
    final selectedQuality = audioQuality ?? quality;
    final selectedFormatId = recovery ? committed?.selectedFormatId : formatId;
    final previousIntention =
        preparing &&
            _rollbackRevision == _intentRevision &&
            _rollbackIntention != null
        ? _rollbackIntention!
        : wantsPlaying || _resumeOnFocusRevision == _intentRevision;
    _rollbackIntention = automaticRecovery ? false : previousIntention;
    _rollbackRevision = _intentRevision;
    _cancel?.cancel();
    if (_transitioning && !_restoring && engine is CancellableAudioOpening) {
      (engine as CancellableAudioOpening).cancelOpening();
    }
    final token = _cancel = CancelToken();
    _replacementQueue = identical(targetQueue, queue) ? null : targetQueue;
    _replacementPlan = _replacementQueue == null ? null : candidatePlan;
    // Position "play next" entries around the pending selection before it opens.
    _replacementQueue?.currentId = id;
    _stopRequested = false;
    if (play != null) {
      ++_playbackControlRevision;
      _resumeOnFocusRevision = null;
      wantsPlaying = play;
      _deferPlayUntilFocusReturns();
    }
    preparing = true;
    _automaticRecovery = automaticRecovery;
    _resetPlaybackWatch();
    _refreshingMedia = retainPosition || recovery;
    _retry = null;
    pendingId = id;
    error = null;
    errorKind = null;
    failedItem = null;
    _changed();
    var switched = false;
    var preparedItem = false;
    MediaEntry? resolvedEntry;
    bool? resolvedInference;
    var selectedItem = resolutionItem ?? target.value;
    bool timedOut = false;
    void expire() {
      timedOut = true;
      token.cancel();
      if (generation == _generation &&
          switched &&
          _transitioning &&
          engine is CancellableAudioOpening) {
        (engine as CancellableAudioOpening).cancelOpening();
      }
    }

    Future<T> bounded<T>(Future<T> task, {bool native = false}) {
      final work = native
          ? task
          : Future.any<T>([task, token.whenCancel.then<T>((e) => throw e)]);
      return work.timeout(
        trace.remaining,
        onTimeout: () {
          expire();
          throw TimeoutException('播放准备超时');
        },
      );
    }

    try {
      if (prepareItem != null) {
        final prepared = await bounded(trace.run(() => prepareItem(token)));
        if (generation != _generation || _disposed) return false;
        if (prepared == null) token.cancel();
        if (token.isCancelled) throw token.cancelError!;
        selectedItem = prepared!;
        preparedItem = true;
      }
      final resolved = await bounded(
        trace.run(
          () => resolver.resolve(
            selectedItem,
            quality: selectedQuality,
            exactEntry: exactEntry,
            formatId: formatId,
            cancelToken: token,
          ),
        ),
      );
      final lease = resolved.withSelection(
        selectedQuality,
        selectedFormatId,
        preserveInference:
            retryInference ??
            (exactEntry != null &&
                    (retainPosition || recovery) &&
                    exactEntry.ref == committed?.entry?.ref
                ? committed?.inferred
                : null),
      );
      resolvedInference = lease.inferred;
      resolvedEntry = lease.entry;
      if (generation != _generation || _disposed) return false;
      if (token.isCancelled) throw token.cancelError!;
      trace.begin(StartupStep.open);
      return await bounded(
        _native(() async {
          if (generation != _generation || _disposed) return false;
          if (token.isCancelled) throw token.cancelError!;
          final previous = committed;
          final previousPosition =
              playing &&
                  _pendingSeekPosition == null &&
                  engine is NativeAudioEngine
              ? await (engine as NativeAudioEngine).snapshotPosition() ??
                    position
              : position;
          if (generation != _generation || _disposed || token.isCancelled) {
            return false;
          }
          final previousDuration = duration;
          final previousManualEnd = _manualEnd;
          if (_opened &&
              previous != null &&
              !retainPosition &&
              !recovery &&
              !auditioning &&
              !_completed) {
            _recordResumeForLease(
              previous,
              previousPosition,
              previousDuration,
              persist: true,
            );
          }
          final initialSeekAt =
              !_opened &&
                  committed == null &&
                  !audition &&
                  identical(targetQueue, queue)
              ? _initialSeekPositionFor(id, lease.item)
              : null;
          final requestedRestoreAt = resumeAt ?? initialSeekAt;
          final restoreAt = retainPosition
              ? previousPosition
              : requestedRestoreAt ??
                    (audition ? null : _resumePositionForLease(lease));
          _transitioning = true;
          _transitionDuration = null;
          _transitionBuffer = null;
          // Once open starts, every uncommitted exit needs the same rollback.
          // This includes a first play with no previous lease to reopen.
          void checkSelection() {
            if (generation != _generation || _disposed || token.isCancelled) {
              throw token.cancelError ??
                  const SourceException('cancelled', '已取消播放');
            }
          }

          try {
            switched = true;
            await trace.run(() => engine.open(lease));
            checkSelection();
            await engine.setVolume(_effectiveVolume);
            await engine.setRate(rate);
            checkSelection();
            final openedDuration =
                _transitionDuration ?? lease.entry?.duration ?? Duration.zero;
            var effectiveRestoreAt = restoreAt;
            if (effectiveRestoreAt != null &&
                effectiveRestoreAt > Duration.zero &&
                !retainPosition &&
                requestedRestoreAt == null &&
                openedDuration > Duration.zero &&
                _isNearEnd(effectiveRestoreAt, openedDuration)) {
              effectiveRestoreAt = null;
              _clearResumeForLease(lease, persist: true);
            }
            if (effectiveRestoreAt != null &&
                effectiveRestoreAt > Duration.zero) {
              await _seekEngine(effectiveRestoreAt);
            }
            checkSelection();
            await _applyIntention(opening: token);
            checkSelection();
            targetQueue
              ..mode = queue.mode
              ..groupShuffle = queue.groupShuffle;
            if (!(audition || retainPosition) ||
                !identical(targetQueue, queue) ||
                targetQueue.currentId != id) {
              targetQueue.commit(id, fromHistory: fromHistory);
              if (targetPlan != null) {
                if (!targetPlan.order.contains(id)) {
                  targetPlan.insert(queue.currentId, [id], next: true);
                }
                targetPlan.commit(
                  id,
                  queue.mode,
                  fromHistory: fromHistory,
                  skipped: skipped,
                );
              }
            }
            final contentsChanged = !identical(targetQueue, queue);
            queue = targetQueue;
            _plan = targetPlan;
            _replacementPlan = null;
            _queueChanged(contents: contentsChanged);
            ++_mediaRevision;
            _deferredEnd = null;
            _replacementQueue = null;
            if (!recovery &&
                (!retainPosition || previous?.entry?.ref != lease.entry?.ref)) {
              _recoveries = 0;
              _recoveredThisInterruption = false;
            }
            committed = lease;
            _resumeBindingFor(lease);
            _needsRefresh = false;
            _initialSeek = null;
            auditioning = audition;
            _opened = true;
            _completed = false;
            _manualEnd = retainPosition
                ? previousManualEnd
                : initialSeekAt != null &&
                      openedDuration > Duration.zero &&
                      (effectiveRestoreAt ?? Duration.zero) >=
                          openedDuration - const Duration(milliseconds: 250);
            position = effectiveRestoreAt ?? Duration.zero;
            if (effectiveRestoreAt == null ||
                effectiveRestoreAt == Duration.zero) {
              _pendingSeekPosition = null;
            }
            duration =
                _transitionDuration ?? lease.entry?.duration ?? Duration.zero;
            bufferedPosition = _transitionBuffer ?? Duration.zero;
            _lastReported = position;
            trace.commitMs = trace.elapsedMs;
            if (wantsPlaying) {
              trace.begin(StartupStep.progress);
              _progressDeadline = Timer(trace.remaining, () {
                if (generation != _generation ||
                    _disposed ||
                    !_awaitingProgress) {
                  return;
                }
                if (!wantsPlaying || _completed || _focusInterrupted) {
                  _finishProgress(paused: true);
                  return;
                }
                _finishProgress(failure: TimeoutException('首播无进度'));
                errorKind = 'timeout';
                error = '音频已打开，但播放进度未推进，请重试当前版本';
                failedItem = selectedItem;
                _retry = () => refreshCurrent();
                _changed();
              });
            } else {
              trace.finish(paused: true);
            }
            _progressChanged();
            preparing = false;
            pendingId = null;
            _changed();
            if (initialSeekAt != null &&
                duration > Duration.zero &&
                position >= duration &&
                wantsPlaying) {
              _completed = true;
              unawaited(_naturalCompletion(natural: false));
            }
            return true;
          } catch (failure) {
            trace.finish(
              failure: failure,
              cancelled: token.isCancelled && !timedOut,
            );
            if (generation == _generation) _rollbackPlaybackIntent();
            if (!_stopRequested &&
                !_disposed &&
                previous != null &&
                (!automaticRecovery || token.isCancelled)) {
              try {
                await _restore(previous, previousPosition, previousDuration);
              } catch (_) {
                _opened = false;
                position = previousPosition;
                duration = previousDuration;
                bufferedPosition = Duration.zero;
                _progressChanged();
                await engine.stop();
              }
            } else {
              _opened = false;
              _pendingSeekPosition = null;
              await engine.stop();
              if (!_disposed && !_stopRequested && !_focusInterrupted) {
                await _abandonFocus();
              }
            }
            rethrow;
          } finally {
            _transitioning = false;
          }
        }),
        native: true,
      );
    } catch (caught) {
      if (generation != _generation || _disposed) return false;
      final failure = trace.restriction ?? caught;
      if (failure is SourceException && trace.restriction == null) {
        _online?.backOff(failure);
      }
      trace.finish(failure: failure, cancelled: token.isCancelled && !timedOut);
      _rollbackPlaybackIntent();
      // A superseded native open restores this intention itself. Waiting behind
      // it here would block reporting a newer resolution failure.
      if (!timedOut && !switched && _opened && !_transitioning && !_completed) {
        await _native(() async {
          if (generation == _generation && !_disposed) await _applyIntention();
        });
      }
      if (generation != _generation ||
          _disposed ||
          token.isCancelled && !timedOut ||
          failure is SourceException && failure.kind == 'cancelled' ||
          failure is DioException && CancelToken.isCancel(failure)) {
        return false;
      }
      error = failure is TimeoutException
          ? '${trace.step.label}超时，请稍后重试'
          : failure is SourceException
          ? failure.message
          : switched
          ? '音频无法读取或解码，请重试或明确更换版本'
          : '来源暂时无法读取，请重试';
      errorKind = failure is TimeoutException
          ? 'timeout'
          : failure is SourceException
          ? failure.kind
          : switched
          ? 'decode'
          : 'network';
      failedItem = selectedItem;
      // Keep the proposal and its occurrence ID, never a signed audio lease.
      // A new selection or queue edit invalidates this one-shot operation.
      final revision = _queueRevision;
      _retry = () async {
        if (_queueRevision != revision || generation != _generation) {
          return false;
        }
        return select(
          id,
          candidateQueue: candidateQueue,
          candidatePlan: candidatePlan,
          play: _intentRevision == intentionAtStart
              ? (play ?? (recovery ? true : null))
              : null,
          fromHistory: fromHistory,
          exactEntry: resolvedEntry ?? exactEntry,
          retryInference: resolvedInference ?? retryInference,
          formatId: formatId,
          resumeAt: resumeAt,
          recovery: recovery,
          resolutionItem: selectedItem,
          prepareItem: preparedItem ? null : prepareItem,
          audition: audition,
          retainPosition: retainPosition,
          audioQuality: selectedQuality,
        );
      };
      return false;
    } finally {
      if (!trace.done &&
          (generation != _generation || _disposed || !_awaitingProgress)) {
        trace.finish(cancelled: true);
      }
      if (generation == _generation && !_disposed) {
        preparing = false;
        _automaticRecovery = false;
        pendingId = null;
        _replacementQueue = null;
        _replacementPlan = null;
        _rollbackIntention = null;
        _changed();
        _continueDeferredEnd();
      }
    }
  }

  /// Audition resolves a temporary source in the current queue slot. The stored
  /// queue item remains the default/pinned selection, including duplicate identity.
  Future<bool> audition(
    PlaybackItem item, {
    PlaybackItem? initialItem,
    Future<PlaybackItem?> Function(CancelToken)? prepareItem,
  }) async {
    final id = queue.currentId ?? queue.items.firstOrNull?.id;
    if (id != null) {
      return select(
        id,
        resolutionItem: item,
        prepareItem: prepareItem,
        audition: true,
        play: true,
      );
    }
    final candidate = PlaybackQueue<PlaybackItem>()
      ..mode = queue.mode
      ..groupShuffle = queue.groupShuffle;
    candidate.replace(entries([initialItem ?? item]));
    final candidateId = candidate.items.single.id;
    return select(
      candidateId,
      candidateQueue: candidate,
      resolutionItem: item,
      prepareItem: prepareItem == null
          ? null
          : (token) async {
              final prepared = await prepareItem(token);
              if (prepared != null &&
                  !token.isCancelled &&
                  initialItem == null) {
                candidate.replaceValue(candidateId, prepared);
              }
              return prepared;
            },
      audition: true,
      play: true,
    );
  }

  void _rollbackPlaybackIntent() {
    if (_rollbackIntention == null || _rollbackRevision != _intentRevision) {
      return;
    }
    ++_playbackControlRevision;
    _resumeOnFocusRevision = null;
    wantsPlaying = _rollbackIntention!;
    _deferPlayUntilFocusReturns();
  }

  void cancelPreparation() {
    if (!preparing) return;
    lastStartup?.finish(cancelled: true);
    ++_generation;
    _cancel?.cancel();
    if (_transitioning && !_restoring && engine is CancellableAudioOpening) {
      (engine as CancellableAudioOpening).cancelOpening();
    }
    _rollbackPlaybackIntent();
    preparing = false;
    _automaticRecovery = false;
    pendingId = null;
    _replacementQueue = null;
    _replacementPlan = null;
    _rollbackIntention = null;
    final revision = _generation;
    unawaited(
      _native(() async {
        if (!_disposed &&
            revision == _generation &&
            _opened &&
            !preparing &&
            !_completed) {
          await _applyIntention();
        }
      }),
    );
    _changed();
    scheduleMicrotask(_continueDeferredEnd);
  }

  Future<void> _applyIntention({CancelToken? opening}) async {
    int controlRevision;
    do {
      if (_deferPlayUntilFocusReturns()) _changed();
      controlRevision = _playbackControlRevision;
      if (_stopRequested || _disposed) {
        await engine.stop();
      } else if (wantsPlaying) {
        if (focus != null && !await focus!.requestFocus()) {
          if (opening?.isCancelled != true &&
              controlRevision == _playbackControlRevision &&
              !_disposed) {
            ++_playbackControlRevision;
            wantsPlaying = false;
            await engine.pause();
            _changed();
          }
        } else if (opening?.isCancelled != true &&
            controlRevision == _playbackControlRevision &&
            wantsPlaying &&
            !_stopRequested &&
            !_disposed) {
          await engine.play();
        }
      } else {
        await engine.pause();
      }
    } while (!_disposed &&
        opening?.isCancelled != true &&
        controlRevision != _playbackControlRevision);
  }

  Future<void> _restore(
    AudioLease lease,
    Duration savedPosition,
    Duration savedDuration,
  ) async {
    _restoring = true;
    try {
      _transitionDuration = null;
      _transitionBuffer = null;
      await engine.open(lease);
      await engine.setVolume(_effectiveVolume);
      await engine.setRate(rate);
      _pendingSeekPosition = null;
      if (savedPosition > Duration.zero) await _seekEngine(savedPosition);
      _opened = true;
      position = savedPosition;
      duration = savedDuration;
      bufferedPosition = _transitionBuffer ?? Duration.zero;
      _lastReported = position;
      _progressChanged();
      if (_completed) {
        await engine.pause();
      } else {
        await _applyIntention();
      }
      _opened = !_stopRequested && !_disposed;
    } finally {
      _restoring = false;
    }
  }

  bool _deferPlayUntilFocusReturns() {
    if (!_focusInterrupted || !wantsPlaying) return false;
    ++_playbackControlRevision;
    _resumeOnFocusRevision = _intentRevision;
    wantsPlaying = false;
    return true;
  }

  Future<void> _abandonFocus() async {
    _focusInterrupted = false;
    _resumeOnFocusRevision = null;
    await focus?.abandonFocus();
  }

  void _onFocusInterruption(AudioFocusInterruptionEvent event) {
    if (_disposed) return;
    switch (event.type) {
      case AudioFocusInterruption.duck:
        _focusDucked = event.began;
        unawaited(engine.setVolume(_effectiveVolume));
      case AudioFocusInterruption.transientPause:
        _focusInterrupted = event.began;
        if (event.began) {
          if (_deferPlayUntilFocusReturns()) {
            _cancelAutomaticRecovery();
            _resetPlaybackWatch();
            _changed();
            unawaited(engine.pause());
          }
        } else {
          final shouldResume =
              _resumeOnFocusRevision == _intentRevision && !wantsPlaying;
          _resumeOnFocusRevision = null;
          if (shouldResume) {
            unawaited(resume());
          }
        }
      case AudioFocusInterruption.loss:
        if (event.began) {
          _focusInterrupted = false;
          _focusDucked = false;
          unawaited(engine.setVolume(_effectiveVolume));
          unawaited(pause());
        }
    }
  }

  void _onBecomingNoisy() {
    if (_disposed) return;
    _resumeOnFocusRevision = null;
    if (wantsPlaying || playing || preparing) {
      unawaited(pause());
    }
  }

  Future<void> pause() async {
    _finishProgress(paused: true);
    ++_intentRevision;
    ++_playbackControlRevision;
    _resumeOnFocusRevision = null;
    wantsPlaying = false;
    _cancelAutomaticRecovery();
    _resetPlaybackWatch();
    persistResumePosition(force: true);
    _changed();
    // The intention is checked again after any native open already in progress.
    await engine.pause();
  }

  Future<void> resume() async {
    if (_needsRefresh && _remoteLease && _online?.restriction != null) return;
    final revision = ++_intentRevision;
    final controlRevision = ++_playbackControlRevision;
    _resumeOnFocusRevision = null;
    wantsPlaying = true;
    error = null;
    if (_deferPlayUntilFocusReturns()) {
      _changed();
      return;
    }
    if (focus != null && !await focus!.requestFocus()) {
      if (revision == _intentRevision &&
          controlRevision == _playbackControlRevision &&
          !_disposed) {
        ++_playbackControlRevision;
        wantsPlaying = false;
        _changed();
      }
      return;
    }
    if (revision != _intentRevision ||
        controlRevision != _playbackControlRevision ||
        _disposed) {
      return;
    }
    if (preparing) {
      _changed();
      return;
    }
    if (_deferredEnd != null) {
      _continueDeferredEnd();
      return;
    }
    if (!_opened && queue.currentId != null) {
      if (committed != null && (position > Duration.zero || _needsRefresh)) {
        await refreshCurrent(
          restartAtBeginning:
              _completed || duration > Duration.zero && position >= duration,
        );
      } else {
        await select(queue.currentId!, play: true);
      }
    } else if (_opened && (_needsRefresh || _leaseExpired)) {
      final restart =
          _completed || duration > Duration.zero && position >= duration;
      await refreshCurrent(restartAtBeginning: restart);
    } else if (_opened) {
      final generation = _generation;
      await _native(() async {
        if (generation != _generation || !wantsPlaying) return;
        if (_completed || duration > Duration.zero && position >= duration) {
          await _seekEngine(Duration.zero);
          if (generation != _generation) return;
          position = Duration.zero;
          _completed = false;
          _manualEnd = false;
        }
        if (wantsPlaying) await engine.play();
      });
    } else if (queue.items.isNotEmpty) {
      await select(queue.items.first.id, play: true);
    }
    _changed();
  }

  Future<void> toggle() => wantsPlaying ? pause() : resume();
  Future<void> stop() async {
    _finishProgress(cancelled: true);
    lastStartup?.finish(cancelled: true);
    persistResumePosition(force: true);
    ++_intentRevision;
    ++_playbackControlRevision;
    final generation = ++_generation;
    _focusInterrupted = false;
    _resumeOnFocusRevision = null;
    _focusDucked = false;
    _cancel?.cancel();
    _stopRequested = true;
    ++_mediaRevision;
    _deferredEnd = null;
    _retry = null;
    if (engine is CancellableAudioOpening) {
      (engine as CancellableAudioOpening).cancelOpening();
    }
    auditioning = false;
    _rollbackIntention = null;
    wantsPlaying = false;
    preparing = false;
    buffering = false;
    pendingId = null;
    error = null;
    errorKind = null;
    failedItem = null;
    _replacementQueue = null;
    _replacementPlan = null;
    _opened = false;
    _completed = false;
    _manualEnd = false;
    _pendingSeekPosition = null;
    _initialSeek = null;
    await _native(() async {
      await engine.stop();
      await _abandonFocus();
    });
    if (_generation != generation || _disposed) return;
    buffering = false;
    position = Duration.zero;
    bufferedPosition = Duration.zero;
    _progressChanged();
    _changed();
  }

  Future<void> seek(Duration target) async {
    final interruptedRecovery = _cancelAutomaticRecovery();
    if (_transitioning && !interruptedRecovery) return;
    if (!_opened) {
      final current = queue.current;
      if (committed == null && current != null && duration > Duration.zero) {
        final bounded = Duration(
          milliseconds: target.inMilliseconds.clamp(0, duration.inMilliseconds),
        );
        _initialSeek = (
          queueId: current.id,
          selectionKey: _selectionKey(current.value),
          position: bounded,
        );
        position = bounded;
        _lastReported = bounded;
        _recordResumeForItem(current.value, bounded, duration, persist: true);
        _progressChanged();
      }
      return;
    }
    final source = committed;
    final trackDuration = duration;
    final bounded = Duration(
      milliseconds: target.inMilliseconds.clamp(
        0,
        trackDuration.inMilliseconds,
      ),
    );
    await _native(() async {
      if (committed == source && _opened && !_transitioning) {
        _manualEnd =
            duration > Duration.zero &&
            bounded >= duration - const Duration(milliseconds: 250);
        await _seekEngine(bounded);
        position = bounded;
        if (source != null && !auditioning) {
          _recordResumeForLease(source, bounded, trackDuration, persist: true);
        }
        if (bounded < trackDuration) {
          _completed = false;
          _deferredEnd = null;
        } else if (trackDuration > Duration.zero &&
            wantsPlaying &&
            !_completed) {
          // An exact EOF seek may not cause libmpv to emit another EOF event.
          _completed = true;
          unawaited(_naturalCompletion(natural: false));
        }
      }
    });
    _progressChanged();
  }

  Future<void> _seekEngine(Duration target) async {
    _resetPlaybackWatch();
    // A paused decoder can report the packet before the requested sample.
    // Keep the requested time until decoding advances through that point.
    final previous = _pendingSeekPosition;
    _pendingSeekPosition = target;
    _seeking = true;
    try {
      await engine.seek(target);
    } catch (_) {
      _pendingSeekPosition = previous;
      rethrow;
    } finally {
      _seeking = false;
    }
  }

  Future<void> next() async {
    final id = _nextId();
    if (id != null) await _selectAvailable(id, plan: _plan);
  }

  String? _nextId({bool natural = false}) {
    final plan = _plan;
    return plan == null
        ? queue.next(natural: natural)
        : plan.next(
            queue.currentId,
            queue.mode,
            natural: natural,
            excluded: const {},
          );
  }

  Future<({bool success, bool superseded})> _selectAvailable(
    String id, {
    bool natural = false,
    PlaylistPlan? plan,
  }) async {
    final visited = <String>{};
    final requestedIntention = _intentRevision;
    PlaybackQueue<PlaybackItem>? lastCandidateQueue;
    var nextId = id;
    while (visited.add(nextId)) {
      final generation = _generation + 1;
      final candidateQueue = plan == null
          ? null
          : _playlistWindowFor(
              plan,
              nextId,
              previousCandidate: lastCandidateQueue,
            );
      if (candidateQueue != null) lastCandidateQueue = candidateQueue;
      final skipped = visited.length > 1
          ? visited.where((item) => item != nextId).toSet()
          : const <String>{};
      final success = await select(
        nextId,
        candidateQueue: candidateQueue,
        candidatePlan: plan,
        play: _intentRevision == requestedIntention ? true : wantsPlaying,
        skipped: skipped,
      );
      if (success) return (success: true, superseded: false);
      if (_generation != generation) return (success: false, superseded: true);
      if (preparing ||
          ![
            'not-found',
            'unsupported',
            'needs-selection',
            'source-disabled',
          ].contains(errorKind) ||
          plan == null &&
              failedItem?.catalogue == null &&
              errorKind != 'source-disabled') {
        return (success: false, superseded: false);
      }
      skippedItems.add((title: failedItem!.title, kind: errorKind!));
      if (skippedItems.length > 100) skippedItems.removeAt(0);
      // Do not turn an unavailable plan into thousands of source requests.
      if (plan != null && visited.length >= 20) break;
      final following = plan == null
          ? queue.next(natural: natural, excluded: visited, afterId: nextId)
          : plan.next(nextId, queue.mode, natural: natural, excluded: visited);
      if (following == null) break;
      nextId = following;
    }
    _changed();
    return (success: false, superseded: false);
  }

  Future<void> previous() async {
    if (position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
      return;
    }
    final plan = _plan;
    final id = plan == null
        ? queue.previous()
        : plan.previous(queue.currentId, queue.mode);
    if (id != null) {
      await select(
        id,
        candidateQueue: plan == null ? null : _playlistWindowFor(plan, id),
        candidatePlan: plan,
        play: true,
        fromHistory: true,
      );
    }
  }

  Future<void> _naturalCompletion({required bool natural}) async {
    _clearCurrentResumePosition(persist: true);
    final action = sleep.completed(natural: natural);
    _sleepChanged();
    if (action != null) {
      unawaited(_sleepAction(action));
      return;
    }
    if (preparing) {
      _deferredEnd = (media: _mediaRevision, natural: natural);
      // EOF ends an in-place track change or URL refresh. An explicit
      // selection (including audition) owns the next commit instead.
      if (_refreshingMedia) cancelPreparation();
      return;
    }
    await _advanceAfterEnd(natural);
  }

  void _continueDeferredEnd() {
    final end = _deferredEnd;
    if (end == null || preparing || _disposed || _focusInterrupted) return;
    _deferredEnd = null;
    if (end.media == _mediaRevision &&
        _completed &&
        wantsPlaying &&
        !_stopRequested) {
      unawaited(_advanceAfterEnd(end.natural));
    }
  }

  Future<void> _advanceAfterEnd(bool natural) async {
    final id = _nextId(natural: natural);
    if (id == null) {
      ++_playbackControlRevision;
      wantsPlaying = false;
      unawaited(_abandonFocus());
      _changed();
    } else {
      final result = await _selectAvailable(id, natural: natural, plan: _plan);
      if (!result.success && !result.superseded && !preparing) {
        ++_playbackControlRevision;
        wantsPlaying = false;
        unawaited(_abandonFocus());
        _changed();
      }
    }
  }

  bool get _canWatchPlayback =>
      !_disposed &&
      _opened &&
      wantsPlaying &&
      !_focusInterrupted &&
      !sleepActionPending &&
      !preparing &&
      !_transitioning &&
      !_seeking &&
      !_completed;

  bool get _leaseExpired {
    final expiry = committed?.expiresAt;
    return expiry != null && !expiry.isAfter(DateTime.now());
  }

  bool get _remoteLease {
    final lease = committed;
    if (lease?.entry == null || lease?.item.localPath != null) return false;
    if (engine is! NativeAudioEngine) return true;
    final scheme = Uri.tryParse(lease!.uri)?.scheme;
    return scheme == 'http' || scheme == 'https';
  }

  void _resetPlaybackWatch() {
    _lastPlaybackProgress = null;
    _stablePlaybackSince = null;
    _outputFailure = null;
  }

  void _observePlaybackProgress() {
    final now = _playbackNow;
    final last = _lastPlaybackProgress;
    if (last == null || now - last > const Duration(seconds: 3)) {
      _stablePlaybackSince = now;
    }
    _lastPlaybackProgress = now;
    final stableSince = _stablePlaybackSince ??= now;
    if (now - stableSince >= const Duration(seconds: 12)) {
      _recoveredThisInterruption = false;
    }
  }

  void _checkPlaybackProgress() {
    if (!_canWatchPlayback) {
      _resetPlaybackWatch();
      return;
    }
    final now = _playbackNow;
    final output = _outputFailure;
    if (output != null) {
      if (output.media != _mediaRevision ||
          output.control != _playbackControlRevision ||
          position > output.position) {
        _outputFailure = null;
      } else if (now >= output.verifyAt) {
        _outputFailure = null;
        unawaited(_suspendFailedPlayback(output.failure));
        return;
      } else {
        return;
      }
    }
    if (!_remoteLease) return;
    final stalled = now - (_lastPlaybackProgress ??= now);
    if (stalled >= const Duration(seconds: 18)) {
      _onPlaybackFailure(const SourceException('transport', '播放缓冲超时'));
    } else if (stalled >= const Duration(seconds: 8) && !buffering) {
      buffering = true;
      _changed();
    }
  }

  bool _cancelAutomaticRecovery() {
    if (!preparing || !_automaticRecovery) return false;
    // Pause, focus and seek have already chosen the current intention.
    _rollbackIntention = null;
    cancelPreparation();
    return true;
  }

  void _onPlaybackFailure(SourceException failure) {
    if (_disposed || !_opened || preparing || _transitioning || _completed) {
      return;
    }
    final lease = committed;
    if (lease == null) return;
    final restricted =
        failure.kind == 'restricted' || failure.kind == 'rate-limited';
    if (restricted) _online?.backOff(failure);
    final transport = failure.kind == 'transport' && _remoteLease;
    // A stream denied mid-playback must re-resolve after cooldown instead of
    // resuming the rejected URL, while local media is unrelated to online limits.
    if (transport || failure.kind == 'decode' || restricted) {
      _needsRefresh = true;
    }
    if (!_canWatchPlayback) return;
    if (failure.kind == 'audio-output') {
      // libmpv can log an output error during a successful seek/resume.
      // Give that same media a short chance to advance before pausing it.
      _outputFailure ??= (
        media: _mediaRevision,
        control: _playbackControlRevision,
        position: position,
        verifyAt: _playbackNow + const Duration(milliseconds: 750),
        failure: failure,
      );
      return;
    }
    if (transport &&
        _online?.restriction == null &&
        !_recoveredThisInterruption &&
        _recoveries < 3 &&
        queue.currentId != null) {
      unawaited(_recover(lease));
    } else {
      unawaited(_suspendFailedPlayback(failure));
    }
  }

  Future<void> _suspendFailedPlayback(SourceException failure) async {
    _finishProgress(failure: failure);
    errorKind = failure.kind;
    error = failure.message;
    failedItem = committed?.item;
    _retry = () async {
      await resume();
      return wantsPlaying && error == null;
    };
    buffering = false;
    await pause();
  }

  Future<void> _recover(AudioLease lease) async {
    _finishProgress(failure: const SourceException('transport', '播放中断'));
    _recoveredThisInterruption = true;
    _recoveries++;
    final generation = _generation + 1;
    final success = await select(
      queue.currentId!,
      exactEntry: lease.entry,
      formatId: lease.track?.id,
      retainPosition: true,
      recovery: true,
      automaticRecovery: true,
      resolutionItem: lease.item,
      audition: auditioning,
      audioQuality: lease.quality,
    );
    if (_generation == generation && !success && !preparing) {
      buffering = false;
      if (!wantsPlaying) await engine.pause();
      _changed();
    }
  }

  Future<bool> applyTrack(String id) async => queue.currentId == null
      ? false
      : select(
          queue.currentId!,
          exactEntry: committed?.entry,
          formatId: id,
          resolutionItem: committed?.item,
          audition: auditioning,
          retainPosition: true,
          audioQuality: committed?.quality,
        );

  Future<bool> refreshCurrent({bool restartAtBeginning = false}) async =>
      queue.currentId == null || committed == null
      ? false
      : select(
          queue.currentId!,
          exactEntry: committed!.entry,
          formatId: committed!.track?.id,
          resolutionItem: committed!.item,
          audition: auditioning,
          retainPosition: !restartAtBeginning,
          resumeAt: restartAtBeginning ? Duration.zero : null,
          audioQuality: committed!.quality,
          recovery: true,
        );

  Future<bool> applyQuality(AudioQuality preference) async =>
      queue.currentId == null || committed?.entry == null
      ? false
      : select(
          queue.currentId!,
          exactEntry: committed!.entry,
          resolutionItem: committed!.item,
          audition: auditioning,
          retainPosition: true,
          audioQuality: preference,
        );
  Future<void> setVolume(double value) async {
    if (volume > 0) _audibleVolume = volume;
    volume = value.clamp(0, 1);
    library?.setPreference('volume', volume);
    await engine.setVolume(_effectiveVolume);
    _changed();
  }

  Future<void> toggleMute() =>
      setVolume(volume == 0 ? _audibleVolume ?? .8 : 0);

  Future<void> setRate(double value) async {
    rate = value.clamp(0.5, 2);
    library?.setPreference('rate', rate);
    await engine.setRate(rate);
    _changed();
  }

  void setQuality(AudioQuality value) {
    quality = value;
    library?.setPreference('quality', value.name);
    _changed();
  }

  void syncResumeSettings({bool notify = true}) {
    if (library != null) {
      resumePlaybackEnabled = library!.preference<bool>(
        'resumePlaybackEnabled',
        defaultResumePlaybackEnabled,
      );
      resumePlaybackThresholdSeconds = library!
          .preference<num>(
            'resumePlaybackThresholdSeconds',
            defaultResumePlaybackThresholdSeconds,
          )
          .toInt()
          .clamp(
            minResumePlaybackThresholdSeconds,
            maxResumePlaybackThresholdSeconds,
          );
    }
    if (!_opened && committed == null && queue.current != null) {
      restoreCurrentResumePreview(notify: false);
    }
    if (notify) {
      _progressChanged();
      _changed();
    }
  }

  void setResumePlaybackEnabled(bool value) {
    resumePlaybackEnabled = value;
    library?.setPreference('resumePlaybackEnabled', value);
    if (!_opened && committed == null && queue.current != null) {
      restoreCurrentResumePreview(notify: false);
      _progressChanged();
    }
    _changed();
  }

  void setResumePlaybackThresholdSeconds(int seconds) {
    final clamped = seconds.clamp(
      minResumePlaybackThresholdSeconds,
      maxResumePlaybackThresholdSeconds,
    );
    resumePlaybackThresholdSeconds = clamped;
    library?.setPreference('resumePlaybackThresholdSeconds', clamped);
    if (!_opened && committed == null && queue.current != null) {
      restoreCurrentResumePreview(notify: false);
      _progressChanged();
    }
    _changed();
  }

  void clearResumePositions() {
    _initialSeek = null;
    _resumePositions.clear();
    _resumeAliases.clear();
    _lastPersistedKey = null;
    _lastPersistedPosition = Duration.zero;
    _writeResumePositions();
    if (!_opened && committed == null && position > Duration.zero) {
      position = Duration.zero;
      _lastReported = Duration.zero;
      _progressChanged();
    }
    _changed();
  }

  void persistResumePosition({bool force = false}) {
    final lease = committed;
    if (lease != null && _opened && !auditioning && !_completed) {
      _recordResumeForLease(lease, position, duration, persist: force);
    }
  }

  void restoreCurrentResumePreview({bool notify = true}) {
    if (_opened || committed != null) return;
    final current = queue.current;
    if (current == null) return;
    final record = _lookupResumeRecordForItem(current.value);
    final fallbackDuration =
        current.value.entry?.duration ??
        current.value.catalogue?.duration ??
        Duration.zero;
    final effectiveDuration = record != null && record.duration > Duration.zero
        ? record.duration
        : fallbackDuration;
    final initialSeekAt = _initialSeekPositionFor(current.id, current.value);
    if (initialSeekAt != null) {
      position = initialSeekAt;
      if (effectiveDuration > Duration.zero) duration = effectiveDuration;
    } else if (record != null &&
        _qualifiesForResume(record.position, effectiveDuration)) {
      position = record.position;
      if (effectiveDuration > Duration.zero) duration = effectiveDuration;
    } else {
      position = Duration.zero;
      duration = fallbackDuration;
    }
    _lastReported = position;
    if (notify) {
      _progressChanged();
      _changed();
    }
  }

  Duration? _initialSeekPositionFor(String id, PlaybackItem item) {
    final seek = _initialSeek;
    if (seek == null ||
        seek.queueId != id ||
        seek.selectionKey != _selectionKey(item)) {
      return null;
    }
    return seek.position;
  }

  void _loadResumeState() {
    final raw = library?.preference<Map<String, dynamic>?>(
      'playbackPositions',
      null,
    );
    if (raw == null || raw['version'] != 1 || raw['items'] is! Map) return;
    final items = raw['items'] as Map;
    for (final entry in items.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! Map) continue;
      final posMs = value['positionMs'];
      final durMs = value['durationMs'];
      final updatedAt = value['updatedAt'];
      if (posMs is! num || !posMs.isFinite || posMs <= 0) continue;
      final parsedDur = durMs is num && durMs.isFinite && durMs > 0
          ? durMs.toInt()
          : 0;
      final parsedUpdated =
          updatedAt is num && updatedAt.isFinite && updatedAt >= 0
          ? updatedAt.toInt()
          : 0;
      _resumePositions[key] = _ResumeRecord(
        positionMs: posMs.toInt(),
        durationMs: parsedDur,
        updatedAt: parsedUpdated,
      );
    }
    if (raw['aliases'] is Map) {
      for (final entry in (raw['aliases'] as Map).entries) {
        if (entry.key is String &&
            entry.value is String &&
            _resumePositions.containsKey(entry.value) &&
            _isResumeAlias(entry.key as String, entry.value as String)) {
          _resumeAliases[entry.key as String] = entry.value as String;
        }
      }
    }
    _trimResumeRecords();
  }

  bool _isNearEnd(Duration pos, Duration dur) {
    if (dur <= Duration.zero) return false;
    if (pos >= dur) return true;
    final margin = dur > _resumeEndMargin * 2
        ? _resumeEndMargin
        : Duration.zero;
    return dur - pos <= margin;
  }

  bool _qualifiesForResume(Duration pos, Duration dur) {
    if (!resumePlaybackEnabled) return false;
    if (pos <= Duration.zero) return false;
    if (pos < resumePlaybackThreshold) return false;
    if (_isNearEnd(pos, dur)) return false;
    return true;
  }

  String _primaryResumeKeyForLease(AudioLease lease) {
    final entry = lease.entry;
    if (entry != null) return 'source:${entry.ref.key}';
    return _selectionKey(lease.item);
  }

  ({AudioLease lease, int revision, String key, String? alias})
  _resumeBindingFor(AudioLease lease) {
    final revision = library?.playbackIdentityRevision ?? 0;
    final cached = _resumeBinding;
    if (cached != null &&
        cached.lease == lease &&
        cached.revision == revision) {
      return cached;
    }
    final selection = _selectionKey(lease.item);
    final key = lease.entry == null
        ? selection
        : _primaryResumeKeyForLease(lease);
    return _resumeBinding = (
      lease: lease,
      revision: revision,
      key: key,
      alias: _isResumeAlias(selection, key) ? selection : null,
    );
  }

  _ResumeRecord? _lookupResumeRecordForItem(PlaybackItem item) {
    final key = _selectionKey(item);
    final direct = _resumePositions[key];
    if (direct != null) return direct;
    final alias = _resumeAliases[key];
    return alias == null ? null : _resumePositions[alias];
  }

  bool _isResumeAlias(String selectionKey, String primaryKey) =>
      selectionKey != primaryKey &&
      (!selectionKey.startsWith('source:') ||
          selectionKey.startsWith('source:bilibili:') &&
              selectionKey.endsWith(':') &&
              primaryKey.startsWith(selectionKey));

  Duration? _resumePositionForLease(AudioLease lease) {
    if (!resumePlaybackEnabled) return null;
    final primaryKey = _primaryResumeKeyForLease(lease);
    final record = lease.entry == null
        ? _lookupResumeRecordForItem(lease.item)
        : _resumePositions[primaryKey];
    if (record == null) return null;
    final entryDuration = lease.entry?.duration ?? Duration.zero;
    final effectiveDuration = entryDuration > Duration.zero
        ? entryDuration
        : record.duration;
    if (!_qualifiesForResume(record.position, effectiveDuration)) {
      return null;
    }
    return record.position;
  }

  void _recordResumeForLease(
    AudioLease lease,
    Duration pos,
    Duration dur, {
    bool persist = false,
  }) {
    final binding = _resumeBindingFor(lease);
    final primaryKey = binding.key;
    final alias = binding.alias;
    final effectiveDuration = dur > Duration.zero
        ? dur
        : (lease.entry?.duration ?? Duration.zero);
    if (pos <= Duration.zero || _isNearEnd(pos, effectiveDuration)) {
      final removed = _removeResumeKey(primaryKey, alias: alias);
      if (removed && lease.item.localPath == null) {
        _writeResumePositions();
      }
      return;
    }
    if (!resumePlaybackEnabled) return;
    _resumePositions[primaryKey] = _ResumeRecord(
      positionMs: pos.inMilliseconds,
      durationMs: effectiveDuration.inMilliseconds,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    if (alias != null) {
      _resumeAliases[alias] = primaryKey;
    }
    _trimResumeRecords();
    if (lease.item.localPath != null) return;
    final shouldPersist =
        persist ||
        primaryKey != _lastPersistedKey ||
        (_clock.elapsed - _lastPersistedElapsed) >= _resumeSaveInterval ||
        (pos - _lastPersistedPosition).abs() >= _resumeSaveInterval;
    if (shouldPersist) {
      _lastPersistedKey = primaryKey;
      _lastPersistedElapsed = _clock.elapsed;
      _lastPersistedPosition = pos;
      _writeResumePositions();
    }
  }

  void _recordResumeForItem(
    PlaybackItem item,
    Duration pos,
    Duration dur, {
    bool persist = false,
  }) {
    final selectionKey = _selectionKey(item);
    final primaryKey = _resumeAliases[selectionKey] ?? selectionKey;
    if (pos <= Duration.zero || _isNearEnd(pos, dur)) {
      final removed = _removeResumeKey(primaryKey, alias: selectionKey);
      if (removed && persist && item.localPath == null) {
        _writeResumePositions();
      }
      return;
    }
    if (!resumePlaybackEnabled) return;
    _resumePositions[primaryKey] = _ResumeRecord(
      positionMs: pos.inMilliseconds,
      durationMs: dur.inMilliseconds,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _trimResumeRecords();
    if (persist && item.localPath == null) {
      _lastPersistedKey = primaryKey;
      _lastPersistedElapsed = _clock.elapsed;
      _lastPersistedPosition = pos;
      _writeResumePositions();
    }
  }

  void _clearCurrentResumePosition({bool persist = false}) {
    final lease = committed;
    if (lease == null || auditioning) return;
    _clearResumeForLease(lease, persist: persist);
  }

  void _clearResumeForLease(AudioLease lease, {bool persist = false}) {
    final binding = _resumeBindingFor(lease);
    final removed = _removeResumeKey(binding.key, alias: binding.alias);
    if (removed && persist && lease.item.localPath == null) {
      _writeResumePositions();
    }
  }

  bool _removeResumeKey(String primaryKey, {String? alias}) {
    var removed = _resumePositions.remove(primaryKey) != null;
    if (alias != null && alias != primaryKey) {
      removed = _resumePositions.remove(alias) != null || removed;
      removed = _resumeAliases.remove(alias) != null || removed;
    }
    final staleAliases = _resumeAliases.entries
        .where((e) => e.value == primaryKey)
        .map((e) => e.key)
        .toList();
    for (final key in staleAliases) {
      _resumeAliases.remove(key);
      removed = true;
    }
    if (_lastPersistedKey == primaryKey) {
      _lastPersistedKey = null;
      _lastPersistedPosition = Duration.zero;
    }
    return removed;
  }

  void _trimResumeRecords() {
    if (_resumePositions.length <= _maxResumeRecords) return;
    final ordered = _resumePositions.entries.toList()
      ..sort((a, b) => a.value.updatedAt.compareTo(b.value.updatedAt));
    final overflow = _resumePositions.length - _maxResumeRecords;
    for (final entry in ordered.take(overflow)) {
      _removeResumeKey(entry.key);
    }
  }

  void _writeResumePositions() {
    final store = library;
    if (store == null) return;
    try {
      store.setPreference('playbackPositions', {
        'version': 1,
        'items': {
          for (final entry in _resumePositions.entries)
            entry.key: entry.value.toJson(),
        },
        if (_resumeAliases.isNotEmpty) 'aliases': Map.of(_resumeAliases),
      });
    } catch (_) {
      // Resume persistence is best-effort and must never interrupt playback.
    }
  }

  void setMode(PlayMode value) {
    if (queue.mode == value) return;
    if (value == PlayMode.shuffle) {
      _plan?.startShuffle(queue.currentId, markFirstVisited: true);
      if (!identical(_replacementPlan, _plan)) {
        _replacementPlan?.startShuffle(_replacementQueue?.currentId);
      }
    }
    queue.mode = value;
    _changed();
  }

  void setGroupShuffle(bool value) {
    queue.groupShuffle = value;
    _changed();
  }

  void setSleepDuration(Duration duration, SleepAction action) {
    _validateSleepAction(action);
    sleep.after(duration, _clock.elapsed, action);
    sleepError = null;
    lastSleepAction = null;
    _sleepChanged();
    _changed();
  }

  void setSleepTracks(int count, SleepAction action) {
    _validateSleepAction(action);
    sleep.afterTracks(count, action);
    sleepError = null;
    lastSleepAction = null;
    _sleepChanged();
    _changed();
  }

  void cancelSleep() {
    sleep.cancel();
    sleepError = null;
    lastSleepAction = null;
    _sleepChanged();
    _changed();
  }

  void _validateSleepAction(SleepAction action) {
    if (action == SleepAction.close && onSleepExit == null) {
      throw const LibraryException('当前客户端无法执行退出');
    }
  }

  void setSleepCurrent(SleepAction action) {
    if (!_opened) throw const LibraryException('请先播放一首音乐，再设置播完当前曲');
    _validateSleepAction(action);
    sleep.afterCurrent(action);
    sleepError = null;
    lastSleepAction = null;
    _sleepChanged();
    _changed();
  }

  Future<void> _sleepAction(SleepAction action) async {
    sleepActionPending = true;
    lastSleepAction = action;
    _sleepChanged();
    _changed();
    try {
      if (action == SleepAction.pause) {
        await pause();
      } else {
        await stop();
        if (action == SleepAction.close) await onSleepExit?.call();
      }
    } catch (_) {
      sleepError = '定时结束操作未完成，可以重新设置或取消';
    } finally {
      sleepActionPending = false;
      _sleepChanged();
      _changed();
    }
  }

  void remove(String id) {
    if (_initialSeek?.queueId == id) _initialSeek = null;
    if (pendingId == id) cancelPreparation();
    if (queue.currentId == id) {
      unawaited(stop());
      committed = null;
      duration = Duration.zero;
      error = null;
      failedItem = null;
    }
    queue.remove(id);
    _replacementQueue?.remove(id);
    _plan?.remove(id);
    if (_plan?.order.isEmpty == true) _plan = null;
    if (!identical(_replacementPlan, _plan)) _replacementPlan?.remove(id);
    _queueChanged();
    _changed();
  }

  void move(String id, int index, {bool next = false}) {
    final oldIndex = queue.items.indexWhere((item) => item.id == id);
    if (oldIndex < 0) return;
    final replacement = _replacementQueue;
    if (replacement != null) {
      final pendingIndex = replacement.items.indexWhere(
        (item) => item.id == id,
      );
      if (pendingIndex >= 0) {
        final current = replacement.currentIndex;
        final target = next
            ? current + (pendingIndex < current ? 0 : 1)
            : pendingIndex + index - oldIndex;
        replacement.move(id, target, next: next);
      }
    }
    queue.move(id, index, next: next);
    final items = queue.items;
    final moved = items.indexWhere((entry) => entry.id == id);
    _plan?.move(id, items.skip(moved + 1).firstOrNull?.id, next: next);
    final plan = _replacementPlan;
    if (replacement != null && plan != null && !identical(plan, _plan)) {
      final pending = replacement.items;
      final index = pending.indexWhere((entry) => entry.id == id);
      if (index >= 0) {
        plan.move(id, pending.skip(index + 1).firstOrNull?.id, next: next);
      }
    }
    _queueChanged();
    _changed();
  }

  void moveNext(String id) {
    final old = queue.items.indexWhere((entry) => entry.id == id);
    if (old < 0 || queue.currentId == id) return;
    move(
      id,
      queue.currentIndex + (old < queue.currentIndex ? 0 : 1),
      next: true,
    );
  }

  void moveToTail(String id) => move(id, queue.items.length - 1);

  void reloadPreferences({bool notify = true}) {
    final name = library?.preference('quality', 'automatic');
    quality = AudioQuality.values.firstWhere(
      (item) => item.name == name,
      orElse: () => AudioQuality.automatic,
    );
    syncResumeSettings(notify: notify);
  }

  Future<void> clear() async {
    // Invalidate the old queue synchronously, including when native stop fails.
    final stopping = stop();
    queue.replace([]);
    _plan = null;
    _queueChanged();
    committed = null;
    duration = Duration.zero;
    position = bufferedPosition = Duration.zero;
    failedItem = null;
    error = null;
    _changed();
    await stopping;
  }

  void clearError() {
    _retry = null;
    failedItem = null;
    errorKind = null;
    error = null;
    _changed();
  }

  Future<void> shutdown() => _closing ??= _shutdown();
  Future<void> _shutdown() async {
    _finishProgress(cancelled: true);
    lastStartup?.finish(cancelled: true);
    persistResumePosition(force: true);
    _disposed = true;
    ++_generation;
    _cancel?.cancel();
    if (engine is CancellableAudioOpening) {
      (engine as CancellableAudioOpening).cancelOpening();
    }
    _timer?.cancel();
    await _serial;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await focus?.abandonFocus();
    await focus?.dispose();
    await engine.dispose();
  }

  @override
  void dispose() {
    unawaited(shutdown());
    _progress.dispose();
    _sleepProgress.dispose();
    super.dispose();
  }
}

class _ResumeRecord {
  const _ResumeRecord({
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
  });
  final int positionMs;
  final int durationMs;
  final int updatedAt;
  Duration get position => Duration(milliseconds: positionMs);
  Duration get duration => Duration(milliseconds: durationMs);
  Map<String, Object> toJson() => {
    'positionMs': positionMs,
    'durationMs': durationMs,
    'updatedAt': updatedAt,
  };
}
