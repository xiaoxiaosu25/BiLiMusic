import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/credentials.dart';
import '../data/models.dart';
import '../platform/native_window.dart';
import 'library_check.dart' show PageProbe;
import 'smoke.dart';
import 'window_capture.dart';

Map<String, Object?> recoveryGraph(AppState app) => {
  'library': app.library.snapshot(),
  'lyrics': app.library.db
      .select('SELECT ref_key, data FROM lyrics ORDER BY ref_key')
      .map((r) => Map<String, dynamic>.from(r))
      .toList(),
  'queue': app.library.preference<Map<String, dynamic>>('queue', {}),
  'settings': {
    for (final key in [
      'artworkStyle',
      'bottomStyle',
      'palette',
      'themeMode',
      'floatingLyricsEnabled',
      'lyricsFontSize',
    ])
      key: app.library.preference<Object?>(key, null),
  },
};

Future<void> runGpuRecoveryReview(
  AppState app,
  GlobalKey captureKey,
  String screenshots,
  Map<String, String> audio,
) async {
  if (app.vault is! IsolatedCredentialVault) {
    throw StateError('Isolated recovery review required');
  }
  final folder = Directory(screenshots)..createSync(recursive: true);
  final stateFile = File(p.join(app.dataDirectory, 'gpu-review-state.json'));
  final command = File(p.join(app.dataDirectory, 'gpu-review-command'));
  final evidence = <String, Object?>{
    'initialPid': pid,
    'startedAt': DateTime.now().toUtc().toIso8601String(),
    'kind':
        'controlled redraw health timeout; not an injected D3D device failure',
    'observations': <Object?>[],
  };
  Future<void> state(String phase) async {
    evidence['phase'] = phase;
    evidence['native'] = await NativeWindow.recoveryStatus();
    await stateFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(evidence),
      flush: true,
    );
  }

  final probe = PageProbe(captureKey.currentContext! as Element);
  final wave = await createVerificationWave(
    app.dataDirectory,
    'gpu-recovery-audio',
    120,
    440,
  );
  const first = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '1'),
    title: '恢复验证 · 第一版本',
    artists: ['独立资料'],
    duration: Duration(seconds: 120),
  );
  const second = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '2'),
    title: '恢复验证 · 第二版本',
    artists: ['独立资料'],
    duration: Duration(seconds: 120),
  );
  final song = app.library.saveSource(first, favorite: true);
  app.library.saveSource(second, targetSongId: song.id);
  final versions = app.library.versions(song.id);
  for (final version in versions) {
    audio[version.id] = wave;
  }
  final playlist = app.library.createPlaylist('恢复验证 · 重复与固定');
  app.library.addMember(playlist, song.id, pinnedVersionId: versions.first.id);
  app.library.addMember(playlist, song.id, pinnedVersionId: versions.last.id);
  app.library.addMember(playlist, song.id);
  for (final version in versions) {
    app.library.saveLyrics(
      SavedLyrics(
        refKey: version.ref.key,
        text: '[00:00]恢复后保留确切版本\n[00:12]歌词偏移保持',
        offsetMs: version.ref.cid == '1' ? 750 : -250,
        provider: '隔离资料',
        candidateId: 'saved-${version.ref.cid}',
      ),
    );
  }
  for (final entry in <String, Object?>{
    'artworkStyle': 'wave',
    'bottomStyle': 'bar',
    'palette': 'paper',
    'themeMode': 'dark',
    'lyricsFontSize': 30,
  }.entries) {
    app.setPreference(entry.key, entry.value);
  }
  app.navigate(AppPage.player);
  await app.playback.setVolume(.5);
  await app.playback.playItems(
    app.library
        .members(playlist)
        .map(
          (m) => app.songItem(
            song,
            pinnedVersionId: m.pinnedVersionId,
            playlistMemberId: m.id,
          ),
        )
        .toList(),
    groupTitle: '恢复验证 · 重复与固定',
  );
  await waitForVerification(
    () => app.playback.position.inMilliseconds > 1200,
    'recovery PCM playback',
  );
  await app.playback.seek(const Duration(seconds: 12));
  await app.playback.pause();
  app.saveQueue();
  // Persist the comparison graph before showing any native action. A reviewer
  // can restart at the first dialog; that must still produce a useful report.
  final expectedFile = File(
    p.join(app.dataDirectory, 'gpu-recovery-expected.json'),
  );
  await expectedFile.writeAsString(jsonEncode(recoveryGraph(app)), flush: true);
  evidence['expectedQueueIds'] = app.playback.queue.items
      .map((e) => e.id)
      .toList();
  await probe.frame();
  await File(p.join(folder.path, 'before-controlled-timeout.png'))
      .writeAsBytes(await captureWindow(captureKey));
  await state('before-controlled-timeout');
  await NativeWindow.injectRenderTimeout();
  await state('waiting-clear-command');
  final deadline = DateTime.now().add(const Duration(minutes: 60));
  while (!command.existsSync() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  if (!command.existsSync() || command.readAsStringSync().trim() != 'clear') {
    evidence['failure'] = {
      'stage': 'waiting-clear-command',
      'type': command.existsSync() ? 'review-cancelled' : 'review-timeout',
      'nativeDialogVisuallyVerified': false,
    };
    await state('controlled-review-incomplete');
    throw StateError(
      'Observe the native recovery window then write the isolated clear command',
    );
  }
  final nativeBefore = await NativeWindow.recoveryStatus();
  if (nativeBefore['nativeDialog'] != true ||
      nativeBefore['injected'] != true) {
    throw StateError('The controlled native recovery dialog was not observed');
  }
  await NativeWindow.clearRenderInjection();
  await Future<void>.delayed(const Duration(milliseconds: 1000));
  await probe.frame();
  final nativeAfter = await NativeWindow.recoveryStatus();
  final inProcess =
      nativeAfter['nativeDialog'] == false &&
      nativeAfter['injected'] == false &&
      nativeAfter['firstFrame'] == true;
  (evidence['observations'] as List).add({
    'phase': 'controlled in-process redraw resumed',
    'passed': inProcess,
    'before': nativeBefore,
    'after': nativeAfter,
  });
  if (!inProcess) {
    throw StateError('Controlled redraw did not resume in process');
  }
  await File(p.join(folder.path, 'controlled-in-process-redraw.png'))
      .writeAsBytes(await captureWindow(captureKey));
  app.saveQueue();
  await expectedFile.writeAsString(jsonEncode(recoveryGraph(app)), flush: true);
  evidence['expectedQueueIds'] = app.playback.queue.items
      .map((e) => e.id)
      .toList();
  await state('waiting-native-save-and-restart');
  await NativeWindow.injectRenderTimeout();
  // Only the native recovery window requests prepare_restart. The reviewer
  // must operate its actual save/restart button, after observing the window.
  while (DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  evidence['failure'] = {
    'stage': 'waiting-native-save-and-restart',
    'type': 'review-timeout',
  };
  await state('native-restart-review-incomplete');
  throw StateError('Native save/restart review was not completed');
}

Future<Map<String, Object?>> runGpuRecoveryReopened(
  AppState app,
  GlobalKey captureKey,
  String screenshots,
  Map<String, String> audio,
  List<String> uiErrors,
) async {
  final expected = jsonDecode(
    await File(p.join(app.dataDirectory, 'gpu-recovery-expected.json'))
        .readAsString(),
  );
  final prior = jsonDecode(
    await File(p.join(app.dataDirectory, 'gpu-review-state.json'))
        .readAsString(),
  ) as Map;
  final actual = recoveryGraph(app);
  final retained = jsonEncode(expected) == jsonEncode(actual);
  final sqlite = app.library.db
      .select('PRAGMA quick_check')
      .map((r) => r.values.first)
      .toList();
  final foreignKeys = app.library.db.select('PRAGMA foreign_key_check');
  final restoredIds = app.playback.queue.items.map((e) => e.id).toList();
  final queueRestored =
      jsonEncode(restoredIds) == jsonEncode(prior['expectedQueueIds']);
  final silent =
      app.playback.committed == null &&
      !app.playback.wantsPlaying &&
      !app.playback.playing;
  final wave = p.join(app.dataDirectory, 'gpu-recovery-audio.wav');
  for (final version in app.library.snapshot()['versions'] as List) {
    audio[version['id'] as String] = wave;
  }
  final probe = PageProbe(captureKey.currentContext! as Element);
  app.navigate(AppPage.favorites);
  await probe.frame();
  await Directory(screenshots).create(recursive: true);
  final picture = p.join(screenshots, 'native-restart-restored-library.png');
  await File(picture).writeAsBytes(await captureWindow(captureKey));
  await app.playback.resume();
  await waitForVerification(
    () => app.playback.position.inMilliseconds > 1200,
    'explicit playback after native restart',
  );
  await app.playback.pause();
  final native = await NativeWindow.recoveryStatus();
  return {
    'success':
        retained &&
        queueRestored &&
        silent &&
        sqlite.single == 'ok' &&
        foreignKeys.isEmpty &&
        pid != prior['initialPid'] &&
        uiErrors.isEmpty,
    'phase': 'gpu-recovery-check',
    'platform': Platform.operatingSystem,
    'mode': kReleaseMode ? 'Release' : 'Debug',
    'initialPid': prior['initialPid'],
    'reopenedPid': pid,
    'libraryLyricsSettingsQueueRetained': retained,
    'restoredQueueIds': restoredIds,
    'queueIdentityRestored': queueRestored,
    'reopenedWithoutAutomaticPlayback': silent,
    'explicitResumePositionMs': app.playback.position.inMilliseconds,
    'sqliteIntegrity': sqlite,
    'foreignKeyErrors': foreignKeys.length,
    'controlledRedrawObservations': prior['observations'],
    'nativeAfterRestart': native,
    'screenshots': [picture],
    'uiErrors': uiErrors,
    'actualD3DDeviceFailure': 'not injected or reproduced by this check',
    'method': 'Actual Win32 fallback window, main-process save and close, same-EXE CreateProcess, same-directory file-lock wait, fresh SQLite open and explicit PCM playback',
  };
}
