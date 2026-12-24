import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/platform/mobile_audio.dart';
import 'package:bilimusic/playback/audio_engine.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:bilimusic/ui/lyrics_pane.dart';
import 'package:bilimusic/ui/player_widgets.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

const _driverScreenshots = bool.fromEnvironment(
  'BILIMUSIC_DRIVER_SCREENSHOTS',
  defaultValue: false,
);

bool _surfaceConverted = false;

Future<void> _pumpFor(WidgetTester tester, Duration duration) async {
  const step = Duration(milliseconds: 100);
  var remaining = duration;
  while (remaining > Duration.zero) {
    final chunk = remaining > step ? step : remaining;
    await tester.pump(chunk);
    remaining -= chunk;
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 25),
  Duration step = const Duration(milliseconds: 200),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(reason ?? 'Timed out waiting for condition after $timeout');
    }
    await tester.pump(step);
  }
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _waitUntilAsync(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 25),
  Duration step = const Duration(milliseconds: 200),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(reason ?? 'Timed out waiting for async condition after $timeout');
    }
    await Future<void>.delayed(step);
  }
}

Future<void> _capture(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  String name,
  List<String> screenshots,
) async {
  if (!_driverScreenshots) return;
  if (!_surfaceConverted) {
    await binding.convertFlutterSurfaceToImage();
    _surfaceConverted = true;
  }
  await _pumpFor(tester, const Duration(milliseconds: 300));
  await binding.takeScreenshot(name);
  screenshots.add(name);
}

Future<List<MediaEntry>> _loadTwoBilibiliEntries(BilibiliClient source) async {
  final detail = await source.metadata(const SourceRef('BV1k3411f7mX'));
  final entries = detail.parts.length >= 2
      ? detail.parts.take(2).toList()
      : <MediaEntry>[detail];
  if (entries.length < 2) {
    final results = await source.searchVideos('许嵩');
    expect(results.items.length, greaterThanOrEqualTo(2));
    final second = await source.metadata(results.items[1].ref);
    entries.add(second);
  }
  return entries;
}

class _Stage2Harness {
  _Stage2Harness._({
    required this.sandbox,
    required this.dbPath,
    required this.store,
    required this.source,
    required this.playback,
    required this.handler,
    required this.app,
  });

  final Directory sandbox;
  final String dbPath;
  final LibraryStore store;
  final BilibiliClient source;
  final PlaybackController playback;
  final BiLiAudioHandler handler;
  final AppState app;

