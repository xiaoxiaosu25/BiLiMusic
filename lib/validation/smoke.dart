import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import '../app_state.dart';
import '../app_version.dart';
import '../data/backup.dart';
import '../data/credentials.dart';
import '../data/library_store.dart';
import '../platform/desktop.dart';
import '../platform/native_window.dart';
import '../playback/models.dart';
import '../playback/playback_source.dart';

Future<void> waitForVerification(
  bool Function() condition,
  String name, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed > timeout) throw StateError('$name timed out');
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
}

void _expect(bool value, String reason) {
  if (!value) throw StateError(reason);
}

Future<String> createVerificationWave(
  String directory,
  String name,
  int seconds,
  int frequency,
) async {
  const rate = 22050;
  final samples = rate * seconds;
  final data = ByteData(44 + samples * 2);
  void text(int at, String value) {
    for (var index = 0; index < value.length; index++) {
      data.setUint8(at + index, value.codeUnitAt(index));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + samples * 2, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  for (var index = 0; index < samples; index++) {
    final envelope = math.min(
      1.0,
      math.min(index / 1000, (samples - index) / 1000),
    );
    final value =
        (math.sin(index * frequency * 2 * math.pi / rate) * 2000 * envelope)
            .round();
    data.setInt16(44 + index * 2, value, Endian.little);
  }
  final file = File(p.join(directory, '$name.wav'));
  await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
  return file.path;
}

const verificationEntry = MediaEntry(
  ref: SourceRef('BV1GJ411x7h7', cid: '1'),
  title: '界面验证音频',
  artists: ['BiLiMusic 本地样本'],
  duration: Duration(seconds: 3),
);
const verificationLyrics =
    '[00:00.00]今天也让音乐陪伴\n'
    '[00:01.00]找到想听的声音\n[00:02.00]在下一首相遇';

Future<PlaybackItem> _fixture(
  AppState app,
  String name,
  int seconds,
  int frequency,
) async {
  final path = await createVerificationWave(
    app.dataDirectory,
    name,
    seconds,
    frequency,
  );
  return PlaybackItem(
    title: verificationEntry.title,
    artists: verificationEntry.artists,
    entry: verificationEntry,
    localPath: path,
  );
}

Future<void> prepareUiCheck(AppState app) async {
  _expect(
    app.vault is IsolatedCredentialVault,
    'UI check requires an isolated vault',
  );
  if (app.library.playlists().isEmpty) {
    final song = app.library.saveSource(verificationEntry, favorite: true);
    final list = app.library.createPlaylist('界面验证歌单');
    app.library.addMember(list, song.id);
  }
  app.saveLyrics(
    verificationEntry.ref.key,
    verificationLyrics,
    provider: '隔离验证样本',
  );
  final item = await _fixture(app, 'ui-check', 3, 440);
  await app.playback.setVolume(0);
  await app.playback.playItems([item]);
  await app.playback.pause();
  app.changed();
}

Future<void> prepareLyricsComparison(AppState app, String artworkPath) async {
  // slowtune tests/desktop-lyrics-ui.test.mjs, paired with its coast.png.
  final artwork = base64Encode(await File(artworkPath).readAsBytes());
  final entry = MediaEntry(
    ref: const SourceRef('BV1tX4y1W7Xm', cid: '900'),
    title: '海边慢听 · 风从远方来',
    artwork: 'data:image/png;base64,$artwork',
    duration: const Duration(seconds: 24),
  );
  app.saveLyrics(
    entry.ref.key,
    '[00:02]让晚风慢慢经过身旁\n'
    '[00:05]把今天的心事轻轻收藏\n'
    '[00:08]听风\n'
    '[00:12]有些答案不必急着讲\n'
    '[00:16]再留一点时间听远方，等待缓慢绽放的回响\n'
    '[00:20]Stay a little longer, let the night unfold',
    translation: '[00:02]Let the evening breeze pass gently by',
    provider: '界面对照夹具',
  );
  final path = await createVerificationWave(
    app.dataDirectory,
    'comparison-24s',
    24,
    440,
  );
  await app.playback.playItems([
    PlaybackItem(title: entry.title, entry: entry, localPath: path),
  ]);
  await app.playback.pause();
  // Some PCM seeks settle a millisecond below the requested timestamp.
  await app.playback.seek(const Duration(milliseconds: 13010));
}

Future<Map<String, dynamic>> runNativeSmoke(
  AppState app,
  DesktopIntegration? desktop,
  List<String> uiErrors,
) async {
  _expect(
    app.vault is IsolatedCredentialVault,
    'Smoke must not read system credentials',
  );
  final checks = <Map<String, dynamic>>[];
  final report = <String, dynamic>{
    'schemaVersion': 1,
    'product': 'BiLiMusic',
    'version': applicationBuildVersion,
    'platform': Platform.operatingSystem,
    'startedAt': DateTime.now().toUtc().toIso8601String(),
    'dataDirectory': app.dataDirectory,
    'credentialVault': 'isolated-memory',
    'checks': checks,
    'hardwareAudioOutput': 'not verified; decoder runs with volume zero',
  };
  Future<void> check(
    String name,
    Future<Map<String, dynamic>> Function() run,
  ) async {
    try {
      checks.add({'name': name, 'status': 'passed', ...await run()});
    } catch (failure) {
      checks.add({
        'name': name,
        'status': 'failed',
        'reason': failure.toString(),
      });
    }
  }

  await check('transactional-library-and-backup', () async {
    final song = app.library.saveSource(verificationEntry, favorite: true);
    final playlist = app.library.createPlaylist('隔离运行验证');
    final version = app.library.versionForRef(verificationEntry.ref)!;
    app.library.addMember(playlist, song.id, pinnedVersionId: version.id);
    app.library.addMember(playlist, song.id);
    app.saveLyrics(
      verificationEntry.ref.key,
      verificationLyrics,
      provider: '隔离验证样本',
    );
    app.setPreference('palette', 'paper');
    final text = await app.library.exportBackup();
    final decoded = decodeBackup(text);
    _expect(
      decoded['lyrics'] is List && (decoded['lyrics'] as List).length == 1,
      'Lyrics missing from backup',
    );
    final path = p.join(app.dataDirectory, 'roundtrip.sqlite');
    final copy = LibraryStore.open(path);
    try {
      final preview = await copy.previewImport(text, replace: true);
      _expect(preview.canCommit, 'Unexpected backup conflict');
      await copy.commitImport(preview);
    } finally {
      copy.close();
    }
    final reopened = LibraryStore.open(path);
    try {
      _expect(
        reopened.members(playlist).length == 2,
        'Duplicate playlist members lost',
      );
      _expect(
        reopened.members(playlist).first.pinnedVersionId == version.id,
        'Pinned version lost',
      );
      _expect(
        reopened.lyrics(verificationEntry.ref.key)?.text == verificationLyrics,
        'Lyrics lost',
      );
      return {
        'counts': backupCounts(reopened.snapshot()),
        'reopened': true,
        'duplicateMembers': 2,
        'pinnedVersionRestored': true,
      };
    } finally {
      reopened.close();
    }
  });

  await check('native-pcm-decode-pause-seek-natural-next-sleep', () async {
    final first = await _fixture(app, 'pcm-first', 3, 440);
    final second = await _fixture(app, 'pcm-second', 2, 660);
    final player = app.playback;
    await player.setVolume(0);
    player.setMode(PlayMode.sequence);
    _expect(
      await player.playItems([first, second]),
      player.error ?? 'PCM did not open',
    );
    _expect(
      player.duration.inMilliseconds >= 2900,
      'Decoder did not report duration',
    );
    await waitForVerification(
      () => player.position.inMilliseconds >= 500,
      'PCM progress',
    );
    final firstId = player.queue.currentId;
    final firstStartup = player.lastStartup?.toJson();
    await player.pause();
    final paused = player.position.inMilliseconds;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    _expect(
      !player.playing && (player.position.inMilliseconds - paused).abs() < 200,
      'Pause did not hold position',
    );
    await player.seek(const Duration(milliseconds: 1800));
    await waitForVerification(
      () => player.position.inMilliseconds >= 1500,
      'PCM seek',
    );
    await player.resume();
    final gapClock = Stopwatch()..start();
    int lastOld = 0;
    int? gapUs;
    final events = player.engine.positions.listen((value) {
      if (value <= Duration.zero || gapUs != null) return;
      if (player.queue.currentId == firstId) {
        lastOld = gapClock.elapsedMicroseconds;
      } else {
        gapUs = gapClock.elapsedMicroseconds - lastOld;
      }
    });
    try {
      await waitForVerification(
        () =>
            player.queue.currentId != firstId &&
            player.playing &&
            player.position.inMilliseconds >= 120,
        'Natural next',
      );
    } catch (failure) {
      throw StateError(
        '$failure (positionMs=${player.position.inMilliseconds}, '
        'durationMs=${player.duration.inMilliseconds}, '
        'sameItem=${player.queue.currentId == firstId}, '
        'playing=${player.playing}, wantsPlaying=${player.wantsPlaying}, '
        'buffering=${player.buffering}, errorKind=${player.errorKind})',
      );
    } finally {
      await events.cancel();
    }
    player.setSleepTracks(1, SleepAction.pause);
    await waitForVerification(
      () => !player.wantsPlaying && !player.sleep.active,
      'Natural sleep',
    );
    return {
      'engine': 'media_kit/libmpv',
      'startup': firstStartup,
      'naturalGapUs': gapUs,
      'format': 'PCM s16le / mono / 22050 Hz',
      'progressMsBeforePause': paused,
      'pauseHeld': true,
      'seekMs': 1800,
      'naturalNext': true,
      'sleepAfterNaturalCompletion': true,
    };
  });

  if (desktop != null && Platform.isWindows) {
    await check('windows-main-tray-smtc-and-lyrics-window', () async {
      _expect(desktop.trayReady, 'Tray was not connected');
      _expect(
        app.capabilities['系统媒体控制'] == '已连接 Windows SMTC',
        desktop.systemMediaError ?? 'SMTC was not connected',
      );
      final before = await NativeWindow.metrics();
      _expect(before['visible'] == true, 'Main HWND is not visible');
      final originalClosePolicy = app.closeToTray;
      app.setPreference('closeToTray', true);
      await NativeWindow.close();
      for (var attempt = 0; attempt < 40; attempt++) {
        if ((await NativeWindow.metrics())['visible'] == false) break;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      _expect(
        (await NativeWindow.metrics())['visible'] == false,
        'Close did not hide the main HWND to the tray',
      );
      await desktop.show();
      _expect(
        (await NativeWindow.metrics())['visible'] == true,
        'Reopening did not show the main HWND',
      );
      app.setPreference('closeToTray', originalClosePolicy);
      if (!app.floatingLyrics) await desktop.toggleFloating();
      final lyrics = await desktop.floatingDiagnostics();
      _expect(
        lyrics?['visible'] == true &&
            lyrics?['topmost'] == true &&
            lyrics?['type'] == 'lyrics',
        'Native topmost lyrics window not ready',
      );
      _expect(
        lyrics?['databaseOpened'] == false && lyrics?['playerCreated'] == false,
        'Lyrics window must only display state',
      );
      await desktop.lockFloating(true);
      final locked = await desktop.floatingDiagnostics();
      _expect(
        locked?['locked'] == true && locked?['clickThrough'] == true,
        'Lyrics lock failed',
      );
      await desktop.unlockFloating();
      final unlocked = await desktop.floatingDiagnostics();
      _expect(
        unlocked?['locked'] == false && unlocked?['clickThrough'] == false,
        'Lyrics unlock failed',
      );
      await desktop.resetFloating();
      final after = await NativeWindow.metrics();
      _expect(
        before['width'] == after['width'] &&
            before['height'] == after['height'],
        'Lyrics operation changed the main HWND',
      );
      if (app.floatingLyrics) await desktop.toggleFloating();
      _expect(
        (await desktop.floatingDiagnostics())?['visible'] == false,
        'Lyrics window did not hide',
      );
      final childDirectory = p.join(app.dataDirectory, 'close-exit');
      await Directory(childDirectory).create(recursive: true);
      final childReport = p.join(childDirectory, 'report.json');
      final child = await Process.run(Platform.resolvedExecutable, [
        '--close-exit-probe',
        '--verification-audio-output=null',
        '--data-dir=$childDirectory',
        '--report=$childReport',
      ]).timeout(const Duration(seconds: 25));
      final closeResult =
          jsonDecode(await File(childReport).readAsString()) as Map;
      final reopened = LibraryStore.open(
        p.join(childDirectory, 'library.sqlite'),
      );
      var queueSaved = false;
      try {
        final savedQueue = reopened.preference<Map<String, dynamic>>(
          'queue',
          {},
        );
        queueSaved =
            (savedQueue['items'] as List?)?.length == 1 &&
            reopened.lyrics(verificationEntry.ref.key) != null;
      } finally {
        reopened.close();
      }
      _expect(
        child.exitCode == 0 && closeResult['success'] == true && queueSaved,
        'Close-without-tray did not exit and retain portable queue/lyrics',
      );
      return {
        'mainMetrics': after,
        'lyricsMetrics': lyrics,
        'tray': true,
        'closeToTrayAndReopen': true,
        'initialCloseToTray': originalClosePolicy,
        'closeExitsWhenDisabled': {
          ...closeResult,
          'nativeExitCode': child.exitCode,
          'portableQueueAndLyricsSaved': queueSaved,
          'report': childReport,
        },
        'smtc': true,
        'lockAndUnlock': true,
        'childOperationsPreserveMainWindow': true,
        'mediaButtonHardware': 'not verified',
      };
    });
  }

  Future<Map<String, dynamic>> anonymous(String sample) async {
    final player = app.playback;
    await player.stop();
    player.setQuality(AudioQuality.compatible);
    final row = <String, dynamic>{
      'sample': sample,
      'account': 'anonymous',
      'status': 'failed',
    };
    final before = player.lastStartup;
    try {
      final opened = await player.playItems([
        PlaybackItem.source(
          MediaEntry(ref: SourceRef(sample), title: '匿名首播样本'),
        ),
      ]);
      final trace = player.lastStartup!;
      _expect(opened, 'Remote open failed');
      await waitForVerification(
        () => trace.done,
        'Remote progress',
        timeout: trace.remaining + const Duration(seconds: 1),
      );
      _expect(
        trace.toJson()['firstPositivePositionMs'] != null,
        'No advancing position',
      );
      await waitForVerification(
        () => player.playing && player.position.inMilliseconds >= 500,
        'Remote playback',
        timeout: const Duration(seconds: 12),
      );
      await player.pause();
      row['decodedDurationMs'] = player.duration.inMilliseconds;
      row['playedPositionMs'] = player.position.inMilliseconds;
      _expect(
        player.committed?.entry?.ref.bvid == sample &&
            player.committed?.entry?.ref.cid != null &&
            (trace.parts ?? 0) > 0 &&
            (trace.tracks ?? 0) > 0 &&
            trace.prefixBytes >= 1024 &&
            player.duration > const Duration(seconds: 1),
        'Incomplete remote evidence',
      );
      row['status'] = 'passed';
    } catch (_) {
      row['reason'] = '匿名播放未通过，请查看分段记录';
    } finally {
      if (player.lastStartup != before) {
        row['startup'] = player.lastStartup?.toJson();
      }
      await player.stop();
    }
    return row;
  }

  final trial = await anonymous('BV1k3411f7mX');
  checks.add({
    'name': 'anonymous-bilibili-metadata-cdn-and-native-playback',
    ...trial,
  });
  if (trial['status'] == 'passed') {
    await Future<void>.delayed(const Duration(seconds: 2));
    checks.add({
      'name': 'anonymous-control',
      ...await anonymous('BV1GJ411x7h7'),
    });
  }
  await check('render-errors', () async {
    _expect(uiErrors.isEmpty, uiErrors.join('\n'));
    return {'reportedFlutterErrors': 0};
  });
  report['capabilities'] = Map<String, String>.from(app.capabilities);
  report['finishedAt'] = DateTime.now().toUtc().toIso8601String();
  report['success'] = checks.every((check) => check['status'] == 'passed');
  return report;
}

Future<void> runCloseExitProbe(
  AppState app,
  DesktopIntegration desktop,
  String reportPath,
  List<String> uiErrors,
) async {
  _expect(
    app.vault is IsolatedCredentialVault,
    'Close probe requires isolated credentials',
  );
  app.setPreference('closeToTray', false);
  final wave = await createVerificationWave(
    app.dataDirectory,
    'close-exit',
    12,
    440,
  );
  app.saveLyrics(verificationEntry.ref.key, '[00:00]关闭退出资料保存验证');
  await app.playback.setVolume(0);
  _expect(
    await app.playback.playItems([
      PlaybackItem(
        title: verificationEntry.title,
        entry: verificationEntry,
        localPath: wave,
      ),
      PlaybackItem.source(verificationEntry),
    ]),
    'Close probe PCM open failed',
  );
  await waitForVerification(
    () => app.playback.position.inMilliseconds > 250,
    'Close probe native decode',
  );
  final beforeExit = desktop.beforeExit;
  desktop.beforeExit = () async {
    await beforeExit?.call();
    await File(reportPath).writeAsString(
      jsonEncode({
        'phase': 'close-exit',
        'platform': Platform.operatingSystem,
        'success': !app.closeToTray && app.playback.playing && uiErrors.isEmpty,
        'closeToTray': app.closeToTray,
        'playingAtCloseRequest': app.playback.playing,
        'uiErrors': uiErrors,
      }),
      flush: true,
    );
  };
  await NativeWindow.close();
  await Future<void>.delayed(const Duration(seconds: 12));
  throw StateError('Close did not terminate the isolated native process');
}

Map<String, Object?> _safeSearchFailure(Object failure) {
  if (failure is SourceException) {
    return {
      'kind': failure.kind,
      if (failure.code != null) 'code': failure.code,
      if (failure.retryAfter != null)
        'retryAfterMs': failure.retryAfter!.inMilliseconds,
    };
  }
  if (failure is DioException) {
    return {
      'type': 'DioException',
      'dioType': failure.type.name,
      if (failure.response?.statusCode != null)
        'http': failure.response!.statusCode,
      if (failure.error is SourceException) ...{
        'kind': (failure.error as SourceException).kind,
        if ((failure.error as SourceException).code != null)
          'code': (failure.error as SourceException).code,
      },
    };
  }
  return {'type': failure.runtimeType.toString()};
}

/// Bounded anonymous search-to-play probe inside the real native client.
/// Uses at most one search, one fresh metadata read of the first result and one
/// play of its P2 (or P1). Never logs URLs, queries on the wire, headers, bodies
/// or temporary stream addresses.
Future<Map<String, dynamic>> runBilibiliSearchCheck(
  AppState app,
  List<String> uiErrors,
) async {
  _expect(
    app.vault is IsolatedCredentialVault,
    'Search check must not read system credentials',
  );
  _expect(
    app.account == null && await app.vault.readBilibili() == null,
    'Search check requires an anonymous session',
  );
  final player = app.playback;
  await player.stop();
  player.setQuality(AudioQuality.compatible);

  final startedAt = DateTime.now();
  final events = <Map<String, dynamic>>[];
  var currentStep = 'search';
  var apiStarted = 0, cdnStarted = 0, apiBlockedLocally = 0;

  Map<String, Object?>? cooldownSnapshot() {
    final source = app.source;
    if (source is PlaybackSource) {
      final limit = source.restriction;
      if (limit != null) {
        return {
          'kind': limit.kind,
          'code': ?limit.code,
          'retryAfterMs': ?limit.retryAfter?.inMilliseconds,
        };
      }
    }
    return null;
  }

  void record(
    RequestOptions options, {
    required String outcome,
    int? http,
    SourceException? limit,
    String? dioType,
  }) {
    if (options.extra['p14ProbeRecorded'] == true) return;
    options.extra['p14ProbeRecorded'] = true;
    final host = options.uri.host;
    final startedUs = options.extra['p14ProbeStartedUs'] as int?;
    final elapsedMs = startedUs == null
        ? null
        : (DateTime.now().microsecondsSinceEpoch - startedUs) ~/
              Duration.microsecondsPerMillisecond;
    if (outcome == 'local-cooldown' && host == 'api.bilibili.com') {
      apiBlockedLocally++;
    }
    events.add({
      'step': options.extra['p14ProbeStep'] as String? ?? currentStep,
      'method': options.method,
      'host': host,
      'path': host == 'api.bilibili.com' ? options.uri.path : '(omitted)',
      'outcome': outcome,
      'http': ?http,
      'elapsedMs': ?elapsedMs,
      if (limit != null) ...{
        'kind': limit.kind,
        'code': ?limit.code,
        'retryAfterMs': ?limit.retryAfter?.inMilliseconds,
      },
      'dioType': ?dioType,
    });
  }

  final probe = InterceptorsWrapper(
    onRequest: (options, handler) {
      options.extra['p14ProbeStartedUs'] = DateTime.now().microsecondsSinceEpoch;
      options.extra['p14ProbeStep'] = currentStep;
      final host = options.uri.host;
      if (host == 'api.bilibili.com') {
        apiStarted++;
      } else if (host.contains('bilivideo') || host.contains('hdslb')) {
        cdnStarted++;
      }
      handler.next(options);
    },
    onResponse: (response, handler) {
      record(
        response.requestOptions,
        outcome: 'response',
        http: response.statusCode,
      );
      handler.next(response);
    },
    onError: (error, handler) {
      final inner = error.error;
      if (error.response == null &&
          inner is SourceException &&
          (inner.kind == 'restricted' || inner.kind == 'rate-limited')) {
        record(error.requestOptions, outcome: 'local-cooldown', limit: inner);
      } else if (error.response != null) {
        record(
          error.requestOptions,
          outcome: 'http-error',
          http: error.response!.statusCode,
        );
      } else {
        record(
          error.requestOptions,
          outcome: 'transport-error',
          dioType: error.type.name,
        );
      }
      handler.next(error);
    },
  );
  app.source.http.interceptors.insert(0, probe);

  final steps = <String, dynamic>{
    'search': {'status': 'notReached'},
    'metadata': {'status': 'notReached'},
    'play': {'status': 'notReached'},
  };
  String? failureStep;
  MediaEntry? chosenPart;
  Map<String, dynamic>? startupTrace;
  var opened = false, audible = false, decodedAudio = false, playingAtEnd = false;
  var positionMs = 0, durationMs = 0;
  String? errorKind;
  String? committedBvid, committedCid, trackId, trackCodec;
  int? trackBitrate;

  try {
    currentStep = 'search';
    final searchClock = Stopwatch()..start();
    List<MediaEntry> candidates = const [];
    try {
      final page = await app.searchVideos('许嵩');
      candidates = page.items;
      if (candidates.isEmpty) {
        failureStep = 'search';
        steps['search'] = {
          'status': 'failed',
          'elapsedMs': searchClock.elapsedMilliseconds,
          'resultCount': 0,
          'error': {'kind': 'not-found'},
        };
      } else {
        steps['search'] = {
          'status': 'passed',
          'elapsedMs': searchClock.elapsedMilliseconds,
          'resultCount': candidates.length,
          'firstBvid': candidates.first.ref.bvid,
        };
      }
    } catch (failure) {
      failureStep = 'search';
      steps['search'] = {
        'status': 'failed',
        'elapsedMs': searchClock.elapsedMilliseconds,
        'error': _safeSearchFailure(failure),
      };
    }

    if (failureStep == null) {
      currentStep = 'metadata';
      final metaClock = Stopwatch()..start();
      try {
        final bvid = candidates.first.ref.bvid;
        final video = await app.source.metadata(SourceRef(bvid), fresh: true);
        final index = video.parts.length > 1 ? 1 : 0;
        chosenPart = video.parts[index];
        steps['metadata'] = {
          'status': 'passed',
          'elapsedMs': metaClock.elapsedMilliseconds,
          'bvid': bvid,
          'parts': video.parts.length,
          'chosenPart': index + 1,
          'chosenCid': chosenPart.ref.cid,
        };
      } catch (failure) {
        failureStep = 'metadata';
        steps['metadata'] = {
          'status': 'failed',
          'elapsedMs': metaClock.elapsedMilliseconds,
          'error': _safeSearchFailure(failure),
        };
      }
    }

    if (failureStep == null && chosenPart != null) {
      currentStep = 'play';
      final playClock = Stopwatch()..start();
      Object? thrown;
      try {
        opened = await player.playItems([
          PlaybackItem.source(chosenPart),
        ]);
      } catch (failure) {
        thrown = failure;
      }
      if (opened) {
        try {
          await waitForVerification(
            () => player.playing && player.position.inMilliseconds >= 500,
            'Search playback progress',
            timeout: const Duration(seconds: 12),
          );
        } catch (_) {
          // Snapshot below records whether decoding/playback actually advanced.
        }
      }
      playingAtEnd = player.playing;
      positionMs = player.position.inMilliseconds;
      durationMs = player.duration.inMilliseconds;
      decodedAudio = positionMs >= 500 && durationMs > 0;
      audible = opened && playingAtEnd && decodedAudio && player.error == null;
      errorKind = player.errorKind;
      committedBvid = player.committed?.entry?.ref.bvid;
      committedCid = player.committed?.entry?.ref.cid;
      trackId = player.committed?.track?.id;
      trackCodec = player.committed?.track?.codec;
      trackBitrate = player.committed?.track?.bitrate;
      startupTrace = player.lastStartup?.toJson();
      if (!audible) {
        failureStep = 'play';
        steps['play'] = {
          'status': 'failed',
          'elapsedMs': playClock.elapsedMilliseconds,
          'opened': opened,
          'playing': playingAtEnd,
          'positionMs': positionMs,
          'durationMs': durationMs,
          if (thrown != null) 'error': _safeSearchFailure(thrown),
          if (thrown == null && errorKind != null) 'errorKind': errorKind,
        };
      } else {
        steps['play'] = {
          'status': 'passed',
          'elapsedMs': playClock.elapsedMilliseconds,
          'opened': opened,
          'playing': playingAtEnd,
          'positionMs': positionMs,
          'durationMs': durationMs,
          'trackId': ?trackId,
        };
      }
    }
  } finally {
    app.source.http.interceptors.remove(probe);
    if (player.playing) await player.stop();
  }

  final http412Count = events.where((event) => event['http'] == 412).length;
  final report = <String, dynamic>{
    'schemaVersion': 1,
    'phase': 'bilibili-search-check',
    'product': 'BiLiMusic',
    'version': applicationBuildVersion,
    'platform': Platform.operatingSystem,
    'account': 'anonymous',
    'credentialVault': 'isolated-memory',
    'sampleQuery': '许嵩',
    'startedAt': startedAt.toUtc().toIso8601String(),
    'steps': steps,
    'failureStep': failureStep,
    'http412Observed': http412Count > 0,
    'http412Count': http412Count,
    'physicalApiAttempts': apiStarted - apiBlockedLocally,
    'physicalCdnAttempts': cdnStarted,
    'locallyBlockedAttempts': events
        .where((event) => event['outcome'] == 'local-cooldown')
        .length,
    'cooldownAfter': cooldownSnapshot(),
    'httpEvents': events,
    'startup': ?startupTrace,
    if (chosenPart != null)
      'selection': {
        'bvid': chosenPart.ref.bvid,
        'cid': chosenPart.ref.cid,
        'committedBvid': committedBvid,
        'committedCid': committedCid,
        'exactPartCommitted':
            committedBvid == chosenPart.ref.bvid &&
            committedCid == chosenPart.ref.cid,
      },
    'decodedAudio': decodedAudio,
    'audible': audible,
    'errorKind': ?errorKind,
    'trackId': ?trackId,
    'trackCodec': ?trackCodec,
    'trackBitrate': ?trackBitrate,
    if (chosenPart != null) 'positionMs': positionMs,
    if (chosenPart != null) 'durationMs': durationMs,
    'uiErrors': List<String>.from(uiErrors),
    'finishedAt': DateTime.now().toUtc().toIso8601String(),
    'success': audible && failureStep == null && uiErrors.isEmpty,
  };
  final encoded = jsonEncode(report);
  _expect(
    !encoded.contains('w_rid=') &&
        !encoded.contains('deadline=') &&
        !encoded.toLowerCase().contains('sessdata') &&
        !encoded.contains('Cookie'),
    'Search check report must not contain request credentials or signed URLs',
  );
  return report;
}
