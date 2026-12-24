import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/chart_discovery.dart';
import '../platform/desktop.dart';
import '../platform/native_window.dart';
import '../playback/models.dart';
import '../ui/app_shell.dart';
import '../ui/lyrics/immersive_lyrics.dart';
import '../ui/lyrics_pane.dart';
import '../ui/player/bottom_player.dart';
import '../ui/player/playback_seekbar.dart';
import '../ui/song_dialog.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'smoke.dart';
import 'window_capture.dart';

Element? _find(Element element, bool Function(Element) matches) {
  if (matches(element)) return element;
  Element? result;
  element.visitChildElements((child) => result ??= _find(child, matches));
  return result;
}

Future<void> _frame() async {
  final binding = WidgetsBinding.instance;
  binding.scheduleFrame();
  await binding.endOfFrame.timeout(const Duration(seconds: 5));
}

void _key(
  PhysicalKeyboardKey physical,
  LogicalKeyboardKey logical,
  ui.KeyEventType type,
) {
  WidgetsBinding.instance.platformDispatcher.onKeyData!(
    ui.KeyData(
      timeStamp: Duration(microseconds: DateTime.now().microsecondsSinceEpoch),
      type: type,
      physical: physical.usbHidUsage,
      logical: logical.keyId,
      character: null,
      synthesized: true,
    ),
  );
}

void _press(PhysicalKeyboardKey physical, LogicalKeyboardKey logical) {
  _key(physical, logical, ui.KeyEventType.down);
  _key(physical, logical, ui.KeyEventType.up);
}

void _escape() => _press(PhysicalKeyboardKey.escape, LogicalKeyboardKey.escape);

