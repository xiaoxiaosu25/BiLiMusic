import 'dart:async';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

enum StartupStep {
  selection('选择版本'),
  search('搜索候选'),
  match('匹配歌曲'),
  metadata('读取视频和分 P'),
  tracks('获取音轨'),
  address('选择音频地址'),
  prefix('读取音频首段'),
  open('打开并解码音频'),
  progress('等待播放进度');

  const StartupStep(this.label);
  final String label;
}

String startupFailure(Object failure, StartupStep step) {
  if (failure is TimeoutException) return 'timeout';
  if (failure is DioException && CancelToken.isCancel(failure)) {
    return 'cancelled';
  }
  if (failure is SourceException) {
    return switch (failure.kind) {
      'timeout' ||
      'restricted' ||
      'rate-limited' ||
      'authentication' ||
      'cancelled' ||
      'network' ||
      'transport' ||
      'audio-output' ||
      'audio-check' ||
      'decode' ||
      'not-found' ||
      'unsupported' ||
      'needs-selection' ||
      'source-disabled' ||
      'upstream' ||
      'invalid-input' => failure.kind,
      _ => 'unknown',
    };
  }
  return step == StartupStep.open ? 'decode' : 'network';
}

/// One ephemeral selection. Zone values are inherited by Dio's pooled reads
/// and native endpoint attempts, never by a later selection on the same engine.
class StartupTrace {
  StartupTrace(this.quality, this.budget, {this.onStep, this.onFinish}) {
    begin(StartupStep.selection);
  }
  static int _serial = 0;
  final int id = ++_serial;
  final AudioQuality quality;
  final Duration budget;
  final void Function()? onStep;
  final void Function(StartupTrace)? onFinish;
  final _clock = Stopwatch()..start();
  final _steps = <StartupStep, Map<String, Object?>>{};
  StartupStep step = StartupStep.selection;
  int _startUs = 0;
  bool done = false;
  int? commitMs;
  int? candidates, eligible, parts, tracks;
  int prefixBytes = 0;
  bool automatic = false;
  SourceException? restriction;
  static StartupTrace? get current =>
      Zone.current[StartupTrace] as StartupTrace?;
  T run<T>(T Function() action) =>
      runZoned(action, zoneValues: {StartupTrace: this});
  Duration get remaining => budget - _clock.elapsed;
  int get elapsedMs => _clock.elapsedMilliseconds;
  Map<String, Object?> get _row => _steps[step]!;

  void _end(String status) {
    _row['status'] = status;
    _row['elapsedUs'] = _clock.elapsedMicroseconds - _startUs;
    if (step == StartupStep.metadata && status == 'passed') {
      _row['cache'] = _row['requests'] == 0 ? 'reused' : 'miss';
    }
  }

  void begin(StartupStep next, {bool? cached}) {
    if (done) return;
    if (_steps.isNotEmpty) _end('passed');
    step = next;
    _startUs = _clock.elapsedMicroseconds;
    _steps[next] = {
      'status': 'running',
      'attempts': 1,
      'requests': 0,
      'cache': cached == null
          ? 'n/a'
          : cached
          ? 'hit'
          : 'miss',
    };
    if (next != StartupStep.selection && next != StartupStep.progress) {
      onStep?.call();
    }
  }

  void endpoint(int index) {
    if (!done) _row['attempts'] = index + 1;
  }

  void request(RequestOptions options) {
    if (done) return;
    final count = (_row['requests'] as int) + 1;
    _row['requests'] = count;
    if (step == StartupStep.metadata) _row['cache'] = 'miss';
    if (step == StartupStep.prefix) _row['attempts'] = count;
    _row['operation'] = switch (options.uri.path.split('/').last) {
      'view' => 'videoInfo',
      'spi' => 'visitor',
      'nav' => 'session',
      'playurl' => 'playurl',
      'type' => 'search',
      _ => step == StartupStep.prefix ? 'cdn' : 'other',
    };
    _row.remove('http');
  }

  void response(int? status) {
    if (!done && status != null) _row['http'] = status;
  }

  void finish({Object? failure, bool cancelled = false, bool paused = false}) {
    if (done) return;
    done = true;
    _clock.stop();
    if (failure != null || cancelled) {
      final kind = cancelled ? 'cancelled' : startupFailure(failure!, step);
      _row['kind'] = kind;
      if (failure is SourceException && failure.code != null) {
        _row['code'] = failure.code;
      }
      _end(kind == 'cancelled' ? 'cancelled' : 'failed');
    } else {
      _end(paused ? 'paused' : 'passed');
    }
    onFinish?.call(this);
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'quality': quality.name,
    'automatic': automatic,
    'budgetMs': budget.inMilliseconds,
    'totalMs': elapsedMs,
    if (commitMs != null) 'commitMs': commitMs,
    if (candidates != null) 'candidates': candidates,
    if (eligible != null) 'eligible': eligible,
    if (parts != null) 'parts': parts,
    if (tracks != null) 'tracks': tracks,
    if (prefixBytes > 0) 'prefixBytes': prefixBytes,
    if (step == StartupStep.progress && _row['status'] == 'passed')
      'firstPositivePositionMs': elapsedMs,
    'steps': {
      for (final s in StartupStep.values)
        s.name:
            _steps[s] ??
            const {
              'status': 'notReached',
              'attempts': 0,
              'requests': 0,
              'elapsedUs': 0,
              'cache': 'n/a',
            },
    },
  };
}
