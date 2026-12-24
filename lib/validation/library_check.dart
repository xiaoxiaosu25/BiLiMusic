import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:extended_image/extended_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/credentials.dart';
import '../data/library_store.dart';
import '../data/models.dart';
import '../platform/native_window.dart';
import '../playback/audio_engine.dart';
import '../playback/models.dart';
import '../ui/cover_dialog.dart';
import '../ui/library_page.dart';
import '../ui/theme.dart';
import '../ui/versions_dialog.dart';
import '../ui/widgets.dart';
import 'smoke.dart';
import 'native_file_picker.dart';
import 'window_capture.dart';

class PageProbe {
  PageProbe(this.root);
  final Element root;
  int pointer = 200;
  static const mouse = 199;

  List<Element> all(bool Function(Element) matches, [Element? within]) {
    final found = <Element>[];
    void visit(Element element) {
      if (matches(element)) found.add(element);
      element.visitChildElements(visit);
    }

    visit(within ?? root);
    return found;
  }

  Element? find(bool Function(Element) matches, [Element? within]) =>
      all(matches, within).firstOrNull;
  Element? keyed(String key) => find(
    (e) => e.widget.key == ValueKey(key) || e.widget.key == PageStorageKey(key),
  );
  Element? text(String value) =>
      all((e) => e.widget is Text && (e.widget as Text).data == value)
          .lastOrNull;
  Element? ofType<T>() => find((e) => e.widget is T);
  Rect bounds(Element element) {
    final box = element.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> frame() async {
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 5),
    );
  }

  void event(PointerEvent value) =>
      GestureBinding.instance.handlePointerEvent(value);
  void tap(Element element, {bool secondary = false}) {
    final point = bounds(element).center;
    final id = ++pointer;
    event(
      PointerDownEvent(
        position: point,
        pointer: id,
        device: mouse,
        kind: ui.PointerDeviceKind.mouse,
        buttons: secondary ? kSecondaryMouseButton : kPrimaryMouseButton,
      ),
    );
    event(
      PointerUpEvent(
        position: point,
        pointer: id,
        device: mouse,
        kind: ui.PointerDeviceKind.mouse,
      ),
    );
  }

  Future<Element> ensureKey(String key) async {
    for (var attempt = 0; attempt < 15; attempt++) {
      final element = keyed(key);
      if (element != null) {
        await Scrollable.ensureVisible(
          element,
          duration: const Duration(milliseconds: 150),
          alignment: .5,
        );
        await Future<void>.delayed(const Duration(milliseconds: 180));
        await frame();
        return keyed(key)!;
      }
      final dialog = ofType<PlaybackVersionsDialog>();
      final list = dialog == null
          ? null
          : find((e) => e.widget is ListView, dialog)?.widget as ListView?;
      final scroll = list?.controller;
      if (scroll == null ||
          !scroll.hasClients ||
          scroll.offset >= scroll.position.maxScrollExtent) {
        break;
      }
      scroll.jumpTo(
        (scroll.offset + 250).clamp(0, scroll.position.maxScrollExtent),
      );
      await frame();
    }
    throw StateError('Missing control: $key');
  }

  Future<void> tapKey(String key) async {
    tap(await ensureKey(key));
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await frame();
  }

  Future<void> tapText(String value) async {
    await waitForVerification(() => text(value) != null, value);
    await Scrollable.ensureVisible(
      text(value)!,
      duration: const Duration(milliseconds: 150),
      alignment: .5,
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    tap(text(value)!);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await frame();
  }

  void press(
    PhysicalKeyboardKey physical,
    LogicalKeyboardKey logical, {
    bool shift = false,
  }) {
    void key(
      PhysicalKeyboardKey physical,
      LogicalKeyboardKey logical,
      ui.KeyEventType type,
    ) {
      WidgetsBinding.instance.platformDispatcher.onKeyData!(
        ui.KeyData(
          timeStamp: Duration(
            microseconds: DateTime.now().microsecondsSinceEpoch,
          ),
          type: type,
          physical: physical.usbHidUsage,
          logical: logical.keyId,
          character: null,
          synthesized: true,
        ),
      );
    }

    if (shift) {
      key(
        PhysicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.shiftLeft,
        ui.KeyEventType.down,
      );
    }
    key(physical, logical, ui.KeyEventType.down);
    key(physical, logical, ui.KeyEventType.up);
    if (shift) {
      key(
        PhysicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.shiftLeft,
        ui.KeyEventType.up,
      );
    }
  }

  void escape() => press(PhysicalKeyboardKey.escape, LogicalKeyboardKey.escape);
  Future<void> input(String key, String value, {bool submit = false}) async {
    final element = await ensureKey(key);
    final field = element.widget as TextField;
    field.focusNode?.requestFocus();
    field.controller!.text = value;
    field.onChanged?.call(value);
    if (submit) field.onSubmitted?.call(value);
    await frame();
  }

  Future<void> drag(Element from, Offset target) async {
    final start = bounds(from).center;
    final id = ++pointer;
    event(
      PointerDownEvent(
        position: start,
        pointer: id,
        device: mouse,
        kind: ui.PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      ),
    );
    var previous = start;
    for (var i = 1; i <= 12; i++) {
      final point = Offset.lerp(start, target, i / 12)!;
      event(
        PointerMoveEvent(
          position: point,
          delta: point - previous,
          pointer: id,
          device: mouse,
          kind: ui.PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        ),
      );
      previous = point;
      await frame();
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    event(
      PointerUpEvent(
        position: target,
        pointer: id,
        device: mouse,
        kind: ui.PointerDeviceKind.mouse,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await frame();
  }

  Future<void> dismissVersions() async {
    escape();
    await waitForVerification(
      () => ofType<PlaybackVersionsDialog>() == null,
      'Versions dismissed',
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await frame();
  }
}

void _expect(bool value, String reason) {
  if (!value) throw StateError(reason);
}

Future<Uint8List> _artwork() async {
  final reference = Platform.environment['BILIMUSIC_UI_COMPARISON_ARTWORK'];
  if (reference != null && File(reference).existsSync()) {
    return File(reference).readAsBytes();
  }
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 400, 200),
    ui.Paint()
      ..shader = ui.Gradient.linear(
        const ui.Offset(0, 0),
        const ui.Offset(400, 200),
        [const ui.Color(0xFFEEA086), const ui.Color(0xFF315C8F)],
      ),
  );
  final picture = recorder.endRecording();
  try {
    return await encodePng(await picture.toImage(400, 200));
  } finally {
    picture.dispose();
  }
}

Future<Uint8List> _coverReferenceArtwork() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 1200, 600),
    ui.Paint()
      ..shader = ui.Gradient.linear(
        const ui.Offset(0, 0),
        const ui.Offset(1200, 600),
        [
          const ui.Color(0xFFBD6C46),
          const ui.Color(0xFF577B60),
          const ui.Color(0xFF262E40),
        ],
        [0, .5, 1],
      ),
  );
  canvas.drawRect(
    const ui.Rect.fromLTWH(700, 120, 100, 340),
    ui.Paint()..color = const ui.Color(0xFFF4EDDB),
  );
  final picture = recorder.endRecording();
  try {
    return await encodePng(await picture.toImage(1200, 600));
  } finally {
    picture.dispose();
  }
}

