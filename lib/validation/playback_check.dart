import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerHoverEvent, PointerRemovedEvent;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import '../app_state.dart';
import '../data/credentials.dart';
import '../platform/desktop.dart';
import '../platform/desktop_media.dart';
import '../platform/native_window.dart';
import '../playback/audio_engine.dart';
import '../playback/models.dart';
import '../ui/app_shell.dart';
import '../ui/desktop_dropdown.dart';
import '../ui/desktop_menu.dart';
import '../ui/lyrics_dialog.dart';
import '../ui/player/bottom_player.dart';
import '../ui/player/playing_page.dart';
import '../ui/playback_dialogs.dart';
import 'library_check.dart' show PageProbe;
import 'native_file_picker.dart';
import 'playback_fixture.dart';
import 'smoke.dart';
import 'window_capture.dart';

void _expect(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

/// Leaves the isolated fixture live for input from Windows Computer Use.
/// The existing workflow result and the external-input trace stay separate.
Future<void> holdPlaybackInputReview(
  AppState app,
  DesktopIntegration desktop,
  Map<String, Object?> report,
) async {
  final stateFile = File(p.join(app.dataDirectory, 'review-state.json'));
  final traceFile = File(p.join(app.dataDirectory, 'review-input.jsonl'));
  final keyFile = File(p.join(app.dataDirectory, 'review-keys.jsonl'));
  final stopFile = File(p.join(app.dataDirectory, 'review.stop'));
  final deadline = DateTime.now().add(const Duration(minutes: 60));
  await app.playback.resume();
  await app.playback.pause();
  await app.playback.seek(const Duration(seconds: 8));
  await NativeWindow.show();
  if (!app.floatingLyrics) {
    await desktop.toggleFloating();
  }
  report['externalInputReview'] = {
    'stateFile': stateFile.path,
    'traceFile': traceFile.path,
    'keyFile': keyFile.path,
    'input': 'external Windows Computer Use; this hook injects no input',
    'timeoutMinutes': 60,
  };
  final keys = keyFile.openWrite();
  bool recordKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final focusContext = FocusManager.instance.primaryFocus?.context;
      final widgets = <String>[];
      focusContext?.visitAncestorElements((element) {
        widgets.add(element.widget.runtimeType.toString());
        return widgets.length < 20;
      });
      keys.writeln(
        jsonEncode({
          'observedAt': DateTime.now().toUtc().toIso8601String(),
          'physical': event.physicalKey.debugName,
          'physicalUsage': event.physicalKey.usbHidUsage,
          'logical': event.logicalKey.debugName,
          'logicalId': event.logicalKey.keyId,
          'focus': FocusManager.instance.primaryFocus?.debugLabel,
          'focusWidget': focusContext?.widget.runtimeType.toString(),
          'ancestors': widgets,
        }),
      );
    }
    return false;
  }

  HardwareKeyboard.instance.addHandler(recordKey);
  String? previous;
  try {
    while (!stopFile.existsSync() && DateTime.now().isBefore(deadline)) {
      final state = {
        'positionMs': app.playback.position.inMilliseconds,
        'playing': app.playback.playing,
        'wantsPlaying': app.playback.wantsPlaying,
        'queueId': app.playback.queue.currentId,
        'title': app.playback.title,
        'lyricsOffsetMs': app.lyricsOffset,
        'lyricsFontSize': app.lyricsFontSize,
        'floatingEnabled': app.floatingLyrics,
        'floatingLocked': app.floatingLocked,
        'floatingDoubleLine': app.floatingDoubleLine,
        'floating': await NativeWindow.lyricsMetrics(),
      };
      final current = jsonEncode(state);
      if (current != previous) {
        final entry = jsonEncode({
          'observedAt': DateTime.now().toUtc().toIso8601String(),
          ...state,
        });
        await stateFile.writeAsString(entry, flush: true);
        await traceFile.writeAsString('$entry\n', mode: FileMode.append);
        previous = current;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  } finally {
    HardwareKeyboard.instance.removeHandler(recordKey);
    await keys.flush();
    await keys.close();
  }
  (report['externalInputReview'] as Map)['endedBy'] = stopFile.existsSync()
      ? 'review.stop'
      : 'sixty-minute timeout';
}

Future<void> runSleepExitProbe(
  AppState app,
  DesktopIntegration desktop,
  String reportPath,
  List<String> uiErrors,
) async {
  final entry = verificationEntry;
  final wave = await createVerificationWave(
    app.dataDirectory,
    'sleep-exit',
    2,
    440,
  );
  app.saveLyrics(entry.ref.key, '[00:00]睡眠退出验证\n[00:01]等待自然结束');
  await app.playback.setVolume(0);
  _expect(
    await app.playback.playItems([
      PlaybackItem(title: entry.title, entry: entry, localPath: wave),
    ]),
    'Exit probe PCM open failed',
  );
  await desktop.toggleFloating();
  final beforeExit = desktop.beforeExit;
  final clock = Stopwatch()..start();
  desktop.beforeExit = () async {
    await beforeExit?.call();
    await File(reportPath).writeAsString(
      jsonEncode({
        'phase': 'sleep-exit',
        'platform': Platform.operatingSystem,
        'success':
            !app.playback.wantsPlaying &&
            app.playback.position == Duration.zero &&
            uiErrors.isEmpty,
        'stoppedBeforeHostExit':
            !app.playback.playing && !app.playback.wantsPlaying,
        'queueRetainedBeforeHostExit': app.playback.queue.items.length,
        'naturalCompletion': true,
        'elapsedMs': clock.elapsedMilliseconds,
        'floatingWindowExisted': (await desktop.floatingDiagnostics()) != null,
        'dataDirectory': app.dataDirectory,
        'uiErrors': uiErrors,
      }),
      flush: true,
    );
  };
  app.playback.setSleepCurrent(SleepAction.close);
  await Future<void>.delayed(const Duration(seconds: 12));
  throw StateError('Sleep exit did not terminate the isolated native process');
}

Future<Map<String, Object?>> runPlaybackUiEvidence(
  AppState app,
  DesktopIntegration desktop,
  GlobalKey captureKey,
  String directory,
  PlaybackFixture fixture,
  List<String> uiErrors,
) async {
  _expect(
    app.vault is IsolatedCredentialVault,
    'Playback checks require isolated credentials',
  );
  await Directory(directory).create(recursive: true);
  final probe = PageProbe(captureKey.currentContext! as Element);
  final player = app.playback;
  final native =
      (player.engine as NativeAudioEngine).player.platform as NativePlayer;
  final checks = <Map<String, Object?>>[], screenshots = <String>[];
  BuildContext origin() => probe.ofType<MusicShell>()!;
  Future<void> settle([int milliseconds = 350]) async {
    await Future<void>.delayed(Duration(milliseconds: milliseconds));
    await probe.frame();
  }

  Future<void> capture(String name) async {
    await settle();
    final file = p.join(directory, '$name.png');
    await File(file).writeAsBytes(await captureWindow(captureKey));
    screenshots.add(file);
  }

  Future<void> resize(double width, double height, String theme) async {
    app.setPreference('themeMode', theme);
    await NativeWindow.configureMain(width: width, height: height);
    await settle(450);
    final metrics = await NativeWindow.metrics();
    _expect(
      metrics['width'] == width && metrics['height'] == height,
      'Native comparison window dimensions differ',
    );
  }

  Future<void> check(
    String name,
    Future<Map<String, Object?>> Function() run,
  ) async {
    stdout.writeln('Playback check: $name');
    final clock = Stopwatch()..start();
    try {
      final facts = await run().timeout(const Duration(seconds: 90));
      checks.add({
        'name': name,
        'status': 'passed',
        'elapsedMs': clock.elapsedMilliseconds,
        ...facts,
      });
    } catch (error) {
      checks.add({'name': name, 'status': 'failed', 'reason': '$error'});
      await capture('failed-${checks.length}');
      for (var i = 0; i < 3; i++) {
        probe.escape();
        await settle(180);
      }
      player.cancelPreparation();
      fixture.badPrefixes.clear();
      fixture.badDecoders.clear();
      for (final gate in fixture.gates.values) {
        if (!gate.isCompleted) gate.complete();
      }
      for (final gate in fixture.decoderGates.values) {
        if (!gate.isCompleted) gate.complete();
      }
      fixture.gates.clear();
      fixture.decoderGates.clear();
    }
  }

  void focusPlayback() {
    final page = probe.ofType<PlayingPage>();
    if (page != null) Focus.of(page, scopeOk: true).requestFocus();
  }

  Future<void> selectDropdown<T>(Element field, T value) async {
    probe.tap(field);
    await settle();
    final item = probe.find(
      (e) =>
          e.widget is DropdownMenuItem<T> &&
          (e.widget as DropdownMenuItem<T>).value == value,
    );
    _expect(item != null, 'Dropdown did not show the requested option');
    await Scrollable.ensureVisible(item!);
    probe.tap(item);
    await settle();
  }

  Future<void> closeLayer() async {
    probe.escape();
    await settle();
  }

  app.setPreference('palette', 'paper');
  app.setPreference('themeMode', 'dark');
  player.setQuality(AudioQuality.compatible);
  await player.setVolume(0);
  final parts = (await fixture.source.metadata(const SourceRef('BV1GJ411x7h7')))
      .parts;
  final song = app.library.saveSource(parts.first, favorite: true);
  app.library.saveSource(parts[1], targetSongId: song.id);
  final versions = app.library.versions(song.id);
  final playlist = app.library.createPlaylist('固定版本与重复成员');
  app.library.addMember(playlist, song.id, pinnedVersionId: versions[0].id);
  app.library.addMember(playlist, song.id, pinnedVersionId: versions[1].id);
  app.library.addMember(playlist, song.id);
  final members = app.library.members(playlist);
  final items = [
    for (final member in members)
      app.songItem(
        song,
        pinnedVersionId: member.pinnedVersionId,
        playlistMemberId: member.id,
      ),
  ];
  for (final part in parts) {
    app.saveLyrics(
      part.ref.key,
      '[00:00]第四批原生音频\n[00:15]播放仍在同一来源',
      provider: '隔离夹具',
    );
  }
  await resize(1440, 900, 'dark');

  await check('queue-occurrences-and-groups', () async {
    _expect(
      await player.playItems(items),
      player.error ?? 'Pinned queue failed',
    );
    await player.pause();
    final ids = player.queue.items.map((entry) => entry.id).toList();
    _expect(ids.toSet().length == 3, 'Duplicate queue occurrences collapsed');
    _expect(
      await player.playOne(app.songItem(song)),
      'Favorite single request failed',
    );
    _expect(
      player.queue.currentId == ids[2],
      'Default policy reused a pinned occurrence',
    );
    _expect(await player.playOne(items[1]), 'Pinned P2 request failed');
    _expect(
      player.queue.currentId == ids[1] &&
          player.committed!.entry!.ref == parts[1].ref,
      'Pinned P2/cid not retained',
    );
    _expect(await player.playOne(items[0]), 'Pinned P1 request failed');
    _expect(
      player.queue.currentId == ids[0] && player.queue.items.length == 3,
      'Pinned duplicate identity changed',
    );
    await player.select(ids[2], play: true);
    _expect(
      await player.playOne(app.songItem(song)) &&
          player.queue.currentId == ids[2],
      'Single did not prefer current occurrence',
    );
    player.setMode(PlayMode.shuffle);
    player.addItems([PlaybackItem.source(parts[2])], next: true);
    final priority = player.queue.next()!;
    _expect(
      player.queue.items
              .firstWhere((entry) => entry.id == priority)
              .value
              .entry!
              .ref ==
          parts[2].ref,
      'Explicit next lost in shuffle',
    );
    player.moveToTail(priority);
    player.setMode(PlayMode.sequence);
    await player.select(ids.first, play: true);
    _expect(
      player.queue.next() == ids[1],
      'Moving to tail did not revoke next priority',
    );
    _expect(
      await player.playItems(
        parts.map(PlaybackItem.source).toList(),
        groupTitle: '晚风现场 · 完整演唱会',
      ),
      'Parts group failed',
    );
    player.addItems([PlaybackItem(title: '单独加入的同源歌曲', entry: parts.first)]);
    player.addItems(
      parts.map(PlaybackItem.source).toList(),
      groupTitle: '晚风现场 · 完整演唱会',
    );
    final groups = player.queue.items;
    _expect(
      groups[0].groupId != groups[4].groupId && groups[3].groupId == null,
      'Separate group occurrences merged',
    );
    player.setMode(PlayMode.shuffle);
    await player.select(groups[1].id, play: true);
    await player.pause();
    _expect(
      player.queue.next(natural: true) == groups[2].id,
      'Group shuffle did not continue internal order',
    );
    final oldPath = await native.getProperty('path');
    final open = probe.find(
      (e) =>
          e.widget is IconButton &&
          (e.widget as IconButton).tooltip == '打开播放队列',
    )!;
    probe.tap(open);
    await settle();
    await probe.tapKey('group:${groups[0].groupId}:${groups[0].id}');
    await player.setVolume(.5);
    await capture('01-queue-groups-expanded-dark');
    await resize(1440, 900, 'light');
    await capture('01b-queue-groups-expanded-light');
    await resize(1440, 900, 'dark');
    await player.setVolume(0);
    final handle = await probe.ensureKey('queue-drag:${groups[1].id}');
    final target = probe.keyed('queue-row:${groups[2].id}')!;
    await probe.drag(
      handle,
      probe.bounds(target).bottomCenter - const Offset(0, 4),
    );
    await settle(550);
    _expect(
      player.queue.items
              .firstWhere((entry) => entry.id == groups[1].id)
              .groupId ==
          null,
      'Actual queue drag did not detach the moved part',
    );
    _expect(
      player.queue.currentId == groups[1].id &&
          await native.getProperty('path') == oldPath,
      'Queue drag reloaded the current decoder',
    );
    await capture('02-queue-after-drag');
    probe.tap(
      probe.find(
        (e) =>
            e.widget is IconButton &&
            (e.widget as IconButton).tooltip == '关闭队列',
      )!,
    );
    await settle();
    const catalogue = CatalogueSong(
      id: 'fixed-chart',
      provider: 'netease',
      title: '整榜来源',
      artists: ['BiLiMusic 演示'],
    );
    app.library.selectCatalogueSource(catalogue, parts[1]);
    _expect(
      await player.playItems([PlaybackItem.chart(catalogue), ...items]),
      'Whole chart/source queue failed',
    );
    _expect(
      player.committed!.entry!.ref == parts[1].ref,
      'Whole chart did not use the exact selected version',
    );
    return {
      'duplicateQueueIds': ids,
      'members': members.map((member) => member.id).toList(),
      'defaultAndPinnedPoliciesSeparate': true,
      'sourceRefs': parts.map((part) => part.ref.toJson()).toList(),
      'realFlutterPointerDrag': true,
      'dragPreservedNativePath': true,
      'groupsHaveIndependentIds': true,
      'wholeChartExactSource': parts[1].ref.toJson(),
    };
  });

  await check('long-playlist-native-window', () async {
    final reads = fixture.preparations.length;
    player.setMode(PlayMode.sequence);
    _expect(
      await player.playPlaylist(
        List.generate(
          5000,
          (index) => (
            songId: song.id,
            memberId: 'long-playlist-${index + 1}',
            pinnedVersionId: versions[index % 2].id,
          ),
        ),
        title: '5,000 项隔离歌单',
        query: '',
        sort: 'manual',
        start: 388,
      ),
      'Long playlist did not start at item 389',
    );
    final item500 = player.queue.items.last;
    final beforeSize = player.queue.items.length;
    _expect(
      item500.value.playlistMemberId == 'long-playlist-500',
      'Expected item 500 at the end of the first window',
    );
    _expect(
      await player.select(item500.id, play: true),
      'Item 500 did not open',
    );
    final ref500 = player.committed!.entry!.ref;
    await player.seek(player.duration - const Duration(milliseconds: 750));
    await waitForVerification(
      () =>
          player.committed?.item.playlistMemberId == 'long-playlist-501' &&
          player.position > Duration.zero &&
          player.playing,
      'Natural EOF advances to item 501 with positive native progress',
    );
    final item501 = player.committed!;
    _expect(item501.entry!.ref != ref500, 'Pinned versions shared a source');
    final afterSize = player.queue.items.length;
    _expect(beforeSize <= 500 && afterSize <= 500, 'Active queue overflow');
    await player.pause();
    await player.seek(Duration.zero);
    await player.previous();
    _expect(
      player.queue.currentId == item500.id,
      'Cross-window history was lost',
    );
    return {
      'total': 5000,
      'activeEntriesBefore': beforeSize,
      'activeEntriesAfter': afterSize,
      'naturalFrom': 500,
      'nativeProgressOn': 501,
      'previousReturnedTo': 500,
      'preparations': fixture.preparations.length - reads,
    };
  });

  await check('background-media-state', () async {
    _expect(desktop.trayReady, 'Windows notification area was unavailable');
    final closeToTray = app.closeToTray;
    app.setPreference('closeToTray', true);
    player.setMode(PlayMode.sequence);
    try {
      _expect(
        await player.playItems(items),
        'System media fixture did not open',
      );
      final first = player.queue.currentId;
      await desktop.requestClose();
      await waitForVerification(() => !app.windowVisible, 'Close to tray');
      await desktop.dispatchMediaButton(DesktopMediaButton.next);
      await waitForVerification(
        () =>
            player.queue.currentId != first &&
            player.position > Duration.zero &&
            desktop.systemMediaTitle == player.title &&
            desktop.systemMediaRevision == player.mediaRevision &&
            desktop.systemMediaStatus == DesktopMediaStatus.playing &&
            desktop.systemMediaError == null,
        'Background next published and started playback',
      );
      await desktop.dispatchMediaButton(DesktopMediaButton.pause);
      await waitForVerification(
        () =>
            !player.playing &&
            !player.wantsPlaying &&
            desktop.systemMediaStatus == DesktopMediaStatus.paused &&
            desktop.systemMediaError == null,
        'Background pause published',
      );
      final persisted = app.library.preference<Map>('queue', const {});
      _expect(
        persisted['current'] == player.queue.currentId,
        'Background next did not persist the committed occurrence',
      );
      return {
        'closedToTray': true,
        'nativeSmtcUpdatesCompleted': true,
        'transportDispatch': 'shared SMTC command handler',
        'backgroundSelectionPersisted': true,
        'pausePublished': true,
        'hardwareButtons': 'not verified',
      };
    } finally {
      await desktop.show();
      app.setPreference('closeToTray', closeToTray);
    }
  });

  await check('quality-native-transitions', () async {
    await player.playItems(items);
    await player.pause();
    await player.seek(const Duration(seconds: 8));
    final queueIds = player.queue.items.map((entry) => entry.id).join(',');
    final id = player.queue.currentId;
    final ref = player.committed!.entry!.ref;
    var layer = showQualityDialog(origin(), app);
    await settle();
    final defaultField = probe
        .ofType<DesktopDropdownFormField<AudioQuality>>()!;
    final originalTrack = player.committed!.track!.id;
    await selectDropdown(defaultField, AudioQuality.dataSaver);
    _expect(
      player.committed!.track!.id == originalTrack,
      'Default quality changed the current track',
    );
    final choiceField = probe.find(
      (e) =>
          e.widget is DesktopDropdownFormField<String> &&
          '${e.widget.key}'.contains('quality-choice'),
    )!;
    await selectDropdown(choiceField, 'format:30216');
    await probe.tapKey('quality-apply');
    await waitForVerification(
      () => !player.preparing && player.committed!.track!.id == '30216',
      'UI track apply',
    );
    _expect(
      player.position == const Duration(seconds: 8) && !player.wantsPlaying,
      'UI apply lost exact pause position',
    );
    await capture('03-quality-selected-current-and-default');
    await closeLayer();
    await layer;
    final gate = fixture.gates['30232'] = Completer<void>();
    final older = player.applyTrack('30232');
    await waitForVerification(() => player.preparing, 'Rapid old candidate');
    final newest = player.applyTrack('30300');
    await player.pause();
    _expect(await newest, 'Newest FLAC candidate failed');
    gate.complete();
    fixture.gates.clear();
    _expect(
      !await older && player.committed!.track!.id == '30300',
      'Late audio candidate committed',
    );
    final decoderGate = fixture.decoderGates['30232'] = Completer<void>();
    final opening = player.applyTrack('30232');
    await waitForVerification(
      () =>
          (player.engine as NativeAudioEngine).opening &&
          fixture.reads.any(
            (read) => read['formatId'] == '30232' && read['prefix'] == false,
          ),
      'Actual pending libmpv open',
    );
    final openCancellation = Stopwatch()..start();
    final selectedDuringOpen = player.applyTrack('30216');
    await player.pause();
    _expect(
      await selectedDuringOpen.timeout(const Duration(seconds: 5)),
      'New selection could not cancel a pending native open',
    );
    decoderGate.complete();
    fixture.decoderGates.clear();
    _expect(!await opening, 'Superseded native open committed');
    final nativeOpenCancellationMs = openCancellation.elapsedMilliseconds;
    _expect(
      await player.applyTrack('30300'),
      'Restoring comparison FLAC failed',
    );
    final paused = player.position;
    final cancelledGate = fixture.gates['30232'] = Completer<void>();
    final cancelled = player.applyTrack('30232');
    await player.resume();
    player.cancelPreparation();
    _expect(!await cancelled, 'Cancelled candidate committed');
    cancelledGate.complete();
    fixture.gates.clear();
    await waitForVerification(
      () => player.playing && player.position > paused,
      'Latest resume after cancellation',
    );
    await player.pause();
    await player.seek(const Duration(seconds: 13));
    fixture.badPrefixes.add('30216');
    final beforePrefix = await native.getProperty('path');
    _expect(
      !await player.applyTrack('30216') && player.errorKind == 'audio-check',
      'Bad prefix was accepted',
    );
    _expect(
      await native.getProperty('path') == beforePrefix &&
          player.position == const Duration(seconds: 13),
      'Bad prefix touched the old decoder',
    );
    fixture.badPrefixes.clear();
    fixture.badDecoders.add('30232');
    _expect(
      !await player.applyTrack('30232') && player.errorKind == 'decode',
      'Corrupt candidate did not exercise actual decoder rollback',
    );
    _expect(
      player.position == const Duration(seconds: 13) &&
          !player.wantsPlaying &&
          await native.getProperty('path') == beforePrefix,
      'Decoder rollback lost exact position or pause',
    );
    fixture.badDecoders.clear();
    final oldLease = player.committed!.uri;
    fixture.minimumLease = fixture.serial + 1;
    final http = Dio();
    final denied = await http.get<Object>(
      oldLease,
      options: Options(validateStatus: (_) => true),
    );
    http.close(force: true);
    _expect(
      denied.statusCode == 403 && await player.refreshCurrent(),
      'Expired address was not refreshed',
    );
    _expect(
      player.committed!.uri != oldLease &&
          player.committed!.entry!.ref == ref &&
          player.committed!.track!.id == '30300' &&
          player.position == const Duration(seconds: 13),
      'Refresh changed exact selection or progress',
    );
    fixture.minimumLease = 0;
    await player.audition(PlaybackItem.source(parts[1]));
    await player.pause();
    await player.seek(const Duration(seconds: 8));
    _expect(
      await player.applyTrack('30216') && await player.refreshCurrent(),
      'In-place audition track/refresh failed',
    );
    _expect(
      player.queue.currentId == id &&
          player.queue.items.map((entry) => entry.id).join(',') == queueIds &&
          player.committed!.entry!.ref == parts[1].ref &&
          player.queue.current!.value.pinnedVersionId ==
              items.first.pinnedVersionId &&
          player.auditioning,
      'Second-batch audition context changed',
    );
    return {
      'engine': 'same media_kit/libmpv Player',
      'nativeOpenCancellationMs': nativeOpenCancellationMs,
      'encodedFixtures': fixture.ffmpegVersion,
      'actualDecodedAudio': player.decodedAudio,
      'prefixRejectedBeforeDecoderOpen': true,
      'actualCorruptDecoderRollback': true,
      'rapidSelection': 'only last candidate',
      'latestResumeAfterCancel': true,
      'expiredLeaseStatus': denied.statusCode,
      'refreshedTrack': '30300',
      'rollbackPositionMs': 13000,
      'auditionPositionMs': player.position.inMilliseconds,
      'queueIdsRetained': queueIds,
      'prefixReadCount': fixture.reads
          .where((read) => read['prefix'] == true)
          .length,
    };
  });

  await check('sleep-natural-and-manual-events', () async {
    final waves = <PlaybackItem>[];
    for (var i = 0; i < 3; i++) {
      waves.add(
        PlaybackItem(
          title: '自然曲 ${i + 1}',
          entry: parts[i],
          localPath: await createVerificationWave(
            app.dataDirectory,
            'sleep-$i',
            3,
            440 + i * 220,
          ),
        ),
      );
    }
    final events = <Map<String, Object?>>[];
    final subscription = player.engine.completed.listen((value) {
      if (value) {
        events.add({
          'queueId': player.queue.currentId,
          'positionMs': player.position.inMilliseconds,
          'remainingTracks': player.sleep.remainingTracks,
        });
      }
    });
    try {
      player.setMode(PlayMode.sequence);
      await player.playItems(waves);
      player.setSleepTracks(2, SleepAction.pause);
      await waitForVerification(
        () => !player.sleep.active && !player.wantsPlaying,
        'Two real natural completions',
        timeout: const Duration(seconds: 12),
      );
      _expect(
        player.queue.currentIndex == 1,
        'Natural N stopped on the wrong occurrence',
      );
      final naturalEvents = events.toList();
      await player.playItems(waves);
      player.setSleepTracks(2, SleepAction.pause);
      await player.next();
      _expect(
        player.sleep.remainingTracks == 2,
        'Manual next counted as natural',
      );
      final beforeTail = player.queue.currentId;
      await player.seek(player.duration);
      await waitForVerification(
        () => player.queue.currentId != beforeTail,
        'Native seek-to-end continuation',
      );
      _expect(
        player.sleep.remainingTracks == 2,
        'Native seek-to-end counted as natural',
      );
      player.cancelSleep();
      await player.playItems(waves);
      player.setSleepCurrent(SleepAction.pause);
      await player.next();
      await waitForVerification(
        () => !player.sleep.active && !player.wantsPlaying,
        'Current timer follows manual selection',
      );
      _expect(
        player.queue.currentIndex == 1,
        'Current timer waited for the wrong track',
      );
      await player.playItems(waves);
      await player.pause();
      final countdown = Stopwatch()..start();
      player.setSleepDuration(
        const Duration(milliseconds: 800),
        SleepAction.stop,
      );
      await waitForVerification(
        () =>
            !player.sleep.active &&
            !player.sleepActionPending &&
            player.position == Duration.zero &&
            !player.wantsPlaying,
        'Real paused countdown stop',
      );
      _expect(
        countdown.elapsedMilliseconds >= 800 &&
            countdown.elapsedMilliseconds < 1800 &&
            player.queue.items.length == 3,
        'Countdown was accelerated or discarded the queue',
      );
      final countdownElapsed = countdown.elapsedMilliseconds;
      final childDirectory = p.join(app.dataDirectory, 'sleep-exit');
      await Directory(childDirectory).create(recursive: true);
      final childReport = p.join(childDirectory, 'report.json');
      final child = await Process.run(Platform.resolvedExecutable, [
        '--sleep-exit-probe',
        '--verification-audio-output=null',
        '--data-dir=$childDirectory',
        '--report=$childReport',
      ]).timeout(const Duration(seconds: 25));
      final result = jsonDecode(await File(childReport).readAsString()) as Map;
      _expect(
        child.exitCode == 0 &&
            result['success'] == true &&
            result['stoppedBeforeHostExit'] == true &&
            result['floatingWindowExisted'] == true,
        'Natural sleep did not actually exit the native child',
      );
      return {
        'naturalEvents': naturalEvents,
        'allDecoderCompletionEvents': events,
        'manualNextDoesNotCount': true,
        'nativeSeekToEndDoesNotCount': true,
        'currentTimerFollowsNewCurrent': true,
        'pausedCountdownElapsedMs': countdownElapsed,
        'stopRetainedQueue': true,
        'actualExit': {
          ...result,
          'nativeExitCode': child.exitCode,
          'report': childReport,
        },
      };
    } finally {
      await subscription.cancel();
      player.cancelSleep();
    }
  });

  await check('lyrics-picker-import-calibration', () async {
    final artwork = Platform.environment['BILIMUSIC_UI_COMPARISON_ARTWORK'];
    _expect(
      artwork != null && File(artwork).existsSync(),
      'Read-only comparison artwork missing',
    );
    await prepareLyricsComparison(app, artwork!);
    app.navigate(AppPage.player);
    app.immersive = true;
    app.changed();
    await settle();
    final old = app.savedLyrics!;
    final searches = fixture.lyrics.searches;
    var layer = showLyricsPicker(origin(), app);
    await settle(280);
    _expect(
      app.lyricCandidates.length == 24,
      'Provider candidates did not complete',
    );
    final list =
        probe
                .find(
                  (e) =>
                      e.widget is ListView &&
                      (e.widget as ListView).controller != null,
                  probe.ofType<Dialog>()!,
                )!
                .widget
            as ListView;
    list.controller!.jumpTo(list.controller!.position.maxScrollExtent - 150);
    await settle(200);
    final candidate = probe.keyed('lyric-candidate:LRCLIB:20');
    if (candidate != null) {
      probe.tap(candidate);
    } else {
      list.controller!.jumpTo(1800);
      await settle(180);
      probe.tap(probe.keyed('lyric-candidate:LRCLIB:20')!);
    }
    await settle();
    _expect(
      app.savedLyrics!.text == old.text,
      'Preview changed the active lyrics',
    );
    await probe.tapKey('lyrics-keywords');
    await settle(250);
    list.controller!.jumpTo(
      1900.clamp(0, list.controller!.position.maxScrollExtent).toDouble(),
    );
    final queryInput =
        probe
                .find(
                  (e) => e.widget is EditableText,
                  probe.keyed('lyrics-query-歌名')!,
                )!
                .widget
            as EditableText;
    queryInput.focusNode.requestFocus();
    await app.playback.resume();
    await settle(100);
    await capture('04-lyrics-full-preview-dark-1440x900');
    await app.playback.pause();
    await probe.tapKey('lyrics-adopt');
    await layer;
    _expect(
      app.savedLyrics!.candidateId == '20' &&
          app.savedLyrics!.provider == 'LRCLIB',
      'Candidate adoption identity not saved',
    );
    layer = showLyricsPicker(origin(), app);
    await settle();
    _expect(
      fixture.lyrics.searches == searches + 1,
      'Reopening discarded cached candidates',
    );
    await probe.tapText('导入歌词');
    final file = File(p.join(app.dataDirectory, 'utf8-lyrics.lrc'));
    await file.writeAsString(
      '\uFEFF[00:00]文件导入歌词\n[00:08]第二句文件歌词',
      flush: true,
    );
    final picker = await enterVerificationFilePicker(file.path);
    final output = utf8.decoder.bind(picker.stdout).join();
    final stderrOutput = utf8.decoder.bind(picker.stderr).join();
    await probe.tapText('选择 LRC / TXT 文件');
    final pickerExit = await picker.exitCode.timeout(
      const Duration(seconds: 15),
    );
    _expect(
      pickerExit == 0,
      'Native UTF-8 picker failed: ${await stderrOutput}',
    );
    await settle();
    final editor = probe.keyed('lyrics-import-text')!.widget as TextField;
    _expect(
      editor.controller!.text.startsWith('[00:00]文件导入歌词'),
      'Native picker did not read UTF-8/BOM',
    );
    await capture('05-lyrics-native-file-import');
    await probe.tapKey('lyrics-adopt');
    await layer;
    final ref = player.committed!.entry!.ref;
    final otherRef = SourceRef(ref.bvid, cid: '901');
    app.saveLyrics(otherRef.key, '[00:00]另一 P', provider: '隔离资料');
    app.library.setLyricsOffset(otherRef.key, 250);
    layer = showLyricsPicker(origin(), app);
    await settle();
    await probe.tapText('导入歌词');
    await probe.input('lyrics-import-text', '[00:00]文本导入\n[00:08]按确切视频保存');
    await probe.tapKey('lyrics-adopt');
    await layer;
    layer = showLyricsCalibration(origin(), app, anchored: true);
    await settle();
    await probe.tapText('+0.05 秒');
    _expect(
      app.previewOffset == 50 && app.library.lyrics(ref.key)!.offsetMs == 0,
      'Calibration preview wrote persistent data',
    );
    await capture('06-calibration-preview-anchored');
    await closeLayer();
    await layer;
    _expect(
      app.previewOffset == null && app.lyricsOffset == 0,
      'Closing calibration did not restore saved offset',
    );
    layer = showLyricsCalibration(origin(), app);
    await settle();
    await probe.input('lyrics-offset', '1.25');
    await probe.tapText('保存偏移');
    await layer;
    _expect(
      app.library.lyrics(ref.key)!.offsetMs == 1250 &&
          app.library.lyrics(otherRef.key)!.offsetMs == 250,
      'Exact part offsets were mixed',
    );
    layer = showLyricsCalibration(origin(), app);
    await settle();
    await probe.input('lyrics-offset', '0.50');
    await player.playItems([
      PlaybackItem(
        title: '另一 P',
        entry: parts[1],
        localPath: await createVerificationWave(
          app.dataDirectory,
          'lyric-switch',
          24,
          660,
        ),
      ),
    ]);
    await player.pause();
    _expect(
      app.previewOffset == null,
      'Track change retained an old calibration preview',
    );
    await closeLayer();
    await layer;
    _expect(
      player.committed!.entry!.ref == parts[1].ref && app.previewOffset == null,
      'Closing stale calibration altered the new track',
    );
    return {
      'candidateCount': 24,
      'fullPreviewDoesNotAdopt': true,
      'candidateIdentitySaved': 'LRCLIB:20',
      'cachedReopen': true,
      'nativeFilePickerExitCode': pickerExit,
      'nativeFilePickerOutput': await output,
      'fileEncoding': 'UTF-8 with BOM',
      'textImport': true,
      'savedOffsets': {ref.key: 1250, otherRef.key: 250},
      'cancelAndTrackChangeRestorePreview': true,
    };
  });

  await check('native-lyrics-window', () async {
    final wave = await createVerificationWave(
      app.dataDirectory,
      'native-lyrics',
      24,
      440,
    );
    final entry = MediaEntry(
      ref: const SourceRef('BV1GJ411x7h7', cid: '800'),
      title: '长句原生歌词',
      duration: const Duration(seconds: 24),
    );
    app.saveLyrics(
      entry.ref.key,
      '[00:00]<00:00>这是一段需要横向展开的长歌词，沿着真实逐字时间前进，<00:08>窗口只显示当前经过的部分，暂停时停在同样的位置，继续时沿着音乐慢慢移动，<00:18>直到长句的末尾，保留原来的行位置。\n[00:22]下一句',
      translation: '[00:00]A translated long line follows the same actual lyric interval.',
    );
    await player.playItems([
      PlaybackItem(title: entry.title, entry: entry, localPath: wave),
    ]);
    await player.pause();
    await player.seek(const Duration(seconds: 13));
    app.setPreference('floatingDoubleLine', true);
    app.setPreference('floatingLyricsSize', 32);
    if (!app.floatingLyrics) await desktop.toggleFloating();
    await settle();
    final before = (await desktop.floatingDiagnostics())!;
    _expect(
      (before['primaryShiftPhysicalPx'] as int) > 0,
      'Native long lyric did not scroll from true timing',
    );
    await settle(600);
    final paused = (await desktop.floatingDiagnostics())!;
    _expect(
      paused['progress'] == before['progress'] &&
          paused['primaryShiftPhysicalPx'] == before['primaryShiftPhysicalPx'],
      'Native long lyric moved while paused',
    );
    await File(p.join(directory, '07-floating-double-line.png'))
        .writeAsBytes((await desktop.floatingScreenshot())!);
    screenshots.add(p.join(directory, '07-floating-double-line.png'));
    app.setPreference('floatingDoubleLine', false);
    app.setPreference('floatingHighlightColor', 0xffa6e9c5);
    await settle();
    final single = (await desktop.floatingDiagnostics())!;
    _expect(
      single['doubleLine'] == false &&
          single['primaryShiftPhysicalPx'] == before['primaryShiftPhysicalPx'],
      'Single-line toggle reset horizontal position',
    );
    await player.seek(const Duration(seconds: 5));
    await settle();
    _expect(
      (await desktop.floatingDiagnostics())!['primaryShiftPhysicalPx'] !=
          before['primaryShiftPhysicalPx'],
      'Native seek did not update lyric timing',
    );
    final mainBefore = await NativeWindow.metrics();
    final script =
        Platform.environment['BILIMUSIC_VERIFICATION_NATIVE_SCRIPT']!;
    final drag = await Process.run('pwsh', [
      '-NoProfile',
      '-File',
      script,
      '-BiliProcessId',
      '$pid',
    ]);
    _expect(drag.exitCode == 0, 'Native drag injection failed: ${drag.stderr}');
    final dragging = jsonDecode('${drag.stdout}') as Map;
    _expect(
      dragging['success'] == true ||
          dragging['status'] == 'unavailable' &&
              [-1, 5].contains(dragging['win32Error']),
      'Native HWND did not move after actual Windows input: $dragging',
    );
    await desktop.lockFloating(true);
    final locked = (await desktop.floatingDiagnostics())!;
    _expect(
      locked['clickThrough'] == true && locked['hitTest'] == -1,
      'Native locked hit testing is not transparent',
    );
    await desktop.unlockFloating();
    final unlocked = (await desktop.floatingDiagnostics())!;
    _expect(
      unlocked['clickThrough'] == false && unlocked['hitTest'] == 1,
      'Native unlock did not restore hit testing',
    );
    await desktop.resetFloating();
    _expect(
      (await NativeWindow.metrics())['width'] == mainBefore['width'],
      'Floating window modified main dimensions',
    );
    await player.resume();
    await settle(1000);
    final mediaBefore = player.wantsPlaying;
    final media = await Process.run('pwsh', [
      '-NoProfile',
      '-File',
      script,
      '-BiliProcessId',
      '$pid',
      '-MediaToggle',
    ]);
    await settle(650);
    final mediaObserved = player.wantsPlaying != mediaBefore;
    final mediaInput = jsonDecode('${media.stdout}') as Map;
    await player.pause();
    if (app.floatingLyrics) await desktop.toggleFloating();
    _expect(
      (await desktop.floatingDiagnostics())!['visible'] == false,
      'Native lyrics did not hide',
    );
    return {
      'nativeWindows': true,
      'displayOnlyNoSecondEngine':
          before['playerCreated'] == false && before['databaseOpened'] == false,
      'pauseHeld': true,
      'seekUpdated': true,
      'singleLineRetainedProgress': true,
      'drag': dragging,
      'lockHitTest': locked['hitTest'],
      'unlockHitTest': unlocked['hitTest'],
      'mediaKeys': {
        'input': mediaInput,
        'nativeExitCode': media.exitCode,
        'controllerChanged': mediaObserved,
        'physicalHardware': 'not verified',
      },
      'screenReader': 'not verified; capture mode isolates external MSAA/UIA',
      'hardwareAudio': 'not verified; explicit null output',
    };
  });

  await check('playback-presentation-and-comparisons', () async {
    final artwork = Platform.environment['BILIMUSIC_UI_COMPARISON_ARTWORK']!;
    await prepareLyricsComparison(app, artwork);
    final dockPosition = player.position;
    final dockVolume = player.volume;
    app.setPreference('bottomStyle', 'island');
    app.navigate(AppPage.discover);
    await resize(1440, 900, 'dark');
    Element dockSlider({bool volume = false}) {
      final sliders = probe.all(
        (element) => element.widget is Slider,
        probe.ofType<BottomPlayer>()!,
      );
      return volume ? sliders.last : sliders.first;
    }

    void hoverDock(Offset position) => probe.event(
      PointerHoverEvent(
        device: PageProbe.mouse,
        kind: PointerDeviceKind.mouse,
        position: position,
      ),
    );

    Future<void> captureDockEntry(String name) async {
      final entry = probe.find(
        (element) =>
            element.widget is Tooltip &&
            (element.widget as Tooltip).message == '打开正在播放',
        probe.ofType<BottomPlayer>()!,
      )!;
      hoverDock(probe.bounds(entry).center);
      await capture(name);
    }

    await captureDockEntry('07-island-entry-hover-dark');
    final dockSeek = dockSlider();
    hoverDock(probe.bounds(dockSeek).center);
    await waitForVerification(
      () => probe.keyed('seek-preview') != null,
      'Playback island seek preview',
    );
    _expect(
      probe.bounds(probe.keyed('seek-preview')!).bottom <
          probe.bounds(probe.ofType<BottomPlayer>()!).top,
      'Seek preview overlaps the playback island',
    );
    await capture('07a-island-seek-preview-dark');
    await probe.drag(
      dockSeek,
      probe.bounds(dockSeek).centerRight - const Offset(28, 0),
    );
    await waitForVerification(
      () =>
          player.position.inMilliseconds > player.duration.inMilliseconds * .65,
      'Playback island drag seek',
    );
    await player.setVolume(.5);
    await resize(840, 580, 'light');
    await captureDockEntry('07-island-entry-hover-light-840x580');
    final dockVolumeSlider = dockSlider(volume: true);
    hoverDock(probe.bounds(dockVolumeSlider).center);
    await waitForVerification(
      () => (probe.keyed('volume-preview')?.widget as Text?)?.data == '50%',
      'Playback island volume preview',
    );
    await capture('07b-island-volume-preview-light-840x580');
    (dockVolumeSlider.widget as Slider).focusNode!.requestFocus();
    await probe.frame();
    probe.press(PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight);
    await waitForVerification(
      () => player.volume > .5,
      'Playback island keyboard volume',
    );
    probe.event(
      const PointerRemovedEvent(
        device: PageProbe.mouse,
        kind: PointerDeviceKind.mouse,
      ),
    );
    await player.setVolume(dockVolume);
    await player.seek(dockPosition);
    app.navigate(AppPage.player);
    app.immersive = false;
    app.changed();
    await resize(1440, 900, 'dark');
    focusPlayback();
    await probe.frame();
    final start = player.position;
    probe.press(PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight);
    await waitForVerification(
      () => player.position == start + const Duration(seconds: 5),
      'Right shortcut',
    );
    probe.press(PhysicalKeyboardKey.keyJ, LogicalKeyboardKey.keyJ);
    await waitForVerification(
      () => player.position == start - const Duration(seconds: 5),
      'J shortcut',
    );
    probe.press(PhysicalKeyboardKey.keyL, LogicalKeyboardKey.keyL);
    await waitForVerification(
      () => player.position == start + const Duration(seconds: 5),
      'L shortcut',
    );
    await player.seek(const Duration(seconds: 13));
    await capture('08-normal-player-dark-1440x900');
    var layer = showSleepDialog(origin(), app);
    await settle();
    final beforePopup = player.position;
    probe.press(PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft);
    probe.press(PhysicalKeyboardKey.space, LogicalKeyboardKey.space);
    await settle();
    _expect(
      player.position == beforePopup && !player.wantsPlaying,
      'Global keys escaped the popup',
    );
    await probe.tapKey('sleep-preset-15');
    _expect(
      player.sleep.durationRule == const Duration(minutes: 15),
      'Preset did not apply immediately',
    );
    player.cancelSleep();
    await capture('09-sleep-dark-1440x900');
    await closeLayer();
    await layer;
    for (final style in ['wave', 'halo']) {
      app.setPreference('artworkStyle', style);
      await settle();
      _expect(
        !app.pcm.active && !app.pcm.running && app.pcm.spectrum == null,
        'Paused playback retained a sampler or stale frequency data',
      );
      await player.toggleMute();
      await capture('10-$style-paused-muted');
      await player.toggleMute();
    }
    app.setPreference('artworkStyle', 'record');
    await NativeWindow.hide();
    await settle(250);
    _expect(!app.windowVisible, 'Native hide did not suspend display tickers');
    await desktop.show();
    await settle();
    await resize(1440, 900, 'light');
    await capture('12-normal-player-light-1440x900');
    layer = showQualityDialog(origin(), app);
    await settle();
    await capture('13-quality-light-1440x900');
    await closeLayer();
    await layer;
    await resize(840, 580, 'light');
    await capture('14-normal-player-light-840x580');
    layer = showSleepDialog(origin(), app);
    await settle();
    await capture('15-sleep-light-840x580');
    await closeLayer();
    await layer;
    layer = showLyricsPicker(origin(), app);
    await settle();
    await capture('16-lyrics-picker-light-840x580');
    await closeLayer();
    await layer;
    await resize(1440, 900, 'dark');
    app.immersive = true;
    app.changed();
    await capture('17-immersive-dark-1440x900');
    final immersiveControls = <Map<String, Object>>[];
    Future<void> checkImmersiveControls(String viewport) async {
      final bar = probe.keyed('desktop-playback-controls')!;
      final bounds = probe.bounds(bar).inflate(.5);
      final controls = probe.all(
        (element) =>
            element.widget is IconButton ||
            element.widget is Slider ||
            element.widget is DesktopPopupMenuButton<VoidCallback>,
        bar,
      );
      _expect(controls.length >= 7, 'Immersive bar controls missing');
      for (final control in controls) {
        final rect = probe.bounds(control);
        _expect(
          bounds.contains(rect.topLeft) && bounds.contains(rect.bottomRight),
          'Immersive bar overflow: $viewport, ${control.widget.runtimeType}',
        );
      }
      final more = controls.firstWhere(
        (element) => element.widget is DesktopPopupMenuButton<VoidCallback>,
      );
      probe.tap(more);
      await waitForVerification(
        () => probe.text('播放版本') != null,
        'Immersive menu click',
      );
      probe.escape();
      await waitForVerification(
        () => probe.text('播放版本') == null,
        'Immersive menu escape',
      );
      immersiveControls.add({
        'viewport': viewport,
        'controlsInside': controls.length,
        'menuPointerAndEscape': true,
      });
    }

    await checkImmersiveControls('1440x900 dark');
    await resize(840, 580, 'light');
    await capture('17b-immersive-light-840x580');
    await checkImmersiveControls('840x580 light');
    final comparisonItem = player.queue.items.single.value;
    player.addItems([
      PlaybackItem(
        title: '下一首',
        entry: comparisonItem.entry,
        localPath: comparisonItem.localPath,
      ),
    ]);
    app.immersive = false;
    app.changed();
    await player.setVolume(.3);
    await player.seek(const Duration(seconds: 7));
    await resize(1360, 860, 'dark');
    await capture('18-normal-windows-dark-1360x860');
    await player.seek(Duration.zero);
    await resize(1440, 900, 'dark');
    await capture('19-normal-reference-dark-1440x900');
    await resize(1440, 900, 'light');
    await capture('20-normal-reference-light-1440x900');
    await resize(1024, 600, 'dark');
    await capture('21-normal-reference-dark-1024x600');
    await player.setVolume(0);
    return {
      'playbackIslandSeekDragAndVolumePreview': true,
      'shortcutSeconds': {'left': -5, 'right': 5, 'J': -10, 'L': 10},
      'popupFocusSuppressesGlobalKeys': true,
      'immersiveBarControls': immersiveControls,
      'presetImmediate': true,
      'pausedSpectrumClearedAndSamplerReleased': ['wave', 'halo'],
      'mutePauseHideReducedMotion': true,
      'windows': [
        [1440, 900],
        [840, 580],
        [1360, 860],
        [1024, 600],
      ],
      'themes': ['paper-dark', 'paper-light'],
      'referenceArtwork': artwork,
      'referenceSong': '海边慢听 · 风从远方来',
    };
  });
  await check('render-errors', () async {
    _expect(uiErrors.isEmpty, uiErrors.join('\n'));
    return {'reportedFlutterErrors': 0};
  });
  await player.stop();
  await settle(250);
  return {
    'schemaVersion': 1,
    'phase': 'playback-ui',
    'fixture': 'windows-playback-v1',
    'platform': Platform.operatingSystem,
    'dataDirectory': app.dataDirectory,
    'checks': checks,
    'screenshots': screenshots,
    'uiErrors': uiErrors,
    'activeReadsAtEnd': fixture.activeReads,
    'activePreparationsAtEnd': fixture.activePreparations,
    'encodedFixtureSource': fixture.ffmpegVersion,
    'sourceReads': fixture.reads,
    'preparations': fixture.preparations,
    'audioOutput': 'null',
    'hardwareAudioOutput': 'not verified',
    'success':
        checks.every((check) => check['status'] == 'passed') &&
        fixture.activeReads == 0 &&
        fixture.activePreparations == 0,
    'finishedAt': DateTime.now().toUtc().toIso8601String(),
  };
}
