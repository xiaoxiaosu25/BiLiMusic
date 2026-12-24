import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:bilimusic/data/artwork_url.dart';
import 'package:bilimusic/platform/mobile_audio.dart';
import 'package:bilimusic/playback/audio_engine.dart';
import 'package:bilimusic/playback/audio_focus.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

class _FakeAudioEngine implements AudioEngine {
  final _positions = StreamController<Duration>.broadcast();
  final _durations = StreamController<Duration>.broadcast();
  final _buffered = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();

  final List<double> volumes = [];
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  bool isPlaying = false;

  @override
  Stream<Duration> get positions => _positions.stream;
  @override
  Stream<Duration> get durations => _durations.stream;
  @override
  Stream<Duration> get bufferedPositions => _buffered.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<String> get errors => _errors.stream;

  @override
  Future<void> open(AudioLease source) async {
    _durations.add(const Duration(minutes: 3));
    _positions.add(Duration.zero);
  }

  @override
  Future<void> play() async {
    playCalls++;
    isPlaying = true;
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    isPlaying = false;
    _playing.add(false);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    isPlaying = false;
    _playing.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    _positions.add(position);
  }

  @override
  Future<void> setVolume(double value) async {
    volumes.add(value);
  }

  @override
  Future<void> setRate(double value) async {}

  @override
  Future<void> dispose() async {
    await _positions.close();
    await _durations.close();
    await _buffered.close();
    await _playing.close();
    await _buffering.close();
    await _completed.close();
    await _errors.close();
  }
}

class _FakeAudioFocus implements AudioFocusClient {
  final _interruptions =
      StreamController<AudioFocusInterruptionEvent>.broadcast();
  final _noisy = StreamController<void>.broadcast();
  Completer<bool>? pendingFocus;
  bool grantFocus = true;
  int requestCount = 0;
  int abandonCount = 0;

  @override
  Future<bool> requestFocus() async {
    requestCount++;
    if (pendingFocus != null) {
      return pendingFocus!.future;
    }
    return grantFocus;
  }

  @override
  Future<void> abandonFocus() async {
    abandonCount++;
  }

  @override
  Stream<AudioFocusInterruptionEvent> get interruptions =>
      _interruptions.stream;

  @override
  Stream<void> get becomingNoisy => _noisy.stream;

  void emitInterruption({
    required bool began,
    required AudioFocusInterruption type,
  }) {
    _interruptions.add(AudioFocusInterruptionEvent(began: began, type: type));
  }

  void emitBecomingNoisy() => _noisy.add(null);

  @override
  Future<void> dispose() async {
    await _interruptions.close();
    await _noisy.close();
  }
}

class _FakeResolver implements PlaybackResolver {
  @override
  Future<AudioLease> resolve(
    PlaybackItem item, {
    required AudioQuality quality,
    MediaEntry? exactEntry,
    String? formatId,
    CancelToken? cancelToken,
  }) async => AudioLease(
    item: item,
    uri: 'https://example.com/${item.title}.m4a',
    entry:
        exactEntry ??
        item.entry ??
        MediaEntry(
          ref: const SourceRef('BV1k3411f7mX', cid: '900033694'),
          title: item.title,
          artists: item.artists,
        ),
  );
}

class _AndroidSessionFixture implements AudioSession {
  final operations = <bool>[];
  var _requestCached = false;
  var systemRequests = 0;

  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      const Stream.empty();
  @override
  Stream<void> get becomingNoisyEventStream => const Stream.empty();

