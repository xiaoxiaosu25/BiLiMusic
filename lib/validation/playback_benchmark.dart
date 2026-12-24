import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../platform/native_window.dart';
import '../playback/models.dart';
import 'smoke.dart';
import 'window_capture.dart';

Future<void> _frame() async {
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Map<String, Object> _distribution(List<double> values) {
  if (values.isEmpty) {
    return {
      'samples': 0,
      'unavailable': 'The Windows engine did not report rasterized FrameTiming for these updates',
    };
  }
  final sorted = [...values]..sort();
  double at(double fraction) =>
      sorted[math.max(0, (sorted.length * fraction).ceil() - 1)];
  return {
    'samples': values.length,
    'medianMs': at(.5),
    'p95Ms': at(.95),
    'maxMs': sorted.last,
  };
}

/// The identical entry point is copied into the batch-three baseline checkout.
/// Measures native replacements and actual lyric calibration frames at Release.
Future<Map<String, Object?>> runPlaybackBenchmark(
  AppState app,
  GlobalKey captureKey,
  String directory,
  String label,
  List<String> uiErrors,
) async {
  await Directory(directory).create(recursive: true);
  await NativeWindow.configureMain(width: 1440, height: 900);
  await NativeWindow.show();
  await Future<void>.delayed(const Duration(milliseconds: 350));
  const entry = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '440'),
    title: '播放与歌词同场测量',
    artists: ['隔离 PCM'],
    duration: Duration(seconds: 60),
  );
  final paths = [
    for (final frequency in [440, 660])
      await createVerificationWave(
        app.dataDirectory,
        'benchmark-$frequency',
        60,
        frequency,
      ),
  ];
  final items = [
    for (final path in paths)
      PlaybackItem(title: entry.title, entry: entry, localPath: path),
  ];
  await app.playback.setVolume(0);
  if (!await app.playback.playItems(items)) {
    throw StateError(app.playback.error ?? 'PCM benchmark failed');
  }
  await app.playback.pause();
  await app.playback.seek(const Duration(seconds: 20));
  app.saveLyrics(
    entry.ref.key,
    [
      for (var i = 0; i < 120; i++)
        '[${(i ~/ 120).toString().padLeft(2, '0')}:${((i ~/ 2) % 60).toString().padLeft(2, '0')}.${i.isEven ? '00' : '50'}]同场歌词第 $i 句，音乐沿着时间继续。',
    ].join('\n'),
  );
  app.setPreference('themeMode', 'dark');
  app.setPreference('palette', 'paper');
  app.navigate(AppPage.player);
  app.immersive = true;
  app.changed();
  await _frame();
  await Future<void>.delayed(const Duration(milliseconds: 600));
  final manualFocus =
      Platform.environment['BILIMUSIC_BENCHMARK_MANUAL_FOCUS'] == '1';
  if (manualFocus) {
    final ready = File('${app.dataDirectory}/benchmark-ready.json');
    final start = File('${app.dataDirectory}/benchmark-start');
    await ready.writeAsString(
      '{"phase":"playback-benchmark-focus","state":"paused at 20000 ms"}',
      flush: true,
    );
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (!start.existsSync() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!start.existsSync()) {
      throw StateError('Benchmark focus gate expired');
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }
  var notifications = 0;
  void changed() => notifications++;
  app.addListener(changed);
  final frameBuild = <double>[];
  final frameRaster = <double>[];
  void timings(List<ui.FrameTiming> frames) {
    for (final frame in frames) {
      frameBuild.add(frame.buildDuration.inMicroseconds / 1000);
      frameRaster.add(frame.rasterDuration.inMicroseconds / 1000);
    }
  }

  final calibration = <double>[];
  try {
    for (var i = 0; i < 5; i++) {
      app.setPreviewOffset(i.isEven ? 50 : 0);
      await _frame();
    }
    notifications = 0;
    SchedulerBinding.instance.addTimingsCallback(timings);
    for (var i = 0; i < 25; i++) {
      final clock = Stopwatch()..start();
      app.setPreviewOffset(i.isEven ? 50 : 0);
      await _frame();
      calibration.add(clock.elapsedMicroseconds / 1000);
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  } finally {
    SchedulerBinding.instance.removeTimingsCallback(timings);
    app.removeListener(changed);
  }
  app.setPreviewOffset(null);
  final replacement = <double>[];
  final exactPositions = <int>[];
  final id = app.playback.queue.currentId!;
  for (var i = 0; i < 15; i++) {
    final position = app.playback.position;
    final clock = Stopwatch()..start();
    final ok = await app.playback.select(
      id,
      exactEntry: entry,
      resolutionItem: items[i % 2],
      resumeAt: position,
      audition: true,
    );
    if (!ok ||
        app.playback.queue.currentId != id ||
        app.playback.wantsPlaying) {
      throw StateError('Native replacement changed identity or intention');
    }
    exactPositions.add((app.playback.position - position).inMilliseconds);
    if (i >= 3) replacement.add(clock.elapsedMicroseconds / 1000);
  }
  await _frame();
  final image = '$directory/$label-playback.png';
  await File(image).writeAsBytes(await captureWindow(captureKey));
  return {
    'success': uiErrors.isEmpty && exactPositions.every((value) => value == 0),
    'phase': 'playback-benchmark',
    'fixture': 'playback-lyrics-v1',
    'label': label,
    'platform': Platform.operatingSystem,
    'dataDirectory': app.dataDirectory,
    'window': await NativeWindow.metrics(),
    'theme': 'paper-dark',
    'manualFocusGate': manualFocus,
    'decoder': 'media_kit/libmpv',
    'audio': '22050 Hz mono s16le, 440/660 Hz, 60 s',
    'state': 'paused at 20000 ms',
    'warmups': {'calibration': 5, 'replacement': 3},
    'calibrationResponse': _distribution(calibration),
    'appNotificationsFor25CalibrationUpdates': notifications,
    'calibrationFrames': {
      'renderedFrameCount': frameBuild.length,
      'build': _distribution(frameBuild),
      'raster': _distribution(frameRaster),
    },
    'nativeReplacementResponse': _distribution(replacement),
    'positionErrorMs': exactPositions,
    'samplesMs': {
      'calibration': calibration,
      'replacement': replacement,
      'frameBuild': frameBuild,
      'frameRaster': frameRaster,
    },
    'rssBytes': ProcessInfo.currentRss,
    'screenshot': image,
    'uiErrors': uiErrors,
    'method': 'Same Release page and input; callback to endOfFrame, three native warmups then 12 committed replacements. No physical input or monitor scan timing.',
  };
}
