import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../data/artwork_url.dart';
import '../playback/audio_focus.dart';
import '../playback/controller.dart';
import '../playback/models.dart';
import '../data/artwork_cache.dart';

class MobileAudioFocus implements AudioFocusClient {
  @visibleForTesting
  MobileAudioFocus.fromSession(
    this._session, {
    required this.resetDeniedFocus,
  }) {
    _interruptionSub = _session.interruptionEventStream.listen((event) {
      if (_disposed) return;
      final type = switch (event.type) {
        AudioInterruptionType.duck => AudioFocusInterruption.duck,
        AudioInterruptionType.pause => AudioFocusInterruption.transientPause,
        AudioInterruptionType.unknown => AudioFocusInterruption.loss,
      };
      _interruptions.add(
        AudioFocusInterruptionEvent(began: event.begin, type: type),
      );
    });
    _noisySub = _session.becomingNoisyEventStream.listen((_) {
      if (!_disposed) _becomingNoisy.add(null);
    });
  }

  final AudioSession _session;
  final bool resetDeniedFocus;
  final _interruptions =
      StreamController<AudioFocusInterruptionEvent>.broadcast();
  final _becomingNoisy = StreamController<void>.broadcast();
  late final StreamSubscription<AudioInterruptionEvent> _interruptionSub;
  late final StreamSubscription<void> _noisySub;
  bool _disposed = false;
  Future<void> _activation = Future.value();

  static Future<MobileAudioFocus?> create() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    return MobileAudioFocus.fromSession(
      session,
      resetDeniedFocus: Platform.isAndroid,
    );
  }

  Future<bool> _setActive(bool active) {
    if (_disposed) return Future.value(false);
    final operation = _activation.then((_) async {
      final granted = await _session.setActive(active);
      if (active && !granted && resetDeniedFocus) {
        // audio_session retains a denied Android request until it is abandoned.
        await _session.setActive(false);
      }
      return granted;
    });
    _activation = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  @override
  Future<bool> requestFocus() => _setActive(true);

  @override
  Future<void> abandonFocus() async {
    await _setActive(false);
  }

  @override
  Stream<AudioFocusInterruptionEvent> get interruptions =>
      _interruptions.stream;

  @override
  Stream<void> get becomingNoisy => _becomingNoisy.stream;

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _activation;
    await _interruptionSub.cancel();
    await _noisySub.cancel();
    await _interruptions.close();
    await _becomingNoisy.close();
  }
}

class BiLiAudioHandler extends BaseAudioHandler with SeekHandler {
  BiLiAudioHandler({@visibleForTesting bool? useLocalArtworkCache})
    : _useLocalArtworkCache = useLocalArtworkCache ?? Platform.isIOS;

  final bool _useLocalArtworkCache;
  PlaybackController? _controller;
  String? _lastMediaSignature;
  String? _cachedArtworkKey;
  Uri? _cachedArtworkFileUri;
  int _artworkResolveGeneration = 0;
  int? _lastQueueRevision;
  int? _lastMediaRevision;
  Duration? _lastMediaDuration;
  String? _lastStateSignature;
  DateTime? _lastPositionBroadcastAt;
  Duration _lastBroadcastPosition = Duration.zero;
  bool _lastBroadcastPlaying = false;
  AudioProcessingState _lastBroadcastProcessing = AudioProcessingState.idle;
  double _lastBroadcastSpeed = 1.0;

  void bind(PlaybackController controller) {
    if (identical(_controller, controller)) return;
    unbind(_controller);
    _controller = controller;
    _lastMediaSignature = null;
    _lastQueueRevision = null;
    _lastStateSignature = null;
    controller.addListener(_syncAll);
    controller.progress.addListener(_syncProgress);
    _syncAll();
  }

  void unbind(PlaybackController? controller) {
    final active = _controller;
    if (active == null ||
        (controller != null && !identical(active, controller))) {
      return;
    }
    active.removeListener(_syncAll);
    active.progress.removeListener(_syncProgress);
    _controller = null;
    _artworkResolveGeneration++;
    _cachedArtworkKey = null;
    _cachedArtworkFileUri = null;
    _lastMediaSignature = null;
    _lastQueueRevision = null;
    _lastMediaRevision = null;
    _lastMediaDuration = null;
    _lastStateSignature = null;
    queue.add(const []);
    mediaItem.add(null);
    playbackState.add(
      PlaybackState(processingState: AudioProcessingState.idle, playing: false),
    );
  }