  @override
  Future<bool> setActive(
    bool active, {
    AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
    AndroidAudioFocusGainType? androidAudioFocusGainType,
    AndroidAudioAttributes? androidAudioAttributes,
    bool? androidWillPauseWhenDucked,
    AudioSessionConfiguration fallbackConfiguration =
        const AudioSessionConfiguration.music(),
  }) async {
    operations.add(active);
    if (!active) {
      _requestCached = false;
      return true;
    }
    if (_requestCached) return true;
    _requestCached = true;
    return ++systemRequests > 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Android 焦点被拒后先清除缓存再处理并发的下一次申请', () async {
    final session = _AndroidSessionFixture();
    final focus = MobileAudioFocus.fromSession(session, resetDeniedFocus: true);
    addTearDown(focus.dispose);
    expect(await Future.wait([focus.requestFocus(), focus.requestFocus()]), [
      false,
      true,
    ]);
    expect(session.operations, [true, false, true]);
    expect(session.systemRequests, 2);
  });

  test('短暂音频焦点中断暂停后在焦点恢复时自动继续播放', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    addTearDown(controller.shutdown);

    expect(await controller.playOne(const PlaybackItem(title: '测试歌曲')), isTrue);
    expect(controller.wantsPlaying, isTrue);
    expect(engine.playCalls, 1);

    focus.emitInterruption(
      began: true,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.wantsPlaying, isFalse);
    expect(engine.pauseCalls, greaterThanOrEqualTo(1));

    focus.emitInterruption(
      began: false,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.wantsPlaying, isTrue);
    expect(engine.playCalls, 2);
  });

  test('短暂中断期间用户主动点击暂停，焦点恢复后保留最新暂停意图', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    addTearDown(controller.shutdown);

    await controller.playOne(const PlaybackItem(title: '测试歌曲'));
    focus.emitInterruption(
      began: true,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.wantsPlaying, isFalse);

    await controller.pause();
    focus.emitInterruption(
      began: false,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.wantsPlaying, isFalse);
    expect(engine.playCalls, 1);
  });

  test('取消切换后保留短暂焦点中断，等系统恢复才播放原轨', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    addTearDown(controller.shutdown);

    await controller.playOne(const PlaybackItem(title: '原音轨'));
    final pending = Completer<PlaybackItem>();
    final switching = controller.select(
      controller.queue.currentId!,
      prepareItem: (_) => pending.future,
    );
    focus.emitInterruption(
      began: true,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(Duration.zero);

    controller.cancelPreparation();
    pending.complete(const PlaybackItem(title: '候选音轨'));
    expect(await switching, isFalse);
    await controller.resume();
    expect(controller.wantsPlaying, isFalse);
    expect(engine.isPlaying, isFalse);
    expect(focus.requestCount, 1);

    focus.emitInterruption(
      began: false,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.title, '原音轨');
    expect(engine.isPlaying, isTrue);
    expect(focus.requestCount, 2);
  });

  test('永久失去音频焦点与耳机断开时立即暂停且不自动恢复', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    addTearDown(controller.shutdown);

    await controller.playOne(const PlaybackItem(title: '歌曲 A'));
    focus.emitInterruption(began: true, type: AudioFocusInterruption.loss);
    await Future<void>.delayed(Duration.zero);
    expect(controller.wantsPlaying, isFalse);

    focus.emitInterruption(began: false, type: AudioFocusInterruption.loss);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.wantsPlaying, isFalse);

    await controller.resume();
    expect(controller.wantsPlaying, isTrue);
    focus.emitBecomingNoisy();
    await Future<void>.delayed(Duration.zero);
    expect(controller.wantsPlaying, isFalse);
  });

  test('闪避降音期间不覆盖用户音量偏好并在结束后恢复', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    addTearDown(controller.shutdown);

    await controller.setVolume(0.8);
    await controller.playOne(const PlaybackItem(title: '测试歌曲'));
    focus.emitInterruption(began: true, type: AudioFocusInterruption.duck);
    await Future<void>.delayed(Duration.zero);
    expect(controller.volume, 0.8);
    expect(engine.volumes.last, closeTo(0.2, 0.001));

    focus.emitInterruption(began: false, type: AudioFocusInterruption.duck);
    await Future<void>.delayed(Duration.zero);
    expect(engine.volumes.last, closeTo(0.8, 0.001));
  });

  test('申请音频焦点被拒绝时保持暂停并保留当前曲目', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    addTearDown(controller.shutdown);

    await controller.playOne(const PlaybackItem(title: '测试歌曲'));
    await controller.pause();

    focus.grantFocus = false;
    await controller.resume();
    expect(controller.wantsPlaying, isFalse);
    expect(controller.committed?.item.title, '测试歌曲');
    expect(engine.playCalls, 1);
  });

  test('恢复播放请求焦点期间发生短暂焦点中断时保持暂停并在结束后恢复', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    addTearDown(controller.shutdown);

    await controller.playOne(const PlaybackItem(title: '测试歌曲'));
    await controller.pause();

    final gate = Completer<bool>();
    focus.pendingFocus = gate;
    final resuming = controller.resume();
    await Future<void>.delayed(Duration.zero);

    focus.emitInterruption(
      began: true,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(Duration.zero);
    focus.pendingFocus = null;
    gate.complete(true);
    await resuming;

    expect(controller.wantsPlaying, isFalse);
    expect(engine.playCalls, 1);

    focus.emitInterruption(
      began: false,
      type: AudioFocusInterruption.transientPause,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.wantsPlaying, isTrue);
    expect(engine.playCalls, 2);
  });

  test('BiLiAudioHandler 为所有远程封面统一附加 User-Agent 与平台 Referer', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    final handler = BiLiAudioHandler();
    addTearDown(() async {
      handler.unbind(controller);
      await controller.shutdown();
    });

    handler.bind(controller);
    await controller.playOne(
      const PlaybackItem(
        title: '外部封面测试',
        artwork: 'https://is1-ssl.mzstatic.com/image/thumb/cover.jpg',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    final media = handler.mediaItem.value;
    expect(media, isNotNull);
    expect(
      media!.artHeaders,
      artworkRequestHeaders(
        'https://is1-ssl.mzstatic.com/image/thumb/cover.jpg',
      ),
    );
    expect(media.artHeaders?['User-Agent'], sourceUserAgent);
    expect(media.artHeaders?.containsKey('Referer'), isFalse);

    await controller.playOne(
      const PlaybackItem(
        title: 'B站封面测试',
        artwork: 'https://i0.hdslb.com/bfs/archive/test.jpg',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    final biliMedia = handler.mediaItem.value;
    expect(biliMedia?.artHeaders?['User-Agent'], sourceUserAgent);
    expect(biliMedia?.artHeaders?['Referer'], 'https://www.bilibili.com/');
  });

  test('BiLiAudioHandler.stop 在错误或缓冲状态下仍清理状态并推送 idle', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    final handler = BiLiAudioHandler();
    addTearDown(() async {
      handler.unbind(controller);
      await controller.shutdown();
    });

    handler.bind(controller);
    controller.error = '网络错误';
    controller.errorKind = 'network';
    controller.buffering = true;

    await handler.stop();

    expect(controller.error, isNull);
    expect(controller.errorKind, isNull);
    expect(controller.failedItem, isNull);
    expect(controller.buffering, isFalse);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    expect(handler.playbackState.value.playing, isFalse);
  });

  test('BiLiAudioHandler 异步执行期间解绑后不覆盖 idle 状态', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    final handler = BiLiAudioHandler();
    addTearDown(() async {
      handler.unbind(controller);
      await controller.shutdown();
    });

    handler.bind(controller);
    await controller.playOne(const PlaybackItem(title: '解绑竞态测试'));
    await controller.pause();

    final gate = Completer<bool>();
    focus.pendingFocus = gate;
    final playing = handler.play();
    await Future<void>.delayed(Duration.zero);

    handler.unbind(controller);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );

    focus.pendingFocus = null;
    gate.complete(true);
    await playing;

    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    expect(handler.playbackState.value.playing, isFalse);
  });

  test('BiLiAudioHandler 当前 MediaItem.id 使用已提交来源身份，切歌后同步更新', () async {
    final engine = _FakeAudioEngine();
    final focus = _FakeAudioFocus();
    final controller = PlaybackController(
      engine: engine,
      resolver: _FakeResolver(),
      focus: focus,
    );
    final handler = BiLiAudioHandler();
    addTearDown(() async {
      handler.unbind(controller);
      await controller.shutdown();
    });
    handler.bind(controller);

    const first = PlaybackItem(
      title: '来源一',
      entry: MediaEntry(
        ref: SourceRef('BV1k3411f7mX', cid: '111'),
        title: '来源一',
      ),
    );
    const second = PlaybackItem(
      title: '来源二',
      entry: MediaEntry(
        ref: SourceRef('BV1k3411f7mX', cid: '222'),
        title: '来源二',
      ),
    );
    expect(
      await controller.playItems([first, second]),
      isTrue,
      reason: controller.error,
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      handler.mediaItem.value?.id,
      'bilibili:BV1k3411f7mX:111',
      reason: 'Now-playing MediaItem.id must be the committed source ref key',
    );
    expect(handler.queue.value.first.id, startsWith('queue-'));

    await handler.skipToNext();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      controller.committed?.entry?.ref.key,
      'bilibili:BV1k3411f7mX:222',
    );
    expect(
      handler.mediaItem.value?.id,
      'bilibili:BV1k3411f7mX:222',
    );
  });
}
