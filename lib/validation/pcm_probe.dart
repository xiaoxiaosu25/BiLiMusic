import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../playback/audio_engine.dart';
import '../platform/pcm.dart';
import '../platform/native_window.dart';
import '../platform/diagnostics_log.dart';
import '../playback/models.dart';
import 'smoke.dart';
import 'window_capture.dart';

Future<Map<String, Object?>> runPcmProbe(
  AppState app, {
  GlobalKey? captureKey,
  String? directory,
  List<String> uiErrors = const [],
}) async {
  final engine = app.playback.engine as NativeAudioEngine;
  final pcm = PlaybackPcm();
  final checks = <Map<String, Object?>>[];
  final visual = <Map<String, Object?>>[];
  final screenshots = <String>[];
  var stage = 'known-pcm';
  Map<String, Object?>? failure;
  Future<void> frame() async {
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 5),
    );
  }

  Future<void> capture(String name) async {
    await frame();
    final file = File('$directory/$name.png');
    await file.writeAsBytes(await captureWindow(captureKey!));
    screenshots.add(file.path);
  }

  Future<void> activeSample() => waitForVerification(
    () =>
        app.pcm.active &&
        app.pcm.running &&
        (app.pcm.spectrum?.rms ?? 0) > .0001,
    'visible real PCM spectrum',
  );
  Future<void> released(String name) async {
    await waitForVerification(() => !app.pcm.active, name);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final status = await app.pcm.nativeStatus();
    final passed = status['running'] == false && status['threadOwned'] == false;
    visual.add({'name': name, 'passed': passed, 'native': status});
    if (!passed) throw StateError('PCM capture was not released: $name');
  }

  Future<void> sample(String name, PlaybackItem item, {int? hz}) async {
    stage = name;
    await app.playback.stop();
    await app.playback.setVolume(.8);
    if (!await app.playback.playItems([item])) {
      throw StateError('PCM probe playback did not start');
    }
    await pcm.setActive(true);
    final timer = Stopwatch()..start();
    final readings = <({double rms, double hz, int sequence})>[];
    var previousSequence = -1;
    while (timer.elapsed.inSeconds < 12) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final current = pcm.spectrum;
      if (current != null &&
          pcm.sequence != previousSequence &&
          current.rms > .0001) {
        readings.add((
          rms: current.rms,
          hz: current.dominantHz,
          sequence: pcm.sequence,
        ));
        previousSequence = pcm.sequence;
      }
      if (readings.length >= 24 &&
          engine.player.state.position.inMilliseconds >= 1500) {
        break;
      }
    }
    final rms = readings.map((r) => r.rms).toList()..sort();
    final frequencies = readings.map((r) => r.hz).toList()..sort();
    final medianRms = rms.isEmpty ? 0.0 : rms[rms.length ~/ 2];
    final dominantHz = frequencies.isEmpty
        ? null
        : frequencies[frequencies.length ~/ 2];
    final sequence = pcm.sequence;
    final position = engine.player.state.position;
    String? renderBackend;
    try {
      renderBackend = await (engine.player.platform as NativePlayer)
          .getProperty('current-ao');
    } catch (_) {}
    await app.playback.pause();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await pcm.read();
    final pauseRms = pcm.spectrum?.rms;
    await app.playback.resume();
    await app.playback.setVolume(0);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await pcm.read();
    final muteRms = pcm.spectrum?.rms;
    await app.playback.setVolume(.8);
    await pcm.setActive(false);
    final released = await pcm.nativeStatus();
    checks.add({
      'name': name,
      'expectedHz': hz,
      'dominantHz': dominantHz,
      'rms': medianRms,
      'distinctFrames': readings.length,
      'frequencyRange': frequencies.isEmpty
          ? []
          : [frequencies.first, frequencies.last],
      'frames': pcm.frames,
      'sequence': sequence,
      'positionMs': position.inMilliseconds,
      'decodedAudio': engine.decodedAudio,
      'renderBackend': renderBackend,
      'pauseRms': pauseRms,
      'muteRms': muteRms,
      'error': pcm.error,
      'released':
          released['running'] == false && released['threadOwned'] == false,
      'captureMs': timer.elapsedMilliseconds,
      'passed':
          readings.length >= 24 &&
          position.inMilliseconds >= 1500 &&
          medianRms > .0001 &&
          (hz == null || dominantHz != null && (dominantHz - hz).abs() < 25) &&
          (pauseRms ?? 1) < .000001 &&
          (muteRms ?? 1) < .000001 &&
          released['running'] == false &&
          released['threadOwned'] == false,
    });
  }

  try {
    for (final hz in [440, 1000]) {
      const rate = 48000, count = rate * 5;
      final bytes = ByteData(44 + count * 2);
      void text(int at, String value) {
        for (var i = 0; i < value.length; i++) {
          bytes.setUint8(at + i, value.codeUnitAt(i));
        }
      }

      text(0, 'RIFF');
      bytes.setUint32(4, 36 + count * 2, Endian.little);
      text(8, 'WAVE');
      text(12, 'fmt ');
      bytes.setUint32(16, 16, Endian.little);
      bytes.setUint16(20, 1, Endian.little);
      bytes.setUint16(22, 1, Endian.little);
      bytes.setUint32(24, rate, Endian.little);
      bytes.setUint32(28, rate * 2, Endian.little);
      bytes.setUint16(32, 2, Endian.little);
      bytes.setUint16(34, 16, Endian.little);
      text(36, 'data');
      bytes.setUint32(40, count * 2, Endian.little);
      for (var i = 0; i < count; i++) {
        bytes.setInt16(
          44 + i * 2,
          (math.sin(i * 2 * math.pi * hz / rate) * 10000).round(),
          Endian.little,
        );
      }
      final file = File('${app.dataDirectory}/pcm-$hz.wav')
        ..writeAsBytesSync(bytes.buffer.asUint8List());
      await sample(
        'known-pcm-$hz',
        PlaybackItem(title: 'PCM $hz Hz', localPath: file.path),
        hz: hz,
      );
    }
    stage = 'real-bilibili-metadata';
    final metadata = await app.source.metadata(const SourceRef('BV1k3411f7mX'));
    final entry = metadata.parts.firstWhere(
      (part) => part.ref.cid == '900033694',
    );
    app.playback.setQuality(AudioQuality.compatible);
    await sample('real-bilibili', PlaybackItem.source(entry));
    if (captureKey != null && directory != null) {
      await Directory(directory).create(recursive: true);
      final alternative = metadata.parts
          .where((part) => part.ref != entry.ref)
          .first;
      await app.playback.setVolume(.6);
      await app.playback.playItems([
        PlaybackItem.source(entry),
        PlaybackItem.source(alternative),
      ]);
      app.navigate(AppPage.player);
      stage = 'real-wave';
      app.setPreference('artworkStyle', 'wave');
      await frame();
      await activeSample();
      final waveSequence = app.pcm.sequence;
      await capture('wave-playing-1');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await capture('wave-playing-2');
      visual.add({
        'name': 'real-wave-distinct-frames',
        'passed': app.pcm.sequence > waveSequence,
        'beforeSequence': waveSequence,
        'afterSequence': app.pcm.sequence,
        'rms': app.pcm.spectrum?.rms,
      });
      await app.playback.pause();
      stage = 'paused-wave';
      await released('pause-releases-capture');
      await capture('wave-paused');
      await app.playback.resume();
      stage = 'real-halo';
      app.setPreference('artworkStyle', 'halo');
      await frame();
      await activeSample();
      final haloSequence = app.pcm.sequence;
      await capture('halo-playing');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await capture('halo-playing-2');
      visual.add({
        'name': 'real-halo-distinct-frames',
        'passed': app.pcm.sequence > haloSequence,
        'beforeSequence': haloSequence,
        'afterSequence': app.pcm.sequence,
        'rms': app.pcm.spectrum?.rms,
      });
      await app.playback.next();
      stage = 'next-part';
      await waitForVerification(
        () => app.playback.committed?.entry?.ref == alternative.ref,
        'exact next part',
      );
      await activeSample();
      visual.add({
        'name': 'real-part-switch-resamples',
        'passed': true,
        'ref': alternative.ref.toJson(),
        'rms': app.pcm.spectrum?.rms,
      });
      await capture('halo-next-part');
      await NativeWindow.hide();
      stage = 'hidden-window';
      await released('hidden-window-releases-capture');
      await NativeWindow.show();
      await frame();
      await activeSample();
      await capture('halo-restored');
      app.navigate(AppPage.discover);
      stage = 'hidden-view';
      await frame();
      await released('hidden-view-releases-capture');
    }
  } catch (error) {
    // Preserve partial samples and typed errors when a live source fails. The
    // production resolver owns prefix validation and native endpoint fallback.
    failure = {
      'stage': stage,
      ...DiagnosticsLog.failureFacts(error),
      'playbackErrorKind': app.playback.errorKind,
      'playbackError': app.playback.error,
      'ref': app.playback.committed?.entry?.ref.toJson(),
      'decodedAudio': engine.decodedAudio,
      'positionMs': app.playback.position.inMilliseconds,
      'captureError': app.pcm.error ?? pcm.error,
    };
  } finally {
    await pcm.close();
    await app.playback.stop();
  }
  return {
    'phase': 'pcm-probe',
    'success':
        failure == null &&
        uiErrors.isEmpty &&
        checks.length == 3 &&
        checks.every((row) => row['passed'] == true) &&
        (captureKey == null ||
            visual.length == 7 && visual.every((row) => row['passed'] == true)),
    'checks': checks,
    'failure': failure,
    'uiErrors': uiErrors,
    'visualLifecycle': visual,
    'screenshots': screenshots,
    'path': 'Single media_kit/libmpv decoder -> WASAPI render -> Windows process-only loopback -> bounded mono PCM -> FFT',
    'capture': 'Only current process tree; no microphone, other app audio or second decoder',
    'sampleRate': 48000,
    'finishedAt': DateTime.now().toUtc().toIso8601String(),
    'renderHealth': await NativeWindow.recoveryStatus(),
  };
}