  static Future<_Stage2Harness> open({
    Directory? existingSandbox,
    bool seedContent = true,
  }) async {
    MediaKit.ensureInitialized();
    final Directory sandbox;
    if (existingSandbox != null) {
      sandbox = existingSandbox;
    } else {
      final support = await getApplicationSupportDirectory();
      sandbox = Directory(
        p.join(
          support.path,
          'stage2_verify_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      await sandbox.create(recursive: true);
    }

    final dbPath = p.join(sandbox.path, 'library.sqlite');
    final store = LibraryStore.open(dbPath);
    final source = BilibiliClient();
    final focus = await MobileAudioBridge.prepareFocus();
    final playback = PlaybackController(
      engine: NativeAudioEngine(diagnostics: true),
      resolver: DevicePlaybackResolver(source, store),
      library: store,
      focus: focus,
    );
    final mediaAttached = await MobileAudioBridge.attach(
      playback,
      requestPermission: false,
    );
    expect(mediaAttached, isTrue);
    final handler = MobileAudioBridge.handler!;

    final app = AppState(
      library: store,
      playback: playback,
      source: source,
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: const SystemCredentialVault(reviewScope: 'stage2-verify'),
      dataDirectory: sandbox.path,
    );
    if (seedContent) {
      store.saveChartSnapshot(
        'netease:hot:latest',
        MusicChart(
          provider: 'netease',
          title: '网易云热歌榜',
          songs: const [
            CatalogueSong(
              id: '100',
              provider: 'netease',
              title: 'Android 端到端榜单曲目',
              artists: ['榜单作者'],
            ),
            CatalogueSong(
              id: '101',
              provider: 'netease',
              title: 'Android 端到端发现曲目',
              artists: ['测试作者'],
            ),
          ],
          sourceUrl: 'https://music.163.com/',
          fetchedAt: DateTime.now(),
          refreshAfter: DateTime.now().add(const Duration(days: 1)),
        ),
      );
    }
    await app.initialize(loadRemote: false);
    app.finishStartup();
    return _Stage2Harness._(
      sandbox: sandbox,
      dbPath: dbPath,
      store: store,
      source: source,
      playback: playback,
      handler: handler,
      app: app,
    );
  }

  Future<void> dispose(WidgetTester tester, {bool deleteSandbox = true}) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    MobileAudioBridge.detach(playback);
    await app.shutdown();
    playback.dispose();
    app.dispose();
    if (deleteSandbox && await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final screenshots = <String>[];
  final checks = <Map<String, Object?>>[];
  final uiErrors = <String>[];

  void recordCheck(String name, Map<String, Object?> details) {
    checks.add({'name': name, 'status': 'passed', ...details});
    final existing = binding.reportData ?? <String, dynamic>{};
    binding.reportData = {
      ...existing,
      'platform': 'android',
      'phase': 'android-stage2-ui',
      'checks': checks,
      'capturedScreenshots': screenshots,
      'uiErrors': uiErrors,
    };
  }

  setUp(() {
    _surfaceConverted = false;
    FlutterError.onError = (details) {
      uiErrors.add(details.exceptionAsString());
      FlutterError.presentError(details);
    };
  });

  testWidgets('Android Stage 2-1: 手机端主流程导航、设置能力边界、全屏播放、歌词与队列交互', (
    tester,
  ) async {
    final harness = await _Stage2Harness.open();
    final app = harness.app;
    final playback = harness.playback;
    final handler = harness.handler;
    try {
      await tester.pumpWidget(MusicApp(app: app));
      await _pumpFor(tester, const Duration(milliseconds: 500));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Android 端到端发现曲目'), findsOneWidget);
      final drawCount = app.library.chartDrawHistory().values.fold<int>(
        0,
        (total, entry) => total + entry.count,
      );
      await tester.tap(find.byKey(const ValueKey('chart-discovery-draw')));
      await _pumpFor(tester, const Duration(milliseconds: 200));
      expect(app.chartPicks, hasLength(2));
      expect(
        app.library.chartDrawHistory().values.fold<int>(
          0,
          (total, entry) => total + entry.count,
        ),
        drawCount + 2,
      );
      await _capture(binding, tester, '01-discover', screenshots);

      await tester.tap(find.text('榜单').last);
      await _pumpUntil(
        tester,
        () => !app.charts.busy && (app.charts.data?.isNotEmpty ?? false),
        reason: 'Charts page did not load chart data',
      );
      expect(app.page, AppPage.charts);
      expect(app.charts.data, isNotEmpty);
      await _capture(binding, tester, '02-charts', screenshots);

      await tester.tap(find.text('音乐库').last);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(app.page, AppPage.library);
      await _capture(binding, tester, '04-library', screenshots);

      await tester.tap(find.text('设置').last);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(app.page, AppPage.settings);
      expect(
        find.byKey(const ValueKey('settings-account-card')),
        findsOneWidget,
      );
      expect(find.text('音质与当前音轨'), findsNothing);
      final playbackGroup = find.byKey(const ValueKey('settings-tab-playback'));
      await tester.ensureVisible(playbackGroup);
      await tester.tap(playbackGroup);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(
        find.byKey(const ValueKey('settings-subpage-playback')),
        findsOneWidget,
      );
      expect(find.text('音质与当前音轨'), findsOneWidget);
      await tester.tap(find.byTooltip('返回'));
      await _pumpFor(tester, const Duration(milliseconds: 400));

      final sourcesGroup = find.byKey(const ValueKey('settings-tab-bilibili'));
      await tester.ensureVisible(sourcesGroup);
      await tester.tap(sourcesGroup);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(
        find.byKey(const ValueKey('settings-subpage-bilibili')),
        findsOneWidget,
      );
      expect(find.text('管理收藏夹关联'), findsOneWidget);
      await _capture(binding, tester, '08-settings-sources', screenshots);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings-bilibili-source')),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('B站'), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-youtube-tool')), findsNothing);
      await tester.tap(find.byTooltip('返回'));
      await _pumpFor(tester, const Duration(milliseconds: 400));

      final entries = await _loadTwoBilibiliEntries(harness.source);
      final started = await playback.playItems(
        entries.map(PlaybackItem.source).toList(),
      );
      expect(started, isTrue, reason: 'Playback error: ${playback.error}');
      await _pumpUntil(
        tester,
        () =>
            playback.playing &&
            playback.position > const Duration(milliseconds: 500),
        reason: 'Audio playback did not start on Android emulator',
      );

      expect(find.byType(BottomPlayer), findsOneWidget);
      expect(handler.mediaItem.value?.title, isNotEmpty);

      await tester.tap(find.byTooltip('打开正在播放'));
      await _pumpFor(tester, const Duration(milliseconds: 500));
      expect(find.byType(PlayingPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('playing-source-context')),
        findsOneWidget,
      );
      expect(find.text('正在播放'), findsNothing);
      expect(find.textContaining(playback.title), findsOneWidget);
      await _capture(binding, tester, '05-playing', screenshots);

      await tester.tap(find.text('歌词').last);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(app.immersive, isTrue);
      expect(find.byType(LyricsPane), findsOneWidget);
      expect(find.byKey(const ValueKey('lyrics-light-toolbar')), findsNothing);
      await _capture(binding, tester, '06-lyrics', screenshots);

      await tester.tap(find.byTooltip('更多播放选项').last);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(find.text('选择 / 导入歌词'), findsOneWidget);
      expect(find.text('校准歌词时间'), findsOneWidget);
      Navigator.of(
        tester.element(
          find.byKey(const ValueKey('mobile-playing-options-sheet')),
        ),
      ).pop();
      await _pumpFor(tester, const Duration(milliseconds: 300));

      await tester.tap(find.textContaining('队列 ('));
      await _pumpFor(tester, const Duration(milliseconds: 500));
      expect(find.text('播放队列'), findsOneWidget);
      await _capture(binding, tester, '07-queue', screenshots);

      await tester.tap(find.byTooltip('关闭队列'));
      await _pumpFor(tester, const Duration(milliseconds: 400));

      await handler.pause();
      await _pumpUntil(
        tester,
        () => !playback.wantsPlaying && !handler.playbackState.value.playing,
        reason: 'Handler pause did not sync to PlaybackController',
      );
      expect(tester.takeException(), isNull);

      recordCheck('navigation-playing-lyrics-queue', {
        'trackTitle': playback.title,
        'sourceKey': playback.committed?.entry?.ref.key,
      });
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets('Android Stage 2-2: 手机端全屏搜索交互、筛选切换与直接点播', (tester) async {
    final harness = await _Stage2Harness.open();
    final app = harness.app;
    final playback = harness.playback;
    final handler = harness.handler;
    try {
      await tester.pumpWidget(MusicApp(app: app));
      await _pumpFor(tester, const Duration(milliseconds: 400));

      await tester.tap(find.byKey(const ValueKey('global-search')));
      await _pumpFor(tester, const Duration(milliseconds: 400));

      final input = find.byKey(const ValueKey('desktop-search-input'));
      expect(input, findsOneWidget);
      await tester.enterText(input, '许嵩');
      await _pumpFor(tester, const Duration(milliseconds: 200));
      await tester.tap(find.byTooltip('搜索').last);

      await _pumpUntil(
        tester,
        () =>
            !app.videos.busy &&
            (app.videos.data?.items.isNotEmpty ?? false) &&
            find.byType(TrackRow).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 30),
        reason:
            'Bilibili search did not return results (error=${app.videos.error})',
      );
      expect(app.query, '许嵩');
      expect(app.visibleSearch, isNotEmpty);
      await _capture(binding, tester, '03-search', screenshots);

      final wasShowAll = app.searchShowAll;
      await tester.tap(find.byKey(const ValueKey('search-show-all')));
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(app.searchShowAll, !wasShowAll);

      final firstResultTitle = app.visibleSearch.first.title;
      await tester.tap(
        find.descendant(
          of: find.byType(TrackRow).first,
          matching: find.text(firstResultTitle),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            playback.committed != null ||
            find.text('播放所选').evaluate().isNotEmpty,
        timeout: const Duration(seconds: 25),
        reason: 'Tapping search result neither played nor opened parts sheet',
      );
      if (find.text('播放所选').evaluate().isNotEmpty) {
        await tester.tap(find.text('播放所选'));
      }
      await _pumpUntil(
        tester,
        () =>
            playback.committed != null &&
            playback.playing &&
            handler.mediaItem.value?.title.isNotEmpty == true,
        timeout: const Duration(seconds: 25),
        reason: 'Search result playback failed (${playback.error})',
      );

      await tester.tap(find.byTooltip('关闭搜索'));
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('desktop-search-input')), findsNothing);
      expect(tester.takeException(), isNull);

      recordCheck('search-interaction-and-play', {
        'query': app.query,
        'resultCount': app.videos.data?.items.length ?? 0,
        'playedKey': playback.committed?.entry?.ref.key,
        'playedTitle': playback.title,
      });
    } finally {
      await harness.dispose(tester);
    }
  });

  testWidgets('Android Stage 2-3: 歌单创建、加入歌单与收藏状态跨重开持久化', (tester) async {
    const playlistName = '模拟器持久化歌单';
    final harness = await _Stage2Harness.open();
    final sandbox = harness.sandbox;
    final dbPath = harness.dbPath;
    String? createdPlaylistId;
    var disposedFirst = false;

    try {
      final app = harness.app;
      const targetCatalogueId = '101';
      await tester.pumpWidget(MusicApp(app: app));
      await _pumpFor(tester, const Duration(milliseconds: 400));

      // 1. 收藏发现曲目
      final pickedRow = find.ancestor(
        of: find.text('Android 端到端发现曲目'),
        matching: find.byType(TrackRow),
      );
      await tester.tap(
        find.descendant(of: pickedRow, matching: find.byTooltip('收藏歌曲')),
      );
      await _pumpUntil(
        tester,
        () =>
            app.library.songForCatalogue('netease', targetCatalogueId) !=
                null &&
            app.library.isFavorite(
              app.library.songForCatalogue('netease', targetCatalogueId)!.id,
            ) &&
            find.byTooltip('取消收藏').evaluate().isNotEmpty,
        reason: 'Favorite state did not persist after tapping heart icon',
      );
      expect(find.byTooltip('取消收藏'), findsAtLeastNWidgets(1));

      // 2. 在音乐库新建歌单
      await tester.tap(find.text('音乐库').last);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(app.page, AppPage.library);

      final createButton = find.byKey(const ValueKey('new-playlist'));
      await tester.ensureVisible(createButton);
      await tester.tap(createButton);
      await _pumpFor(tester, const Duration(milliseconds: 400));

      final nameField = find.byType(TextField).last;
      await tester.enterText(nameField, playlistName);
      await _pumpFor(tester, const Duration(milliseconds: 200));
      await tester.tap(find.text('保存'));
      await _pumpUntil(
        tester,
        () =>
            app.page == AppPage.playlist &&
            app.library.playlists().any((p) => p.name == playlistName),
        reason: 'Creating playlist via UI did not navigate to new playlist',
      );
      createdPlaylistId = app.library
          .playlists()
          .firstWhere((p) => p.name == playlistName)
          .id;

      // 3. 返回音乐库总览再切回发现页，将曲目加入新建歌单
      await tester.tap(find.byTooltip('返回'));
      await _pumpUntil(
        tester,
        () => find.text('发现').evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        reason: 'NavigationBar did not reappear after returning to library hub',
      );
      await tester.tap(find.text('发现').last);
      await _pumpUntil(
        tester,
        () => find.byTooltip('Android 端到端发现曲目 的更多操作').evaluate().isNotEmpty,
        reason: 'Discover item more button not visible',
      );
      await tester.tap(find.byTooltip('Android 端到端发现曲目 的更多操作'));
      final addToPlaylist = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('加入歌单'),
      );
      await _pumpUntil(
        tester,
        () => addToPlaylist.evaluate().isNotEmpty,
        reason: 'Action sheet did not show 加入歌单',
      );
      await tester.ensureVisible(addToPlaylist);
      await _pumpFor(tester, const Duration(milliseconds: 300));
      await tester.tap(addToPlaylist);
      await _pumpUntil(
        tester,
        () => find.textContaining(playlistName).evaluate().isNotEmpty,
        reason: 'Playlist picker did not show $playlistName',
      );
      await tester.tap(find.textContaining(playlistName).last);
      await _pumpUntil(
        tester,
        () =>
            app.library.collectionRows(playlistId: createdPlaylistId).length ==
            1,
        reason: 'Track was not added to newly created playlist',
      );

      // 4. 模拟关闭并重开应用（同一 SQLite 沙盒路径）
      await harness.dispose(tester, deleteSandbox: false);
      disposedFirst = true;

      final reopened = await _Stage2Harness.open(existingSandbox: sandbox);
      try {
        final reopenedApp = reopened.app;
        final favorite = reopenedApp.library.songForCatalogue(
          'netease',
          targetCatalogueId,
        );
        expect(favorite, isNotNull);
        expect(reopenedApp.library.isFavorite(favorite!.id), isTrue);
        final persistedPlaylists = reopenedApp.library.playlists();
        expect(
          persistedPlaylists.any(
            (p) => p.id == createdPlaylistId && p.name == playlistName,
          ),
          isTrue,
        );
        final rows = reopenedApp.library.collectionRows(
          playlistId: createdPlaylistId,
        );
        expect(rows.length, 1);

        await tester.pumpWidget(MusicApp(app: reopenedApp));
        await _pumpFor(tester, const Duration(milliseconds: 400));
        await tester.tap(find.text('音乐库').last);
        await _pumpUntil(
          tester,
          () => find.textContaining(playlistName).evaluate().isNotEmpty,
          reason: 'Created playlist was not visible in Library Hub after cold reopen',
        );
        await tester.tap(find.textContaining(playlistName).first);
        await _pumpUntil(
          tester,
          () =>
              reopenedApp.page == AppPage.playlist &&
              find.text('Android 端到端发现曲目').evaluate().isNotEmpty,
          reason: 'Created playlist track was not visible after cold reopen',
        );
        await _capture(binding, tester, '04-library-persisted', screenshots);
        expect(tester.takeException(), isNull);

        recordCheck('playlist-creation-and-favorite-persistence', {
          'dbPath': dbPath,
          'playlistId': createdPlaylistId,
          'playlistName': playlistName,
          'playlistTrackCount': rows.length,
          'favoritePreserved': true,
        });
      } finally {
        await reopened.dispose(tester, deleteSandbox: true);
      }
    } finally {
      if (!disposedFirst) {
        await harness.dispose(tester, deleteSandbox: true);
      }
    }
  });