  void _syncAll() {
    final controller = _controller;
    if (controller == null) return;
    _syncQueue(controller);
    _syncMediaItem(controller);
    _syncPlaybackState(controller, forcePositionSync: false);
  }

  void _syncProgress() {
    final controller = _controller;
    if (controller == null) return;
    if (_lastQueueRevision != controller.queueContentsRevision ||
        _lastMediaRevision != controller.mediaRevision) {
      _syncAll();
      return;
    }
    if (_lastMediaDuration != controller.duration) _syncMediaItem(controller);
    _syncPlaybackState(controller, forcePositionSync: false);
  }

  MediaItem _toMediaItem(
    PlaybackItem item, {
    String? idOverride,
    Duration? durationOverride,
  }) {
    final entry = item.entry;
    final id =
        idOverride ??
        entry?.ref.key ??
        item.songId ??
        item.catalogue?.id ??
        item.title;
    final artists = item.artists.isNotEmpty
        ? item.artists
        : (entry?.artists ?? const <String>[]);
    final artist = artists.isNotEmpty
        ? artists.join(' / ')
        : (entry?.uploader ?? 'BiLiMusic');
    final artwork = sizedArtworkUrl(
      item.artwork ?? entry?.artwork,
      pixelSize: 600,
    );
    final artUri = _parseArtUri(artwork);
    final artHeaders = _artHeadersFor(artUri);
    final duration = durationOverride ?? entry?.duration;
    return MediaItem(
      id: id,
      title: item.title,
      artist: artist,
      album: entry?.videoTitle,
      duration: duration != null && duration > Duration.zero ? duration : null,
      artUri: artUri,
      artHeaders: artHeaders,
    );
  }

  static Uri? _parseArtUri(String? raw) {
    if (raw == null || raw.isEmpty || raw.startsWith('data:')) return null;
    final parsed = Uri.tryParse(raw);
    if (parsed != null &&
        (parsed.scheme == 'http' ||
            parsed.scheme == 'https' ||
            parsed.scheme == 'file' ||
            parsed.scheme == 'content')) {
      return parsed;
    }
    if (File(raw).existsSync()) {
      return Uri.file(raw);
    }
    return null;
  }

  static Map<String, String>? _artHeadersFor(Uri? artUri) {
    if (artUri == null) return null;
    if (artUri.scheme == 'http' || artUri.scheme == 'https') {
      return artworkRequestHeaders(artUri.toString());
    }
    return null;
  }

  void _syncQueue(PlaybackController controller) {
    final revision = controller.queueContentsRevision;
    if (revision == _lastQueueRevision) return;
    _lastQueueRevision = revision;
    final entries = controller.queue.items;
    queue.add(
      entries
          .map((e) => _toMediaItem(e.value, idOverride: e.id))
          .toList(growable: false),
    );
  }

