import 'dart:async';

import 'package:media_kit/media_kit.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'models.dart';
import 'startup_trace.dart';

abstract interface class AudioEngine {
  Stream<Duration> get positions;
  Stream<Duration> get durations;
  Stream<Duration> get bufferedPositions;
  Stream<bool> get playing;
  Stream<bool> get buffering;
  Stream<bool> get completed;
  Stream<String> get errors;
  Future<void> open(AudioLease source);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double value);
  Future<void> setRate(double value);
  Future<void> dispose();
}

abstract interface class CancellableAudioOpening {
  void cancelOpening();
}

abstract interface class AudioFailureEvents {
  Stream<SourceException> get runtimeFailures;
}

String? nativeAudioOpenFailureKind(PlayerLog log, {required bool remote}) {
  if (log.level != 'error' && log.level != 'fatal') return null;
  final component = log.prefix;
  final detail = log.text.toLowerCase();
  if (component == 'ao' ||
      component.startsWith('ao/') ||
      component == 'cplayer' && detail.contains('audio output')) {
    return 'audio-output';
  }
  if (remote &&
      (component == 'ffmpeg' || component == 'stream' || component == 'lavf') &&
      (detail.startsWith('tcp:') ||
          detail.contains('http error') ||
          detail.contains('server returned') ||
          detail.contains('connection timed out') ||
          detail.contains('connection reset') ||
          detail.contains('network is unreachable'))) {
    return 'transport';
  }
  return null;
}