  testWidgets(
    'Android Stage 2-4: BiLiAudioHandler 下一首/上一首/Seek 回调与 PlaybackController 双向同步',
    (tester) async {
      final harness = await _Stage2Harness.open();
      final app = harness.app;
      final playback = harness.playback;
      final handler = harness.handler;
      try {
        await tester.pumpWidget(MusicApp(app: app));
        await _pumpFor(tester, const Duration(milliseconds: 400));

        final entries = await _loadTwoBilibiliEntries(harness.source);
        final started = await playback.playItems(
          entries.map(PlaybackItem.source).toList(),
        );
        expect(started, isTrue, reason: 'Playback error: ${playback.error}');
        await _pumpUntil(
          tester,
          () =>
              playback.playing &&
              playback.position > const Duration(milliseconds: 500) &&
              playback.duration > const Duration(seconds: 20),
          reason: 'Initial track did not start playing with valid duration',
        );

        final firstKey = playback.committed?.entry?.ref.key;
        final firstTitle = playback.title;
        expect(firstKey, isNotNull);
        expect(handler.mediaItem.value?.id, firstKey);
        expect(handler.playbackState.value.playing, isTrue);

        // 1. Seek callback -> PlaybackController & playbackState sync
        await handler.seek(const Duration(seconds: 15));
        await _pumpUntil(
          tester,
          () =>
              playback.position.inSeconds >= 13 &&
              handler.playbackState.value.updatePosition.inSeconds >= 13,
          timeout: const Duration(seconds: 10),
          reason: 'Handler seek(15s) did not sync back to controller and state',
        );

        // 2. skipToNext callback -> track 2 & BottomPlayer UI sync
        await handler.skipToNext();
        await _pumpUntil(
          tester,
          () =>
              playback.committed?.entry?.ref.key != firstKey &&
              playback.playing &&
              handler.mediaItem.value?.id == playback.committed?.entry?.ref.key,
          timeout: const Duration(seconds: 20),
          reason: 'Handler skipToNext did not advance to second track',
        );
        final secondKey = playback.committed?.entry?.ref.key;
        final secondTitle = playback.title;
        await _pumpFor(tester, const Duration(milliseconds: 300));
        expect(
          find.descendant(
            of: find.byType(BottomPlayer),
            matching: find.text(secondTitle),
          ),
          findsOneWidget,
        );

        // 3. Seek to 0 (<3s threshold) + skipToPrevious -> back to track 1 & UI sync
        await handler.seek(Duration.zero);
        await _pumpUntil(
          tester,
          () => playback.position <= const Duration(seconds: 2),
          timeout: const Duration(seconds: 8),
        );
        await handler.skipToPrevious();
        await _pumpUntil(
          tester,
          () =>
              playback.committed?.entry?.ref.key == firstKey &&
              playback.playing &&
              handler.mediaItem.value?.id == firstKey,
          timeout: const Duration(seconds: 20),
          reason: 'Handler skipToPrevious did not return to first track',
        );
        await _pumpFor(tester, const Duration(milliseconds: 300));
        expect(
          find.descendant(
            of: find.byType(BottomPlayer),
            matching: find.text(firstTitle),
          ),
          findsOneWidget,
        );

        // 4. UI pause & resume -> BiLiAudioHandler playbackState bidirectional sync
        await _pumpUntil(
          tester,
          () => find.byTooltip('暂停播放').evaluate().isNotEmpty,
          timeout: const Duration(seconds: 8),
          reason: 'Pause button did not appear in UI',
        );
        await tester.tap(find.byTooltip('暂停播放').last);
        await _pumpUntil(
          tester,
          () =>
              !playback.wantsPlaying &&
              !handler.playbackState.value.playing &&
              find.byTooltip('继续播放').evaluate().isNotEmpty,
          timeout: const Duration(seconds: 8),
          reason: 'UI pause did not update BiLiAudioHandler playbackState',
        );
        await tester.tap(find.byTooltip('继续播放').last);
        await _pumpUntil(
          tester,
          () =>
              playback.wantsPlaying &&
              handler.playbackState.value.playing &&
              find.byTooltip('暂停播放').evaluate().isNotEmpty,
          timeout: const Duration(seconds: 8),
          reason: 'UI resume did not update BiLiAudioHandler playbackState',
        );
        expect(tester.takeException(), isNull);

        recordCheck('handler-controller-two-way-sync', {
          'firstKey': firstKey,
          'secondKey': secondKey,
          'seekedPositionMs': playback.position.inMilliseconds,
        });
      } finally {
        await harness.dispose(tester);
      }
    },
  );