  void _syncMediaItem(PlaybackController controller) {
    _lastMediaRevision = controller.mediaRevision;
    _lastMediaDuration = controller.duration;
    final committed = controller.committed;
    final current = controller.queue.current;
    if (committed == null && current == null) {
      if (_lastMediaSignature != null) {
        _lastMediaSignature = null;
        _cachedArtworkKey = null;
        _cachedArtworkFileUri = null;
        _artworkResolveGeneration++;
        mediaItem.add(null);
      }
      return;
    }
    final title = controller.title;
    final artists = controller.artists;
    final artist = artists.isNotEmpty
        ? artists.join(' / ')
        : (committed?.entry?.uploader ?? 'BiLiMusic');
    final album =
        committed?.entry?.videoTitle ?? current?.value.entry?.videoTitle;
    final artwork = sizedArtworkUrl(controller.artwork, pixelSize: 600);
    final artUri = _parseArtUri(artwork);
    final duration = controller.duration > Duration.zero
        ? controller.duration
        : (committed?.entry?.duration ?? current?.value.entry?.duration);
    // Now-playing MediaItem.id is the committed source identity (matching
    // Android MediaSession / CarPlay expectations), while queued items keep
    // their occurrence-specific queue IDs in _syncQueue.
    final id = committed?.entry?.ref.key ?? current?.id ?? 'bilimusic-current';
    final signature =
        '$id|$title|$artist|${album ?? ''}|${artwork ?? ''}|${duration?.inMilliseconds ?? 0}';
    if (signature == _lastMediaSignature) return;
    _lastMediaSignature = signature;
    final artHeaders = _artHeadersFor(artUri);
    final needsLocalArtworkCache =
        _useLocalArtworkCache &&
        artwork != null &&
        artwork.isNotEmpty &&
        (artwork.startsWith('data:image/') ||
            (artUri != null &&
                (artUri.scheme == 'http' || artUri.scheme == 'https')));
    Uri? publishedArtUri = artUri;
    Map<String, String>? publishedArtHeaders = artHeaders;
    var hasCachedLocalArtwork = false;
    if (needsLocalArtworkCache) {
      if (_cachedArtworkKey == artwork && _cachedArtworkFileUri != null) {
        publishedArtUri = _cachedArtworkFileUri;
        publishedArtHeaders = null;
        hasCachedLocalArtwork = true;
      } else {
        // Avoid publishing remote https:// URIs to iOS MPNowPlayingInfoCenter
        // before local caching completes, since iOS fetches them without Referer
        // headers and triggers CDN 403 errors / artwork flicker.
        publishedArtUri = null;
        publishedArtHeaders = null;
      }
    } else {
      _cachedArtworkKey = null;
      _cachedArtworkFileUri = null;
      _artworkResolveGeneration++;
    }
    final item = MediaItem(
      id: id,
      title: title,
      artist: artist,
      album: album,
      duration: duration != null && duration > Duration.zero ? duration : null,
      artUri: publishedArtUri,
      artHeaders: publishedArtHeaders,
    );
    mediaItem.add(item);

    // iOS MPNowPlayingInfoCenter & CarPlay NowPlaying fetch artwork natively
    // without custom Referer headers, causing Bilibili/Netease CDN 403s.
    // Cache the artwork locally via ArtworkDiskCache and re-publish a file:// URI.
    if (needsLocalArtworkCache && !hasCachedLocalArtwork) {
      final generation = ++_artworkResolveGeneration;
      unawaited(
        ArtworkDiskCache.ensureCachedFilePath(artwork, headers: artHeaders)
            .then((localPath) {
              if (localPath == null ||
                  generation != _artworkResolveGeneration ||
                  _lastMediaSignature != signature ||
                  _controller == null) {
                return;
              }
              final fileUri = Uri.file(localPath);
              _cachedArtworkKey = artwork;
              _cachedArtworkFileUri = fileUri;
              mediaItem.add(
                MediaItem(
                  id: item.id,
                  title: item.title,
                  artist: item.artist,
                  album: item.album,
                  duration: item.duration,
                  artUri: fileUri,
                ),
              );
            }),
      );
    }
  }

