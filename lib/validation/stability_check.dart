import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_player/studio_player.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/credentials.dart';
import '../platform/desktop.dart';
import '../platform/native_window.dart';
import '../playback/audio_engine.dart';
import '../playback/models.dart';
import '../ui/app_shell.dart';
import '../ui/cover_dialog.dart';
import 'library_check.dart' show PageProbe;
import 'smoke.dart';
import 'window_capture.dart';
import 'remote_expiry_check.dart';

Future<Map<String, Object?>> runStabilityEvidence(
  AppState app,
  DesktopIntegration desktop,
  GlobalKey captureKey,
  String directory,
  List<String> uiErrors,
) async {
  if (app.vault is! IsolatedCredentialVault) {
    throw StateError('Stability verification requires isolated data');
  }
  await Directory(directory).create(recursive: true);
  final minutes =
      int.tryParse(
        Platform.environment['BILIMUSIC_STABILITY_MINUTES'] ?? '2',
      ) ??
      2;
  if (minutes < 1 || minutes > 30) {
    throw ArgumentError('Stability duration must be 1–30 minutes');
  }
  final remote = Platform.environment['BILIMUSIC_STABILITY_REMOTE'] == '1';
  final awaitExpiry =
      Platform.environment['BILIMUSIC_REMOTE_EXPIRY_WAIT'] == '1';
  if (awaitExpiry && !remote) {
    throw ArgumentError(
      'Natural expiry verification requires real remote audio',
    );
  }
  final probe = PageProbe(captureKey.currentContext! as Element),
      player = app.playback;
  final progressFile = File(
    p.join(app.dataDirectory, 'stability-progress.jsonl'),
  );
  final clock = Stopwatch()..start(),
      frames = <Map<String, int>>[],
      events = <Map<String, Object?>>[],
      screenshots = <String>[];
  void timing(List<ui.FrameTiming> values) {
    for (final v in values) {
      frames.add({
        'buildUs': v.buildDuration.inMicroseconds,
        'rasterUs': v.rasterDuration.inMicroseconds,
        'totalUs': v.totalSpan.inMicroseconds,
        'vsyncStartUs': v.timestampInMicroseconds(ui.FramePhase.vsyncStart),
      });
    }
  }

  WidgetsBinding.instance.addTimingsCallback(timing);
  Future<void> record(String phase, int iteration) async {
    final memory = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      "Get-Process -Id $pid | Select-Object Id,WorkingSet64,PrivateMemorySize64,HandleCount,CPU | ConvertTo-Json -Compress",
    ]);
    final row = {
      'phase': phase,
      'iteration': iteration,
      'elapsedMs': clock.elapsedMilliseconds,
      'at': DateTime.now().toUtc().toIso8601String(),
      'positionMs': player.position.inMilliseconds,
      'queueId': player.queue.currentId,
      'playing': player.playing,
      'wantsPlaying': player.wantsPlaying,
      'preparing': player.preparing,
      'buffering': player.buffering,
      'ref': player.committed?.entry?.ref.toJson(),
      'formatId': player.committed?.track?.id,
      'decodedAudio': player.decodedAudio,
      'nativeAudio': player.engine is NativeAudioEngine
          ? await (player.engine as NativeAudioEngine).nativeDiagnostics()
          : null,
      'error': player.error,
      'errorKind': player.errorKind,
      'renderHealth': await NativeWindow.recoveryStatus(),
      'uiErrors': List.of(uiErrors),
      'frames': frames.length,
      'memory': memory.exitCode == 0 ? jsonDecode('${memory.stdout}') : null,
      'window': await NativeWindow.metrics(),
    };
    events.add(row);
    await progressFile.writeAsString(
      '${jsonEncode(row)}\n',
      mode: FileMode.append,
      flush: true,
    );
    stdout.writeln(
      'Stability: $phase $iteration ${clock.elapsedMilliseconds}ms',
    );
  }

  Future<void> capture(String name) async {
    await probe.frame();
    final file = p.join(directory, '$name.png');
    await File(file).writeAsBytes(await captureWindow(captureKey));
    screenshots.add(file);
  }

  var failureStage = 'metadata';
  String? failureCause;
  String? diagnosticFailure;
  final continuousClock = Stopwatch();
  var continuousPassed = false;
  MediaEntry? entry;
  try {
    entry = remote
        ? await app.source.metadata(
            const SourceRef('BV1k3411f7mX', cid: '900033694'),
          )
        : verificationEntry;
    failureStage = 'prepare-audio';
    final wave = remote
        ? null
        : await createVerificationWave(
            app.dataDirectory,
            'stability',
            120,
            440,
          );
    final song = app.library.saveSource(entry, favorite: true);
    app.saveLyrics(
      entry.ref.key,
      '[00:00]有界稳定性验证\n[00:30]同一原生音频继续播放',
      provider: '隔离夹具',
    );
    await player.setVolume(0);
    player.setMode(PlayMode.listLoop);
    await player.playItems([
      PlaybackItem(
        title: remote ? entry.title : '有界稳定性验证',
        entry: entry,
        songId: song.id,
        localPath: wave,
      ),
      PlaybackItem(
        title: remote ? entry.title : '连续播放',
        entry: entry,
        localPath: wave,
      ),
    ]);
    await waitForVerification(
      () => player.position.inMilliseconds > 250,
      remote ? 'stability real remote decode' : 'stability PCM decode',
    );
    final asset = await rootBundle.load('assets/welcome-listening-desk.png'),
        bytes = asset.buffer.asUint8List(
          asset.offsetInBytes,
          asset.lengthInBytes,
        );
    failureStage = 'cover-theme-resize';
    for (var i = 0; i < 30; i++) {
      await record('before-cover-theme-resize', i);
      app.setPreference('themeMode', i.isEven ? 'dark' : 'light');
      app.setPreference('artworkStyle', ['record', 'square', 'circle'][i % 3]);
      app.navigate(i % 3 == 0 ? AppPage.settings : AppPage.player);
      final size = i.isEven ? const Size(1440, 900) : const Size(840, 580);
      await NativeWindow.configureMain(width: size.width, height: size.height);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await probe.frame();
      final cover = showCoverEditor(
        probe.ofType<MusicShell>()!,
        app,
        initialImage: bytes,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await probe.frame();
      if (i % 10 == 0) await capture('cover-stress-$i');
      probe.escape();
      await cover;
      await Future<void>.delayed(const Duration(milliseconds: 220));
      await probe.frame();
      await record('after-cover-theme-resize', i);
      if (uiErrors.isNotEmpty) {
        failureCause = 'flutter-rendering-error';
        throw StateError('Flutter rendering error during cover stress');
      }
    }
    await NativeWindow.configureMain(width: 1440, height: 900);
    app.setPreference('themeMode', 'dark');
    app.navigate(AppPage.player);
    await capture('stability-start');
    var sample = 0;
    var stalledSamples = 0;
    Duration? lastPosition;
    String? lastQueueId;
    failureStage = 'continuous-playback';
    continuousClock.start();
    final deadline = DateTime.now().add(Duration(minutes: minutes));
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(seconds: 15));
      await probe.frame();
      await record('continuous-playback', sample++);
      if (player.queue.currentId == lastQueueId &&
          player.position == lastPosition &&
          !player.preparing) {
        stalledSamples++;
      } else {
        stalledSamples = 0;
      }
      lastPosition = player.position;
      lastQueueId = player.queue.currentId;
      if (!player.wantsPlaying || uiErrors.isNotEmpty || player.error != null) {
        failureCause = 'playback-or-render-stopped';
        throw StateError('Continuous playback or rendering stopped');
      }
      if (stalledSamples >= 3) {
        failureCause = 'position-stalled';
        throw StateError(
          'Playback did not advance for three consecutive samples',
        );
      }
    }
    continuousClock.stop();
    continuousPassed = player.playing && uiErrors.isEmpty;
    await capture('stability-end');
    failureStage = 'natural-expiry';
    final expiry = awaitExpiry ? await runRemoteExpiryEvidence(app) : null;
    return {
      'success':
          continuousPassed && (expiry == null || expiry['success'] == true),
      'phase': 'stability-check',
      'platform': Platform.operatingSystem,
      'mode': kReleaseMode ? 'Release' : 'Debug',
      'coverCycles': 30,
      'continuousMinutesRequested': minutes,
      'continuousElapsedMs': continuousClock.elapsedMilliseconds,
      'continuousPlaybackPassed': continuousPassed,
      'remoteAudio': remote,
      'audioRef': entry.ref.toJson(),
      'naturalExpiry': expiry,
      'elapsedMs': clock.elapsedMilliseconds,
      'rawEvents': events,
      'rawFrameTiming': frames,
      'progressFile': progressFile.path,
      'screenshots': screenshots,
      'uiErrors': uiErrors,
      'actualHardwareReset': 'not injected',
      'gpuRecovery': 'successful stress does not prove Context Lost recovery',
      'longRunScope': remote
          ? 'Real anonymous Bilibili metadata and CDN audio through the sole native decoder; actual sleep and audible device output are separate checks'
          : 'bounded local PCM playback; no sleep/resume or natural remote URL expiry',
    };
  } catch (failure) {
    continuousClock.stop();
    try {
      await record('failed-$failureStage', -1);
    } catch (diagnosticError) {
      diagnosticFailure = diagnosticError.runtimeType.toString();
    }
    return {
      'success': false,
      'phase': 'stability-check',
      'platform': Platform.operatingSystem,
      'mode': kReleaseMode ? 'Release' : 'Debug',
      'failureStage': failureStage,
      'failureCause': failureCause ?? failure.runtimeType.toString(),
      'failureKind': failure is SourceException ? failure.kind : null,
      'diagnosticFailure': diagnosticFailure,
      'coverCyclesCompleted': events
          .where((row) => row['phase'] == 'after-cover-theme-resize')
          .length,
      'continuousMinutesRequested': minutes,
      'continuousElapsedMs': continuousClock.elapsedMilliseconds,
      'continuousPlaybackPassed': continuousPassed,
      'remoteAudio': remote,
      'audioRef': entry?.ref.toJson(),
      'naturalExpiry': {'completed': false},
      'elapsedMs': clock.elapsedMilliseconds,
      'rawEvents': events,
      'rawFrameTiming': frames,
      'progressFile': progressFile.path,
      'screenshots': screenshots,
      'uiErrors': uiErrors,
      'scope': 'Failure preserves real decoded/output/queue/intent state without credentials or temporary media addresses.',
    };
  } finally {
    WidgetsBinding.instance.removeTimingsCallback(timing);
  }
}