  testWidgets('Android Stage 2-5: 应用生命周期 paused/resumed 后台续播、切歌与 UI 状态恢复', (
    tester,
  ) async {
    final harness = await _Stage2Harness.open();
    final app = harness.app;
    final playback = harness.playback;
    final handler = harness.handler;
    try {
      await tester.pumpWidget(MusicApp(app: app));
      await _pumpFor(tester, const Duration(milliseconds: 400));

      final entries = await _loadTwoBilibiliEntries(harness.source);
      final started = await playback.playItems(
        entries.map(PlaybackItem.source).toList(),
      );
      expect(started, isTrue, reason: 'Playback error: ${playback.error}');
      await _pumpUntil(
        tester,
        () =>
            playback.playing &&
            playback.position > const Duration(milliseconds: 500),
        reason: 'Track did not start playing before lifecycle transition',
      );
      final firstKey = playback.committed?.entry?.ref.key;
      expect(app.windowVisible, isTrue);

      // 1. Switch lifecycle to paused -> UI tickers suspended, queue saved, audio keeps playing.
      // Do not call tester.pump() while paused because LiveTestWidgetsFlutterBinding
      // waits on scheduleFrame(), which is disabled when framesEnabled == false.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(app.windowVisible, isFalse);
      expect(playback.playing, isTrue);
      final persistedQueue = harness.store.preference<Map<String, dynamic>?>(
        'queue',
        null,
      );
      expect(persistedQueue, isNotNull);
      expect(persistedQueue!['current'], playback.queue.currentId);

      final positionWhenPaused = playback.position;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(playback.playing, isTrue);
      expect(playback.position, greaterThan(positionWhenPaused));

      // 2. Background MediaSession skipToNext + seek while paused
      await handler.skipToNext();
      await _waitUntilAsync(
        () =>
            playback.committed?.entry?.ref.key != firstKey && playback.playing,
        timeout: const Duration(seconds: 20),
        reason: 'Background skipToNext failed while lifecycle paused',
      );
      await handler.seek(const Duration(seconds: 8));
      await _waitUntilAsync(
        () => playback.position.inSeconds >= 6,
        timeout: const Duration(seconds: 8),
        reason: 'Background seek failed while lifecycle paused',
      );
      final backgroundKey = playback.committed?.entry?.ref.key;
      final backgroundTitle = playback.title;

      // 3. Resume foreground -> windowVisible restored, UI shows track 2 & playing state
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpUntil(
        tester,
        () =>
            app.windowVisible &&
            find
                .descendant(
                  of: find.byType(BottomPlayer),
                  matching: find.text(backgroundTitle),
                )
                .evaluate()
                .isNotEmpty &&
            find.byTooltip('暂停播放').evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        reason: 'UI did not restore resumed playback state',
      );
      expect(app.windowVisible, isTrue);
      expect(playback.playing, isTrue);
      expect(
        find.descendant(
          of: find.byType(BottomPlayer),
          matching: find.text(backgroundTitle),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('暂停播放'), findsAtLeastNWidgets(1));
      await _capture(binding, tester, '09-lifecycle-resumed', screenshots);
      expect(tester.takeException(), isNull);

      recordCheck('lifecycle-paused-resumed-recovery', {
        'firstKey': firstKey,
        'resumedKey': backgroundKey,
        'resumedTitle': backgroundTitle,
        'resumedPositionMs': playback.position.inMilliseconds,
        'queuePersistedOnPause': true,
      });
    } finally {
      await harness.dispose(tester);
    }
  });
}