Future<Map<String, Object>> runLibraryUiEvidence(
  AppState app,
  GlobalKey captureKey,
  String directory,
  Map<String, String> audio,
  List<String> uiErrors,
) async {
  _expect(
    app.vault is IsolatedCredentialVault,
    'Library verification needs an isolated vault',
  );
  _expect(
    app.library.favoriteCount == 0 && app.library.playlists().isEmpty,
    'Library verification needs an empty library',
  );
  await Directory(directory).create(recursive: true);
  final probe = PageProbe(captureKey.currentContext! as Element);
  final checks = <Map<String, Object>>[];
  final screenshots = <String>[];
  final started = DateTime.now().toUtc().toIso8601String();
  Future<void> capture(String name) async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await File(p.join(directory, '$name.png'))
        .writeAsBytes(await captureWindow(captureKey));
    screenshots.add('$name.png');
  }

  Future<void> check(
    String name,
    Future<Map<String, Object>> Function() run,
  ) async {
    stdout.writeln('Library UI check: $name');
    final clock = Stopwatch()..start();
    final transitions = <Map<String, Object>>[];
    final nativeLogs = <String>[];
    final engine = app.playback.engine as NativeAudioEngine;
    final logSubscription = engine.player.stream.log.listen((entry) {
      if (nativeLogs.length < 80) {
        nativeLogs.add('${entry.level} ${entry.prefix}: ${entry.text}');
      }
    });
    void record() {
      if (transitions.length < 80) {
        transitions.add({
          'ms': clock.elapsedMilliseconds,
          'preparing': app.playback.preparing,
          'wantsPlaying': app.playback.wantsPlaying,
          'playing': app.playback.playing,
          'positionMs': app.playback.position.inMilliseconds,
          'error': app.playback.error ?? '',
          'cid': app.playback.committed?.entry?.ref.cid ?? '',
        });
      }
    }

    app.playback.addListener(record);
    try {
      checks.add({
        'name': name,
        'status': 'passed',
        ...await run().timeout(const Duration(seconds: 65)),
      });
    } catch (failure) {
      record();
      final native = engine.player.platform as NativePlayer;
      final nativeState = <String, Object?>{
        'positionMs': engine.player.state.position.inMilliseconds,
        'durationMs': engine.player.state.duration.inMilliseconds,
        'playing': engine.player.state.playing,
        'buffering': engine.player.state.buffering,
        'completed': engine.player.state.completed,
      };
      for (final property in [
        'path',
        'pause',
        'time-pos',
        'duration',
        'idle-active',
        'core-idle',
        'ao',
        'audio-device',
        'playlist',
      ]) {
        try {
          nativeState[property] = await native.getProperty(property);
        } catch (error) {
          nativeState[property] = '$error';
        }
      }
      checks.add({
        'name': name,
        'status': 'failed',
        'reason': '$failure',
        'playbackTransitions': transitions,
        'nativeState': nativeState,
        'nativeLogs': nativeLogs,
      });
      await capture('failed-${checks.length.toString().padLeft(2, '0')}');
      // A failed independent check must not leave an older modal underneath
      // later checks. The check itself remains failed in the evidence.
      for (var attempt = 0; attempt < 4; attempt++) {
        final dialog =
            probe.ofType<CoverEditor>() ??
            probe.ofType<PlaybackVersionsDialog>();
        if (dialog == null) break;
        Navigator.of(dialog).pop();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await probe.frame();
      }
    } finally {
      app.playback.removeListener(record);
      await logSubscription.cancel();
    }
  }

  final waveA = await createVerificationWave(
    app.dataDirectory,
    'library-studio',
    180,
    440,
  );
  final waveB = await createVerificationWave(
    app.dataDirectory,
    'library-live',
    180,
    660,
  );
  final seaWave = await createVerificationWave(
    app.dataDirectory,
    'library-sea',
    24,
    440,
  );
  final bad = File(p.join(app.dataDirectory, 'unreadable-audio.bin'));
  await bad.writeAsString('isolated-invalid-audio');
  final artwork = await _artwork();
  const sea = MediaEntry(
    ref: SourceRef('BV1tX4y1W7Xm', cid: '900'),
    title: '海边慢听 · 风从远方来',
    uploader: 'SlowTune',
    duration: Duration(seconds: 24),
  );
  app.saveLyrics(sea.ref.key, '[00:00]让晚风慢慢经过身旁', provider: '隔离页面样本');
  await app.playback.setVolume(0);
  await app.playback.playItems([
    PlaybackItem(
      title: sea.title,
      entry: sea,
      artwork: 'data:image/png;base64,${base64Encode(artwork)}',
      localPath: seaWave,
    ),
  ]);
  await app.playback.pause();
  app.setPreference('themeMode', 'dark');
  app.navigate(AppPage.favorites);
  await app.playback.setVolume(.3);
  await probe.frame();
  await capture('00-dark-favorites-empty');
  await app.playback.setVolume(0);

  const windEntry = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '1101'),
    title: '风从远方来',
    artists: ['SlowTune 演示'],
    uploader: 'SlowTune',
    duration: Duration(seconds: 180),
  );
  const nextEntry = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '1102'),
    title: '下一首 · 无封面测试',
    duration: Duration(seconds: 180),
  );
  final wind = app.library.saveSource(windEntry, favorite: true);
  final next = app.library.saveSource(nextEntry, favorite: true);
  final studio = app.library.versions(wind.id).single.id;
  audio[studio] = waveA;
  audio[app.library.versions(next.id).single.id] = waveB;
  for (final entry in [windEntry, nextEntry]) {
    app.saveLyrics(
      entry.ref.key,
      '[00:00]固定页面样本\n[00:10]播放继续推进',
      provider: '隔离页面样本',
    );
  }
  final playlistId = app.library.createPlaylist('晚风与散步');
  app.library.addMember(playlistId, wind.id);
  app.library.addMember(playlistId, next.id);
  final original = app.library.members(playlistId);
  app.changed();

  await check('favorites-playlist-and-management-layout', () async {
    await probe.frame();
    await capture('01-dark-favorites');
    app.navigate(AppPage.playlist, playlist: playlistId);
    await probe.frame();
    probe.tap(probe.keyed('library-play-all')!);
    await waitForVerification(
      () => !app.playback.preparing && app.playback.queue.items.length == 2,
      'Play initial list',
    );
    await app.playback.pause();
    await app.playback.seek(Duration.zero);
    await app.playback.playItems([
      PlaybackItem(title: wind.title, entry: windEntry, localPath: waveA),
      PlaybackItem(title: next.title, entry: nextEntry, localPath: waveB),
    ]);
    await app.playback.pause();
    await capture('02-dark-playlist-reference');
    final cover = probe.bounds(probe.keyed('library-cover')!);
    _expect(
      cover.width == 128 && cover.height == 128,
      'Playlist cover is not 128px',
    );
    final management = probe.keyed('library-manage')!;
    final managementFocus =
        (probe
                    .find(
                      (element) => element.widget is OutlinedButton,
                      management,
                    )!
                    .widget
                as OutlinedButton)
            .focusNode!;
    probe.tap(management);
    await probe.frame();
    _expect(
      probe.text('更换封面…') != null && probe.text('加入队尾') != null,
      'Management actions missing',
    );
    probe.press(PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown);
    await probe.frame();
    _expect(
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<PopupMenuItem<String>>() !=
          null,
      'Arrow keys did not enter the management menu',
    );
    await capture('03-dark-playlist-management');
    probe.escape();
    await waitForVerification(
      () => probe.ofType<PopupMenuItem<String>>() == null,
      'Management menu Esc',
    );
    await probe.frame();
    _expect(
      managementFocus.hasPrimaryFocus,
      'Esc skipped the management button',
    );
    probe.press(PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter);
    await probe.tapText('更换封面…');
    await waitForVerification(
      () => probe.ofType<CoverEditor>() != null,
      'Cover dialog from the management menu',
    );
    probe.escape();
    await waitForVerification(
      () => probe.ofType<CoverEditor>() == null,
      'Cover dialog Esc',
    );
    await probe.frame();
    _expect(
      managementFocus.hasPrimaryFocus,
      'Cover dialog Esc skipped the management button',
    );
    return {
      'favorites': 2,
      'members': 2,
      'coverWidth': cover.width,
      'queue': 2,
      'escapeRestoredManagementFocus': true,
    };
  });

  app.library.saveSource(
    const MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '1103'),
      title: '风从远方来 · 现场',
      artists: ['SlowTune 演示'],
      uploader: 'SlowTune',
      duration: Duration(seconds: 180),
    ),
    targetSongId: wind.id,
  );
  app.library.saveSource(
    const MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '1104'),
      title: '风从远方来 · 失效版本',
      artists: ['SlowTune 演示'],
      duration: Duration(seconds: 180),
    ),
    targetSongId: wind.id,
  );
  final versions = app.library.versions(wind.id);
  final live = versions[1].id;
  final broken = versions[2].id;
  app.library.labelVersion(studio, '录音室', 'studio');
  app.library.labelVersion(live, '现场', 'live');
  app.library.labelVersion(broken, '失效音源', 'other');
  audio[live] = waveB;
  audio[broken] = bad.path;
  for (final version in versions) {
    app.saveLyrics(
      version.ref.key,
      '[00:00]固定页面样本\n[00:10]播放继续推进',
      provider: '隔离页面样本',
    );
  }
  app.library.addMember(playlistId, wind.id);
  final duplicate = app.library.members(playlistId).last.id;
  for (var i = 0; i < 40; i++) {
    app.library.addMember(playlistId, wind.id);
  }
  app.changed();
  var selectedMember = original.first.id;
  List<String> savedQueue = [];
  double savedOffset = 0;
  FocusNode? returnFocus;

  await check('search-sort-and-play-visible-members', () async {
    await probe.input('library-search', '风');
    probe.tap(probe.keyed('library-sort')!);
    await probe.frame();
    await probe.tapText('歌曲名称');
    await probe.tapKey('library-play-all');
    await waitForVerification(
      () => !app.playback.preparing && app.playback.queue.items.length == 42,
      'Play filtered members',
    );
    await app.playback.pause();
    _expect(
      app.playback.queue.items.every((e) => e.value.songId == wind.id),
      'Unfiltered song was enqueued',
    );
    savedQueue = app.playback.queue.items.map((e) => e.id).toList();
    final list =
        probe.ofType<ReorderableListView>()!.widget as ReorderableListView;
    list.scrollController!.jumpTo(320);
    await probe.frame();
    savedOffset = list.scrollController!.offset;
    final listBounds = probe.bounds(probe.ofType<ReorderableListView>()!);
    final rows = probe.all(
      (e) => e.widget is TrackRow,
      probe.ofType<LibraryPage>(),
    );
    final visibleRow = rows.firstWhere(
      (e) => listBounds.contains(probe.bounds(e).center),
    );
    selectedMember = (visibleRow.widget.key as ValueKey<String>).value
        .substring('library-row-'.length);
    await capture('04-dark-filtered-playlist');
    probe.tap(visibleRow, secondary: true);
    await probe.frame();
    await capture('05-dark-song-context-menu');
    await probe.tapText('播放版本');
    await waitForVerification(
      () => probe.ofType<PlaybackVersionsDialog>() != null,
      'Versions from right click',
    );
    returnFocus = FocusManager.instance.primaryFocus;
    await capture('06-dark-playback-versions');
    return {
      'filteredMembers': 42,
      'sort': 'title',
      'scrollOffset': savedOffset,
      'memberId': selectedMember,
    };
  });

  await check('member-pin-and-default-are-independent', () async {
    await probe.tapKey('versions-member-pin');
    await probe.tapText('录音室');
    await waitForVerification(
      () => app.library.member(selectedMember)?.pinnedVersionId == studio,
      'Pin selected member',
    );
    await probe.tapKey('version-default-$live');
    await waitForVerification(
      () => app.library.song(wind.id)?.defaultVersionId == live,
      'Default version',
    );
    _expect(
      app.playback.committed?.entry?.ref.cid == '1101',
      'Default setting changed current audio',
    );
    _expect(
      app.library.member(selectedMember)?.pinnedVersionId == studio,
      'Default overwrote member pin',
    );
    _expect(
      app.playback.queue.items.map((e) => e.id).join(',') ==
          savedQueue.join(','),
      'Settings changed queue',
    );
    return {'default': live, 'memberPinned': studio, 'playingCid': '1101'};
  });

  await check('rapid-native-audition-keeps-current-slot', () async {
    final id = app.playback.queue.currentId;
    final previous = app.playback.audition(
      app.songItem(app.library.song(wind.id)!, explicitVersionId: live),
    );
    final latest = app.playback.audition(
      app.songItem(app.library.song(wind.id)!, explicitVersionId: studio),
    );
    final outcomes = await Future.wait([previous, latest]);
    _expect(!outcomes.first && outcomes.last, 'Late audition was committed');
    _expect(
      app.playback.queue.currentId == id &&
          app.playback.committed?.entry?.ref.cid == '1101',
      'Audition replaced current slot',
    );
    _expect(
      app.playback.queue.items.map((e) => e.id).join(',') ==
          savedQueue.join(','),
      'Audition changed queue',
    );
    _expect(
      app.library.song(wind.id)?.defaultVersionId == live &&
          app.library.member(selectedMember)?.pinnedVersionId == studio,
      'Audition persisted a playback setting',
    );
    await app.playback.pause();
    return {
      'outcomes': outcomes,
      'currentQueueId': id!,
      'queueEntries': 42,
      'decoder': 'libmpv PCM',
    };
  });

  await check('native-audition-failure-restores-latest-pause', () async {
    await app.playback.seek(const Duration(seconds: 8));
    await app.playback.resume();
    final source = app.playback.committed;
    await probe.ensureKey('version-audition-$broken');
    final native =
        (app.playback.engine as NativeAudioEngine).player.platform
            as NativePlayer;
    final originalNativePosition = double.parse(
      await native.getProperty('time-pos'),
    );
    probe.tap(probe.keyed('version-audition-$broken')!);
    probe.tap(probe.keyed('versions-play-toggle')!);
    await waitForVerification(
      () => !app.playback.preparing && app.playback.error != null,
      'Failed audition rollback',
    );
    await waitForVerification(() => !app.playback.playing, 'Latest pause');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final nativePosition = double.parse(
      await ((app.playback.engine as NativeAudioEngine).player.platform
              as NativePlayer)
          .getProperty('time-pos'),
    );
    _expect(
      (nativePosition - originalNativePosition).abs() < .22,
      'Native rollback did not restore the exact position',
    );
    _expect(
      identical(app.playback.committed, source),
      'Original source lease not restored',
    );
    _expect(
      !app.playback.wantsPlaying &&
          (app.playback.position.inMilliseconds - 8000).abs() < 700,
      'Original position or pause not restored',
    );
    await capture('07-dark-audition-failure-restored');
    return {
      'restoredCid': app.playback.committed!.entry!.ref.cid!,
      'positionMs': app.playback.position.inMilliseconds,
      'originalNativePositionMs': (originalNativePosition * 1000).round(),
      'restoredNativePositionMs': (nativePosition * 1000).round(),
      'wantsPlaying': false,
      'queueEntries': app.playback.queue.items.length,
    };
  });

  await check('native-audition-failure-restores-latest-resume', () async {
    await app.playback.seek(const Duration(seconds: 11));
    final failed = app.playback.audition(
      app.songItem(app.library.song(wind.id)!, explicitVersionId: broken),
    );
    await app.playback.pause();
    await app.playback.resume();
    _expect(!await failed, 'Broken source played');
    await waitForVerification(
      () =>
          app.playback.playing &&
          app.playback.position > const Duration(milliseconds: 11400),
      'Restored source resumes',
    );
    _expect(
      app.playback.committed?.entry?.ref.cid == '1101',
      'Failed audition kept alternate source',
    );
    await app.playback.pause();
    return {
      'restoredCid': '1101',
      'positionMs': app.playback.position.inMilliseconds,
      'latestIntent': 'play',
    };
  });

  await check('version-search-escape-and-library-context', () async {
    await probe.tapKey('versions-search-other');
    await probe.input('versions-search-input', '许嵩', submit: true);
    await waitForVerification(
      () =>
          probe
              .all(
                (e) =>
                    e.widget.key is ValueKey<String> &&
                    (e.widget.key as ValueKey<String>).value.startsWith(
                      'version-card-bilibili:',
                    ),
              )
              .isNotEmpty ||
          probe.keyed('versions-feedback') != null,
      'Version search',
      timeout: const Duration(seconds: 35),
    );
    final cards = probe.all(
      (e) =>
          e.widget.key is ValueKey<String> &&
          ((e.widget.key as ValueKey<String>).value).startsWith(
            'version-card-bilibili:',
          ),
    );
    _expect(cards.isNotEmpty, 'Version search returned no cards');
    await capture('08-dark-other-version-search');
    probe.escape();
    await probe.frame();
    _expect(
      probe.keyed('versions-search-input') == null &&
          probe.ofType<PlaybackVersionsDialog>() != null,
      'Esc did not return to saved versions',
    );
    await probe.dismissVersions();
    final view = app.libraryView(playlistId);
    _expect(
      view.query == '风' &&
          view.sort == LibrarySort.title &&
          (view.scrollOffset - savedOffset).abs() < 1,
      'Returning reset library query, sort or scroll',
    );
    _expect(
      view.focusedRow == selectedMember,
      'Returning did not restore row focus',
    );
    final field = probe.keyed('library-search')!.widget as TextField;
    _expect(
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<TrackRow>()
              ?.key ==
          ValueKey('library-row-$selectedMember'),
      'Primary keyboard focus did not return to the row',
    );
    _expect(
      field.controller!.text == '风',
      'Returning lost visible search text',
    );
    await capture('09-dark-return-to-playlist');
    return {
      'keyword': '风',
      'sort': 'title',
      'scrollOffset': view.scrollOffset,
      'focusedMember': view.focusedRow!,
      'versionResultCards': cards.length,
      'dialogFocusWasPresent': returnFocus != null,
    };
  });

  await check('keyboard-song-menu-and-escape-focus', () async {
    final source = app.playback.committed;
    final view = app.libraryView(playlistId);
    final offset = view.scrollOffset;
    probe.press(PhysicalKeyboardKey.f10, LogicalKeyboardKey.f10, shift: true);
    await waitForVerification(
      () => probe.text('立即播放') != null,
      'Shift F10 menu',
    );
    probe.press(PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown);
    await probe.frame();
    _expect(
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<PopupMenuItem<String>>() !=
          null,
      'Arrow keys did not focus a menu action',
    );
    await capture('keyboard-song-menu');
    probe.escape();
    await waitForVerification(
      () => probe.ofType<PopupMenuItem<String>>() == null,
      'Keyboard menu Esc',
    );
    await probe.frame();
    _expect(
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<TrackRow>()
              ?.key ==
          ValueKey('library-row-$selectedMember'),
      'Esc did not restore the target row',
    );
    probe.press(
      PhysicalKeyboardKey.contextMenu,
      LogicalKeyboardKey.contextMenu,
    );
    await waitForVerification(
      () => probe.text('立即播放') != null,
      'Context menu key',
    );
    probe.escape();
    await waitForVerification(
      () => probe.ofType<PopupMenuItem<String>>() == null,
      'Context menu key Esc',
    );
    _expect(
      identical(app.playback.committed, source) &&
          view.query == '风' &&
          view.sort == LibrarySort.title &&
          (view.scrollOffset - offset).abs() < 1,
      'Keyboard menu changed playback or library context',
    );
    return {
      'shiftF10': true,
      'menuKey': true,
      'arrowFocus': true,
      'escapeReturnsToMember': selectedMember,
    };
  });

  await check('default-and-pinned-member-resolve-on-next-play', () async {
    await probe.tapKey('library-play-all');
    await waitForVerification(
      () =>
          !app.playback.preparing &&
          app.playback.committed?.entry?.ref.cid == '1103',
      'New default resolves',
    );
    final pinned = app.playback.queue.items.firstWhere(
      (e) => e.value.playlistMemberId == selectedMember,
    );
    await app.playback.select(pinned.id, play: false);
    _expect(
      app.playback.committed?.entry?.ref.cid == '1101',
      'Member pin did not override default',
    );
    return {
      'followingDefaultCid': '1103',
      'pinnedCid': '1101',
      'member': selectedMember,
    };
  });

  await check('duplicate-member-mouse-drag-and-removal', () async {
    await probe.input('library-search', '');
    probe.tap(probe.keyed('library-sort')!);
    await probe.frame();
    await probe.tapText('自定义顺序');
    final row = await probe.ensureKey('library-row-${original.first.id}');
    final target = probe.bounds(row).center;
    await probe.drag(await probe.ensureKey('library-drag-$duplicate'), target);
    _expect(
      app.library.members(playlistId).first.id == duplicate,
      'Duplicate member was not dragged independently',
    );
    final pinnedBefore = app.library.member(selectedMember)?.pinnedVersionId;
    probe.tap(await probe.ensureKey('library-row-$duplicate'), secondary: true);
    await probe.frame();
    await capture('duplicate-member-context-menu');
    await probe.tapText('从歌单移除');
    await waitForVerification(
      () => app.library.member(duplicate) == null,
      'Member removal',
    );
    _expect(
      app.library.member(duplicate) == null &&
          app.library.member(original.first.id) != null,
      'Removal affected the other occurrence',
    );
    _expect(
      app.library.member(selectedMember)?.pinnedVersionId == pinnedBefore,
      'Drag/removal changed another member pin',
    );
    return {
      'removedMember': duplicate,
      'retainedOriginal': original.first.id,
      'members': app.library.members(playlistId).length,
    };
  });

  final coverSong = app.library.saveSource(
    MediaEntry(
      ref: const SourceRef('BV1GJ411x7h7', cid: '1105'),
      title: '封面样本',
      artwork: 'data:image/png;base64,${base64Encode(artwork)}',
    ),
  );
  app.library.addMember(playlistId, coverSong.id);
  app.changed();
  await probe.frame();
  await check('mature-cover-component-actual-page-input-and-save', () async {
    await probe.tapKey('library-cover');
    await waitForVerification(
      () => probe.ofType<CoverEditor>() != null,
      'Cover editor',
    );
    await probe.tapKey('cover-mode-songs');
    await probe.tapKey('cover-song-${coverSong.id}');
    ImageEditorController? controller() {
      final image = probe.ofType<ExtendedImage>();
      if (image == null) return null;
      return (image.widget as ExtendedImage)
          .initEditorConfigHandler!(
            (image as StatefulElement).state as ExtendedImageState,
          )
          ?.controller;
    }

    await waitForVerification(
      () => controller()?.getCropRect() != null,
      'Crop image decoded',
    );
    await capture('10-dark-cover-from-song');
    final initial = controller()!.getCropRect()!;
    final slider = probe.keyed('cover-zoom')!.widget as Slider;
    slider.onChanged!(2);
    await probe.frame();
    final smaller = controller()!.getCropRect()!;
    _expect(
      smaller.width < initial.width * .6,
      'Cover slider did not scale the image',
    );
    slider.focusNode!.requestFocus();
    await probe.frame();
    probe.press(PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight);
    await probe.frame();
    _expect(
      controller()!.editActionDetails!.totalScale > 2,
      'Cover keyboard zoom failed',
    );
    probe.tap(probe.keyed('cover-crop-preview')!);
    await probe.frame();
    final beforeKey = controller()!.getCropRect()!;
    probe.press(PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight);
    await probe.frame();
    _expect(
      controller()!.getCropRect()!.left < beforeKey.left,
      'Cover keyboard pan failed',
    );
    final preview = probe.keyed('cover-crop-preview')!;
    final beforeMouse = controller()!.getCropRect()!;
    await probe.drag(
      preview,
      probe.bounds(preview).center - const Offset(30, 0),
    );
    _expect(
      controller()!.getCropRect()!.left > beforeMouse.left,
      'Cover mouse pan failed',
    );
    await capture('11-dark-cover-crop');
    await probe.tapKey('cover-save');
    await waitForVerification(
      () => probe.ofType<CoverEditor>() == null,
      'Saved cover',
    );
    final cover = app.library
        .playlists()
        .firstWhere((list) => list.id == playlistId)
        .cover!;
    final codec = await ui.instantiateImageCodec(
      base64Decode(cover.split(',').last),
    );
    final bitmap = (await codec.getNextFrame()).image;
    final width = bitmap.width;
    final height = bitmap.height;
    bitmap.dispose();
    codec.dispose();
    _expect(width == 512 && height == 512, 'Cover output is not 512px');
    final reopened = LibraryStore.open(app.library.filePath);
    try {
      _expect(
        reopened
                .playlists()
                .firstWhere((list) => list.id == playlistId)
                .cover ==
            cover,
        'Saved cover did not reopen',
      );
    } finally {
      reopened.close();
    }
    return {
      'component': 'extended_image 10.1.0',
      'width': width,
      'height': height,
      'mousePan': true,
      'keyboardPan': true,
      'keyboardZoom': true,
      'sqliteReopen': true,
    };
  });

  await check('cover-escape-cancels-and-auto-cover-restores', () async {
    final before = app.library
        .playlists()
        .firstWhere((list) => list.id == playlistId)
        .cover;
    await probe.tapKey('library-cover');
    await probe.tapKey('cover-mode-auto');
    await capture('12-dark-cover-auto-preview');
    probe.escape();
    await waitForVerification(
      () => probe.ofType<CoverEditor>() == null,
      'Cover Esc',
    );
    _expect(
      app.library
              .playlists()
              .firstWhere((list) => list.id == playlistId)
              .cover ==
          before,
      'Esc saved a cover',
    );
    await probe.tapKey('library-cover');
    await probe.tapKey('cover-mode-auto');
    await probe.tapKey('cover-save');
    await waitForVerification(
      () => probe.ofType<CoverEditor>() == null,
      'Automatic cover saved',
    );
    _expect(
      app.library
              .playlists()
              .firstWhere((list) => list.id == playlistId)
              .cover ==
          null,
      'Automatic cover was not restored',
    );
    return {'cancelPreservedCover': true, 'automaticCover': true};
  });

  await check('fixed-cover-reference-and-native-file-picker', () async {
    final picture = await _coverReferenceArtwork();
    final sunny = app.library.saveSource(
      MediaEntry(
        ref: const SourceRef('BV1GJ411x7h7', cid: '2201'),
        title: '晴天',
        artists: const ['周杰伦'],
        artwork: 'data:image/png;base64,${base64Encode(picture)}',
      ),
    );
    final target = app.library.createPlaylist('周杰伦精选');
    app.library.addMember(target, sunny.id);
    app.library.addMember(target, sunny.id);
    app.navigate(AppPage.playlist, playlist: target);
    await NativeWindow.configureMain(width: 1440, height: 1000);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await probe.tapKey('library-cover');
    await probe.tapKey('cover-mode-songs');
    await probe.input('cover-song-search', '周杰伦');
    await probe.tapKey('cover-song-${sunny.id}');
    ImageEditorController? editor() {
      final image = probe.ofType<ExtendedImage>();
      if (image == null) return null;
      return (image.widget as ExtendedImage)
          .initEditorConfigHandler!(
            (image as StatefulElement).state as ExtendedImageState,
          )
          ?.controller;
    }

    await waitForVerification(
      () => editor()?.getCropRect() != null,
      'Reference crop',
    );
    await capture('20-dark-cover-reference-1440x1000');
    app.setPreference('themeMode', 'light');
    await NativeWindow.configureMain(width: 761, height: 800);
    await waitForVerification(
      () =>
          ((View.of(probe.root).physicalSize.width /
                      View.of(probe.root).devicePixelRatio) -
                  761)
              .abs() <
          .5,
      'Compact cover reference window',
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await capture('21-light-cover-reference-761x800');
    app.setPreference('themeMode', 'dark');
    await NativeWindow.configureMain(width: 1440, height: 1000);
    await probe.tapKey('cover-mode-upload');
    final upload = File(p.join(app.dataDirectory, 'landscape.png'));
    await upload.writeAsBytes(picture);
    final picker = await enterVerificationFilePicker(upload.path);
    final output = picker.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final errors = picker.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    await NativeWindow.show();
    probe.tap(probe.keyed('cover-upload')!);
    final exitCode = await picker.exitCode.timeout(const Duration(seconds: 25));
    final message = await output;
    _expect(exitCode == 0, 'Native picker failed: ${await errors}');
    await waitForVerification(
      () => editor()?.getCropRect() != null,
      'Uploaded native image',
    );
    (probe.keyed('cover-zoom')!.widget as Slider).onChanged!(1.6);
    await probe.frame();
    final preview = probe.keyed('cover-crop-preview')!;
    await probe.drag(
      preview,
      probe.bounds(preview).center + const Offset(38, 25),
    );
    probe.tap(preview);
    probe.press(PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft);
    await probe.frame();
    await capture('22-dark-upload-reference-1440x1000');
    probe.escape();
    await waitForVerification(
      () => probe.ofType<CoverEditor>() == null,
      'Reference cover Esc',
    );
    _expect(
      app.library.playlists().firstWhere((p) => p.id == target).cover == null,
      'Cancelling reference cover persisted a crop',
    );
    app.navigate(AppPage.playlist, playlist: playlistId);
    await NativeWindow.configureMain(width: 1440, height: 900);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    return {
      'referenceSize': '1440x1000',
      'compactSize': '761x800',
      'source': '1200x600 gradient and rectangle from the readonly cover test',
      'song': '晴天',
      'playlist': '周杰伦精选',
      'nativePicker': message.trim(),
      'cancelPreservedCover': true,
    };
  });

  await check('fixed-reference-version-dialog-1280x720', () async {
    final seaSong = app.library.saveSource(sea);
    final version = app.library.versions(seaSong.id).single.id;
    audio[version] = seaWave;
    app.library.labelVersion(version, '其他', 'other');
    await app.playback.playItems([app.songItem(seaSong)]);
    await app.playback.pause();
    await NativeWindow.configureMain(width: 1280, height: 720);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    unawaited(
      showPlaybackVersions(
        probe.ofType<LibraryPage>()!,
        app,
        songId: seaSong.id,
      ),
    );
    await waitForVerification(
      () => probe.ofType<PlaybackVersionsDialog>() != null,
      'Reference version dialog',
    );
    await capture('13-dark-version-reference-1280x720');
    await probe.dismissVersions();
    await NativeWindow.configureMain(width: 1440, height: 900);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return {
      'theme': 'paper-dark',
      'window': '1280x720',
      'song': sea.title,
      'durationSeconds': 24,
    };
  });

  // Restore the original two rows for the light and narrow reference captures.
  for (final member in app.library.members(playlistId)) {
    if (!original.any((saved) => saved.id == member.id)) {
      app.library.removeMember(member.id);
    }
  }
  app.library.setPlaylistCover(playlistId, null);
  app.changed();
  await app.playback.playItems([
    app.songItem(app.library.song(wind.id)!),
    app.songItem(next),
  ]);
  await app.playback.pause();
  await app.playback.seek(Duration.zero);
  await check('light-and-narrow-library-dialogs', () async {
    app.setPreference('themeMode', 'light');
    app.navigate(AppPage.favorites);
    await probe.frame();
    await capture('14-light-favorites');
    app.navigate(AppPage.playlist, playlist: playlistId);
    await probe.frame();
    await capture('15-light-playlist');
    unawaited(
      showPlaybackVersions(probe.ofType<LibraryPage>()!, app, songId: wind.id),
    );
    await waitForVerification(
      () => probe.ofType<PlaybackVersionsDialog>() != null,
      'Light versions',
    );
    await capture('16-light-versions');
    await probe.dismissVersions();
    for (final width in [1050.0, 1051.0, 840.0]) {
      app.setPreference('themeMode', 'dark');
      await NativeWindow.configureMain(
        width: width,
        height: width == 840 ? 580 : 900,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await capture('17-dark-playlist-${width.toInt()}');
    }
    unawaited(
      showPlaybackVersions(probe.ofType<LibraryPage>()!, app, songId: wind.id),
    );
    await waitForVerification(
      () => probe.ofType<PlaybackVersionsDialog>() != null,
      'Narrow versions',
    );
    await capture('18-dark-narrow-versions');
    await probe.dismissVersions();
    app.setPreference('themeMode', 'light');
    await probe.frame();
    final sorting = probe.keyed('library-sort')!;
    final lightSurface = musicTheme(
      app.palette,
      Brightness.light,
    ).colorScheme.surface;
    await waitForVerification(
      () => Theme.of(sorting).colorScheme.surface == lightSurface,
      'Light theme transition before opening sort options',
    );
    final sortFocus =
        (probe
                    .find(
                      (e) => e.widget is DropdownButton<LibrarySort>,
                      sorting,
                    )!
                    .widget
                as DropdownButton<LibrarySort>)
            .focusNode!;
    probe.tap(sorting);
    await waitForVerification(
      () => probe.ofType<DropdownMenuItem<LibrarySort>>() != null,
      'Narrow library sort options',
    );
    _expect(
      Theme.of(probe.ofType<DropdownMenuItem<LibrarySort>>()!)
              .colorScheme
              .surface ==
          lightSurface,
      'Sort options did not inherit the light palette',
    );
    probe.press(PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown);
    await capture('19-light-narrow-sort-options');
    final viewport = Offset.zero & MediaQuery.sizeOf(sorting);
    for (final option in probe.all(
      (e) => e.widget is DropdownMenuItem<LibrarySort>,
    )) {
      final bounds = probe.bounds(option);
      _expect(
        viewport.contains(bounds.topLeft) &&
            viewport.contains(bounds.bottomRight),
        'Sort option escaped the narrow window',
      );
    }
    probe.escape();
    await waitForVerification(
      () =>
          sortFocus.hasPrimaryFocus &&
          probe.ofType<DropdownMenuItem<LibrarySort>>() == null,
      'Narrow sort Esc and focus',
    );
    unawaited(
      showCoverEditor(
        probe.ofType<LibraryPage>()!,
        app,
        playlist: app.library.playlists().firstWhere(
          (list) => list.id == playlistId,
        ),
        initialImage: artwork,
      ),
    );
    await waitForVerification(
      () => probe.keyed('cover-crop-preview') != null,
      'Narrow crop',
    );
    await capture('19-light-narrow-cover');
    probe.escape();
    await waitForVerification(
      () => probe.ofType<CoverEditor>() == null,
      'Narrow cover Esc',
    );
    await NativeWindow.configureMain(width: 1440, height: 900);
    return {
      'themes': ['dark', 'light'],
      'widths': [1440, 1050, 1051, 840],
      'minimumHeight': 580,
      'sortMenuFitsAndRestoresFocus': true,
    };
  });

  await check('fixed-favorites-reference-1440x1000', () async {
    await app.playback.clear();
    for (final favorite in app.library.favoriteSongs()) {
      app.library.setFavorite(favorite.id, false);
    }
    for (final playlist in app.library.playlists()) {
      app.library.deletePlaylist(playlist.id);
    }
    final songs = [
      for (final (index, title) in ['匹配歌曲甲', '歌曲乙', '歌曲丙'].indexed)
        app.library.saveSource(
          MediaEntry(
            ref: SourceRef('BV1GJ411x7h7', cid: '${3301 + index}'),
            title: title,
          ),
          favorite: true,
        ),
    ];
    final duplicateList = app.library.createPlaylist('重复条目歌单');
    for (final song in [songs[0], songs[0], songs[1], songs[2]]) {
      app.library.addMember(duplicateList, song.id);
    }
    app.setPreference('themeMode', 'light');
    app.navigate(AppPage.favorites);
    await NativeWindow.configureMain(width: 1440, height: 1000);
    await probe.frame();
    await capture('23-light-favorites-reference-1440x1000');
    await NativeWindow.configureMain(width: 1440, height: 900);
    return {
      'window': '1440x1000',
      'theme': 'light',
      'favorites': 3,
      'playlist': '重复条目歌单',
      'members': 4,
      'queue': 0,
    };
  });

  return {
    'phase': 'library-ui',
    'success':
        checks.every((item) => item['status'] == 'passed') && uiErrors.isEmpty,
    'platform': Platform.operatingSystem,
    'startedAt': started,
    'finishedAt': DateTime.now().toUtc().toIso8601String(),
    'checks': checks,
    'screenshots': screenshots,
    'screenshotDirectory': directory,
    'uiErrors': uiErrors,
    'input': 'Release Flutter pointer/key events and text-controller callbacks',
    'audio': 'isolated PCM through NativeAudioEngine/libmpv; anonymous Bilibili regression is separate',
  };
}