  void _syncPlaybackState(
    PlaybackController controller, {
    required bool forcePositionSync,
  }) {
    final processingState = controller.preparing
        ? AudioProcessingState.loading
        : controller.buffering
        ? AudioProcessingState.buffering
        : controller.error != null && !controller.hasActiveAudio
        ? AudioProcessingState.error
        : controller.hasActiveAudio
        ? AudioProcessingState.ready
        : AudioProcessingState.idle;
    final playing =
        controller.playing || (controller.preparing && controller.wantsPlaying);
    final queueIndex = controller.queue.currentIndex;
    final validQueueIndex = queueIndex >= 0 ? queueIndex : null;
    final position = controller.position;
    final speed = controller.rate;
    final stateSignature =
        '${processingState.index}|$playing|$validQueueIndex|$speed';

    final now = DateTime.now();
    var positionDiscontinuity = forcePositionSync;
    if (!positionDiscontinuity) {
      if (!playing &&
          (position.inMilliseconds - _lastBroadcastPosition.inMilliseconds)
                  .abs() >
              100) {
        positionDiscontinuity = true;
      } else {
        final elapsedMs = _lastPositionBroadcastAt == null
            ? 0
            : now.difference(_lastPositionBroadcastAt!).inMilliseconds;
        final projectedMs =
            _lastBroadcastPlaying &&
                _lastBroadcastProcessing == AudioProcessingState.ready
            ? _lastBroadcastPosition.inMilliseconds +
                  (_lastBroadcastSpeed * elapsedMs).round()
            : _lastBroadcastPosition.inMilliseconds;
        if ((position.inMilliseconds - projectedMs).abs() > 900) {
          positionDiscontinuity = true;
        }
      }
    }

    if (!positionDiscontinuity && stateSignature == _lastStateSignature) {
      return;
    }

    _lastStateSignature = stateSignature;
    _lastPositionBroadcastAt = now;
    _lastBroadcastPosition = position;
    _lastBroadcastPlaying = playing;
    _lastBroadcastProcessing = processingState;
    _lastBroadcastSpeed = speed;

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.playPause,
          MediaAction.play,
          MediaAction.pause,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
          MediaAction.stop,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: playing,
        updatePosition: position,
        bufferedPosition: controller.bufferedPosition,
        speed: speed,
        updateTime: now,
        queueIndex: validQueueIndex,
        errorMessage: processingState == AudioProcessingState.error
            ? controller.error
            : null,
      ),
    );
  }

  @override
  Future<void> play() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.resume();
    if (!identical(_controller, controller)) return;
    _syncPlaybackState(controller, forcePositionSync: true);
  }

  @override
  Future<void> pause() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.pause();
    if (!identical(_controller, controller)) return;
    _syncPlaybackState(controller, forcePositionSync: true);
  }

  @override
  Future<void> stop() async {
    final controller = _controller;
    if (controller != null) {
      final stopping = controller.stop();
      final request = controller.preparationRevision;
      await stopping;
      if (!identical(_controller, controller) ||
          controller.preparationRevision != request ||
          controller.wantsPlaying) {
        return;
      }
    }
    _lastStateSignature = null;
    _lastPositionBroadcastAt = DateTime.now();
    _lastBroadcastPosition = Duration.zero;
    _lastBroadcastPlaying = false;
    _lastBroadcastProcessing = AudioProcessingState.idle;
    playbackState.add(
      PlaybackState(processingState: AudioProcessingState.idle, playing: false),
    );
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    final controller = _controller;
    if (controller == null) return;
    await controller.seek(position);
    if (!identical(_controller, controller)) return;
    _syncPlaybackState(controller, forcePositionSync: true);
  }

  @override
  Future<void> skipToNext() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.next();
    if (!identical(_controller, controller)) return;
    _syncAll();
  }

  @override
  Future<void> skipToPrevious() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.previous();
    if (!identical(_controller, controller)) return;
    _syncAll();
  }

  @override
  Future<void> setSpeed(double speed) async {
    final controller = _controller;
    if (controller == null) return;
    await controller.setRate(speed);
    if (!identical(_controller, controller)) return;
    _syncPlaybackState(controller, forcePositionSync: true);
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    final controller = _controller;
    if (controller == null) return;
    final items = controller.queue.items;
    if (index < 0 || index >= items.length) return;
    await controller.select(items[index].id, play: true);
    if (!identical(_controller, controller)) return;
    _syncAll();
  }

  @override
  Future<void> onTaskRemoved() async {
    final controller = _controller;
    if (controller != null && !controller.wantsPlaying && !controller.playing) {
      await stop();
    }
  }
}

class MobileAudioBridge {
  static const _platformChannel = MethodChannel('bilimusic/android_platform');
  static BiLiAudioHandler? _handler;
  static Future<BiLiAudioHandler>? _initializing;
  static int _attachGeneration = 0;
  static PlaybackController? _desiredController;

  static BiLiAudioHandler? get handler => _handler;

  static Future<MobileAudioFocus?> prepareFocus() => MobileAudioFocus.create();

  static Future<bool> attach(
    PlaybackController controller, {
    bool requestPermission = true,
  }) async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    final generation = ++_attachGeneration;
    _desiredController = controller;
    if (Platform.isAndroid && requestPermission) {
      try {
        await _platformChannel.invokeMethod<bool>(
          'request_notification_permission',
        );
      } catch (_) {
        // Non-fatal: playback and MediaSession still function without POST_NOTIFICATIONS.
      }
    }
    if (generation != _attachGeneration ||
        !identical(_desiredController, controller)) {
      return false;
    }
    try {
      final handler = await (_initializing ??= _initHandler());
      _handler = handler;
      if (generation != _attachGeneration ||
          !identical(_desiredController, controller)) {
        return false;
      }
      handler.bind(controller);
      return true;
    } catch (_) {
      _initializing = null;
      return false;
    }
  }

  static Future<BiLiAudioHandler> _initHandler() => AudioService.init(
    builder: BiLiAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'app.bilimusic.bilimusic.channel.audio',
      androidNotificationChannelName: '音乐播放',
      androidNotificationChannelDescription: 'BiLiMusic 后台播放与媒体控制',
      androidNotificationIcon: 'drawable/ic_stat_music',
      notificationColor: Color(0xFF1F1D1A),
      androidStopForegroundOnPause: false,
      androidNotificationClickStartsActivity: true,
      artDownscaleWidth: 512,
      artDownscaleHeight: 512,
    ),
  );

  static void detach(PlaybackController controller) {
    if (identical(_desiredController, controller)) {
      ++_attachGeneration;
      _desiredController = null;
    }
    _handler?.unbind(controller);
  }
}
