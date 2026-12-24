import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/chart_discovery.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/discovery_config.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/data/playlist_discovery.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/ui/actions.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:bilimusic/ui/browse_pages.dart';
import 'package:bilimusic/ui/desktop_search.dart';
import 'package:bilimusic/ui/playlist_square_page.dart';
import 'package:bilimusic/ui/settings_page.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _OfflineAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString('{}', 503);
}

void main() {
  group('DiscoveryConfig 数据模型与规则', () {
    test('默认配置、JSON 往返与异常数据规范化', () {
      final defaults = DiscoveryConfig.defaults();
      expect(defaults.isDefault, isTrue);
      expect(defaults.enabledChartPlatformIds, defaultChartPlatformOrder);
      expect(defaults.visiblePlaylistProviderIds, ['all', 'netease', 'qq']);
      expect(defaults.visiblePlaylistModesFor('all'), [
        'random',
        'recommend',
        'hot',
        'highquality',
        'bookmarked',
      ]);
      expect(defaults.visiblePlaylistModesFor('qq'), [
        'random',
        'recommend',
        'hot',
        'new',
        'bookmarked',
      ]);

      final roundTrip = DiscoveryConfig.fromJson(defaults.toJson());
      expect(roundTrip, defaults);

      // 缺失的平台与未知项会自动清洗并补齐
      final normalized = DiscoveryConfig.fromJson({
        'chartsEnabled': true,
        'chartPlatforms': [
          {
            'id': 'qq',
            'enabled': true,
            'kinds': [
              {'id': 'hot', 'enabled': true},
            ],
          },
          {'id': 'unknown_platform', 'enabled': true},
          {
            'id': 'qq', // duplicate
            'enabled': false,
          },
        ],
        'playlistProviders': [
          {'id': 'qq', 'enabled': true},
          {'id': 'ghost', 'enabled': true},
        ],
        'playlistModes': [
          {'id': 'hot', 'enabled': true},
          {'id': 'highquality', 'enabled': false},
        ],
      });
      expect(normalized.chartPlatforms.first.id, 'qq');
      expect(
        normalized.chartPlatforms.length,
        defaultChartPlatformOrder.length,
      );
      expect(normalized.playlistProviders.first.id, 'qq');
      expect(normalized.playlistProviders.length, 3);
      expect(normalized.playlistModes.first.id, 'hot');
      expect(
        normalized.visiblePlaylistModesFor('netease').contains('highquality'),
        isFalse,
      );

      expect(
        () => validateDiscoveryConfig('not-a-map'),
        throwsA(isA<LibraryException>()),
      );
      expect(
        () => validateDiscoveryConfig({'chartsEnabled': 'yes'}),
        throwsA(isA<LibraryException>()),
      );
    });

    test('榜单平台与子榜父子开关联动、拖拽排序与点击上下移', () {
      var cfg = DiscoveryConfig.defaults();
      // 点击下移 netease -> 索引 1
      cfg = cfg.moveChartPlatform('netease', 1);
      expect(cfg.enabledChartPlatformIds.take(2).toList(), ['qq', 'netease']);

      // 拖拽 shazam (index 5) 到顶部 (index 0)
      cfg = cfg.reorderChartPlatforms(5, 0);
      expect(cfg.enabledChartPlatformIds.first, 'shazam');

      // 网易云子榜排序：把 rising (index 2) 移到 index 0
      cfg = cfg.reorderChartKinds('netease', 2, 0);
      expect(
        cfg.enabledChartKindsFor('netease').keys.toList(),
        ['rising', 'hot', 'new'],
      );

      // 关闭网易云全部子榜 -> 平台自动停用
      cfg = cfg
          .toggleChartKind('netease', 'rising', false)
          .toggleChartKind('netease', 'hot', false)
          .toggleChartKind('netease', 'new', false);
      expect(cfg.enabledChartPlatformIds.contains('netease'), isFalse);

      // 重新开启平台 -> 自动恢复第一个子榜
      cfg = cfg.toggleChartPlatform('netease', true);
      expect(cfg.enabledChartPlatformIds.contains('netease'), isTrue);
      expect(cfg.enabledChartKindsFor('netease').keys.toList(), ['rising']);

      // 关闭平台后单独打开某个子榜 -> 平台自动重新启用
      cfg = cfg.toggleChartPlatform('netease', false);
      expect(cfg.enabledChartPlatformIds.contains('netease'), isFalse);
      cfg = cfg.toggleChartKind('netease', 'new', true);
      expect(cfg.enabledChartPlatformIds.contains('netease'), isTrue);
      expect(cfg.enabledChartKindsFor('netease').containsKey('new'), isTrue);

      // 重置榜单不影响歌单配置
      cfg = cfg.movePlaylistMode('hot', -1);
      expect(cfg.isPlaylistSquareDefault, isFalse);
      cfg = cfg.resetCharts();
      expect(cfg.isChartsDefault, isTrue);
      expect(cfg.isPlaylistSquareDefault, isFalse);
    });

    test('歌单平台与推荐板块联动过滤', () {
      var cfg = DiscoveryConfig.defaults();
      // 关闭网易云：all 下不再显示精品，仅保留 QQ 音乐支持项
      cfg = cfg.togglePlaylistProvider('netease', false);
      expect(cfg.enabledRealPlaylistProviders, ['qq']);
      expect(cfg.visiblePlaylistProviderIds, ['all', 'qq']);
      expect(
        cfg.visiblePlaylistModesFor('all').contains('highquality'),
        isFalse,
      );

      // 再关闭 QQ 音乐：没有真实平台时全部平台也不可见
      cfg = cfg.togglePlaylistProvider('qq', false);
      expect(cfg.visiblePlaylistProviderIds, isEmpty);
      expect(cfg.hasVisiblePlaylistSquare, isFalse);
    });
  });

  group('榜单与歌单管理 UI 与状态联动', () {
    late AppState app;
    late TestEngine engine;
    late String directory;

    Future<void> createApp(
      WidgetTester tester,
      Widget Function(BuildContext) body, {
      Size size = const Size(1440, 900),
      TargetPlatform platform = TargetPlatform.windows,
      AppPage initialPage = AppPage.settings,
    }) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final root = Directory(
        Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
            Directory.systemTemp.path,
      )..createSync(recursive: true);
      directory = root.createTempSync('discovery-config-ui-').path;
      final library = LibraryStore.open(p.join(directory, 'library.sqlite3'));
      engine = TestEngine();
      final offlineDio = Dio()..httpClientAdapter = _OfflineAdapter();
      app = AppState(
        library: library,
        playback: PlaybackController(
          engine: engine,
          resolver: TestResolver(),
          library: library,
        ),
        source: BilibiliClient(http: offlineDio),
        catalogues: CatalogueClient(http: offlineDio),
        lyricsClient: LyricsClient(http: offlineDio),
        vault: IsolatedCredentialVault(),
        dataDirectory: directory,
      );
      app.page = initialPage;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        final closing = app.shutdown();
        await tester.pump();
        await closing;
        app.playback.dispose();
        app.dispose();
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        ListenableBuilder(
          listenable: app,
          builder: (_, _) => MaterialApp(
            theme: musicTheme(app.palette, Brightness.light),
            home: Scaffold(
              body: Builder(builder: body),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('桌面设置页支持榜单平台与子榜、歌单平台与板块的开关、点击排序与重置', (
      tester,
    ) async {
      await createApp(
        tester,
        (context) => Padding(
          padding: const EdgeInsets.all(20),
          child: SettingsPage(app: app, actions: MusicActions(context, app)),
        ),
      );

      // 打开「榜单与歌单」设置入口
      await tapKey(tester, 'settings-tab-discovery');
      expect(find.text('榜单与歌单管理'), findsOneWidget);
      expect(find.byKey(const ValueKey('discovery-charts-preview')), findsOneWidget);

      // 1. 点击把 QQ 音乐上移至第一位
      await tapKey(tester, 'move-up-chart-platform-qq');
      expect(app.discoveryConfig.enabledChartPlatformIds.first, 'qq');

      // 2. 网易云默认已展开子榜，把飙升榜上移一位
      await tapKey(tester, 'move-up-chart-kind-netease-rising');
      expect(
        app.discoveryConfig.enabledChartKindsFor('netease').keys.toList(),
        ['hot', 'rising', 'new'],
      );

      // 3. 关闭 Shazam 平台
      await tapKey(tester, 'toggle-chart-platform-shazam');
      expect(
        app.discoveryConfig.enabledChartPlatformIds.contains('shazam'),
        isFalse,
      );

      // 4. 切到「歌单广场」管理 Tab
      await tapKey(tester, 'discovery-manage-tab-playlists');
      expect(
        find.byKey(const ValueKey('discovery-playlists-preview')),
        findsOneWidget,
      );

      // 把 QQ 音乐上移、关闭「全部平台」
      await tapKey(tester, 'move-up-playlist-provider-qq');
      await tapKey(tester, 'toggle-playlist-provider-all');
      expect(app.discoveryConfig.visiblePlaylistProviderIds, ['qq', 'netease']);

      // 把「热门」上移到最前面（默认索引 2 -> 上移两次到 0）
      await tapKey(tester, 'move-up-playlist-mode-hot');
      await tapKey(tester, 'move-up-playlist-mode-hot');
      expect(
        app.discoveryConfig.visiblePlaylistModesFor('qq').first,
        'hot',
      );

      // 关闭「已收藏」板块
      await tapKey(tester, 'toggle-playlist-mode-bookmarked');
      expect(
        app.discoveryConfig
            .visiblePlaylistModesFor('qq')
            .contains('bookmarked'),
        isFalse,
      );

      // 持久化验证：偏好已写入 SQLite 且备份往返保留
      final rawSnapshot = (await tester.runAsync(
        () => app.library.exportBackup(),
      ))!;
      final snapshot = jsonDecode(rawSnapshot) as Map<String, dynamic>;
      final savedSettings = snapshot['settings'] as Map<String, dynamic>;
      expect(savedSettings.containsKey('discoveryConfig'), isTrue);
      final parsed = DiscoveryConfig.fromJson(
        Map<String, dynamic>.from(savedSettings['discoveryConfig'] as Map),
      );
      expect(parsed.visiblePlaylistProviderIds, ['qq', 'netease']);
      expect(parsed.enabledChartPlatformIds.first, 'qq');

      // 恢复歌单默认设置
      await tapKey(tester, 'discovery-reset-playlists');
      expect(app.discoveryConfig.isPlaylistSquareDefault, isTrue);
      expect(app.discoveryConfig.isChartsDefault, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('榜单页与歌单广场页按自定义顺序渲染并隐藏已关闭项', (tester) async {
      await createApp(
        tester,
        (context) => Column(
          children: [
            Expanded(
              child: ChartsBrowsePage(
                app: app,
                actions: MusicActions(context, app),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: PlaylistSquareBrowsePage(
                app: app,
                actions: MusicActions(context, app),
              ),
            ),
          ],
        ),
        size: const Size(1440, 1100),
      );

      // 自定义：榜单只留 Apple 在前、网易云在后（网易云仅开飙升榜与新歌榜且飙升在前）
      var cfg = DiscoveryConfig.defaults()
          .reorderChartPlatforms(2, 0) // apple -> 0
          .toggleChartPlatform('qq', false)
          .toggleChartPlatform('tme', false)
          .toggleChartPlatform('soda', false)
          .toggleChartPlatform('shazam', false)
          .toggleChartKind('netease', 'hot', false)
          .reorderChartKinds('netease', 2, 0)
          // 歌单：关闭「全部」，QQ 排网易云前，热门排随机前，关闭精品
          .togglePlaylistProvider('all', false)
          .movePlaylistProvider('qq', -1)
          .reorderPlaylistModes(2, 0) // hot -> 0
          .togglePlaylistMode('highquality', false);
      app.setDiscoveryConfig(cfg);
      await tester.pumpAndSettle();

      // 验证榜单平台 Tab 顺序：Apple Music 在 网易云 左侧，且已关闭平台不渲染
      final appleTab = find.byKey(const ValueKey('browse-tab-apple'));
      final neteaseTab = find.byKey(const ValueKey('browse-tab-netease'));
      expect(appleTab, findsOneWidget);
      expect(neteaseTab, findsOneWidget);
      expect(find.byKey(const ValueKey('browse-tab-qq')), findsNothing);
      expect(
        tester.getTopLeft(appleTab).dx,
        lessThan(tester.getTopLeft(neteaseTab).dx),
      );

      // 验证当前自动落点已切换到 apple
      expect(app.chartProvider, 'apple');

      // 验证歌单广场平台与板块顺序：QQ 在网易云左侧，「全部」已隐藏，「热门」在「随机推荐」左侧
      final qqProvider = find.byKey(const ValueKey('playlist-provider-qq'));
      final neteaseProvider = find.byKey(
        const ValueKey('playlist-provider-netease'),
      );
      expect(find.byKey(const ValueKey('playlist-provider-all')), findsNothing);
      expect(
        tester.getTopLeft(qqProvider).dx,
        lessThan(tester.getTopLeft(neteaseProvider).dx),
      );
      final hotMode = find.byKey(const ValueKey('playlist-mode-hot'));
      final randomMode = find.byKey(const ValueKey('playlist-mode-random'));
      expect(
        tester.getTopLeft(hotMode).dx,
        lessThan(tester.getTopLeft(randomMode).dx),
      );
      expect(
        find.byKey(const ValueKey('playlist-mode-highquality')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('移动端设置入口、子页交互与总开关隐藏导航入口正常无溢出', (tester) async {
      await createApp(
        tester,
        (_) => MusicShell(app: app),
        size: const Size(390, 844),
        platform: TargetPlatform.android,
        initialPage: AppPage.settings,
      );

      // 移动端底栏默认有「榜单」
      expect(find.text('榜单'), findsOneWidget);

      // 设置首页存在「榜单与歌单」分类入口并可推入子页
      await tapKey(tester, 'settings-tab-discovery');
      expect(
        find.byKey(const ValueKey('settings-subpage-discovery')),
        findsOneWidget,
      );

      // 关闭音乐榜单总开关 -> 返回后底栏不再显示「榜单」
      await tapKey(tester, 'discovery-charts-enabled');
      expect(app.discoveryConfig.chartsEnabled, isFalse);

      // 切到歌单广场 Tab 并关闭歌单广场
      await tapKey(tester, 'discovery-manage-tab-playlists');
      await tapKey(tester, 'discovery-playlists-enabled');
      expect(app.discoveryConfig.playlistSquareEnabled, isFalse);

      // 返回设置页，验证底栏不再有「榜单」
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.text('榜单'), findsNothing);

      // 切到发现页，确认「歌单广场」Tab 已隐藏且无异常
      await tester.tap(find.text('发现').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('discover-tab-playlists')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('桌面设置页支持通过拖拽抓手重排榜单平台顺序', (tester) async {
      await createApp(
        tester,
        (context) => Padding(
          padding: const EdgeInsets.all(20),
          child: SettingsPage(app: app, actions: MusicActions(context, app)),
        ),
      );

      await tapKey(tester, 'settings-tab-discovery');
      // 先收起网易云子榜，让平台行紧凑方便精确拖拽
      await tapKey(tester, 'expand-chart-platform-netease');

      final neteaseHandle = find.byKey(
        const ValueKey('drag-chart-platform-netease'),
      );
      final qqHandle = find.byKey(const ValueKey('drag-chart-platform-qq'));
      await tester.ensureVisible(qqHandle);
      await tester.pumpAndSettle();

      final start = tester.getCenter(qqHandle);
      final target = tester.getCenter(neteaseHandle) - const Offset(0, 24);
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 50));
      for (var step = 1; step <= 8; step++) {
        final point = Offset.lerp(start, target, step / 8)!;
        await gesture.moveTo(point);
        await tester.pump(const Duration(milliseconds: 20));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      expect(app.discoveryConfig.enabledChartPlatformIds.first, 'qq');
      expect(tester.takeException(), isNull);
    });

    testWidgets('歌单广场模式/来源回退、清理残留缓存与随机模式守卫', (tester) async {
      await createApp(
        tester,
        (context) => PlaylistSquareBrowsePage(
          app: app,
          actions: MusicActions(context, app),
        ),
        initialPage: AppPage.settings,
      );

      // 预置歌单数据并切到 settings 后禁用 netease -> 应清空残留 playlistSquare.data
      app.playlistSquareProvider = 'netease';
      app.playlistSquare.data = SourcePage(
        [
          CachedExternalPlaylist(
            summary: const CataloguePlaylistSummary(
              provider: 'netease',
              id: 'p1',
              title: '旧网易云歌单',
              creator: 'tester',
              sourceUrl: 'https://music.163.com/playlist?id=p1',
            ),
            origin: 'hot',
            fetchedAt: DateTime(2026),
          ),
        ],
        total: 1,
        page: 1,
        pageSize: 24,
        more: false,
      );
      app.setDiscoveryConfig(
        DiscoveryConfig.defaults().togglePlaylistProvider('netease', false),
      );
      expect(app.playlistSquareProvider, 'all');
      expect(app.playlistSquare.data, isNull);

      // 仅开启 QQ 专属的 'new' 模式 -> 默认自动落到 'qq'，而非锁死在 'all'
      var onlyNew = DiscoveryConfig.defaults();
      for (final mode in defaultPlaylistModeOrder) {
        if (mode != 'new') {
          onlyNew = onlyNew.togglePlaylistMode(mode, false);
        }
      }
      app.setDiscoveryConfig(onlyNew);
      await tester.pumpAndSettle();
      expect(app.playlistSquareProvider, 'qq');
      expect(app.playlistSquareMode, 'new');
      expect(find.byKey(const ValueKey('playlist-square-draw')), findsNothing);

      // 切到不支持 'new' 的 'all' 时，仍保留来源切换 Tab 允许切回 'qq'
      app.configurePlaylistSquare(provider: 'all');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playlist-provider-qq')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('playlist-square-empty-modes-manage')),
        findsOneWidget,
      );

      // 禁用 'random' 后调用 drawRandomPlaylists 不应切换模式
      await app.drawRandomPlaylists(harvest: false);
      expect(app.playlistSquareMode, isNot('random'));

      // 仅开启 'random' 和 'recommend' 时选分类不应强制切到已禁用的 'hot'
      var onlyRandomRecommend = DiscoveryConfig.defaults();
      for (final mode in ['hot', 'highquality', 'new', 'bookmarked']) {
        onlyRandomRecommend = onlyRandomRecommend.togglePlaylistMode(
          mode,
          false,
        );
      }
      app.setDiscoveryConfig(onlyRandomRecommend);
      app.configurePlaylistSquare(
        provider: 'netease',
        category: '华语',
        categoryName: '华语',
      );
      await tester.pumpAndSettle();
      expect(app.playlistSquareMode, isNot('hot'));

      // 禁用全部真实来源 -> cachedPlaylistCount 为 0
      final noneReal = DiscoveryConfig.defaults()
          .togglePlaylistProvider('netease', false)
          .togglePlaylistProvider('qq', false);
      app.setDiscoveryConfig(noneReal);
      await tester.pumpAndSettle();
      expect(app.cachedPlaylistCount, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('导航守卫、历史回退校正、命令面板过滤与榜单精选清理', (tester) async {
      await createApp(
        tester,
        (context) => Builder(
          builder: (ctx) => Center(
            child: FilledButton(
              key: const ValueKey('open-commands'),
              onPressed: () => showDesktopCommands(
                ctx,
                discoveryConfig: app.discoveryConfig,
              ),
              child: const Text('命令'),
            ),
          ),
        ),
        initialPage: AppPage.discover,
      );

      // 模拟榜单加载出错后禁用当前平台 -> 错误应被清空并切到默认榜单
      app.navigate(AppPage.charts);
      app.chartProvider = 'netease';
      app.chartKind = 'hot';
      app.charts.error = '网络错误';
      app.navigate(AppPage.settings);
      app.setDiscoveryConfig(
        DiscoveryConfig.defaults()
            .toggleChartPlatform('netease', false)
            .copyWith(chartsEnabled: false, playlistSquareEnabled: false),
      );
      expect(app.charts.error, isNull);
      expect(app.chartProvider, 'qq');

      // 直接 navigate 到已禁用页面应被拦截
      app.navigate(AppPage.charts);
      expect(app.page, AppPage.settings);
      app.navigate(AppPage.playlistSquare);
      expect(app.page, AppPage.settings);

      // 回退历史不应恢复已禁用的 AppPage.charts
      app.back();
      expect(app.page, AppPage.discover);
      expect(app.chartProvider, 'qq');

      // 命令面板不显示已禁用的「音乐榜单」「歌单广场」
      await tapKey(tester, 'open-commands');
      expect(find.text('音乐榜单'), findsNothing);
      expect(find.text('歌单广场'), findsNothing);
      expect(find.text('发现'), findsOneWidget);
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();

      // 发现页榜单精选：禁用子榜单 netease:hot 后，旧曲目被清理或仅从 netease:new 重抽
      final now = DateTime.now();
      final hotSong = const CatalogueSong(
        provider: 'netease',
        id: 'hot-1',
        title: '热歌榜专属曲目',
        artists: ['歌手A'],
      );
      final newSong = const CatalogueSong(
        provider: 'netease',
        id: 'new-1',
        title: '新歌榜专属曲目',
        artists: ['歌手B'],
      );
      app.chartCache['netease:hot:latest'] = MusicChart(
        provider: 'netease',
        title: '网易云热歌榜',
        songs: [hotSong],
        sourceUrl: 'https://music.163.com/#/discover/toplist?id=3778678',
        fetchedAt: now,
      );
      app.chartCache['netease:new:latest'] = MusicChart(
        provider: 'netease',
        title: '网易云新歌榜',
        songs: [newSong],
        sourceUrl: 'https://music.163.com/#/discover/toplist?id=3779629',
        fetchedAt: now,
      );
      app.setDiscoveryConfig(
        DiscoveryConfig.defaults()
            .toggleChartPlatform('qq', false)
            .toggleChartPlatform('apple', false)
            .toggleChartPlatform('tme', false)
            .toggleChartPlatform('soda', false)
            .toggleChartPlatform('shazam', false)
            .toggleChartKind('netease', 'rising', false),
      );
      app.chartPicks = [
        ChartPick(hotSong, const [(title: '网易云热歌榜', rank: 1)]),
      ];
      app.setDiscoveryConfig(
        app.discoveryConfig.toggleChartKind('netease', 'hot', false),
      );
      expect(app.chartPicks.map((p) => p.song.id).toList(), ['new-1']);

      // 模拟导入备份禁用全部榜单并调用 reloadSettings() -> chartPicks 应被清空
      app.library.setPreference(
        'discoveryConfig',
        app.discoveryConfig.toggleChartPlatform('netease', false).toJson(),
      );
      app.reloadSettings();
      expect(app.chartPicks, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('移动端禁用最后一个榜单平台不劫持页签，且嵌套排序列表不冲突主滚动控制器', (
      tester,
    ) async {
      await createApp(
        tester,
        (_) => MusicShell(app: app),
        size: const Size(390, 844),
        platform: TargetPlatform.android,
        initialPage: AppPage.charts,
      );

      // 切到最后一个平台 shazam
      app.chartProvider = 'shazam';
      app.chartKind = 'hot';
      app.changed();
      await tester.pumpAndSettle();

      // 点击管理按钮打开移动端设置子页，关闭 shazam
      await tapKey(tester, 'charts-manage-button');
      expect(
        find.byKey(const ValueKey('settings-subpage-discovery')),
        findsOneWidget,
      );
      // 检查 PrimaryScrollController 没有附加多个 ScrollPosition
      final subpageContext = tester.element(
        find.byKey(const ValueKey('discovery-chart-platforms-list')),
      );
      final primary = PrimaryScrollController.maybeOf(subpageContext);
      expect(primary?.positions.length ?? 0, lessThanOrEqualTo(1));

      await tapKey(tester, 'toggle-chart-platform-shazam');
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      // 应回退到默认第一平台 netease，而不是被 PageView 缩容劫持到 soda
      expect(app.chartProvider, 'netease');

      // 移动端发现页在「歌单广场」Tab 下关闭再开启歌单广场 -> Tab 与 PageView 保持同步在精选页
      app.navigate(AppPage.discover);
      await tester.pumpAndSettle();
      await tapKey(tester, 'discover-tab-playlists');
      expect(app.discoverTab, 'playlists');

      app.setDiscoveryConfig(
        app.discoveryConfig.copyWith(playlistSquareEnabled: false),
      );
      await tester.pumpAndSettle();
      expect(app.discoverTab, 'featured');

      app.setDiscoveryConfig(
        app.discoveryConfig.copyWith(playlistSquareEnabled: true),
      );
      await tester.pumpAndSettle();
      expect(app.discoverTab, 'featured');
      final pageView = tester.widget<PageView>(
        find.byKey(const ValueKey('discover-mobile-pages')),
      );
      expect(pageView.controller?.page?.round(), 0);
      expect(tester.takeException(), isNull);
    });
  });
}
