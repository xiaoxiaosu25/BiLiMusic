import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/credentials.dart';
import '../platform/native_window.dart';
import '../playback/models.dart';
import '../ui/app_shell.dart' show MusicShell;
import '../ui/choice_dialog.dart';
import '../ui/comments_dialog.dart';
import '../ui/public_list_dialog.dart';
import '../ui/widgets.dart';
import 'browse_fixture.dart';
import 'browse_comparison.dart';
import 'library_check.dart' show PageProbe;
import 'smoke.dart';
import 'window_capture.dart';

void _expect(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

Future<Map<String, Object>> runBrowseUiEvidence(
  AppState app,
  GlobalKey captureKey,
  String directory,
  Map<String, String> audio,
  BrowseFixtureAdapter fixture,
  List<String> uiErrors,
) async {
  _expect(
    app.vault is IsolatedCredentialVault && app.library.favoriteCount == 0,
    'Browse checks require empty isolated data and credentials',
  );
  await Directory(directory).create(recursive: true);
  final wave = await createVerificationWave(
    app.dataDirectory,
    'browse-native',
    300,
    440,
  );
  for (var i = 0; i < 100; i++) {
    for (final part in [1, 2]) {
      final key = SourceRef(
        BrowseFixtureAdapter.bvid(i),
        cid: '${i * 10 + part}',
      ).key;
      audio[key] = wave;
      app.saveLyrics(key, '[00:00]第三批流程夹具\n[00:30]音乐继续播放', provider: '受控夹具');
    }
  }
  app.setPreference('themeMode', 'dark');
  await app.playback.setVolume(0);
  final probe = PageProbe(captureKey.currentContext! as Element);
  BuildContext dialogContext() => probe.ofType<MusicShell>()!;
  final checks = <Map<String, Object>>[], screenshots = <String>[];
  Future<void> capture(String name) async {
    await probe.frame();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await File(p.join(directory, '$name.png'))
        .writeAsBytes(await captureWindow(captureKey));
    screenshots.add('$name.png');
  }

  Future<void> settle() async {
    await Future<void>.delayed(const Duration(milliseconds: 160));
    await probe.frame();
  }

  Future<void> check(
    String name,
    Future<Map<String, Object>> Function() run,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final facts = await run().timeout(const Duration(seconds: 45));
      checks.add({
        'name': name,
        'status': 'passed',
        'elapsedMs': watch.elapsedMilliseconds,
        ...facts,
      });
    } catch (failure) {
      checks.add({
        'name': name,
        'status': 'failed',
        'reason': failure.toString(),
      });
      await capture('failed-${checks.length}');
      for (var i = 0; i < 4; i++) {
        probe.escape();
        await settle();
      }
    }
  }

  Element tooltip(String value, [Element? within]) =>
      probe.find(
        (element) =>
            element.widget is IconButton &&
            (element.widget as IconButton).tooltip == value,
        within,
      ) ??
      probe.find(
        (element) =>
            element.widget is Tooltip &&
            (element.widget as Tooltip).message == value,
        within,
      ) ??
      (throw StateError('Missing tooltip: $value'));
  Future<void> turnPage(Element within) async {
    await Scrollable.ensureVisible(within, alignment: 1);
    await settle();
    probe.tap(tooltip('下一页', within));
    await settle();
  }

  Future<void> menu(String rowKey, String action) async {
    final row = await probe.ensureKey(rowKey);
    probe.tap(row, secondary: true);
    await settle();
    await probe.tapText(action);
  }

  Future<void> closeDialog() async {
    probe.escape();
    await settle();
  }

  ScrollController searchScroll() =>
      (probe.keyed('desktop-search-results')!.widget as CustomScrollView)
          .controller!;
  bool hasComment(String value) =>
      probe.find(
        (element) =>
            element.widget is SelectableText &&
            (element.widget as SelectableText).data == value,
      ) !=
      null;
  bool focusedWithin(Element? root) {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (root == null || focus is! Element) return false;
    if (identical(root, focus)) return true;
    var found = false;
    focus.visitAncestorElements((ancestor) {
      if (identical(ancestor, root)) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  await check('chart-cache-collect-select-and-deferred-queue', () async {
    app.chartProvider = 'netease';
    await app.loadCharts();
    app.navigate(AppPage.charts);
    await settle();
    for (final provider in ['netease', 'qq', 'apple']) {
      await probe.tapKey('browse-tab-$provider');
      await waitForVerification(
        () => !app.charts.busy && app.chartDetails?.provider == provider,
        provider,
      );
      _expect(app.charts.data!.length == 36, 'Chart records not displayed');
      await capture('01-$provider-dark');
    }
    final old = app.charts.data;
    fixture.chartFailure = 'network';
    await probe.tapKey('refresh-chart');
    _expect(
      identical(old, app.charts.data) && app.charts.error != null,
      'Refresh discarded old chart',
    );
    await capture('02-chart-refresh-failed');
    fixture.chartFailure = null;
    await probe.tapKey('browse-tab-netease');
    await waitForVerification(() => !app.charts.busy, 'netease');
    final first = app.charts.data!.first;
    final before = fixture.requests.length;
    probe.tap(tooltip('收藏歌曲', probe.keyed('chart-song-${first.id}:0')));
    await settle();
    final saved = app.library.songForCatalogue(first.provider, first.id)!;
    _expect(
      app.library.isFavorite(saved.id) &&
          app.library.versions(saved.id).isEmpty &&
          fixture.requests.length == before,
      'Unmatched collect requested a source',
    );
    await menu('chart-song-${first.id}:0', '搜索其他版本…');
    await waitForVerification(
      () => probe.text('许嵩 《有何不可》') != null,
      'source search',
    );
    await capture('03-chart-version-picker');
    await probe.tapKey(
      'catalogue-select-${SourceRef(BrowseFixtureAdapter.bvid(0), cid: '1').key}',
    );
    await probe.tapText('2. 有何不可 现场');
    await settle();
    // The last visible source row may differ with viewport; use its actual exact identity.
    _expect(
      app.library.versions(saved.id).isNotEmpty,
      'Manual exact source was not saved',
    );
    final chosen = app.library.version(
      app.library.song(saved.id)!.defaultVersionId!,
    )!;
    final requestsBeforeQueue = fixture.requests
        .where((r) => r.uri.path.endsWith('/playurl'))
        .length;
    await probe.tapKey('play-chart-all');
    await waitForVerification(
      () => !app.playback.preparing && app.playback.playing,
      'chart native audio',
    );
    _expect(
      app.playback.queue.items.length == 36 &&
          app.playback.committed!.entry!.ref == chosen.ref,
      'Whole chart lost ordering or explicit default',
    );
    _expect(
      fixture.requests.where((r) => r.uri.path.endsWith('/playurl')).length -
              requestsBeforeQueue ==
          1,
      'Future chart entries were eagerly resolved',
    );
    await waitForVerification(
      () => app.playback.position > Duration.zero,
      'PCM progress',
    );
    await capture('04-chart-queue-playing');
    return {
      'providers': 3,
      'collectedWithoutSource': true,
      'queueCount': 36,
      'chosenCid': chosen.ref.cid!,
      'nativeAudio': 'PCM via media_kit',
    };
  });

  await check(
    'users-fans-author-collection-comments-and-return-context',
    () async {
      app.navigate(AppPage.discover);
      app.userSearch = true;
      await probe.tapKey('global-search');
      await probe.input('desktop-search-input', '许嵩', submit: true);
      await waitForVerification(
        () => !app.users.busy && app.users.data != null,
        'users',
      );
      await probe.tapKey('user-sort-relevance');
      await probe.tapText('粉丝最多');
      await waitForVerification(() => !app.users.busy, 'fans order');
      final paging = probe.find(
        (e) => e.widget is PagePagination,
        probe.keyed('desktop-search-results'),
      )!;
      await turnPage(paging);
      _expect(
        app.users.data!.page == 2 && app.fansFirst,
        'User paging/order not applied',
      );
      final controller = searchScroll();
      controller.jumpTo(424);
      await settle();
      final card = await probe.ensureKey('search-user-202');
      final beforeOffset = controller.offset;
      probe.tap(
        probe.find(
          (e) => e.widget is Text && (e.widget as Text).data == '查看投稿',
          card,
        )!,
      );
      await waitForVerification(
        () =>
            app.page == AppPage.creator &&
            app.creatorVideos.data != null &&
            app.creatorCollections.data != null,
        'creator',
      );
      await settle();
      await probe.tapKey('follow-creator');
      _expect(
        app.library.follows().any((author) => author.id == '202'),
        'Local follow not saved',
      );
      await capture('05-author-posts');
      await turnPage(probe.find((e) => e.widget is PagePagination)!);
      _expect(app.creatorVideos.data!.page == 2, 'Author page 2 not loaded');
      final rowKey =
          'browse-source-${app.creatorVideos.data!.items.first.ref.key}:30';
      await menu(rowKey, '查看评论');
      await waitForVerification(
        () =>
            probe.ofType<CommentsDialog>() != null &&
            hasComment('热门评论 100\n<script>原样显示</script> 音乐让日常有了不同的色彩。'),
        'comments',
      );
      await probe.tapKey('browse-tab-newest');
      await waitForVerification(
        () => hasComment('最新评论 100\n<script>原样显示</script> 音乐让日常有了不同的色彩。'),
        'latest',
      );
      await turnPage(probe.keyed('comments-pagination')!);
      await probe.tapKey('comment-replies-200');
      await waitForVerification(
        () => hasComment('回复 100\n<script>原样显示</script> 音乐让日常有了不同的色彩。'),
        'replies',
      );
      final inline = probe
          .all(
            (e) => e.widget is PagePagination,
            probe.ofType<CommentsDialog>(),
          )
          .where((e) => e.widget.key != const ValueKey('comments-pagination'))
          .first;
      await turnPage(inline);
      await capture('06-latest-comments-replies-page2');
      final commentsScroll =
          (probe.keyed('comments-list')!.widget as ListView).controller!;
      final beforeCommentsOffset = commentsScroll.offset;
      fixture.commentsFailure = 'network';
      await probe.tapKey('comments-refresh');
      _expect(
        hasComment('最新评论 200\n<script>原样显示</script> 音乐让日常有了不同的色彩。') &&
            hasComment('回复 200\n<script>原样显示</script> 音乐让日常有了不同的色彩。') &&
            (commentsScroll.offset - beforeCommentsOffset).abs() < 1,
        'Comment refresh discarded usable data',
      );
      await capture('06-comments-refresh-failed-preserved');
      fixture.commentsFailure = null;
      await probe.tapText('重试');
      await waitForVerification(
        () => hasComment('最新评论 100\n<script>原样显示</script> 音乐让日常有了不同的色彩。'),
        'comments refresh retry',
      );
      _expect(
        commentsScroll.offset == 0,
        'Successful refresh did not return to first page',
      );
      await closeDialog();
      _expect(
        focusedWithin(probe.keyed(rowKey)),
        'Comments did not restore the source row focus',
      );
      _expect(
        app.creatorVideos.data!.page == 2,
        'Comment return changed author page',
      );
      await probe.tapKey('browse-tab-collections');
      await probe.tapKey('creator-collection-1');
      await waitForVerification(
        () => app.collectionVideos.data != null && !app.collectionVideos.busy,
        'collection',
      );
      await turnPage(probe.find((e) => e.widget is PagePagination)!);
      _expect(
        app.collectionVideos.data!.page == 2,
        'Collection page 2 not loaded',
      );
      await capture('07-collection-page2');
      await probe.tapKey('browse-back');
      await settle();
      _expect(
        app.creatorVideos.data!.page == 2 &&
            app.browseView('creator:202').tab == 'collections',
        'Collection return changed author context',
      );
      _expect(
        focusedWithin(probe.keyed('creator-collection-1')),
        'Collection did not restore the originating card focus',
      );
      await probe.tapKey('browse-back');
      await waitForVerification(
        () => probe.keyed('desktop-search-results') != null,
        'search restored',
      );
      _expect(
        app.query == '许嵩' && app.users.data!.page == 2 && app.fansFirst,
        'Search context not restored',
      );
      _expect(
        (searchScroll().offset - beforeOffset).abs() < 1,
        'Search scroll was lost',
      );
      _expect(
        focusedWithin(probe.keyed('search-user-202')),
        'Search did not restore the originating result focus',
      );
      await capture('08-users-restored');
      await closeDialog();
      app.navigate(AppPage.follows);
      await settle();
      await probe.tapKey('browse-tab-updates');
      await waitForVerification(
        () => !app.followUpdates.busy && app.followUpdates.data != null,
        'updates',
      );
      await capture('09-follow-updates');
      return {
        'userPage': 2,
        'fansOrder': true,
        'authorPage': 2,
        'collectionPage': 2,
        'commentOrder': 'newest',
        'repliesPage': 2,
        'refreshFailurePreservedRepliesAndScroll': true,
        'refreshRetryReturnedToFirstPage': true,
        'restoredScroll': beforeOffset,
        'localFollow': true,
        'commentsFocusRestored': true,
        'collectionFocusRestored': true,
        'searchFocusRestored': true,
      };
    },
  );

  await check('cached-chart-draw-and-search-operation-scope', () async {
    app.navigate(AppPage.discover);
    await app.refreshDiscoveryCharts();
    if (app.chartPicks.isEmpty) app.drawChartPicks();
    await settle();
    final before = fixture.requests.length;
    final totalBefore = app.library.chartDrawHistory().values.fold<int>(
      0,
      (sum, entry) => sum + entry.count,
    );
    await probe.tapKey('chart-discovery-draw');
    await settle();
    _expect(
      fixture.requests.length == before &&
          app.chartPicks.length == 12 &&
          app.chartPicks.map((pick) => pick.titleKey).toSet().length == 12 &&
          app.library.chartDrawHistory().values.fold<int>(
                0,
                (sum, entry) => sum + entry.count,
              ) ==
              totalBefore + 12,
      'Chart draw did not use local snapshots and persist its history',
    );
    await capture('11-next-chart-draw');
    app.userSearch = false;
    await probe.tapKey('global-search');
    await probe.input('desktop-search-input', '筛选', submit: true);
    await waitForVerification(
      () => !app.videos.busy && app.videos.data != null,
      'filtered search',
    );
    _expect(
      app.filteredSearch.length == 27 && app.visibleSearch.length == 27,
      'Filter facts not applied',
    );
    final searches = fixture.requests.length;
    await probe.tapKey('search-show-all');
    _expect(
      app.visibleSearch.length == 30 && fixture.requests.length == searches,
      'Show all made a new request',
    );
    await probe.tapText('播放全部');
    await waitForVerification(() => !app.playback.preparing, 'filtered queue');
    _expect(
      app.playback.queue.items.length == 27,
      'Show all widened play-all scope',
    );
    final target = app.library.createPlaylist('第三批筛选范围');
    for (var index = 1; index <= 20; index++) {
      app.library.createPlaylist('桌面滚动验证歌单 $index');
    }
    app.changed();
    await settle();
    final entryFocus = probe
        .text('加入歌单')!
        .findAncestorWidgetOfExactType<OutlinedButton>()!
        .focusNode!;
    await probe.tapText('加入歌单');
    final chooser = probe.ofType<DesktopChoiceDialog>()!;
    final list =
        probe.find((e) => e.widget is SingleChildScrollView, chooser)!.widget
            as SingleChildScrollView;
    final scroll = list.controller!.position;
    _expect(scroll.maxScrollExtent > 0, 'Long playlist chooser did not scroll');
    final create = probe.keyed('playlist-picker-create')!;
    final createBounds = probe.bounds(create);
    scroll.jumpTo(scroll.maxScrollExtent);
    await probe.frame();
    _expect(
      probe.bounds(create) == createBounds,
      'New playlist action scrolled off',
    );
    await capture('11-long-playlist-chooser');
    await probe.tapKey('playlist-picker-create');
    await probe.input('playlist-picker-name', '取消时不创建');
    probe.escape();
    await settle();
    final createFocus =
        (probe.find((e) => e.widget is TextButton, create)!.widget
                as TextButton)
            .focusNode!;
    await waitForVerification(
      () => createFocus.hasPrimaryFocus,
      'Esc returning to the create button',
    );
    probe.escape();
    await waitForVerification(
      () =>
          entryFocus.hasPrimaryFocus &&
          probe.ofType<DesktopChoiceDialog>() == null,
      'Esc returning to the playlist chooser entry',
    );
    _expect(
      app.library.playlists().every((list) => list.name != '取消时不创建'),
      'Cancel created a playlist',
    );
    await probe.tapText('加入歌单');
    await probe.tapText('第三批筛选范围 · 0 首');
    await waitForVerification(
      () => app.library.members(target).length == 27,
      'filtered playlist write',
    );
    await menu('search-video-${BrowseFixtureAdapter.bvid(0)}', '优先匹配此结果');
    await probe.input('preferred-title', '优先匹配测试');
    await probe.tapKey('preferred-save');
    await closeDialog();
    _expect(
      await app.playback.playItems([
        PlaybackItem.chart(
          const CatalogueSong(
            id: 'preferred',
            provider: 'netease',
            title: '优先匹配测试',
          ),
        ),
      ]),
      'Preferred result failed',
    );
    _expect(
      app.playback.committed!.entry!.ref.bvid == BrowseFixtureAdapter.bvid(0),
      'Preferred result ignored',
    );
    return {
      'drawEntries': app.chartPicks.length,
      'visible': 30,
      'playScope': 27,
      'playlistScope': 27,
      'longChooserAndEscapeFocus': true,
      'preferredCid': app.playback.committed!.entry!.ref.cid!,
    };
  });

  await check(
    'public-list-preview-duplicates-partial-write-and-rollback',
    () async {
      app.navigate(AppPage.discover);
      final open = showPublicListDialog(
        dialogContext(),
        app,
        input: 'https://space.bilibili.com/9/favlist?fid=12',
      );
      await settle();
      await probe.tapKey('public-list-read');
      await waitForVerification(
        () =>
            app.publicPreview != null &&
            app.publicPreview!.source.rows.length == 22,
        'public preview',
      );
      final preview = app.publicPreview!;
      _expect(
        preview.duplicateRows.length == 1 &&
            preview.source.rows.where((row) => row.error != null).length == 1,
        'Preview hid duplicate/failure facts',
      );
      await capture('12-public-list-preview');
      fixture.unavailable.add(BrowseFixtureAdapter.bvid(10));
      await probe.tapKey('public-list-partial');
      await probe.tapKey('public-list-confirm');
      await waitForVerification(() => probe.text('完成') != null, 'public write');
      await capture('13-public-list-confirmed');
      await closeDialog();
      await open;
      fixture.unavailable.clear();
      final next = await app.previewPublicList(
        const PublicListRef('favorite', '12', '9'),
      );
      final before = app.library.snapshot(), revision = app.library.revision;
      app.library.db.execute(
        """CREATE TRIGGER browse_write_failure BEFORE INSERT ON playlist_members
      WHEN NEW.position = 1 BEGIN SELECT RAISE(ABORT, 'fixture rollback'); END""",
      );
      var rolledBack = false;
      try {
        await app.commitPublicList(
          next,
          {3, 4, 5},
          newPlaylistName: '不得留下半个歌单',
          allowPartial: true,
        );
      } catch (_) {
        rolledBack = true;
      }
      app.library.db.execute('DROP TRIGGER browse_write_failure');
      _expect(
        rolledBack &&
            app.library.revision == revision &&
            app.library.snapshot().toString() == before.toString(),
        'Write failure did not roll back',
      );
      return {
        'previewRows': 22,
        'duplicateRows': 1,
        'failedRows': 1,
        'confirmedPartial': true,
        'transactionRollback': true,
      };
    },
  );

  await check('light-and-narrow-windows', () async {
    for (final (theme, width, height) in [
      ('light', 1440, 900),
      ('dark', 1050, 900),
      ('light', 840, 580),
    ]) {
      await NativeWindow.configureMain(
        width: width.toDouble(),
        height: height.toDouble(),
      );
      app.setPreference('themeMode', theme);
      app.navigate(AppPage.charts);
      await settle();
      await capture('14-$theme-${width}x$height-charts');
      app.navigate(AppPage.discover);
      await settle();
      await capture('15-$theme-${width}x$height-discover');
      app.userSearch = true;
      await probe.tapKey('global-search');
      await probe.input('desktop-search-input', '许嵩', submit: true);
      await waitForVerification(() => !app.users.busy, 'narrow users');
      await capture('16-$theme-${width}x$height-users');
      await closeDialog();
      final dialog = showPublicListDialog(
        dialogContext(),
        app,
        reference: const PublicListRef('favorite', '12', '9'),
      );
      await settle();
      await probe.tapKey('public-list-read');
      await settle();
      await capture('17-$theme-${width}x$height-public-list');
      await closeDialog();
      await dialog;
    }
    await NativeWindow.configureMain(width: 1440, height: 900);
    app.setPreference('themeMode', 'dark');
    return {
      'sizes': ['1440x900', '1050x900', '840x580'],
      'themes': ['dark', 'light'],
    };
  });
  await waitForVerification(
    () => fixture.active == 0,
    'fixture physical reads released',
  );
  await check(
    'read-only-reference-comparable-layout-captures',
    () => captureBrowseComparisons(app, probe, capture, wave),
  );
  return {
    'platform': Platform.operatingSystem,
    'phase': 'browse-ui',
    'fixture': 'windows-browse-v1',
    'dataDirectory': app.dataDirectory,
    'screenshots': screenshots.map((name) => p.join(directory, name)).toList(),
    'checks': checks,
    'uiErrors': uiErrors,
    'sourceRequests': fixture.requests.length,
    'activeReadsAtEnd': fixture.active,
    'account': 'isolated synthetic; real login not tested',
    'device': 'native PCM decode; physical audio and input not tested',
    'success':
        checks.every((check) => check['status'] == 'passed') &&
        uiErrors.isEmpty,
  };
}