Future<Map<String, Object>> runUiEvidence(
  AppState app,
  DesktopIntegration? desktop,
  GlobalKey captureKey,
  String directory,
  List<String> uiErrors, {
  required bool localFixture,
}) async {
  await Directory(directory).create(recursive: true);
  final root = captureKey.currentContext! as Element;
  final checks = <Map<String, Object>>[];
  final screenshots = <String>[];
  final startedAt = DateTime.now().toUtc().toIso8601String();

  Future<void> check(
    String name,
    Future<Map<String, Object>> Function() verify,
  ) async {
    try {
      stdout.writeln('UI check: $name');
      checks.add({'name': name, 'status': 'passed', ...await verify()});
    } catch (failure) {
      checks.add({'name': name, 'status': 'failed', 'reason': '$failure'});
    }
  }

  Future<void> checkOnline(
    String name,
    Future<Map<String, Object>> Function() verify,
  ) async {
    if (localFixture) {
      checks.add({'name': name, 'status': 'skipped', 'reason': 'Live source'});
      return;
    }
    await check(name, verify);
  }

  Future<void> saveCapture(String name, List<int> png) async {
    final filename = '$name.png';
    await File(p.join(directory, filename)).writeAsBytes(png);
    screenshots.add(filename);
  }

  Future<void> capture(String name) async {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    await saveCapture(name, await captureWindow(captureKey));
  }

  Element? keyed(String key, [Element? within]) =>
      _find(within ?? root, (element) => element.widget.key == ValueKey(key));
  Element? buttonElement(String tooltip, [Element? within]) => _find(
    within ?? root,
    (element) =>
        element.widget is IconButton &&
        (element.widget as IconButton).tooltip == tooltip,
  );
  IconButton? button(String tooltip, [Element? within]) =>
      buttonElement(tooltip, within)?.widget as IconButton?;
  Element? text(String value, [Element? within]) => _find(
    within ?? root,
    (element) =>
        element.widget is Text && (element.widget as Text).data == value,
  );
  Rect bounds(Element element) {
    final box = element.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  var pointer = 100;
  const mouse = 99;
  void dispatch(PointerEvent event) =>
      GestureBinding.instance.handlePointerEvent(event);
  void tapAt(Offset point) {
    pointer++;
    dispatch(
      PointerDownEvent(
        position: point,
        pointer: pointer,
        device: mouse,
        kind: ui.PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      ),
    );
    dispatch(
      PointerUpEvent(
        position: point,
        pointer: pointer,
        device: mouse,
        kind: ui.PointerDeviceKind.mouse,
      ),
    );
  }

  void tap(Element element) => tapAt(bounds(element).center);

  void hover(Offset point) => dispatch(
    PointerHoverEvent(
      position: point,
      device: mouse,
      kind: ui.PointerDeviceKind.mouse,
    ),
  );
  void clearPointer() => dispatch(
    const PointerRemovedEvent(device: mouse, kind: ui.PointerDeviceKind.mouse),
  );

  app.setPreference('themeMode', 'dark');
  await checkOnline('discover', () async {
    await waitForVerification(
      () =>
          app.chartPicks.isNotEmpty ||
          app.canDrawChartPicks ||
          !app.chartDiscoveryBusy,
      'Discover',
    );
    if (app.chartPicks.isEmpty && app.canDrawChartPicks) {
      await _frame();
      tap(keyed('chart-discovery-draw')!);
      await waitForVerification(
        () => app.chartPicks.isNotEmpty,
        'Draw available charts',
      );
    }
    await capture('01-discover');
    final count = app.chartPicks.length;
    if (count == 0) {
      throw StateError(app.chartDiscoveryIssue ?? 'No chart picks');
    }
    return {
      'entries': count,
      'sources': app.chartPicks
          .map((pick) => pick.song.provider)
          .toSet()
          .toList(),
    };
  });

  await checkOnline('desktop-search-to-exact-part-and-back', () async {
    final shell = _find(root, (element) => element.widget is MusicShell)!;
    final trigger = keyed('global-search')!.widget as OutlinedButton;
    _key(
      PhysicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.controlLeft,
      ui.KeyEventType.down,
    );
    _press(PhysicalKeyboardKey.keyK, LogicalKeyboardKey.keyK);
    _key(
      PhysicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.controlLeft,
      ui.KeyEventType.up,
    );
    Element? commandInput() => _find(root, (element) {
      final widget = element.widget;
      return widget is TextField && widget.decoration?.hintText == '查找操作或页面';
    });
    await waitForVerification(
      () => commandInput() != null,
      'Ctrl+K command palette',
    );
    _escape();
    await waitForVerification(
      () => commandInput() == null,
      'Command palette dismissed',
    );
    tap(keyed('global-search')!);
    await waitForVerification(
      () => keyed('desktop-search-input') != null,
      'Desktop search',
    );
    final input = keyed('desktop-search-input')!.widget as TextField;
    const keyword = '许嵩';
    input.controller!.text = keyword;
    input.onChanged!(keyword);
    input.onSubmitted!(keyword);
    final player = app.playback;
    try {
      await waitForVerification(
        () => !app.videos.busy,
        'B站 search',
        timeout: const Duration(seconds: 25),
      );
      final results = app.videos.data?.items ?? const <MediaEntry>[];
      if (results.isEmpty) throw StateError(app.videos.error ?? 'No videos');
      MediaEntry? video;
      MediaEntry? result;
      for (final candidate in results.take(6)) {
        try {
          final full = await app.source.metadata(candidate.ref);
          if (full.parts.length > 1) {
            video = full;
            result = candidate;
            break;
          }
        } on SourceException {
          continue;
        }
      }
      if (video == null || result == null) {
        throw StateError('No multipart video in the first six results');
      }
      final list = keyed('desktop-search-results')!;
      final scrollable = _find(
        list,
        (e) => e is StatefulElement && e.state is ScrollableState,
      ) as StatefulElement;
      final scroll = (scrollable.state as ScrollableState).position;
      scroll.jumpTo(
        (results.indexOf(result) * 68.0).clamp(0, scroll.maxScrollExtent),
      );
      await _frame();
      final row =
          keyed('search-video-${result.ref.bvid}') ??
          (throw StateError('Search row missing'));
      tap(
        _find(
          row,
          (element) =>
              element.widget is TextButton &&
              (element.widget as TextButton).child is Text &&
              ((element.widget as TextButton).child as Text).data == '分 P',
        )!,
      );
      final part = video.parts[1];
      final partKey = 'play-part-${part.ref.cid}';
      await waitForVerification(
        () => keyed(partKey) != null,
        'Exact P2 control',
      );
      await capture('02b-exact-part');
      player.setQuality(AudioQuality.compatible);
      final retries = <String>[];
      bool audiblePlayback() =>
          player.committed?.entry?.ref == part.ref &&
          player.playing &&
          player.position.inMilliseconds >= 500;
      for (var attempt = 0; attempt < 3; attempt++) {
        tap(keyed(partKey)!);
        await waitForVerification(() => player.preparing, 'P2 click accepted');
        await waitForVerification(
          () =>
              audiblePlayback() ||
              (!player.preparing && player.failedItem?.entry?.ref == part.ref),
          'Native P2 playback',
          timeout: const Duration(seconds: 25),
        );
        if (audiblePlayback()) break;
        retries.add(player.error ?? 'Playback preparation failed');
        await _frame();
      }
      if (!audiblePlayback()) {
        throw StateError(
          'Exact P2 ${part.ref.key} could not play: ${retries.join(' / ')}',
        );
      }
      await waitForVerification(
        () => keyed(partKey) == null,
        'Parts dialog dismissed',
      );
      final lease = player.committed!;
      final partPosition = player.position.inMilliseconds;
      clearPointer();
      input.focusNode!.requestFocus();
      await capture('02-video-search');
      scroll.jumpTo(scroll.maxScrollExtent.clamp(0.0, 210.0));
      final searchPosition = scroll.pixels;
      final search = _find(root, (element) => element.widget is Dialog)!;
      tap(buttonElement('沉浸歌词', search)!);
      await capture('02c-immersive-from-search');
      _escape();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (scroll.pixels != searchPosition ||
          keyed('desktop-search-input') == null ||
          !identical(lease, player.committed) ||
          player.position.inMilliseconds <= partPosition) {
        throw StateError(
          'Returning from lyrics did not preserve search and active audio',
        );
      }
      _escape();
      await capture('02d-browse-playing');
      if (app.page != AppPage.discover || !trigger.focusNode!.hasFocus) {
        throw StateError('Search did not restore the discovery entry focus');
      }
      tap(keyed('global-search')!);
      await waitForVerification(
        () => keyed('desktop-search-input') != null,
        'Search reopening',
      );
      await _frame();
      final reopened = keyed('desktop-search-input')!.widget as TextField;
      if (reopened.controller!.text != keyword) {
        throw StateError('Search keyword not restored');
      }
      final reopenedList = _find(
        keyed('desktop-search-results')!,
        (e) => e is StatefulElement && e.state is ScrollableState,
      ) as StatefulElement;
      if (((reopenedList.state as ScrollableState).position.pixels -
                  searchPosition)
              .abs() >
          1) {
        throw StateError('Search result position did not restore on reopening');
      }
      button('关闭搜索')!.onPressed!();
      final beforeFailure = player.position;
      final unavailable = MediaEntry(
        ref: SourceRef(part.ref.bvid, cid: '99999999999999999999'),
        title: '不存在的分 P',
      );
      final failed = await player.playItems([PlaybackItem.source(unavailable)]);
      if (failed ||
          player.error == null ||
          !identical(lease, player.committed)) {
        throw StateError('Invalid part replaced the active media');
      }
      await waitForVerification(
        () => player.playing && player.position > beforeFailure,
        'Audio after failed part',
      );
      final first = player.playItems([PlaybackItem.source(video.parts.first)]);
      final last = player.playItems([PlaybackItem.source(part)]);
      final switched = await Future.wait([first, last]);
      if (switched[0] ||
          !switched[1] ||
          player.committed?.entry?.ref != part.ref) {
        throw StateError('Superseded play request committed');
      }
      return {
        'keyword': keyword,
        'results': results.length,
        'video': part.ref.bvid,
        'cid': part.ref.cid!,
        'partIndex': 2,
        'partTitle': part.title,
        'parts': video.parts.length,
        'codec': lease.track!.codec,
        'formatId': lease.track!.id,
        'positionMs': partPosition,
        'engine': 'media_kit/libmpv',
        'initialPlayFailures': retries,
        'searchScrollRestored': true,
        'searchFocusRestored': true,
        'audioContinuous': true,
        'flutterKeyboardDispatch': ['Ctrl+K', 'Escape'],
        'flutterMouseHitTesting': ['搜索入口', '分 P', 'P2 播放', '沉浸歌词'],
        'invalidPartPreservedPlayingLease': true,
        'latestPlaySelectionWon': true,
      };
    } finally {
      final navigator = Navigator.of(shell);
      while (navigator.canPop()) {
        navigator.pop();
      }
      await prepareUiCheck(app);
    }
  });

  final comparisonArtwork =
      Platform.environment['BILIMUSIC_UI_COMPARISON_ARTWORK'];
  if (comparisonArtwork != null) {
    await check('paper-dark-1440x900-lyrics-comparison-fixture', () async {
      await prepareLyricsComparison(app, comparisonArtwork);
      app.setPreference('lyricsFontSize', 24);
      await app.playback.setVolume(.5);
      final shell = _find(root, (element) => element.widget is MusicShell)!;
      final underlyingRoute = ModalRoute.of(shell);
      final lyrics = showImmersiveLyrics(shell, app);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await capture('02e-lyrics-comparison-fixture');
        if (!(_find(
              root,
              (e) => e.widget is Text && (e.widget as Text).data == '有些答案不必急着讲',
            )?.mounted ??
            false)) {
          throw StateError('Expected synchronized lyric did not render');
        }
        final viewport = _find(
          root,
          (e) =>
              e.widget is LyricsPane && (ModalRoute.of(e)?.isCurrent ?? true),
        )!;
        final viewportBounds = bounds(viewport);
        final expectedY = viewportBounds.center.dy;
        final centered =
            (bounds(text('有些答案不必急着讲', viewport)!).center.dy - expectedY).abs();
        if (centered > 12) {
          throw StateError(
            'Active lyric is ${centered.toStringAsFixed(1)} px off focus anchor',
          );
        }
        final lease = app.playback.committed;
        final target = text('听风', viewport)!;
        Element? targetControl;
        target.visitAncestorElements((element) {
          if (element.widget is InkWell) {
            targetControl = element;
            return false;
          }
          return true;
        });
        final control = targetControl ?? target;
        await Scrollable.ensureVisible(control);
        await _frame();
        final tapBounds = bounds(control);
        stdout.writeln(
          'Timed lyric tap: x=${tapBounds.left}, y=${tapBounds.top}, w=${tapBounds.width}, h=${tapBounds.height}, current=${ModalRoute.of(control)?.isCurrent}, offset=${app.lyricsOffset}, position=${app.playback.position.inMilliseconds}',
        );
        tap(control);
        try {
          await waitForVerification(
            () => (app.playback.position.inMilliseconds - 8000).abs() < 100,
            'Click a timed lyric',
          );
        } catch (_) {
          throw StateError(
            'Timed lyric tap stayed at ${app.playback.position.inMilliseconds}, duration ${app.playback.duration.inMilliseconds}, current route ${ModalRoute.of(control)?.isCurrent}',
          );
        }
        dispatch(
          PointerScrollEvent(
            position: bounds(viewport).center,
            scrollDelta: const Offset(0, 260),
            device: mouse,
            kind: ui.PointerDeviceKind.mouse,
          ),
        );
        await waitForVerification(
          () => text('回到当前句', viewport) != null,
          'Manual lyrics reading',
        );
        await waitForVerification(
          () => text('回到当前句', viewport) == null,
          'Lyrics re-follow after idle',
        );
        hover(bounds(viewport).center);
        await _frame();
        final moreButton = _find(
          root,
          (e) =>
              e.widget is IconButton &&
              (e.widget as IconButton).tooltip == '更多播放选项' &&
              (ModalRoute.of(e)?.isCurrent ?? true),
        )!;
        tap(moreButton);
        await waitForVerification(
          () => text('校准歌词时间') != null,
          'Immersive playback options menu',
        );
        final calibrationItem = text('校准歌词时间')!;
        await waitForVerification(
          () => ModalRoute.of(calibrationItem)?.animation?.isCompleted ?? true,
          'Immersive menu animation',
        );
        await Scrollable.ensureVisible(calibrationItem);
        await _frame();
        tap(calibrationItem);
        await waitForVerification(
          () => text('歌词校准') != null,
          'Lyric calibration popover',
        );
        tap(text('+0.05 秒')!);
        await waitForVerification(
          () => app.previewOffset == 50,
          'Calibration preview',
        );
        await capture('02f-calibration');
        _escape();
        await waitForVerification(
          () => text('歌词校准') == null && app.previewOffset == null,
          'Escape undoes unsaved calibration',
        );
        if (!identical(lease, app.playback.committed)) {
          throw StateError('Lyrics changed the media lease');
        }
        return {
          'media': 'local generated PCM',
          'screenshotPositionMs': 13000,
          'seekedToMs': app.playback.position.inMilliseconds,
          'lyricCenterErrorPx': centered,
          'manualScrollRestoredFollowing': true,
          'calibrationEscapeRestoredOffset': true,
          'window': await NativeWindow.metrics(),
        };
      } finally {
        final navigator = Navigator.of(shell);
        while (navigator.canPop() && underlyingRoute?.isCurrent != true) {
          navigator.pop();
        }
        await lyrics.timeout(const Duration(seconds: 5));
        await prepareUiCheck(app);
      }
    });

    await check('desktop-breakpoint-theme-and-player-input', () async {
      final player = app.playback;
      final shell = _find(root, (element) => element.widget is MusicShell)!;
      final scaffold =
          (_find(shell, (e) => e.widget is Scaffold)! as StatefulElement).state
              as ScaffoldState;
      await prepareLyricsComparison(app, comparisonArtwork);
      final feed = app.chartPicks;
      const titles = [
        '风从远方来',
        '沿着海岸散步',
        '留一盏灯',
        '城市慢下来',
        '午后的一张唱片',
        '把今天收藏',
        '在路上听见你',
        '山间的回声',
        '雨停之后',
        '晚安与晨光',
        '窗外的四季',
        '下一段旋律',
      ];
      final entries = [
        for (final (index, title) in titles.indexed)
          MediaEntry(
            ref: SourceRef(
              'BV${index.toString().padLeft(10, '0')}',
              cid: '${index + 1}',
            ),
            title: title,
            uploader: 'SlowTune',
            artists: const ['SlowTune 演示'],
          ),
      ];
      final list = app.library.createPlaylist('晚风与散步');
      app.library.addSources(entries.take(2).toList(), playlistId: list);
      app.chartPicks = [
        for (final (index, entry) in entries.indexed)
          ChartPick(
            CatalogueSong(
              id: 'fixture-$index',
              provider: 'netease',
              title: entry.title,
              artists: entry.artists,
            ),
            [(title: '网易云热歌榜', rank: index + 1)],
          ),
      ];
      app.navigate(AppPage.discover);
      app.changed();
      await _frame();
      try {
        await player.setVolume(.5);
        final view = View.of(shell);
        final measured = <String, Object>{};
        FocusManager.instance.primaryFocus?.unfocus();
        hover(const Offset(8, 8));
        await capture('11-dark-discover-fixture');
        final bottom = _find(shell, (e) => e.widget is BottomPlayer)!;
        final seek = _find(bottom, (e) => e.widget is MusicSeekbar)!;
        final slider = _find(seek, (e) => e.widget is Slider)!;
        final point = bounds(slider).centerRight - const Offset(56, 0);
        hover(point);
        await waitForVerification(
          () => keyed('seek-preview', seek) != null,
          'Seek hover time',
        );
        await capture('12-dark-dock-hover');
        tapAt(point);
        await waitForVerification(
          () => player.position.inMilliseconds > 18000,
          'Pointer seek',
        );
        hover(bounds(bottom).topLeft + const Offset(8, 8));
        await waitForVerification(
          () => keyed('seek-preview', seek) == null,
          'Seek tooltip leaves with pointer',
        );
        final initialPosition = player.position;
        (slider.widget as Slider).focusNode!.requestFocus();
        await _frame();
        _press(PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight);
        await waitForVerification(
          () => player.position > initialPosition,
          'Keyboard seek',
        );
        final vol = _find(
          bottom,
          (e) =>
              e.widget is Slider && _find(seek, (child) => child == e) == null,
        )!;
        (vol.widget as Slider).focusNode!.requestFocus();
        await _frame();
        _press(PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft);
        await waitForVerification(() => player.volume < .5, 'Keyboard volume');
        clearPointer();
        FocusManager.instance.primaryFocus?.unfocus();
        await player.seek(const Duration(seconds: 13));
        await player.setVolume(.5);
        for (final (width, sidebar) in [(1050, 180), (1051, 190)]) {
          await NativeWindow.configureMain(
            width: width.toDouble(),
            height: 900,
          );
          await waitForVerification(
            // PlaceWindow converts logical sizes to integer physical pixels.
            // At 125% DPI, 1051 logical pixels becomes 1313 physical pixels.
            () =>
                (view.physicalSize.width -
                        (width * view.devicePixelRatio).floorToDouble())
                    .abs() <
                .5,
            'Window size $width',
          );
          await _frame();
          final actual = bounds(keyed('desktop-sidebar')!).width + 1;
          final contentLeft = bounds(keyed('global-search')!).left;
          if (actual != sidebar || (contentLeft - (sidebar + 24)).abs() > 1) {
            throw StateError(
              'Window $width produced sidebar $actual, content $contentLeft',
            );
          }
          final firstRow = _find(
            shell,
            (e) =>
                e.widget is TrackRow &&
                (e.widget as TrackRow).title == titles.first,
          )!;
          final firstBounds = bounds(firstRow);
          final fourthRow = _find(
            shell,
            (e) =>
                e.widget is TrackRow &&
                (e.widget as TrackRow).title == titles[3],
          )!;
          final fourthBounds = bounds(fourthRow);
          if ((firstBounds.left - contentLeft).abs() > 2 ||
              (fourthBounds.left - firstBounds.left).abs() > 1 ||
              fourthBounds.top <= firstBounds.top ||
              firstBounds.width <= 0) {
            throw StateError(
              'Expected aligned chart pick rows at $width: first=$firstBounds fourth=$fourthBounds contentLeft=$contentLeft',
            );
          }
          measured['$width'] = {
            'sidebar': actual,
            'contentLeft': contentLeft,
            'rowWidth': firstBounds.width,
            'logicalWidth': view.physicalSize.width / view.devicePixelRatio,
            'devicePixelRatio': view.devicePixelRatio,
            'firstRow': [
              firstBounds.left,
              firstBounds.top,
              firstBounds.width,
              firstBounds.height,
            ],
            'fourthRow': [
              fourthBounds.left,
              fourthBounds.top,
              fourthBounds.width,
              fourthBounds.height,
            ],
          };
          await capture('13-dark-discover-$width');
          final queueTrigger = buttonElement('打开播放队列', bottom)!;
          tap(queueTrigger);
          if (width > 1050) {
            await waitForVerification(
              () => keyed('desktop-docked-queue') != null,
              'Docked queue at $width',
            );
            await capture('13-queue-$width');
            _escape();
            await waitForVerification(
              () => keyed('desktop-docked-queue') == null,
              'Close docked queue at $width',
            );
          } else {
            await waitForVerification(
              () => scaffold.isEndDrawerOpen,
              'Drawer queue at $width',
            );
            await capture('13-queue-$width');
            tap(buttonElement('关闭队列')!);
            await Future<void>.delayed(desktopMotion);
          }
        }
        await NativeWindow.configureMain(width: 1440, height: 900);
        app.setPreference('themeMode', 'light');
        await capture('14-light-discover');
        final lyrics = showImmersiveLyrics(shell, app);
        try {
          await capture('15-light-lyrics');
        } finally {
          _escape();
          await lyrics;
        }
        await waitForVerification(
          () => _find(root, (e) => e.widget is LyricsPane) == null,
          'Light lyric transition finished',
        );
        tap(keyed('global-search')!);
        await waitForVerification(
          () => keyed('desktop-search-input') != null,
          'Light search',
        );
        await capture('16-light-search');
        _escape();
        await waitForVerification(
          () => keyed('desktop-search-input') == null,
          'Light search dismissed',
        );
        final add = keyed('chart-discovery-playlist')!;
        tap(add);
        await waitForVerification(
          () => text('晚风与散步 · 2 首') != null,
          'Add discovery shelf dialog',
        );
        tap(text('晚风与散步 · 2 首')!);
        await waitForVerification(
          () => app.library.members(list).length == 14,
          'Add the displayed chart picks',
        );
        return {
          'geometry': measured,
          'seekHover': true,
          'sliderKeyboard': true,
          'batchAddTransactional': true,
          'fixtureTitles': titles.length,
        };
      } finally {
        clearPointer();
        await NativeWindow.configureMain(width: 1440, height: 900);
        app.setPreference('themeMode', 'dark');
        app.chartPicks = feed;
        await prepareUiCheck(app);
      }
    });
  }

  await checkOnline('anonymous-user-search-and-follow', () async {
    app.userSearch = true;
    await app.search('哔哩哔哩音乐');
    final users = app.users.data?.items;
    if (users == null || users.isEmpty) {
      await capture('03-user-search');
      throw StateError(app.users.error ?? 'No creators');
    }
    final creator = users.first;
    app.library.setFollow(creator, true);
    await capture('03-user-search');
    app.navigate(AppPage.follows);
    await capture('04-follows');
    if (!app.library.follows().any((item) => item.id == creator.id)) {
      throw StateError('Follow was not stored');
    }
    app.library.setFollow(creator, false);
    app.changed();
    if (app.library.follows().isNotEmpty) {
      throw StateError('Unfollow was not stored');
    }
    return {'searchResults': users.length, 'followAndUnfollow': true};
  });

  await checkOnline('anonymous-bilibili-chart', () async {
    app.navigate(AppPage.charts);
    await waitForVerification(() => !app.charts.busy, 'Bilibili chart');
    await capture('05-charts');
    final count = app.charts.data?.length ?? 0;
    if (count == 0) throw StateError(app.charts.error ?? 'Chart has no songs');
    return {'chartEntries': count};
  });

  for (final provider in ['netease', 'qq', 'apple']) {
    await checkOnline('$provider-chart', () async {
      app.chartProvider = provider;
      await app.loadCharts(clear: true);
      final retried =
          provider == 'apple' && app.charts.data?.isNotEmpty != true;
      if (retried) await app.loadCharts(clear: true);
      final count = app.charts.data?.length ?? 0;
      if (count == 0) {
        throw StateError(app.charts.error ?? 'Chart has no songs');
      }
      return {
        'chartEntries': count,
        'retried': retried,
        'refreshError': app.charts.error ?? '',
      };
    });
  }

  await checkOnline('apple-live-cache-timeout-preserved-and-retry', () async {
    if (app.chartProvider != 'apple' ||
        app.chartDetails?.provider != 'apple' ||
        app.charts.data?.isNotEmpty != true) {
      throw StateError(
        'A real Apple chart is required before timeout recovery',
      );
    }
    final previous = app.charts.data, previousDetails = app.chartDetails;
    final timeout = InterceptorsWrapper(
      onRequest: (request, handler) {
        if (request.uri.host == 'rss.marketingtools.apple.com') {
          handler.reject(
            DioException(
              requestOptions: request,
              type: DioExceptionType.receiveTimeout,
            ),
          );
        } else {
          handler.next(request);
        }
      },
    );
    app.catalogues.http.interceptors.add(timeout);
    try {
      await app.loadCharts();
      if (!identical(app.charts.data, previous) ||
          !identical(app.chartDetails, previousDetails) ||
          app.charts.error?.contains('超时') != true) {
        throw StateError(
          'Apple timeout discarded the last real chart or hid its reason',
        );
      }
      await capture('apple-timeout-kept-real-chart');
    } finally {
      app.catalogues.http.interceptors.remove(timeout);
    }
    final retryFailures = <String>[];
    for (var attempt = 0; attempt < 2; attempt++) {
      await app.loadCharts();
      if (app.charts.error == null) break;
      retryFailures.add(app.charts.error!);
    }
    if (app.charts.data?.isNotEmpty != true) {
      throw StateError('Apple retry lost the usable cache');
    }
    await capture('apple-timeout-real-retry');
    return {
      'savedEntries': previous!.length,
      'failureMode':
          'controlled receive timeout after obtaining a real Apple chart',
      'oldChartAndPeriodKept': true,
      'reasonVisible': true,
      'realRetryRecovered': app.charts.error == null,
      'realRetryFailures': retryFailures,
      'remainingError': app.charts.error ?? '',
    };
  });

  await check('song-with-multiple-versions', () async {
    final song = app.library.versionForRef(verificationEntry.ref)!;
    final version = localFixture
        ? const MediaEntry(
            ref: SourceRef('BV1GJ411x7h7', cid: '2'),
            title: '界面验证音频 · 第二版本',
          )
        : await app.source.metadata(const SourceRef('BV1k3411f7mX'));
    await app.saveEntry(version, targetSongId: song.songId);
    final versions = app.library.versions(song.songId);
    if (versions.length != 2) throw StateError('Expected two exact versions');
    app.navigate(AppPage.songs);
    await _frame();
    final context = _find(root, (element) => element.widget is MusicShell)!;
    final dialog = showSongEditor(context, app, song.songId);
    await _frame();
    await Future<void>.delayed(const Duration(milliseconds: 220));
    try {
      await capture('06-song-versions');
    } finally {
      Navigator.of(context, rootNavigator: true).pop();
      await dialog;
      await Future<void>.delayed(const Duration(milliseconds: 220));
    }
    return {'versions': versions.length};
  });

  await check('player-lyrics-and-desktop-overlay', () async {
    app.navigate(AppPage.player);
    if (app.lyricLines.length != 3) throw StateError('Lyrics not loaded');
    await capture('07-player-lyrics');
    if (desktop == null) throw StateError('Desktop integration unavailable');
    await desktop.toggleFloating();
    try {
      final overlay = await desktop.floatingDiagnostics();
      if (overlay?['visible'] != true) throw StateError('Lyrics HWND hidden');
      await saveCapture(
        '08-floating-lyrics',
        (await desktop.floatingScreenshot())!,
      );
      return {'lines': app.lyricLines.length, 'nativeLyricsWindow': true};
    } finally {
      await desktop.toggleFloating();
    }
  });

  await check('anonymous-account-settings', () async {
    app.navigate(AppPage.settings);
    await capture('09-settings');
    final accountCard = keyed('settings-account-card');
    if (accountCard == null || text('登录 B站账号', accountCard) == null) {
      throw StateError('Anonymous account card did not render');
    }
    await Scrollable.ensureVisible(accountCard, alignment: 0.18);
    await capture('10-account-settings');
    if (app.account != null || await app.vault.readBilibili() != null) {
      throw StateError('Account check requires an anonymous session');
    }
    if (localFixture) {
      return {'anonymous': true, 'qrChallengeStatus': 'skipped'};
    }
    final challenge = await app.source.beginQr();
    final result = await app.source.pollQr(challenge.key);
    if (result.status != 'waiting') throw StateError('Unexpected QR status');
    return {'anonymous': true, 'qrChallengeStatus': result.status};
  });

  await check('render-errors', () async {
    if (uiErrors.isNotEmpty) throw StateError(uiErrors.join('\n'));
    return {'reportedFlutterErrors': 0};
  });
  return {
    'platform': Platform.operatingSystem,
    'inputMode':
        'Flutter pointer and keyboard dispatch inside the Release window',
    'nativeAccessibilityQueries':
        'excluded from automated Windows frame capture',
    'startedAt': startedAt,
    'finishedAt': DateTime.now().toUtc().toIso8601String(),
    'dataDirectory': app.dataDirectory,
    'screenshotDirectory': directory,
    'screenshots': screenshots,
    'checks': checks,
    'localFixture': localFixture,
    'success':
        checks.any((check) => check['status'] == 'passed') &&
        checks.every((check) => check['status'] != 'failed'),
  };
}