class NativeAudioEngine
    implements AudioEngine, CancellableAudioOpening, AudioFailureEvents {
  NativeAudioEngine({
    bool diagnostics = false,
    this.verificationNullOutput = false,
  }) : player = Player(
         configuration: PlayerConfiguration(
           title: 'BiLiMusic',
           logLevel: diagnostics ? MPVLogLevel.debug : MPVLogLevel.error,
         ),
       );
  final Player player;
  final bool verificationNullOutput;
  Future<void>? _outputConfigured;
  Completer<void>? _openingReady;
  bool _openCancelled = false;
  Map<String, Object?>? _lastInitialization;
  bool get opening => _openingReady != null;
  @override
  void cancelOpening() {
    _openCancelled = true;
    if (_openingReady == null || _openingReady!.isCompleted) return;
    _openingReady!.completeError(StateError('音轨准备已取消'));
    unawaited(player.stop());
  }

  Future<Duration?> snapshotPosition() async {
    final native = player.platform;
    if (native is! NativePlayer) return null;
    final value = double.tryParse(await native.getProperty('time-pos'));
    return value != null && value.isFinite && value >= 0
        ? Duration(microseconds: (value * 1000000).round())
        : null;
  }

  Map<String, Object?> get decodedAudio => {
    'sampleRate': player.state.audioParams.sampleRate,
    'channels': player.state.audioParams.channelCount,
    'sampleFormat': player.state.audioParams.format,
    'bitrate': player.state.audioBitrate,
    'bufferedMs': player.state.buffer.inMilliseconds,
  };

  Future<Map<String, Object?>> nativeDiagnostics() async {
    final native = player.platform;
    if (native is! NativePlayer) return const {};
    final values = <String, Object?>{};
    for (final key in [
      'pause',
      'idle-active',
      'eof-reached',
      'current-ao',
      'duration',
      'time-pos',
      'audio-params/samplerate',
      'audio-params/channel-count',
      'audio-out-params/samplerate',
    ]) {
      try {
        values[key] = await native.getProperty(key);
      } catch (_) {
        values[key] = null;
      }
    }
    return {
      'properties': values,
      'opening': opening,
      'cancelled': _openCancelled,
      'lastInitialization': _lastInitialization,
    };
  }

  @override
  Stream<Duration> get positions => player.stream.position;
  @override
  Stream<Duration> get durations => player.stream.duration;
  @override
  Stream<Duration> get bufferedPositions => player.stream.buffer;
  @override
  Stream<bool> get playing => player.stream.playing;
  @override
  Stream<bool> get buffering => player.stream.buffering;
  @override
  Stream<bool> get completed => player.stream.completed;
  @override
  Stream<String> get errors => player.stream.error;

  @override
  Stream<SourceException> get runtimeFailures => player.stream.log
      .map((log) {
        final kind = nativeAudioOpenFailureKind(log, remote: true);
        if (kind == 'audio-output') {
          return const SourceException('audio-output', '音频输出设备未就绪，请检查后重试');
        }
        if (kind != 'transport') {
          if ((log.level == 'error' || log.level == 'fatal') &&
              (log.prefix == 'file' || log.prefix == 'ad')) {
            return const SourceException('decode', '音频无法读取或解码，请重试当前版本');
          }
          return null;
        }
        final status = RegExp(r'\b(412|429)\b').firstMatch(log.text);
        if (status != null) {
          final code = int.parse(status[1]!);
          return SourceException(
            code == 429 ? 'rate-limited' : 'restricted',
            '来源暂时限制请求，请稍后重试',
            code: code,
          );
        }
        return const SourceException('transport', '音频传输中断，请重试当前版本');
      })
      .where((failure) => failure != null)
      .cast<SourceException>();

  @override
  Future<void> open(AudioLease source) async {
    _openCancelled = false;
    if (verificationNullOutput) {
      await (_outputConfigured ??= (player.platform as NativePlayer)
          .setProperty('ao', 'null'));
    }
    final endpoints = {
      source.uri,
      ...?source.track?.alternatives,
    }.take(3).toList();
    const budget = Duration(seconds: 18);
    final elapsed = Stopwatch()..start();
    for (final (index, uri) in endpoints.indexed) {
      if (_openCancelled) throw const SourceException('cancelled', '音轨准备已取消');
      StartupTrace.current?.endpoint(index);
      final remaining = budget - elapsed.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException('音频读取超时');
      }
      final timeout = remaining ~/ (endpoints.length - index);
      try {
        await _openEndpoint(source, uri, timeout);
        return;
      } catch (failure) {
        if (_openCancelled) rethrow;
        if (failure is SourceException &&
            [
              'audio-output',
              'restricted',
              'rate-limited',
              'cancelled',
            ].contains(failure.kind)) {
          rethrow;
        }
        if (index == endpoints.length - 1) rethrow;
      }
    }
  }

  Future<void> _openEndpoint(
    AudioLease source,
    String uri,
    Duration timeout,
  ) async {
    // A demuxer duration alone does not prove that the new audio decoder and
    // output have initialized. Read libmpv's current properties after stop,
    // rather than accepting a delayed duration event from the previous file.
    await player.stop();
    if (_openCancelled) throw const SourceException('cancelled', '音轨准备已取消');
    final ready = Completer<void>();
    _openingReady = ready;
    final clock = Stopwatch()..start();
    var polling = false;
    var loadRequested = false;
    var initialized = false;
    final identity = {
      'ref': source.entry?.ref.toJson(),
      'formatId': source.track?.id,
    };
    _lastInitialization = {'stage': 'opening', ...identity};
    Map<String, Object?> lastProperties = const {};
    String? confirmedFailureKind;
    int? denied;
    final remote = switch (Uri.tryParse(uri)?.scheme) {
      'http' || 'https' => true,
      _ => false,
    };
    SourceException initializationFailure() {
      if (denied != null) {
        return SourceException(
          denied == 429 ? 'rate-limited' : 'restricted',
          '来源暂时限制请求，请稍后重试',
          code: denied,
        );
      }
      final decoded =
          int.tryParse('${lastProperties['audio-params/samplerate']}') ?? 0;
      final output =
          int.tryParse('${lastProperties['audio-out-params/samplerate']}') ?? 0;
      if (confirmedFailureKind == 'audio-output' ||
          decoded > 0 && output <= 0) {
        return const SourceException('audio-output', '音频输出设备未就绪，请检查输出设备后重试');
      }
      if (confirmedFailureKind == 'transport') {
        return const SourceException('transport', '音频传输中断，请重试当前版本');
      }
      return const SourceException('decode', '音轨解码未能初始化，请重试当前版本');
    }

    final poll = Timer.periodic(const Duration(milliseconds: 75), (_) async {
      if (!loadRequested || polling || ready.isCompleted) return;
      polling = true;
      try {
        final snapshot = await nativeDiagnostics();
        lastProperties = snapshot['properties'] as Map<String, Object?>? ?? {};
        final duration = double.tryParse('${lastProperties['duration']}') ?? 0;
        final sampleRate =
            int.tryParse('${lastProperties['audio-params/samplerate']}') ?? 0;
        final channels =
            int.tryParse('${lastProperties['audio-params/channel-count']}') ??
            0;
        final outputRate =
            int.tryParse('${lastProperties['audio-out-params/samplerate']}') ??
            0;
        if (duration > 0 &&
            sampleRate > 0 &&
            channels > 0 &&
            outputRate > 0 &&
            lastProperties['idle-active'] == 'no' &&
            !ready.isCompleted &&
            identical(_openingReady, ready) &&
            !_openCancelled) {
          ready.complete();
        }
      } finally {
        polling = false;
      }
    });
    final logSubscription = player.stream.log.listen((log) {
      final kind = nativeAudioOpenFailureKind(log, remote: remote);
      if (kind == 'transport') {
        final status = RegExp(r'\b(403|412|429)\b').firstMatch(log.text);
        if (status != null) denied = int.parse(status[1]!);
      }
      if (confirmedFailureKind != 'audio-output' && kind != null) {
        confirmedFailureKind = kind;
      }
    });
    final errorSubscription = errors.listen((value) async {
      // media_kit broadcasts the structured log and the derived error
      // separately. Let the earlier audio-output log reach its listener.
      await Future<void>.delayed(Duration.zero);
      if (value.isNotEmpty && !ready.isCompleted) {
        ready.completeError(initializationFailure());
      }
    });
    try {
      await Future.wait([
        player
            .open(Media(uri, httpHeaders: source.headers), play: false)
            .then((_) => loadRequested = true),
        ready.future.timeout(
          timeout,
          onTimeout: () => throw confirmedFailureKind != null
              ? initializationFailure()
              : TimeoutException('音频打开超时'),
        ),
      ], eagerError: true);
      initialized = true;
      _lastInitialization = {
        'stage': 'ready',
        ...identity,
        'elapsedMs': clock.elapsedMilliseconds,
        'properties': lastProperties,
      };
    } finally {
      if (!ready.isCompleted) ready.complete();
      if (!initialized) {
        _lastInitialization = {
          'stage': _openCancelled ? 'cancelled' : 'failed',
          ...identity,
          if (!_openCancelled) 'failureKind': initializationFailure().kind,
          'elapsedMs': clock.elapsedMilliseconds,
          'properties': lastProperties,
        };
      }
      if (identical(_openingReady, ready)) _openingReady = null;
      poll.cancel();
      await errorSubscription.cancel();
      await logSubscription.cancel();
    }
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> stop() => player.stop();
  @override
  Future<void> seek(Duration position) async {
    await player.seek(position);
    final native = player.platform;
    if (native is NativePlayer) {
      // media_kit's default absolute seek can settle on an earlier packet.
      // Keep its completion reset, then make lyric and rollback seeks exact.
      await native.command([
        'seek',
        (position.inMicroseconds / 1000000).toStringAsFixed(6),
        'absolute+exact',
      ]);
    }
  }

  @override
  Future<void> setVolume(double value) => player.setVolume(value * 100);
  @override
  Future<void> setRate(double value) => player.setRate(value);
  @override
  Future<void> dispose() => player.dispose();
}
