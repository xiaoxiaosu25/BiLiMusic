import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/chart_discovery.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/favorite_sync.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/data/search_policy.dart';
import 'package:bilimusic/data/settings.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/account_dialog.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:bilimusic/ui/backup_dialog.dart';
import 'package:bilimusic/ui/choice_dialog.dart';
import 'package:bilimusic/ui/comments_dialog.dart';
import 'package:bilimusic/ui/cover_dialog.dart';
import 'package:bilimusic/ui/desktop_dropdown.dart';
import 'package:bilimusic/ui/dialogs.dart';
import 'package:bilimusic/ui/lyrics_pane.dart';
import 'package:bilimusic/ui/lyrics_settings_dialog.dart';
import 'package:bilimusic/ui/maintenance_page.dart';
import 'package:bilimusic/ui/playback_dialogs.dart';
import 'package:bilimusic/ui/player_widgets.dart';
import 'package:bilimusic/ui/preferences_dialog.dart';
import 'package:bilimusic/ui/public_list_dialog.dart';
import 'package:bilimusic/ui/song_dialog.dart';
import 'package:bilimusic/ui/sync_dialog.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:bilimusic/ui/versions_dialog.dart';
import 'package:bilimusic/ui/welcome_settings.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:bilimusic/validation/favorite_fixture.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, Uint8List;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import 'test_support.dart';

Future<Uint8List> _mobileImageFixture() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 240, 160),
    ui.Paint()..color = const Color(0xFFAC3E27),
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(240, 160);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

class _MobileFakeAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final payload = switch (path) {
      '/x/v2/reply/reply' => {
        'code': 0,
        'data': {
          'page': {'count': 25},
          'replies': [
            {
              'rpid_str': '9001',
              'content': {'message': '展开后的完整楼中楼回复内容，附带分页栏检查窄屏无溢出。'},
              'member': {'uname': '楼中楼回复丁'},
              'like': 42,
              'rcount': 0,
              'ctime': 1700000000,
            },
          ],
        },
      },
      '/x/v3/fav/resource/list' => {
        'code': 0,
        'data': {
          'info': {'title': '移动端测试收藏夹列表', 'attr': 0},
          'medias': [
            {
              'bvid': 'BV1GJ411x7h7',
              'id': 1,
              'title': '公开列表测试曲目一 · 较长标题在窄屏两行展示验证',
              'attr': 0,
              'duration': 195,
              'upper': {'name': '测试歌手甲'},
            },
            {
              'bvid': 'BV1k3411f7mX',
              'id': 2,
              'title': '公开列表测试曲目二 · 独立未入库曲目',
              'attr': 0,
              'duration': 225,
              'upper': {'name': '测试歌手乙'},
            },
          ],
          'has_more': false,
        },
      },
      _ => {
        'code': 0,
        'data': {
          'b_3': 'mock-b3',
          'b_4': 'mock-b4',
          'wbi_img': {
            'img_url': 'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
            'sub_url': 'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        },
      },
    };
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

class _MobileTestSource extends BilibiliClient {
  SourcePage<MediaEntry>? firstPage;
  final requestedPages = <int>[];
  _MobileTestSource()
    : super(http: Dio()..httpClientAdapter = _MobileFakeAdapter());

  @override
  Future<SourcePage<MediaEntry>> creatorVideos(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async => SourcePage([
    MediaEntry(
      ref: const SourceRef('BV1GJ411x7h9', cid: '103'),
      title: '关注 UP 的翻唱',
      uploaderId: mid,
      boardV2: 2020,
    ),
  ], page: page);

  @override
  Future<SourcePage<MediaEntry>> searchVideos(
    String query, {
    int page = 1,
    int pageSize = 30,
    String order = 'totalrank',
    bool musicOnly = true,
    CancelToken? cancelToken,
  }) async {
    requestedPages.add(page);
    if (page == 1 && firstPage != null) return firstPage!;
    return SourcePage(
      const [
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '101'),
          title: '移动端搜索结果一',
          artists: ['歌手甲'],
          duration: Duration(minutes: 3, seconds: 25),
          boardV2: 2017,
        ),
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h8'),
          title: '移动端搜索结果二 · 多分P版本长标题测试文本',
          artists: ['歌手乙'],
          uploader: '测试投稿者',
          duration: Duration(minutes: 4, seconds: 10),
          boardV2: 2017,
        ),
      ],
      total: firstPage?.total ?? 2,
      page: page,
      pageSize: firstPage?.pageSize ?? pageSize,
      more: false,
    );
  }

  @override
  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) async => MediaEntry(
    ref: SourceRef(ref.id, cid: '201'),
    title: '多分P测试视频',
    aid: '1',
    artists: const ['歌手乙'],
    duration: const Duration(minutes: 4, seconds: 10),
    parts: [
      MediaEntry(
        ref: SourceRef(ref.id, cid: '201'),
        title: '第一分P · 录音室版本长标题展示测试',
        aid: '1',
        artists: const ['歌手乙'],
        duration: const Duration(minutes: 4, seconds: 10),
      ),
      MediaEntry(
        ref: SourceRef(ref.id, cid: '202'),
        title: '第二分P · 现场伴奏版',
        aid: '1',
        artists: const ['歌手乙'],
        duration: const Duration(minutes: 4, seconds: 15),
      ),
    ],
  );

  @override
  Future<List<FavoriteFolder>> favoriteFolders(
    String mid, {
    CancelToken? cancelToken,
  }) async => const [FavoriteFolder('501', '默认收藏夹', 1, private: false)];

  @override
  Future<SourcePage<MediaEntry>> favoriteVideos(
    String folderId, {
    int page = 1,
    CancelToken? cancelToken,
  }) async => const SourcePage(
    [
      MediaEntry(
        ref: SourceRef('BV1GJ411x7h8', cid: '201'),
        title: '远端收藏测试视频',
        artists: ['歌手乙'],
        uploader: '测试投稿者',
        duration: Duration(minutes: 4, seconds: 10),
      ),
    ],
    total: 1,
    page: 1,
    pageSize: 20,
  );

  @override
  Future<List<AudioTrack>> tracks(
    SourceRef ref, {
    CancelToken? cancelToken,
  }) async => const [
    AudioTrack(
      id: '30251',
      codec: 'fLaC',
      mimeType: 'audio/flac',
      bitrate: 960000,
      url: 'https://example.invalid/hires',
      sampleRate: 96000,
      bitDepth: 24,
      channels: 2,
    ),
    AudioTrack(
      id: '30280',
      codec: 'mp4a.40.2',
      mimeType: 'audio/mp4',
      bitrate: 192000,
      url: 'https://example.invalid/192k',
      sampleRate: 48000,
      channels: 2,
    ),
  ];

  @override
  Future<QrChallenge> beginQr({
    CancelToken? cancelToken,
  }) async => const QrChallenge(
    'test-qr-key',
    'https://passport.bilibili.com/h5-app/passport/login/scan?qrcode_key=test',
  );

  @override
  Future<QrPoll> pollQr(String key, {CancelToken? cancelToken}) async =>
      const QrPoll('waiting');

  @override
  Future<SourcePage<SourceComment>> comments(
    MediaEntry entry, {
    int page = 1,
    bool newest = false,
    String? cursor,
    CancelToken? cancelToken,
  }) async => SourcePage(
    [
      SourceComment(
        '1001',
        '热评用户甲',
        '这是一条包含楼中楼回复的长评论文本，用来验证 360x800 极窄屏与 1.4 倍字体下的评论卡片与换行排版是否正常。',
        likes: 12345,
        pinned: true,
        publishedText: '2小时前',
        replyCount: 12,
        children: const [
          SourceComment(
            '1002',
            '回复用户乙',
            '预设展示的一条楼中楼子回复，在窄屏卡片流中应保持充足行宽不挤压。',
            likes: 88,
            publishedText: '1小时前',
          ),
        ],
      ),
      const SourceComment(
        '1003',
        '普通用户丙',
        '第二条评论用于检验列表分隔线与滚动效果。',
        likes: 6,
        publishedText: '刚刚',
      ),
    ],
    total: 2,
    page: page,
    pageSize: 20,
  );
}

void main() {
  late AppState app;
  late TestEngine engine;

  Future<void> pumpMobileApp(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    bool withSafePadding = true,
    bool seedPlayback = true,
    String themeMode = 'dark',
    String palette = 'paper',
    FavoriteFixture? favoriteRemote,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    if (withSafePadding) {
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);
    }
    tester.platformDispatcher.textScaleFactorTestValue = textScale;

    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final runtime = base.createTempSync('mobile-ui-');
    final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
    library.setPreference('themeMode', themeMode);
    library.setPreference('palette', palette);
    engine = TestEngine();
    final playback = PlaybackController(
      engine: engine,
      resolver: TestResolver(),
      library: library,
    );
    app = AppState(
      library: library,
      playback: playback,
      source: _MobileTestSource(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
      favoriteRemote: favoriteRemote,
    );
    await app.initialize(loadRemote: false);
    app.chartPicks = [
      for (var i = 1; i <= 8; i++)
        ChartPick(
          CatalogueSong(
            provider: 'netease',
            id: '$i',
            title: '发现榜单曲目 $i · 窄屏标题截断验证',
            artists: ['测试歌手 $i'],
          ),
          [(title: '网易云热歌榜', rank: i)],
        ),
    ];
    app.chartCache['netease:new:latest'] = MusicChart(
      provider: 'netease',
      title: '网易云热歌榜',
      songs: app.chartPicks.map((pick) => pick.song).toList(),
      sourceUrl: 'https://music.163.com/',
      fetchedAt: DateTime.now(),
    );
    app.charts.data = const [
      CatalogueSong(
        id: '100',
        provider: 'netease',
        title: '热歌榜单第一名 · 移动端标题截断验证',
        artists: ['榜单歌手甲'],
        duration: Duration(minutes: 3, seconds: 42),
      ),
      CatalogueSong(
        id: '101',
        provider: 'netease',
        title: '热歌榜单第二名',
        artists: ['榜单歌手乙'],
        duration: Duration(minutes: 4, seconds: 5),
      ),
    ];
    await app.toggleFavorite(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h1', cid: '11'),
        title: '收藏歌曲一',
        artists: ['作者甲'],
        duration: Duration(minutes: 3, seconds: 15),
      ),
    );
    final playlistId = app.library.createPlaylist('通勤歌单');
    app.library.addSelections(playlistId, const [
      LibrarySelection(
        entry: MediaEntry(
          ref: SourceRef('BV1GJ411x7h2', cid: '12'),
          title: '歌单曲目二',
          artists: ['作者乙'],
          duration: Duration(minutes: 3, seconds: 50),
        ),
      ),
    ]);
    if (seedPlayback) {
      await app.playback.playItems([
        PlaybackItem.source(
          const MediaEntry(
            ref: SourceRef('BV1GJ411x7h1', cid: '11'),
            title: '正在播放测试歌曲 · 手机端进度与歌词同步标题',
            aid: '1',
            artists: ['测试歌手甲'],
            duration: Duration(seconds: 100),
          ),
        ),
        PlaybackItem.source(
          const MediaEntry(
            ref: SourceRef('BV1GJ411x7h2', cid: '12'),
            title: '下一首待播歌曲',
            artists: ['测试歌手乙'],
            duration: Duration(seconds: 120),
          ),
        ),
      ]);
      await app.playback.pause();
    }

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
      tester.view.resetPadding();
      tester.view.resetViewPadding();
      tester.view.resetViewInsets();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
  }

  Future<void> tapSettingsCategory(WidgetTester tester, String id) async {
    final tile = find.byKey(ValueKey('settings-tab-$id'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('settings-subpage-$id')), findsOneWidget);
  }

  Future<void> backToSettingsIndex(WidgetTester tester) async {
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-account-card')), findsOneWidget);
  }

  testWidgets('360x800 极窄屏与 1.4x 字体下发现、榜单、音乐库与设置无溢出', (tester) async {
    await pumpMobileApp(tester, size: const Size(360, 800), textScale: 1.4);

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(BottomPlayer), findsOneWidget);
    final discoverCard1 = find.textContaining('发现榜单曲目 1');
    final discoverCard2 = find.textContaining('发现榜单曲目 2');
    final discoverCard3 = find.textContaining('发现榜单曲目 3');
    expect(discoverCard1, findsOneWidget);
    expect(discoverCard2, findsOneWidget);
    expect(discoverCard3, findsOneWidget);
    final rect1 = tester.getRect(discoverCard1);
    final rect2 = tester.getRect(discoverCard2);
    final rect3 = tester.getRect(discoverCard3);
    expect(rect2.top, greaterThan(rect1.bottom));
    expect(rect2.left, closeTo(rect1.left, 2));
    expect(rect3.top, greaterThan(rect2.bottom));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('榜单').last);
    await tester.pumpAndSettle();
    expect(app.page, AppPage.charts);
    expect(find.textContaining('热歌榜单第一名'), findsOneWidget);
    await tester.tap(find.byTooltip('热歌榜单第一名 · 移动端标题截断验证 的更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('立即播放'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('音乐库').last);
    await tester.pumpAndSettle();
    expect(app.page, AppPage.library);
    expect(find.byKey(const ValueKey('library-hub-favorites')), findsOneWidget);
    expect(find.byKey(const ValueKey('library-hub-follows')), findsOneWidget);
    expect(find.text('登录 B站账号'), findsNothing);
    expect(find.text('收藏夹同步'), findsNothing);
    expect(find.text('导入与导出'), findsNothing);
    expect(find.text('歌曲管理'), findsNothing);
    expect(find.textContaining('通勤歌单'), findsOneWidget);
    await tester.tap(find.textContaining('通勤歌单'));
    await tester.pumpAndSettle();
    expect(app.page, AppPage.playlist);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('歌单曲目二'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('library-manage')));
    await tester.pumpAndSettle();
    expect(find.text('歌单改名'), findsOneWidget);
    expect(find.text('导入 / 导出'), findsNothing);
    expect(find.text('歌曲管理'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(app.page, AppPage.library);
    expect(find.byType(NavigationBar), findsOneWidget);

    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    expect(app.page, AppPage.settings);
    final account = find.byKey(const ValueKey('settings-account-card'));
    var previousY = tester.getTopLeft(account).dy;
    for (final category in [
      'bilibili',
      'playback',
      'desktop-lyrics',
      'appearance',
      'welcome',
      'local-data',
      'about',
    ]) {
      final tile = find.byKey(ValueKey('settings-tab-$category'));
      expect(tile, findsOneWidget);
      final y = tester.getTopLeft(tile).dy;
      expect(y, greaterThan(previousY));
      previousY = y;
    }
    expect(find.text('音质与当前音轨'), findsNothing);
    expect(find.text('显示歌词翻译'), findsNothing);
    await tapSettingsCategory(tester, 'playback');
    expect(find.text('音质与当前音轨'), findsOneWidget);
    await backToSettingsIndex(tester);
    await tapSettingsCategory(tester, 'desktop-lyrics');
    expect(find.text('减少动效'), findsNothing);
    expect(find.text('显示歌词翻译'), findsOneWidget);
    await backToSettingsIndex(tester);
    await tapSettingsCategory(tester, 'bilibili');
    expect(find.text('管理收藏夹关联'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings-bilibili-source')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('B站'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('390x844 全屏搜索在软键盘弹出时不遮挡输入且无溢出', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));

    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();

    final input = find.byKey(const ValueKey('desktop-search-input'));
    expect(input, findsOneWidget);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(BottomPlayer), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.enterText(input, '测试关键词');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(app.query, '测试关键词');
    expect(tester.takeException(), isNull);

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('移动端搜索结果一'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('412x915 与横屏下正在播放、歌词切换、队列与播放设置弹层同步', (tester) async {
    await pumpMobileApp(tester, size: const Size(412, 915));

    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsOneWidget);
    expect(
      find.byKey(const ValueKey('playing-source-context')),
      findsOneWidget,
    );
    expect(find.text('正在播放'), findsNothing);
    expect(find.textContaining('正在播放测试歌曲'), findsOneWidget);

    await tester.tap(find.text('歌词').last);
    await tester.pumpAndSettle();
    expect(app.immersive, isTrue);
    expect(find.byType(LyricsPane), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-light-toolbar')), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('封面').last);
    await tester.pumpAndSettle();
    expect(app.immersive, isFalse);

    await tester.tap(find.byTooltip('继续播放').last);
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.playback.wantsPlaying, isTrue);
    expect(app.playback.playing, isTrue);
    await app.playback.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.text('定时'));
    await tester.pumpAndSettle();
    expect(find.text('睡眠定时'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sleep-preset-30')));
    await tester.pumpAndSettle();
    expect(app.playback.sleep.active, isTrue);
    Navigator.of(tester.element(find.text('睡眠定时'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多播放选项').last);
    await tester.pumpAndSettle();
    expect(find.text('音质与音轨'), findsOneWidget);
    await tester.tap(find.text('音质与音轨'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-quality-sheet')), findsOneWidget);
    expect(find.text('默认音质偏好'), findsOneWidget);
    expect(find.text('当前曲音轨'), findsOneWidget);
    Navigator.of(
      tester.element(find.byKey(const ValueKey('mobile-quality-sheet'))),
    ).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('队列 ('));
    await tester.pumpAndSettle();
    expect(find.text('播放队列'), findsOneWidget);
    expect(find.text('下一首待播歌曲'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭队列'));
    await tester.pumpAndSettle();

    // Rotate to short landscape (800x400) while inside PlayingPage
    tester.view.physicalSize = const Size(800, 400);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('PopScope 返回栈逐层关闭歌词、模态播放页与二级详情页', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));

    expect(find.byTooltip('音乐库与关注'), findsNothing);
    await tester.tap(find.text('音乐库').last);
    await tester.pumpAndSettle();
    expect(app.page, AppPage.library);

    await tester.tap(find.text('我的关注'));
    await tester.pumpAndSettle();
    expect(app.page, AppPage.follows);
    expect(find.byType(NavigationBar), findsNothing);

    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsOneWidget);
    await tester.tap(find.text('歌词').last);
    await tester.pumpAndSettle();
    expect(app.immersive, isTrue);

    // 1. Back exits immersive lyrics -> cover
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.immersive, isFalse);
    expect(find.byType(PlayingPage), findsOneWidget);

    // 2. Back pops modal PlayingPage -> follows subpage
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsNothing);
    expect(app.page, AppPage.follows);

    // 3. Back exits follows subpage -> library root tab
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.page, AppPage.library);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('移动端搜索历史、底部选择器 Sheet 与播放页封面歌词左右滑动切换', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));

    // 1. 搜索记录在清空关键词后展示并可一键重搜
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('desktop-search-input'));
    await tester.enterText(input, '测试关键词');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('移动端搜索结果一'), findsOneWidget);

    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();
    expect(find.text('搜索历史'), findsOneWidget);
    expect(find.text('测试关键词'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();

    // 2. 榜单页底部 Sheet 排序/榜单选择器替代桌面下拉框
    await tester.tap(find.text('榜单').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('热歌榜'));
    await tester.pumpAndSettle();
    expect(find.text('选择榜单'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();

    // 3. 播放页左右滑动切换封面与歌词
    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();
    expect(app.immersive, isFalse);
    await tester.drag(find.byType(PageView).last, const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(app.immersive, isTrue);
    expect(find.byType(LyricsPane), findsOneWidget);
    expect(find.byKey(const ValueKey('lyrics-light-toolbar')), findsNothing);
    await tester.drag(find.byType(PageView).last, const Offset(320, 0));
    await tester.pumpAndSettle();
    expect(app.immersive, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 1.4x 下播放版本、分 P 底部 Sheet、评论与楼中楼卡片流无溢出且热区达标', (
    tester,
  ) async {
    await pumpMobileApp(
      tester,
      size: const Size(360, 800),
      textScale: 1.4,
      themeMode: 'light',
      palette: 'paper',
    );

    final song = app.library.managedSongs().first;
    final shell = tester.element(find.byType(MusicShell));

    // 1. 播放版本弹窗（含试听区按钮 >=44dp、搜索、选择分 P mobileSheet）
    final versionsFuture = showPlaybackVersions(shell, app, songId: song.id);
    await tester.pumpAndSettle();
    expect(find.byType(PlaybackVersionsDialog), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('versions-play-toggle'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('versions-done'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('versions-search-other')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    await tester.tap(find.text('搜索').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('移动端搜索结果二'), findsOneWidget);
    final saveVersionBtn = find.text('保存版本').last;
    await tester.ensureVisible(saveVersionBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveVersionBtn);
    await tester.pumpAndSettle();
    expect(find.text('选择分 P'), findsOneWidget);
    await tester.tap(find.textContaining('第一分P'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('versions-done')));
    await tester.pumpAndSettle();
    await versionsFuture;

    // 2. 评论区与楼中楼回复（mobileSheet 底部 Sheet + 展开回复分页）
    final commentsFuture = showPlayingComments(shell, app);
    await tester.pumpAndSettle();
    expect(find.byType(CommentsDialog), findsOneWidget);
    expect(find.textContaining('热评用户甲'), findsOneWidget);
    expect(find.textContaining('回复用户乙'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('comments-refresh'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(tester.takeException(), isNull);

    final repliesBtn = find.byKey(const ValueKey('comment-replies-1001'));
    await tester.ensureVisible(repliesBtn);
    await tester.pumpAndSettle();
    await tester.tap(repliesBtn);
    await tester.pumpAndSettle();
    expect(find.text('收起回复'), findsOneWidget);
    expect(find.text('楼中楼回复丁'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('收起回复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await commentsFuture;
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 1.4x 下歌曲编辑、公开列表批量预览、偏好与整理页在软键盘弹出时无溢出', (tester) async {
    await pumpMobileApp(
      tester,
      size: const Size(360, 800),
      textScale: 1.4,
      themeMode: 'light',
      palette: 'paper',
    );

    final song = app.library.managedSongs().first;
    final shell = tester.element(find.byType(MusicShell));

    // 1. 歌曲详情编辑 + 版本管理 ActionSheet + 版本资料 mobileSheet
    final songFuture = showSongEditor(shell, app, song.id);
    await tester.pumpAndSettle();
    expect(find.text('歌曲资料与版本'), findsOneWidget);
    expect(
      tester
          .getSize(
            find.ancestor(
              of: find.text('保存歌曲'),
              matching: find.byType(FilledButton),
            ),
          )
          .height,
      greaterThanOrEqualTo(44),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('版本管理'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(MusicDialog),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('版本管理').first);
    await tester.pumpAndSettle();
    expect(find.text('修改版本资料'), findsOneWidget);
    await tester.tap(find.text('修改版本资料'));
    await tester.pumpAndSettle();
    expect(find.text('版本资料'), findsOneWidget);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    await songFuture;

    // 2. 公开列表批量预览 + 新建歌单 + 软键盘避让
    final publicFuture = showPublicListDialog(
      shell,
      app,
      input: 'https://space.bilibili.com/100/favlist?fid=501',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('public-list-read')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('public-list-summary')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('public-list-confirm'))).height,
      greaterThanOrEqualTo(44),
    );
    final targetDropdown = find.byKey(
      const ValueKey('public-list-target-favorites'),
    );
    await tester.scrollUntilVisible(
      targetDropdown,
      200,
      scrollable: find
          .descendant(
            of: find.byType(MusicDialog),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(targetDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建歌单').last);
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消添加'));
    await tester.pumpAndSettle();
    await publicFuture;

    // 3. 搜索与自动选歌（原生二级设置页 + 即时保存）
    final prefFuture = showBrowsePreferences(shell, app);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-preferences-page')),
      findsOneWidget,
    );
    expect(find.text('搜索与自动选歌'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('返回').last);
    await tester.pumpAndSettle();
    await prefFuture;

    // 4. 歌曲资料整理页（软键盘 + 底部批量整理 Sheet + 归组建议）
    app.navigate(AppPage.songs);
    await tester.pumpAndSettle();
    expect(find.byType(MaintenancePage), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    final firstCheckbox = find.byType(Checkbox).first;
    await tester.ensureVisible(firstCheckbox);
    await tester.pumpAndSettle();
    await tester.tap(firstCheckbox);
    await tester.pumpAndSettle();
    final batchSheetBtn = find.byKey(const ValueKey('maintenance-batch-sheet'));
    await tester.ensureVisible(batchSheetBtn);
    await tester.pumpAndSettle();
    await tester.tap(batchSheetBtn);
    await tester.pumpAndSettle();
    expect(find.text('预览删除选中版本'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('paper-light 与 600x960 平板下封面裁剪、备份与收藏夹同步预览无溢出', (tester) async {
    final remote = FavoriteFixture()..seed([1]);
    await pumpMobileApp(
      tester,
      size: const Size(600, 960),
      themeMode: 'light',
      palette: 'paper',
      favoriteRemote: remote,
    );

    final bytes = (await tester.runAsync(_mobileImageFixture))!;
    final shell = tester.element(find.byType(MusicShell));
    final playlist = app.library.playlists().single;
    app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h9', cid: '301'),
        title: '歌曲封面候选一 · 平板三列高度自适应验证',
        artists: ['封面歌手'],
        duration: Duration(minutes: 3),
        artwork: 'data:image/png;base64,',
      ),
      targetSongId: app.library.managedSongs().first.id,
    );

    // 1. 封面裁剪（600x960 平板与 360x800 1.4x 触控裁剪 + 缩放滑条）
    final coverFuture = showCoverEditor(
      shell,
      app,
      playlist: playlist,
      initialImage: bytes,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cover-crop-preview')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('cover-zoom'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('cover-save'))).height,
      greaterThanOrEqualTo(44),
    );
    await tester.timedDrag(
      find.byKey(const ValueKey('cover-crop-preview')),
      const Offset(-30, -20),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cover-mode-songs')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 切换到 360x800 1.4x 检验封面歌曲网格与裁剪滑条百分比不换行溢出
    tester.view.physicalSize = const Size(360, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('cover-mode-upload')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    await coverFuture;

    // 2. 备份弹窗（紧凑卡片式影响摘要）
    final backupFuture = showBackupDialog(shell, app);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('backup-export')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('backup-close'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('backup-close')));
    await tester.pumpAndSettle();
    await backupFuture;

    // 3. 收藏夹同步弹窗与关联影响预览（360x800 单列映射）
    final syncService = FavoriteSync(app.library, remote);
    addTearDown(syncService.close);
    final syncFuture = showSyncDialog(shell, app, service: syncService);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sync-read-folders')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sync-read-folders')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sync-new-preview')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sync-new-preview')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('关联影响预览'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消／关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭').last);
    await tester.pumpAndSettle();
    await syncFuture;
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android 生命周期 paused/resumed 保持后台播放并恢复前台 Ticker 与 UI 状态', (
    tester,
  ) async {
    await pumpMobileApp(tester, size: const Size(390, 844));
    await app.playback.resume();
    await tester.pump();
    expect(app.windowVisible, isTrue);
    expect(app.playback.playing, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(app.windowVisible, isFalse);
    expect(app.playback.playing, isTrue);
    expect(
      app.library.preference<Map<String, dynamic>?>('queue', null),
      isNotNull,
    );

    await app.playback.next();
    await tester.pump();
    expect(app.playback.title, '下一首待播歌曲');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(app.windowVisible, isTrue);
    expect(app.playback.playing, isTrue);
    expect(
      find.descendant(
        of: find.byType(BottomPlayer),
        matching: find.text('下一首待播歌曲'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 极窄屏下搜索底栏与主界面一致，可进入播放页与歌词且无溢出', (tester) async {
    await pumpMobileApp(tester, size: const Size(360, 800));

    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();

    final searchPlayer = find.byKey(const ValueKey('search-mobile-player'));
    expect(searchPlayer, findsOneWidget);
    await tester.tap(
      find.descendant(of: searchPlayer, matching: find.byTooltip('打开正在播放')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('歌词').last);
    await tester.pumpAndSettle();
    expect(app.immersive, isTrue);
    expect(tester.takeException(), isNull);

    Navigator.of(tester.element(find.byType(PlayingPage))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-search-input')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 极窄屏播放器更多选项支持底部音量抽屉且无溢出', (tester) async {
    await pumpMobileApp(tester, size: const Size(360, 800));

    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多播放选项').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('播放器音量'));
    await tester.tap(find.text('播放器音量'));
    await tester.pumpAndSettle();

    expect(find.text('播放器音量'), findsOneWidget);
    expect(find.byTooltip('静音'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Slider && w.max == 1.0),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('静音'));
    await tester.pumpAndSettle();
    expect(app.playback.volume, 0);
    expect(find.byTooltip('取消静音'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    expect(find.text('播放器音量'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 1.4x 下发现、榜单、收藏与关注页移动端操作栏对齐且热区达标', (tester) async {
    await pumpMobileApp(tester, size: const Size(360, 800), textScale: 1.4);

    // 1. 发现页：换一批与播放全部保持可触达。
    final discoverPlayAll = find.ancestor(
      of: find.text('播放全部'),
      matching: find.byType(OutlinedButton),
    );
    final discoverRefresh = find.ancestor(
      of: find.text('换一批'),
      matching: find.byType(FilledButton),
    );
    expect(discoverPlayAll, findsOneWidget);
    expect(discoverRefresh, findsOneWidget);
    expect(
      tester.getCenter(discoverPlayAll).dy,
      closeTo(tester.getCenter(discoverRefresh).dy, 2),
    );
    expect(tester.getSize(discoverPlayAll).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(discoverRefresh).height, greaterThanOrEqualTo(44));
    await tester.tap(discoverRefresh);
    await tester.pumpAndSettle();
    expect(app.library.chartDrawHistory(), hasLength(8));
    expect(tester.takeException(), isNull);

    app.library.setFollow(const Creator('42', '测试 UP'), true);
    await app.loadFollowUpdates();
    await tester.pumpAndSettle();
    final discoverScroll = find.descendant(
      of: find.byKey(const PageStorageKey('discover-desktop')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('关注 UP 的翻唱'),
      200,
      scrollable: discoverScroll,
    );
    expect(find.text('关注精选'), findsOneWidget);
    expect(find.text('关注 UP 的翻唱'), findsOneWidget);
    final followDraw = find.byKey(const ValueKey('follow-discovery-draw'));
    await tester.ensureVisible(followDraw);
    await tester.pumpAndSettle();
    expect(tester.getSize(followDraw).height, greaterThanOrEqualTo(44));
    await tester.tap(followDraw);
    await tester.pumpAndSettle();
    expect(app.library.followDrawHistory().values.single.count, 2);
    expect(tester.takeException(), isNull);

    // 2. 榜单页：播放全部、榜单选择器与刷新按钮在同一水平操作栏
    await tester.tap(find.text('榜单').last);
    await tester.pumpAndSettle();
    final chartPlay = find.byKey(const ValueKey('play-chart-all'));
    final chartRefresh = find.byKey(const ValueKey('refresh-chart'));
    expect(
      tester.getCenter(chartPlay).dy,
      closeTo(tester.getCenter(chartRefresh).dy, 2),
    );
    expect(tester.getSize(chartPlay).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(chartRefresh).height, greaterThanOrEqualTo(44));
    await tester.tap(find.byKey(const ValueKey('browse-tab-qq')));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(chartPlay).dy,
      closeTo(tester.getCenter(chartRefresh).dy, 2),
    );
    expect(tester.takeException(), isNull);

    // 3. 收藏/歌单页：播放全部与管理按钮在统一通栏操作行，且排序与搜索按钮对齐
    await tester.tap(find.text('音乐库').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-hub-favorites')));
    await tester.pumpAndSettle();
    final libPlay = find.byKey(const ValueKey('library-play-all'));
    final libManage = find.byKey(const ValueKey('library-manage'));
    expect(
      tester.getCenter(libPlay).dy,
      closeTo(tester.getCenter(libManage).dy, 2),
    );
    expect(tester.getSize(libPlay).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(libManage).height, greaterThanOrEqualTo(44));
    expect(tester.takeException(), isNull);

    // 4. 我的关注页：添加关注与最近更新操作栏无溢出
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-hub-follows')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-follow')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('browse-tab-updates')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('follow-play-page')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x800 1.4x 下榜单出处与窄屏搜索加载更多无溢出', (tester) async {
    await pumpMobileApp(tester, size: const Size(360, 800), textScale: 1.4);
    expect(find.textContaining('网易云热歌榜 #1'), findsAtLeastNWidgets(1));
    expect(tester.takeException(), isNull);

    app.userSearch = false;
    (app.source as _MobileTestSource).firstPage = SourcePage(
      [
        const MediaEntry(
          ref: SourceRef('BV1GJ411x7h1', cid: '11'),
          title: '窄屏搜索分页测试曲目',
          artists: ['测试歌手'],
          duration: Duration(minutes: 3),
          boardV2: 2017,
        ),
      ],
      page: 1,
      pageSize: 30,
      total: 40,
      more: true,
    );
    await app.search('许嵩');
    await tester.pumpAndSettle();
    expect(find.text('加载更多'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 1：Android 水波纹、真 BottomSheet、48dp 热区、迷你条滑动与模式单点切换', (
    tester,
  ) async {
    // 1. 桌面端禁用 splash，Android 端恢复 M3 水波纹
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(
      musicTheme('paper', Brightness.light).splashFactory,
      NoSplash.splashFactory,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(
      musicTheme('paper', Brightness.light).splashFactory,
      isNot(NoSplash.splashFactory),
    );
    debugDefaultTargetPlatformOverride = null;

    await pumpMobileApp(tester, size: const Size(390, 844));
    final shell = tester.element(find.byType(MusicShell));

    // 2. 迷你条仅保留播放/暂停 + 队列（无下一首），48dp 热区 + 8dp 间距，左右滑跟手切歌
    final miniBar = find.byType(BottomPlayer);
    final miniPlay = find.descendant(
      of: miniBar,
      matching: find.byType(PlayButton),
    );
    final miniQueue = find.descendant(
      of: miniBar,
      matching: find.byTooltip('播放队列'),
    );
    expect(miniPlay, findsOneWidget);
    expect(miniQueue, findsOneWidget);
    expect(
      find.descendant(of: miniBar, matching: find.byTooltip('下一首')),
      findsNothing,
    );
    expect(tester.getSize(miniPlay).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(miniPlay).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(miniQueue).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(miniQueue).height, greaterThanOrEqualTo(48));
    expect(
      tester.getTopLeft(miniQueue).dx - tester.getTopRight(miniPlay).dx,
      greaterThanOrEqualTo(8),
    );

    expect(app.playback.title, contains('正在播放测试歌曲'));
    await tester.drag(
      find.descendant(of: miniBar, matching: find.byTooltip('打开正在播放')),
      const Offset(-120, 0),
    );
    await tester.pumpAndSettle();
    expect(app.playback.title, '下一首待播歌曲');

    await tester.drag(
      find.descendant(of: miniBar, matching: find.byTooltip('打开正在播放')),
      const Offset(120, 0),
    );
    await tester.pumpAndSettle();
    expect(app.playback.title, contains('正在播放测试歌曲'));

    // 3. 队列中 48dp 拖拽手柄与 PlaybackModeButton 单击直接循环切换模式
    await tester.tap(miniQueue);
    await tester.pumpAndSettle();
    final firstDragHandle = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('queue-drag:'),
    );
    expect(firstDragHandle, findsWidgets);
    expect(
      tester.getSize(firstDragHandle.first).width,
      greaterThanOrEqualTo(48),
    );
    expect(
      tester.getSize(firstDragHandle.first).height,
      greaterThanOrEqualTo(48),
    );

    expect(app.playback.queue.mode, PlayMode.sequence);
    await tester.tap(find.byType(PlaybackModeButton));
    await tester.pumpAndSettle();
    expect(app.playback.queue.mode, PlayMode.listLoop);
    expect(find.text('已切换为列表循环'), findsOneWidget);

    await tester.tap(find.byType(PlaybackModeButton));
    await tester.pumpAndSettle();
    expect(app.playback.queue.mode, PlayMode.singleLoop);
    expect(find.text('已切换为单曲循环'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭队列'));
    await tester.pumpAndSettle();

    // 4. DesktopChoiceDialog 与 MusicDialog(mobileSheet: true) 使用真 ModalBottomSheetRoute 并支持下拉关闭
    final playlistFuture = choosePlaylist(shell, app);
    await tester.pumpAndSettle();
    final playlistSheet = find.byType(DesktopChoiceDialog);
    expect(playlistSheet, findsOneWidget);
    final playlistTitle = find.descendant(
      of: playlistSheet,
      matching: find.text('加入歌单'),
    );
    expect(playlistTitle, findsOneWidget);
    expect(
      ModalRoute.of(tester.element(playlistTitle)),
      isA<ModalBottomSheetRoute<dynamic>>(),
    );
    await tester.drag(playlistTitle, const Offset(0, 420));
    await tester.pumpAndSettle();
    expect(await playlistFuture, isNull);
    expect(playlistSheet, findsNothing);

    final sleepFuture = showSleepDialog(shell, app);
    await tester.pumpAndSettle();
    expect(find.text('睡眠定时'), findsOneWidget);
    expect(
      ModalRoute.of(tester.element(find.text('睡眠定时'))),
      isA<ModalBottomSheetRoute<dynamic>>(),
    );
    await tester.drag(find.text('睡眠定时'), const Offset(0, 500));
    await tester.pumpAndSettle();
    await sleepFuture;
    expect(find.text('睡眠定时'), findsNothing);

    // 5. showMobileActionSheet 支持分组小标题且移除右上冗余关闭按钮
    final actionFuture = showMobileActionSheet(
      shell,
      title: '测试动作抽屉',
      actions: const [
        RowAction.section('播放相关'),
        RowAction('play', '立即播放', PhosphorIconsRegular.play),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('播放相关'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsNothing);
    await tester.drag(find.text('测试动作抽屉'), const Offset(0, 360));
    await tester.pumpAndSettle();
    expect(await actionFuture, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 1：行内分 P 按钮 48dp 热区与 3 处成功提示不再走错误样式', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));
    final shell = tester.element(find.byType(MusicShell));

    // 1. 分 P 弹窗收藏与加入歌单成功提示走正常状态通道而非错误红字
    const multiPartEntry = MediaEntry(
      ref: SourceRef('BV1GJ411x7h8', cid: '201'),
      title: '第一分P',
      videoTitle: '多分P测试视频',
      artists: ['歌手乙'],
      duration: Duration(minutes: 4, seconds: 10),
      parts: [
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h8', cid: '201'),
          title: '第一分P',
          artists: ['歌手乙'],
          duration: Duration(minutes: 4, seconds: 10),
        ),
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h8', cid: '202'),
          title: '第二分P',
          artists: ['歌手乙'],
          duration: Duration(minutes: 4, seconds: 15),
        ),
      ],
    );
    final partsFuture = showPartsDialog(shell, app, multiPartEntry);
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏所选'));
    await tester.pumpAndSettle();
    expect(find.text('已收藏 1 首歌曲'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ResourceNotice),
        matching: find.byIcon(PhosphorIconsRegular.checkCircle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ResourceNotice),
        matching: find.byIcon(PhosphorIconsRegular.info),
      ),
      findsNothing,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(MusicDialog),
        matching: find.text('加入歌单'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('通勤歌单'));
    await tester.pumpAndSettle();
    expect(find.text('已加入歌单'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ResourceNotice),
        matching: find.byIcon(PhosphorIconsRegular.checkCircle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ResourceNotice),
        matching: find.byIcon(PhosphorIconsRegular.info),
      ),
      findsNothing,
    );

    await tester.tap(find.byTooltip('关闭').first);
    await tester.pumpAndSettle();
    await partsFuture;

    // 2. B站收藏夹导入本地成功提示走正常状态通道而非错误红字
    app.account = const AccountInfo('42', '测试账号', null);
    final remoteFuture = showRemoteFavorites(shell, app);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入到我的收藏'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已导入 1 首，歌单中重复歌曲已跳过'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ResourceNotice),
        matching: find.byIcon(PhosphorIconsRegular.checkCircle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ResourceNotice),
        matching: find.byIcon(PhosphorIconsRegular.info),
      ),
      findsNothing,
    );
    expect(find.text('重试'), findsNothing);
    await tester.tap(find.byTooltip('关闭').first);
    await tester.pumpAndSettle();
    await remoteFuture;

    // 3. 全局搜索结果中的分 P 按钮在移动端满足 48dp 触控热区且无溢出
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('desktop-search-input'));
    await tester.enterText(input, '分P测试');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final partsButton = find.ancestor(
      of: find.textContaining('分 P').first,
      matching: find.byType(TextButton),
    );
    expect(partsButton, findsOneWidget);
    expect(tester.getSize(partsButton).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(partsButton).width, greaterThanOrEqualTo(48));
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('迷你播放器上滑展开、反向甩动取消不误切歌、队列抽屉模式提示可见与横屏无溢出及水波纹', (tester) async {
    await pumpMobileApp(
      tester,
      size: const Size(390, 844),
      seedPlayback: false,
    );
    const e1 = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '101'),
      title: '第一首测试曲',
      artists: ['歌手甲'],
      duration: Duration(minutes: 3),
    );
    const e2 = MediaEntry(
      ref: SourceRef('BV1k3411f7mX', cid: '102'),
      title: '第二首测试曲',
      artists: ['歌手乙'],
      duration: Duration(minutes: 4),
    );
    await app.playback.playItems([
      PlaybackItem(title: e1.title, artists: e1.artists, entry: e1),
      PlaybackItem(title: e2.title, artists: e2.artists, entry: e2),
    ]);
    await app.playback.pause();
    await tester.pumpAndSettle();

    // 1. 迷你播放器向左拖过阈值后向右甩取消，不应误切到第二首
    final miniFinder = find.text('第一首测试曲').first;
    final start = tester.getCenter(miniFinder);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(-70, 0));
    await tester.pump();
    await gesture.moveBy(
      const Offset(18, 0),
      timeStamp: const Duration(milliseconds: 16),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(app.playback.queue.current?.value.title, '第一首测试曲');

    // 2. 迷你播放器上滑展开全屏播放页
    await tester.fling(miniFinder, const Offset(0, -120), 600);
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsOneWidget);

    // 3. 窄横屏带刘海安全区下全屏播放页控制行无水平溢出
    tester.view.physicalSize = const Size(568, 320);
    tester.view.padding = const FakeViewPadding(left: 48, right: 48);
    tester.view.viewPadding = const FakeViewPadding(left: 48, right: 48);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '窄横屏刘海播放页控制行不溢出');

    // 4. 切回竖屏并打开移动端队列抽屉，点击播放模式按钮应通过顶层 Overlay 显示反馈，且旋转横屏不溢出
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('队列'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(QueuePane),
        matching: find.byType(PlaybackModeButton),
      ),
    );
    await tester.pump();
    expect(find.text('已切换为列表循环'), findsOneWidget);

    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '队列抽屉横屏切换不溢出');

    // 5. Android 横屏 (>760px) 保持 M3 触控水波纹，不强置透明 overlayColor
    final buttonStyle = desktopControlFeedback(
      tester.element(find.byType(QueuePane)),
      desktopIconStyle(size: 48),
    );
    expect(
      buttonStyle.overlayColor?.resolve({WidgetState.pressed}),
      isNot(Colors.transparent),
    );

    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 2：播放页来源上下文、左对齐标题与常驻收藏、简明音质与激活态胶囊、结构化曲目详情 Sheet', (
    tester,
  ) async {
    expect(
      compactQualityBadge(
        const AudioTrack(
          id: '30251',
          codec: 'fLaC',
          mimeType: 'audio/flac',
          bitrate: 960000,
          url: 'https://example.invalid/hires',
          sampleRate: 96000,
          bitDepth: 24,
        ),
      ),
      'Hi-Res',
    );
    expect(
      compactQualityBadge(
        const AudioTrack(
          id: '30250',
          codec: 'flac',
          mimeType: 'audio/flac',
          bitrate: 780000,
          url: 'https://example.invalid/flac',
          sampleRate: 44100,
          bitDepth: 16,
        ),
      ),
      '无损',
    );
    expect(
      compactQualityBadge(
        const AudioTrack(
          id: '30280',
          codec: 'mp4a.40.2',
          mimeType: 'audio/mp4',
          bitrate: 320000,
          url: 'https://example.invalid/hq',
        ),
      ),
      'HQ',
    );
    expect(
      compactQualityBadge(
        const AudioTrack(
          id: '30232',
          codec: 'mp4a.40.2',
          mimeType: 'audio/mp4',
          bitrate: 192000,
          url: 'https://example.invalid/192k',
        ),
      ),
      '192k',
    );
    expect(compactQualityBadge(null), '标准');

    await pumpMobileApp(
      tester,
      size: const Size(390, 844),
      seedPlayback: false,
    );
    final playlist = app.library.playlists().single;
    final member = app.library.members(playlist.id).single;
    final song = app.library.song(member.songId)!;
    final playlistItem = PlaybackItem(
      title: '分 P 名称 · 现场版',
      artists: song.artists,
      songId: song.id,
      playlistMemberId: member.id,
      entry: const MediaEntry(
        ref: SourceRef('BV1GJ411x7h2', cid: '12'),
        title: '分 P 名称 · 现场版',
        videoTitle: '完整视频标题 · 通勤巡演精选',
        artists: ['作者乙'],
        uploader: '测试音乐 UP',
        uploaderId: '7788',
        duration: Duration(seconds: 210),
      ),
    );
    await app.playback.playItems([playlistItem]);
    await app.playback.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();

    // 1. 顶栏展示来源上下文，不再展示重复的「正在播放 · N 首音乐」
    expect(find.text('来自歌单 · 通勤歌单'), findsOneWidget);
    expect(find.text('正在播放'), findsNothing);
    expect(find.textContaining('首音乐'), findsNothing);

    // 2. 左对齐大标题 + 右侧常驻 48dp 收藏心形
    final titleFinder = find.byKey(const ValueKey('playing-title'));
    final favoriteFinder = find.byKey(const ValueKey('playing-favorite'));
    expect(titleFinder, findsOneWidget);
    expect(favoriteFinder, findsOneWidget);
    expect(tester.getSize(favoriteFinder).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(favoriteFinder).height, greaterThanOrEqualTo(48));
    expect(
      tester.getTopLeft(favoriteFinder).dx,
      greaterThan(tester.getTopLeft(titleFinder).dx),
    );
    final entry = app.playback.committed!.entry!;
    final beforeFavorite = app.library.isSourceFavorite(entry.ref);
    await tester.tap(favoriteFinder);
    await tester.pumpAndSettle();
    expect(app.library.isSourceFavorite(entry.ref), !beforeFavorite);

    // 3. 简明音质徽章 + 激活时显性展示的倍速与睡眠定时倒计时胶囊
    final qualityBadge = find.byKey(const ValueKey('playing-current-quality'));
    expect(qualityBadge, findsOneWidget);
    expect(
      find.descendant(of: qualityBadge, matching: find.text('标准')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: qualityBadge, matching: find.textContaining('kbps')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('playing-rate-pill')), findsNothing);
    expect(find.byKey(const ValueKey('playing-sleep-pill')), findsNothing);

    await app.playback.setRate(1.25);
    app.playback.setSleepDuration(
      const Duration(minutes: 30),
      SleepAction.pause,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('playing-rate-pill')), findsOneWidget);
    expect(find.text('1.25×'), findsOneWidget);
    expect(find.byKey(const ValueKey('playing-sleep-pill')), findsOneWidget);

    // 4. 点击歌名弹出结构化曲目详情真 BottomSheet（替代 AlertDialog）
    await tester.tap(titleFinder);
    await tester.pumpAndSettle();
    final detailsSheet = find.byKey(
      const ValueKey('mobile-track-details-sheet'),
    );
    expect(detailsSheet, findsOneWidget);
    expect(
      ModalRoute.of(tester.element(detailsSheet)),
      isA<ModalBottomSheetRoute<dynamic>>(),
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('完整视频标题 · 通勤巡演精选'), findsOneWidget);
    expect(find.text('测试音乐 UP'), findsOneWidget);
    expect(find.text('BV1GJ411x7h2 · cid 12'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
    expect(find.text('打开原视频'), findsOneWidget);
    expect(find.text('查看作者页'), findsOneWidget);

    await tester.tap(find.text('查看作者页'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsNothing);
    expect(app.page, AppPage.creator);
    expect(app.creator?.id, '7788');
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 2：歌词预览翻页、封面防误触与频谱回退、下滑跟手收起、分层更多面板、歌词工具条与 Edge-to-Edge', (
    tester,
  ) async {
    await pumpMobileApp(tester, size: const Size(390, 844));
    app.setPreference('artworkStyle', 'wave');
    app.library.saveLyrics(
      SavedLyrics(
        refKey: app.playback.committed!.entry!.ref.key,
        provider: 'test',
        text: '[00:00.00]第一句实时预览歌词\n[00:10.00]第二句预告歌词',
        translation: '[00:00.00]First translated preview line',
      ),
    );
    app.refreshLyrics();
    await tester.pumpAndSettle();

    // 1. Android 端启用 Edge-to-Edge 系统栏透明配置与明暗图标同步
    final darkRegion = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        )
        .first;
    expect(darkRegion.value.statusBarColor, Colors.transparent);
    expect(darkRegion.value.systemNavigationBarColor, Colors.transparent);
    expect(darkRegion.value.statusBarIconBrightness, Brightness.light);
    expect(
      darkRegion.value.systemNavigationBarIconBrightness,
      Brightness.light,
    );

    app.setPreference('themeMode', 'light');
    await tester.pumpAndSettle();
    final lightRegion = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        )
        .first;
    expect(lightRegion.value.statusBarIconBrightness, Brightness.dark);
    expect(
      lightRegion.value.systemNavigationBarIconBrightness,
      Brightness.dark,
    );

    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();

    // 2. 移动端点击封面只做当前会话的临时切换，不修改默认样式
    final artworkSwitch = find.byKey(const ValueKey('playing-artwork-switch'));
    expect(artworkSwitch, findsOneWidget);
    expect(app.artworkStyle, 'wave');
    expect(app.currentArtworkStyle, 'wave');
    await tester.tap(artworkSwitch);
    await tester.pumpAndSettle();
    expect(app.currentArtworkStyle, 'halo');
    expect(app.artworkStyle, 'wave');
    await tester.tap(artworkSwitch);
    await tester.pumpAndSettle();
    expect(app.currentArtworkStyle, 'record');
    expect(app.artworkStyle, 'wave');

    // 3. 封面页展示 1–2 行实时歌词预览，轻点平滑翻至歌词页
    final preview = find.byKey(const ValueKey('playing-lyric-preview'));
    expect(preview, findsOneWidget);
    expect(find.text('第一句实时预览歌词'), findsOneWidget);
    expect(find.text('First translated preview line'), findsOneWidget);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(app.immersive, isTrue);

    // 4. 歌词页纯净展示（不常驻校准/更换工具条），且 360x800 1.4x 无溢出
    expect(find.byKey(const ValueKey('lyrics-light-toolbar')), findsNothing);
    expect(find.text('校准歌词'), findsNothing);
    expect(find.byType(ActionChip), findsNothing);
    tester.view.physicalSize = const Size(360, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(390, 844);
    tester.platformDispatcher.textScaleFactorTestValue = 1.0;
    await tester.pumpAndSettle();

    // 回到封面页
    await tester.tap(find.text('封面').last);
    await tester.pumpAndSettle();
    expect(app.immersive, isFalse);

    // 5. 分层 ... 底部面板：顶部快捷网格 + 分组列表 + 完整 5 种封面样式 + 选中项标识
    await tester.tap(find.byTooltip('更多播放选项').last);
    await tester.pumpAndSettle();
    final optionsSheet = find.byKey(
      const ValueKey('mobile-playing-options-sheet'),
    );
    expect(optionsSheet, findsOneWidget);
    expect(
      ModalRoute.of(tester.element(optionsSheet)),
      isA<ModalBottomSheetRoute<dynamic>>(),
    );
    expect(
      find.byKey(const ValueKey('mobile-option-quick-rate')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mobile-option-quick-sleep')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mobile-option-quick-volume')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mobile-option-quick-quality')),
      findsOneWidget,
    );
    expect(find.text('版本与来源'), findsOneWidget);
    expect(find.text('歌词与互动'), findsOneWidget);
    expect(find.text('播放与曲目'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('默认封面样式'),
      200,
      scrollable: find
          .descendant(of: optionsSheet, matching: find.byType(Scrollable))
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('默认封面样式'));
    await tester.pumpAndSettle();
    expect(find.text('唱片'), findsOneWidget);
    expect(find.text('方形封面'), findsOneWidget);
    expect(find.text('圆形封面'), findsOneWidget);
    expect(find.text('音波'), findsOneWidget);
    expect(find.text('音环'), findsOneWidget);
    expect(find.byIcon(PhosphorIconsBold.check), findsOneWidget);
    await tester.tap(find.text('方形封面'));
    await tester.pumpAndSettle();
    expect(app.artworkStyle, 'square');
    expect(app.currentArtworkStyle, 'square');

    // 6. 封面页区域垂直下滑跟手收起播放页
    await tester.drag(
      find.byKey(const ValueKey('playing-title')),
      const Offset(0, 260),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('封面样式：点击封面仅临时切换、切歌保留、设置页提示并可恢复默认', (tester) async {
    await pumpMobileApp(tester);
    app.setPreference('artworkStyle', 'wave');
    await tester.pumpAndSettle();
    expect(app.currentArtworkStyle, 'wave');
    expect(app.hasTemporaryArtworkStyle, isFalse);

    // 点击封面：只改变当前会话样式，默认样式保持不变
    app.switchArtworkStyle('square');
    expect(app.artworkStyle, 'wave');
    expect(app.currentArtworkStyle, 'square');
    expect(app.hasTemporaryArtworkStyle, isTrue);

    // 切歌后保留临时样式
    await app.playback.next();
    await tester.pumpAndSettle();
    expect(app.currentArtworkStyle, 'square');
    expect(app.artworkStyle, 'wave');
    expect(app.hasTemporaryArtworkStyle, isTrue);

    // 设置页显示当前临时使用状态，且默认样式下拉仍显示默认值
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    await tapSettingsCategory(tester, 'appearance');
    expect(
      find.byKey(const ValueKey('settings-artwork-temporary')),
      findsOneWidget,
    );
    expect(find.textContaining('当前临时使用：方形封面'), findsOneWidget);
    expect(find.text('音波'), findsOneWidget);

    // 点击「恢复默认」按钮可直接清除临时样式并回到默认样式
    await tester.tap(find.byKey(const ValueKey('settings-artwork-reset')));
    await tester.pumpAndSettle();
    expect(app.hasTemporaryArtworkStyle, isFalse);
    expect(app.currentArtworkStyle, 'wave');
    expect(
      find.byKey(const ValueKey('settings-artwork-temporary')),
      findsNothing,
    );

    // 循环切换回默认样式时清除临时状态，提示消失
    app.switchArtworkStyle('square');
    await tester.pumpAndSettle();
    app.switchArtworkStyle('wave');
    await tester.pumpAndSettle();
    expect(app.hasTemporaryArtworkStyle, isFalse);
    expect(app.currentArtworkStyle, 'wave');
    expect(
      find.byKey(const ValueKey('settings-artwork-temporary')),
      findsNothing,
    );

    // 再次临时切换后修改默认样式：临时覆盖清除并立即生效
    app.switchArtworkStyle('halo');
    await tester.pumpAndSettle();
    expect(find.textContaining('当前临时使用：音环'), findsOneWidget);
    app.setPreference('artworkStyle', 'circle');
    await tester.pumpAndSettle();
    expect(app.hasTemporaryArtworkStyle, isFalse);
    expect(app.artworkStyle, 'circle');
    expect(app.currentArtworkStyle, 'circle');
    expect(
      find.byKey(const ValueKey('settings-artwork-temporary')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('移动歌词多行换句、反向换句与字号动画结束后保持居中', (tester) async {
    await pumpMobileApp(tester);
    const first = 'First';
    const second =
        'Second lyric line with a long phrase that wraps several times';
    const third = 'Third';
    app.saveLyrics(
      app.playback.committed!.entry!.ref.key,
      '[00:00]$first\n[00:01]$second\n[00:02]$third\n[00:03]Fourth',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.dark),
        home: Material(
          child: Center(
            child: SizedBox(
              width: 320,
              height: 340,
              child: LyricsPane(app: app, onChoose: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    void expectCentered(String line) {
      final pane = tester.getCenter(find.byType(LyricsPane));
      expect(tester.getCenter(find.text(line)).dy, closeTo(pane.dy, 1));
    }

    expectCentered(first);
    for (final (position, line) in [(1, second), (2, third), (1, second)]) {
      engine.positionEvents.add(Duration(seconds: position));
      await tester.pump();
      await tester.pumpAndSettle();
      expectCentered(line);
    }
    app.previewFontSize(40);
    await tester.pumpAndSettle();
    expectCentered(second);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页下拉超过阈值后反向上甩取消，慢速下拉仍可收起', (tester) async {
    await pumpMobileApp(tester);
    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();
    final header = find.byKey(const ValueKey('playing-source-context'));
    final reverseGesture = await tester.startGesture(tester.getCenter(header));
    for (var i = 1; i <= 8; i++) {
      await reverseGesture.moveBy(
        const Offset(0, 40),
        timeStamp: Duration(milliseconds: 50 * i),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    for (var i = 1; i <= 4; i++) {
      await reverseGesture.moveBy(
        const Offset(0, -20),
        timeStamp: Duration(milliseconds: 400 + 10 * i),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await reverseGesture.up(timeStamp: const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsOneWidget);

    final dismissGesture = await tester.startGesture(tester.getCenter(header));
    for (var i = 1; i <= 8; i++) {
      await dismissGesture.moveBy(
        const Offset(0, 20),
        timeStamp: Duration(milliseconds: 200 * i),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
    await dismissGesture.up(timeStamp: const Duration(milliseconds: 1610));
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 3：外观色板卡片、跟随系统手机图标与说明、欢迎页竖屏与选图、实时双语歌词预览', (tester) async {
    final previousPicker = FilePickerPlatform.instance;
    final picker = _MobileTestFilePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);

    await pumpMobileApp(
      tester,
      size: const Size(360, 800),
      textScale: 1.3,
      themeMode: 'light',
      palette: 'paper',
    );
    app.setPreference('artworkStyle', 'wave');
    app.switchArtworkStyle('halo');
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();

    // 1. 3.1 外观与主题：跟随系统使用手机图标、补清 18:00–06:00 说明、4 套可视化色板卡片即时切换
    await tapSettingsCategory(tester, 'appearance');
    final appearancePage = find.byKey(
      const ValueKey('settings-subpage-appearance'),
    );
    expect(
      find.descendant(
        of: appearancePage,
        matching: find.byIcon(PhosphorIconsRegular.deviceMobile),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: appearancePage,
        matching: find.byIcon(PhosphorIconsRegular.desktop),
      ),
      findsNothing,
    );
    expect(find.textContaining('18:00–次日 06:00'), findsOneWidget);

    for (final id in ['paper', 'mint', 'ocean', 'plum']) {
      expect(find.byKey(ValueKey('settings-palette-$id')), findsOneWidget);
    }
    final mintCard = find.byKey(const ValueKey('settings-palette-mint'));
    await tester.ensureVisible(mintCard);
    await tester.pumpAndSettle();
    await tester.tap(mintCard);
    await tester.pumpAndSettle();
    expect(app.palette, 'mint');

    // 移动端默认封面样式支持全部 5 种（含音波 / 音环），并显示当前临时样式
    final artworkTile = find.text('默认封面样式');
    await tester.ensureVisible(artworkTile);
    await tester.pumpAndSettle();
    expect(find.text('音波'), findsOneWidget);
    expect(find.textContaining('当前临时使用：音环'), findsOneWidget);
    await tester.tap(artworkTile);
    await tester.pumpAndSettle();
    expect(find.text('方形封面'), findsOneWidget);
    expect(find.text('圆形封面'), findsOneWidget);
    expect(find.text('音环'), findsOneWidget);
    await tester.tap(find.text('方形封面'));
    await tester.pumpAndSettle();
    expect(app.artworkStyle, 'square');
    expect(app.currentArtworkStyle, 'square');
    expect(
      find.byKey(const ValueKey('settings-artwork-temporary')),
      findsNothing,
    );

    // 2. 3.3 启动欢迎页：竖屏画布、移除桌面文案、上下滑块结构、未传图点自定义图片直接唤起选图
    await backToSettingsIndex(tester);
    await tapSettingsCategory(tester, 'welcome');
    expect(find.textContaining('电脑构图'), findsNothing);
    final previewRect = tester.getRect(
      find.byKey(const ValueKey('welcome-preview')),
    );
    expect(previewRect.height, greaterThan(previewRect.width));
    final xLabel = find.text('水平焦点');
    final xSlider = find.byKey(const ValueKey('welcome-x'));
    await tester.ensureVisible(xSlider);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(xSlider).dy,
      greaterThan(tester.getTopLeft(xLabel).dy),
    );
    final customChip = find.byKey(const ValueKey('welcome-custom'));
    await tester.ensureVisible(customChip);
    await tester.pumpAndSettle();
    expect(tester.widget<MusicSegmentedTabItem>(customChip).onTap, isNotNull);
    await tester.tap(customChip);
    await tester.pumpAndSettle();
    expect(picker.pickCount, 1);
    await backToSettingsIndex(tester);

    // 3. 3.4 歌词设置：设置页与播放页文案统一 + 实时双语预览联动
    await tapSettingsCategory(tester, 'desktop-lyrics');
    expect(find.byKey(const ValueKey('lyrics-preview-card')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('lyrics-preview-translation')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('lyrics-preview-main')))
          .style
          ?.fontSize,
      app.lyricsFontSize,
    );
    app.previewFontSize(34);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('lyrics-preview-main')))
          .style
          ?.fontSize,
      34,
    );
    final translationSwitch = find.widgetWithText(SwitchListTile, '显示歌词翻译');
    await tester.ensureVisible(translationSwitch);
    await tester.pumpAndSettle();
    await tester.tap(translationSwitch);
    await tester.pumpAndSettle();
    expect(app.showTranslation, isFalse);
    expect(
      find.byKey(const ValueKey('lyrics-preview-translation')),
      findsNothing,
    );

    // 播放页歌词设置弹窗保持一致文案与实时双语预览
    await backToSettingsIndex(tester);
    final shell = tester.element(find.byType(MusicShell));
    final lyricsDialogFuture = showLyricsSettings(shell, app);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(MusicDialog),
        matching: find.text('显示歌词翻译'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MusicDialog),
        matching: find.byKey(const ValueKey('lyrics-preview-card')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await lyricsDialogFuture;
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 3：搜索与自动选歌原生二级页（Switch + 真底部选择器 + Tag Chip + 即时保存）', (
    tester,
  ) async {
    await pumpMobileApp(tester, size: const Size(360, 800), textScale: 1.3);
    final shell = tester.element(find.byType(MusicShell));

    final prefFuture = showBrowsePreferences(shell, app);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-preferences-page')),
      findsOneWidget,
    );
    expect(find.byType(MusicDialog), findsNothing);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.byType(SwitchListTile), findsNWidgets(2));
    expect(find.text('保存搜索偏好'), findsNothing);

    // 1. 开关即时保存
    expect(app.searchConfig.filterByDefault, isTrue);
    await tester.tap(find.byKey(const ValueKey('search-filter-default')));
    await tester.pumpAndSettle();
    expect(app.searchConfig.filterByDefault, isFalse);

    // 2. 排除词输入框 + 添加 + 可删除 Tag Chip 即时保存
    final excludeInput = find.byKey(const ValueKey('search-exclude-input'));
    await tester.ensureVisible(excludeInput);
    await tester.pumpAndSettle();
    await tester.enterText(excludeInput, '鬼畜，纯剪辑');
    await tester.tap(find.byKey(const ValueKey('search-exclude-add')));
    await tester.pumpAndSettle();
    expect(app.searchConfig.exclude, containsAll(['鬼畜', '纯剪辑']));
    expect(
      find.byKey(const ValueKey('search-exclude-chip-鬼畜')),
      findsOneWidget,
    );

    final deleteChip = find.descendant(
      of: find.byKey(const ValueKey('search-exclude-chip-鬼畜')),
      matching: find.byTooltip('删除 鬼畜'),
    );
    await tester.tap(deleteChip);
    await tester.pumpAndSettle();
    expect(app.searchConfig.exclude, isNot(contains('鬼畜')));

    // 3. 分区策略通过真底部选择器切换并即时保存
    final originalRule = find.byKey(
      const ValueKey('search-rule-partitions-original-SearchRule.allow'),
    );
    await tester.ensureVisible(originalRule);
    await tester.pumpAndSettle();
    await tester.tap(originalRule);
    await tester.pumpAndSettle();
    expect(
      ModalRoute.of(tester.element(find.text('仅手动选择'))),
      isA<ModalBottomSheetRoute<dynamic>>(),
    );
    await tester.tap(find.text('仅手动选择'));
    await tester.pumpAndSettle();
    expect(app.searchConfig.partitions['original'], SearchRule.manual);

    // 4. 输入框有未添加文本时返回给出确认提示，选择「添加并返回」保存不丢失
    await tester.ensureVisible(excludeInput);
    await tester.pumpAndSettle();
    await tester.enterText(excludeInput, '未提交词');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回').last);
    await tester.pumpAndSettle();
    expect(find.text('有未添加的排除词'), findsOneWidget);
    await tester.tap(find.text('添加并返回'));
    await tester.pumpAndSettle();
    await prefFuture;
    expect(app.searchConfig.exclude, contains('未提交词'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 3：音质与当前音轨抽屉（默认直效、当曲点选直切、技术详情折叠、无播放按钮）与扫码相册保存', (
    tester,
  ) async {
    await pumpMobileApp(tester, size: const Size(390, 844));
    final shell = tester.element(find.byType(MusicShell));

    // 1. 3.5 音质与当前音轨抽屉
    final qualityFuture = showQualityDialog(shell, app);
    await tester.pumpAndSettle();
    final qualitySheet = find.byKey(const ValueKey('mobile-quality-sheet'));
    expect(qualitySheet, findsOneWidget);
    expect(
      ModalRoute.of(tester.element(qualitySheet)),
      isA<ModalBottomSheetRoute<dynamic>>(),
    );
    expect(
      find.descendant(of: qualitySheet, matching: find.byType(PlayButton)),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('quality-apply')), findsNothing);
    // 工程调试参数默认折叠不铺满首屏
    expect(find.textContaining('BV1GJ411x7h1'), findsNothing);

    // 默认音质偏好点选即刻生效
    await tester.tap(
      find.byKey(const ValueKey('quality-default-option-dataSaver')),
    );
    await tester.pumpAndSettle();
    expect(app.playback.quality, AudioQuality.dataSaver);

    // 当前曲音轨单选列表点选直切
    final hiresOption = find.byKey(
      const ValueKey('quality-track-format-30251'),
    );
    await tester.ensureVisible(hiresOption);
    await tester.pumpAndSettle();
    await tester.tap(hiresOption);
    await tester.pumpAndSettle();
    expect(app.playback.committed?.selectedFormatId, '30251');
    expect(app.playback.committed?.track?.id, '30251');

    // 展开技术详情可见 bvid / cid
    final techTile = find.byKey(const ValueKey('quality-tech-details'));
    await tester.ensureVisible(techTile);
    await tester.pumpAndSettle();
    await tester.tap(techTile);
    await tester.pumpAndSettle();
    expect(find.textContaining('BV1GJ411x7h1'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    await qualityFuture;

    // 2. 3.6 B站移动端单机扫码登录引导与相册保存（成功与失败兜底）
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Uint8List? capturedBytes;
    var failMode = false;
    messenger.setMockMethodCallHandler(androidPlatformChannel, (call) async {
      if (call.method == 'save_image_to_gallery') {
        if (failMode) {
          throw PlatformException(
            code: 'permission_denied',
            message: 'Storage permission denied',
          );
        }
        final args = call.arguments as Map<Object?, Object?>;
        capturedBytes = args['bytes'] as Uint8List?;
        return true;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(androidPlatformChannel, null),
    );

    final accountFuture = showAccountDialog(shell, app);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('account-mobile-qr-guide')),
      findsOneWidget,
    );
    expect(find.textContaining('扫一扫'), findsOneWidget);
    final saveQrBtn = find.byKey(const ValueKey('account-save-qr'));
    expect(saveQrBtn, findsOneWidget);
    expect(tester.getSize(saveQrBtn).height, greaterThanOrEqualTo(48));

    await tester.runAsync(() async {
      await tester.tap(saveQrBtn);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(capturedBytes, isNotNull);
    expect(capturedBytes!.length, greaterThan(100));
    expect(capturedBytes!.sublist(0, 4), [137, 80, 78, 71]);
    expect(find.textContaining('二维码已保存到系统相册'), findsOneWidget);
    expect(find.byIcon(PhosphorIconsRegular.checkCircle), findsOneWidget);

    // 权限拒绝时的明确失败兜底提示（含截屏兜底建议）
    failMode = true;
    await tester.runAsync(() async {
      await tester.tap(saveQrBtn);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('未授予相册存储权限'), findsOneWidget);
    expect(find.textContaining('截屏'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    await accountFuture;
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 4.1：4 套配色 × 明暗双模式 WCAG 对比度、播放页氛围与系统栏图标可见性', (tester) async {
    double contrastRatio(Color a, Color b) {
      final l1 = a.computeLuminance();
      final l2 = b.computeLuminance();
      return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
    }

    for (final brightness in Brightness.values) {
      for (final palette in musicPalettes) {
        final theme = musicTheme(palette.id, brightness);
        final scheme = theme.colorScheme;
        final label = '${palette.id}/${brightness.name}';
        expect(
          contrastRatio(scheme.onSurface, theme.scaffoldBackgroundColor),
          greaterThanOrEqualTo(4.5),
          reason: '$label onSurface vs background',
        );
        expect(
          contrastRatio(scheme.onSurface, scheme.surface),
          greaterThanOrEqualTo(4.5),
          reason: '$label onSurface vs surface',
        );
        expect(
          contrastRatio(scheme.onSurfaceVariant, theme.scaffoldBackgroundColor),
          greaterThanOrEqualTo(4.5),
          reason: '$label onSurfaceVariant vs background',
        );
        expect(
          contrastRatio(scheme.onSurfaceVariant, scheme.surface),
          greaterThanOrEqualTo(4.5),
          reason: '$label onSurfaceVariant vs surface',
        );
        expect(
          contrastRatio(scheme.onPrimary, scheme.primary),
          greaterThanOrEqualTo(4.5),
          reason: '$label onPrimary vs primary',
        );
        expect(
          contrastRatio(scheme.secondary, scheme.surface),
          greaterThanOrEqualTo(4.5),
          reason: '$label secondary vs surface',
        );
        expect(
          contrastRatio(scheme.secondary, scheme.secondaryContainer),
          greaterThanOrEqualTo(4.5),
          reason: '$label secondary vs secondaryContainer',
        );
      }
    }

    await pumpMobileApp(tester, size: const Size(390, 844), themeMode: 'light');
    await app.playback.setRate(1.25);
    app.playback.setSleepDuration(
      const Duration(minutes: 20),
      SleepAction.pause,
    );
    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();

    for (final mode in ['light', 'dark']) {
      app.setPreference('themeMode', mode);
      final expectedIconBrightness = mode == 'dark'
          ? Brightness.light
          : Brightness.dark;
      for (final palette in musicPalettes) {
        app.setPreference('palette', palette.id);
        await tester.pumpAndSettle();
        final regions = tester
            .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
              find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            );
        expect(
          regions.any(
            (r) =>
                r.value.statusBarColor == Colors.transparent &&
                r.value.systemNavigationBarColor == Colors.transparent &&
                r.value.statusBarIconBrightness == expectedIconBrightness &&
                r.value.systemNavigationBarIconBrightness ==
                    expectedIconBrightness,
          ),
          isTrue,
          reason: 'overlay style mismatch for ${palette.id}/$mode',
        );
        expect(find.byKey(const ValueKey('playing-title')), findsOneWidget);
        expect(find.byKey(const ValueKey('playing-rate-pill')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('playing-sleep-pill')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    }

    // 亮色模式下带图片背景的启动欢迎页应使用浅色系统栏图标以保证可见性
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.light),
        home: const WelcomeScene(settings: WelcomeSettings()),
      ),
    );
    await tester.pump();
    final welcomeRegions = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        );
    expect(
      welcomeRegions.any(
        (r) =>
            r.value.statusBarIconBrightness == Brightness.light &&
            r.value.systemNavigationBarIconBrightness == Brightness.light,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 4.1：播放页分屏/横屏判断与 1.3x 大字体下胶囊、歌词预览、设置与抽屉无溢出', (tester) async {
    await pumpMobileApp(
      tester,
      size: const Size(360, 800),
      textScale: 1.3,
      themeMode: 'dark',
    );
    app.lyricLines = const [
      LyricLine(
        0,
        '夜色轻轻落在旧唱片上，长句歌词在大字号下也不应截断溢出',
        translation: 'Night softly falls on the old vinyl record',
      ),
      LyricLine(3000, '第二句歌词继续衔接展示'),
    ];
    app.changed();
    await app.playback.setRate(1.5);
    app.playback.setSleepDuration(
      const Duration(minutes: 15),
      SleepAction.pause,
    );

    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('playing-current-quality')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('playing-source')), findsOneWidget);
    expect(find.byKey(const ValueKey('playing-rate-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('playing-sleep-pill')), findsOneWidget);
    final previewFinder = find.byKey(const ValueKey('playing-lyric-preview'));
    expect(previewFinder, findsOneWidget);
    expect(tester.getSize(previewFinder).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);

    // 1. 竖屏分屏（390x440，maxHeight <= 520 但宽度不足）不应误触发双栏横屏挤压
    tester.view.physicalSize = const Size(390, 440);
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mobile-playing-dismissible')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // 2. 近似方形分屏（520x480）同样保持单栏布局且无溢出
    tester.view.physicalSize = const Size(520, 480);
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 3. 真正手机横屏（844x390，Android 下仍保持移动端播放页并启用双栏）
    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-playing-dismissible')),
      findsOneWidget,
    );
    expect(find.byType(PageView), findsNothing);
    expect(find.byKey(const ValueKey('playing-title')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 4. 回到 360x800 @ 1.3x 检查播放选项抽屉、曲目详情抽屉、音质抽屉与设置页均无溢出
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多播放选项').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-playing-options-sheet')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    Navigator.of(
      tester.element(
        find.byKey(const ValueKey('mobile-playing-options-sheet')),
      ),
    ).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('playing-title')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-track-details-sheet')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    Navigator.of(
      tester.element(find.byKey(const ValueKey('mobile-track-details-sheet'))),
    ).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('返回浏览'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    await tapSettingsCategory(tester, 'appearance');
    expect(find.byKey(const ValueKey('settings-theme-system')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-palette-paper')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 4.1：软键盘弹出时二级设置页与底部输入抽屉避让且无溢出', (tester) async {
    await pumpMobileApp(
      tester,
      size: const Size(360, 640),
      textScale: 1.3,
      themeMode: 'light',
    );
    addTearDown(() {
      tester.view.viewInsets = FakeViewPadding.zero;
    });

    // 1. 从「B站与来源」进入规则配置，验证软键盘避让。
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    await tapSettingsCategory(tester, 'bilibili');
    final searchPrefEntry = find.byKey(const ValueKey('settings-tab-search'));
    await tester.scrollUntilVisible(
      searchPrefEntry,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(searchPrefEntry);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mobile-preferences-page')),
      findsOneWidget,
    );
    final excludeField = find.byKey(const ValueKey('search-exclude-input'));
    await tester.scrollUntilVisible(
      excludeField,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(excludeField);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await backToSettingsIndex(tester);

    // 2. askText 底部输入抽屉在 360x640 + 300px 软键盘 & 横屏 844x390 + 220px 软键盘下均无溢出
    final shellContext = tester.element(find.byType(MusicShell));
    final askFuture = askText(
      shellContext,
      title: '新建歌单',
      label: '歌单名称',
      maxLines: 3,
      action: '创建歌单',
    );
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(844, 390);
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(360, 640);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await askFuture, isNull);

    // 3. 睡眠定时底部抽屉（含输入框）在软键盘弹出时无溢出
    final sleepFuture = showSleepDialog(shellContext, app);
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    await sleepFuture;
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 5.1：榜单单行胶囊条、触底自动加载更多、下拉刷新与顶栏入口收敛', (tester) async {
    await pumpMobileApp(tester, size: const Size(360, 800));

    // 1. 发现页：具备 RefreshIndicator 与「粘贴 B站链接」顶栏入口
    expect(find.byKey(const ValueKey('discover-refresh')), findsOneWidget);
    expect(find.byTooltip('粘贴 B站链接'), findsOneWidget);

    // 2. 榜单页：6 平台切换为单行横向可滚胶囊条（同一水平线不折行），具备 RefreshIndicator 与触底自动加载更多
    app.chartPageSize = 5;
    app.chartPage = 1;
    final manySongs = [
      for (var i = 1; i <= 12; i++)
        CatalogueSong(
          provider: 'netease',
          id: 'song-$i',
          title: '榜单自动加载歌曲 $i',
          artists: const ['榜单歌手'],
          rank: i,
        ),
    ];
    final largeChart = MusicChart(
      provider: 'netease',
      title: '网易云热歌榜',
      sourceUrl: 'https://music.163.com',
      fetchedAt: DateTime.now(),
      songs: manySongs,
    );
    app.chartCache['${app.chartProvider}:${app.chartKind}:latest'] = largeChart;
    app.chartDetails = largeChart;
    app.charts.data = manySongs;
    await tester.tap(find.text('榜单').last);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('charts-refresh-netease')),
      findsOneWidget,
    );
    expect(find.byTooltip('粘贴 B站链接'), findsNothing);
    expect(find.text('上一页'), findsNothing);
    expect(find.text('下一页'), findsNothing);

    final tabStrip = find.byKey(const ValueKey('charts-platform-tabs'));
    expect(tabStrip, findsOneWidget);
    final tabNetease = find.byKey(const ValueKey('browse-tab-netease'));
    final tabQq = find.byKey(const ValueKey('browse-tab-qq'));
    final tabApple = find.byKey(const ValueKey('browse-tab-apple'));
    final neteaseY = tester.getCenter(tabNetease).dy;
    expect(tester.getCenter(tabQq).dy, closeTo(neteaseY, 1));
    expect(tester.getCenter(tabApple).dy, closeTo(neteaseY, 1));

    // 初始展示前 5 首，滚动触底自动加载第二页（第 6–10 首）
    expect(find.text('榜单自动加载歌曲 1'), findsOneWidget);
    expect(find.text('榜单自动加载歌曲 8'), findsNothing);
    final browseScroll = find.byKey(const ValueKey('browse-list-netease'));
    await tester.drag(browseScroll, const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(app.chartPage, greaterThanOrEqualTo(2));
    expect(find.text('榜单自动加载歌曲 6'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 3. 关注更新与作者主页：具备 RefreshIndicator 且顶栏收敛无「粘贴 B站链接」
    app.browseView('follows').tab = 'updates';
    app.navigate(AppPage.follows);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('follows-refresh')), findsOneWidget);
    expect(find.byTooltip('粘贴 B站链接'), findsNothing);

    app.navigate(AppPage.creator, author: const Creator('9001', '音乐 UP 主'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('creator-refresh')), findsOneWidget);
    expect(find.byTooltip('粘贴 B站链接'), findsNothing);

    // 4. 收藏与歌单子页：顶栏移除「粘贴 B站链接」，释放给页内搜索与歌单管理
    app.navigate(AppPage.favorites);
    await tester.pumpAndSettle();
    expect(find.byTooltip('粘贴 B站链接'), findsNothing);
    expect(
      find.byKey(const ValueKey('library-toolbar-search')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('library-toolbar-manage')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('library-search')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('library-toolbar-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-search')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('library-toolbar-manage')));
    await tester.pumpAndSettle();
    expect(find.text('更换封面…'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // 5. 移动端搜索页保留「粘贴 B站链接」入口，且触底自动加载下一页
    app.navigate(AppPage.discover);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-link-input')), findsOneWidget);

    final searchEntries = [
      for (var i = 1; i <= 10; i++)
        MediaEntry(
          ref: SourceRef('BV1GJ411x${i.toString().padLeft(3, '0')}', cid: '$i'),
          title: '触底搜索结果 $i',
          artists: const ['歌手'],
          duration: const Duration(minutes: 3),
          boardV2: 2017,
        ),
    ];
    await tester.enterText(
      find.byKey(const ValueKey('desktop-search-input')),
      '触底测试',
    );
    app.userSearch = false;
    final source = app.source as _MobileTestSource;
    source.firstPage = SourcePage(
      searchEntries,
      page: 1,
      pageSize: 10,
      total: 20,
      more: true,
    );
    await app.search('触底测试', navigateToPage: false);
    await tester.pumpAndSettle();
    expect(find.text('触底搜索结果 1'), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('desktop-search-results')),
      const Offset(0, -1400),
    );
    await tester.pumpAndSettle();
    // 触发第二页追加（_MobileTestSource 返回 2 条追加至列表）
    expect(app.videos.data!.items.length, greaterThan(10));
    expect(app.videos.data!.items, hasLength(12));
    expect(app.videos.data!.page, 2);
    expect(source.requestedPages, [1, 2]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 5.2：收藏夹关联步骤卡片、真底部选择器与睡眠定时表单收敛', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));
    final shell = tester.element(find.byType(MusicShell));

    // 1. SyncDialog：移动端展示状态徽章 + 3 步引导卡片，零 DesktopDropdownFormField，FID 收纳为次要副标题
    final fixture = FavoriteFixture()..seed([1, 2]);
    final syncService = FavoriteSync(app.library, fixture);
    final syncFuture = showSyncDialog(shell, app, service: syncService);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sync-mobile-status')), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-mobile-steps')), findsOneWidget);
    expect(find.textContaining('重复成员或多个 cid'), findsNothing);
    expect(find.byType(DesktopDropdownFormField<String>), findsNothing);

    await tester.tap(find.byKey(const ValueKey('sync-read-folders')));
    await tester.pumpAndSettle();

    final folderPicker = find.byKey(const ValueKey('sync-folder-501'));
    expect(folderPicker, findsOneWidget);
    await tester.ensureVisible(folderPicker);
    await tester.tap(folderPicker);
    await tester.pumpAndSettle();
    expect(find.textContaining('FID 501'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const ValueKey('sync-direction-pull')),
    );
    await tester.tap(find.byKey(const ValueKey('sync-direction-pull')));
    await tester.pumpAndSettle();
    expect(find.textContaining('仅将 B站收藏夹内容同步到本地'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭').first);
    await tester.pumpAndSettle();
    await syncFuture;

    // 2. _SleepDialog 自定义区：移动端零 DesktopDropdownFormField，使用真底部选择器
    final sleepFuture = showSleepDialog(shell, app);
    await tester.pumpAndSettle();
    expect(find.byType(DesktopDropdownFormField<String>), findsNothing);
    expect(find.byType(DesktopDropdownFormField<SleepAction>), findsNothing);

    final triggerBtn = find.byKey(const ValueKey('sleep-trigger-duration'));
    await tester.ensureVisible(triggerBtn);
    await tester.tap(triggerBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自然播完 N 首'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sleep-trigger-items')), findsOneWidget);

    final actionBtn = find.byKey(const ValueKey('sleep-action-pause'));
    await tester.ensureVisible(actionBtn);
    await tester.tap(actionBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('停止播放'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sleep-action-stop')), findsOneWidget);

    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    await sleepFuture;

    // 3. 远端收藏夹弹窗：移动端零 DesktopDropdownFormField，FID 收纳为副标题
    app.account = const AccountInfo('42', '测试账号', null);
    final remoteFuture = showRemoteFavorites(shell, app);
    await tester.pumpAndSettle();
    expect(find.byType(DesktopDropdownFormField<String>), findsNothing);
    expect(find.textContaining('FID 501'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭').first);
    await tester.pumpAndSettle();
    await remoteFuture;
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 5.3：启动欢迎页文案微调、Android 预测性返回主题与 PopScope 栈契约', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));

    // 1. Android 主题配置 PredictiveBackPageTransitionsBuilder
    final theme = musicTheme('paper', Brightness.light);
    expect(
      theme.pageTransitionsTheme.builders[TargetPlatform.android],
      isA<PredictiveBackPageTransitionsBuilder>(),
    );

    // 2. 设置页启动欢迎页副标题文案已微调为「自定义欢迎背景与构图」
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    final welcomeTile = find.text('启动欢迎页');
    await tester.scrollUntilVisible(
      welcomeTile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('自定义欢迎背景与构图'), findsOneWidget);
    expect(find.text('自定义欢迎图与文案'), findsNothing);

    // 3. 子页拦截返回，回到无历史的根 Tab 时 PopScope.canPop 为 true（配合 Android 13+ 预测性返回）
    app.navigate(AppPage.favorites);
    await tester.pumpAndSettle();
    final popFinder = find.byWidgetPredicate((w) => w is PopScope);
    final subPopScope = tester.widget<PopScope<dynamic>>(popFinder.first);
    expect(subPopScope.canPop, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.page, AppPage.settings);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.page, AppPage.discover);
    expect(app.canBack, isFalse);
    final rootPopScope = tester.widget<PopScope<dynamic>>(popFinder.first);
    expect(rootPopScope.canPop, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('阶段 6：榜单左右滑切榜与顶栏定位、封面点击切 5 种特效、纯净歌词页与动效交互', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));

    // 1. 榜单页左右滑动切换平台，顶部标签栏不重置且自动滚动居中定位
    app.navigate(AppPage.charts);
    await tester.pumpAndSettle();
    expect(app.chartProvider, 'netease');
    final chartsPager = find.byKey(const ValueKey('charts-page-view'));
    expect(chartsPager, findsOneWidget);

    await tester.drag(chartsPager, const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(app.chartProvider, 'qq');

    // 连续滑动到后段平台（汽水音乐 / Shazam），顶部标签自动跟进至可视区域内
    for (final expected in ['apple', 'tme', 'soda', 'shazam']) {
      await tester.drag(chartsPager, const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(app.chartProvider, expected);
    }
    final tabStripRect = tester.getRect(
      find.byKey(const ValueKey('charts-platform-tabs')),
    );
    final shazamTabRect = tester.getRect(
      find.byKey(const ValueKey('browse-tab-shazam')),
    );
    expect(shazamTabRect.left, greaterThanOrEqualTo(tabStripRect.left - 2));
    expect(shazamTabRect.right, lessThanOrEqualTo(tabStripRect.right + 2));

    // 反向右滑回到汽水音乐
    await tester.drag(chartsPager, const Offset(320, 0));
    await tester.pumpAndSettle();
    expect(app.chartProvider, 'soda');

    // 2. 封面页点击封面循环切换 5 种样式（含音波/音环特效）
    app.library.saveLyrics(
      SavedLyrics(
        refKey: app.playback.committed!.entry!.ref.key,
        provider: 'test',
        text:
            '[00:05.00]<00:05.00>流<00:05.40>光<00:05.80>歌<00:06.20>词\n'
            '[00:14.00]第二句歌词\n'
            '[00:22.00]第三句歌词\n'
            '[00:30.00]第四句歌词',
        translation: '[00:05.00]Fluid ambient lyrics',
      ),
    );
    app.refreshLyrics();
    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pumpAndSettle();

    final artworkSwitch = find.byKey(const ValueKey('playing-artwork-switch'));
    expect(artworkSwitch, findsOneWidget);
    expect(app.artworkStyle, 'record');
    expect(app.currentArtworkStyle, 'record');
    for (final expected in ['square', 'circle', 'wave', 'halo', 'record']) {
      await tester.tap(artworkSwitch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(app.currentArtworkStyle, expected);
      expect(app.artworkStyle, 'record');
      expect(find.byKey(const ValueKey('artwork-style-toast')), findsOneWidget);
      await tester.pumpAndSettle();
    }

    // 3. 歌词页纯净观感（移除底部常驻校准条），前奏展示间奏呼吸点，手滑展示时间准星
    await tester.tap(find.text('歌词').last);
    await tester.pumpAndSettle();
    expect(app.immersive, isTrue);
    expect(find.byKey(const ValueKey('lyrics-light-toolbar')), findsNothing);
    expect(find.text('校准歌词'), findsNothing);
    expect(find.byKey(const ValueKey('lyrics-interlude-dots')), findsOneWidget);

    // 推进到逐字歌词行与手滑浏览态
    engine.positionEvents.add(const Duration(milliseconds: 5600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.byType(LyricsPane), const Offset(0, -140));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('lyrics-seek-crosshair')), findsOneWidget);

    // 更多面板在歌词模式下置顶「歌词与互动」，可一键开关翻译与打开设置
    await tester.tap(find.byTooltip('更多播放选项').last);
    await tester.pumpAndSettle();
    expect(find.text('校准歌词时间'), findsOneWidget);
    expect(find.text('歌词翻译'), findsOneWidget);
    await tester.tap(find.text('歌词翻译'));
    await tester.pumpAndSettle();
    expect(app.showTranslation, isFalse);

    // 歌词简繁转换与对齐偏好可正常切换
    expect(app.lyricsScript, 'original');
    app.setPreference('lyricsScript', 'simplified');
    app.setPreference('lyricsAlignment', 'center');
    await tester.pumpAndSettle();
    expect(app.lyricsScript, 'simplified');
    expect(app.lyricsAlignment, 'center');
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机端搜索底部播控统一、顶部歌曲用户分段栏与音乐库空态卡片美化', (tester) async {
    await pumpMobileApp(
      tester,
      size: const Size(390, 844),
      seedPlayback: false,
    );
    for (final list in app.library.playlists()) {
      app.library.deletePlaylist(list.id);
    }
    app.changed();
    await tester.pumpAndSettle();

    // 1. 音乐库无自建歌单时展示美化空卡片及快捷直达入口
    app.navigate(AppPage.library);
    await tester.pumpAndSettle();
    expect(find.text('还没有自建歌单'), findsOneWidget);
    expect(find.byType(DashedRoundedBorder), findsOneWidget);
    expect(find.byKey(const ValueKey('new-playlist')), findsOneWidget);
    expect(find.byKey(const ValueKey('library-empty-sync')), findsOneWidget);
    expect(find.byKey(const ValueKey('library-empty-backup')), findsOneWidget);

    // 创建空歌单并进入详情页，校验空歌单提示文案
    final playlistId = app.library.createPlaylist('深夜电台');
    app.changed();
    await tester.pumpAndSettle();
    expect(find.text('还没有自建歌单'), findsNothing);
    expect(find.text('深夜电台'), findsOneWidget);

    app.navigate(AppPage.playlist, playlist: playlistId);
    await tester.pumpAndSettle();
    expect(find.text('歌单里还没有歌曲'), findsOneWidget);
    expect(find.text('去搜索音乐'), findsOneWidget);
    expect(find.text('逛逛发现'), findsOneWidget);

    // 2. 打开手机端搜索页：未播放时隐藏底部占位条，顶部使用统一分段栏「歌曲 / 用户」
    app.navigate(AppPage.discover);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('search-type-tabs')), findsOneWidget);
    expect(find.text('歌曲'), findsOneWidget);
    expect(find.text('用户'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-mobile-player')), findsNothing);

    await tester.tap(find.text('用户'));
    await tester.pumpAndSettle();
    expect(app.userSearch, isTrue);

    await tester.tap(find.text('歌曲'));
    await tester.pumpAndSettle();
    expect(app.userSearch, isFalse);

    // 3. 在搜索页中开始播放后，底部显示与其他界面一致的 BottomPlayer(mobile: true)
    await app.playback.playOne(PlaybackItem.source(FavoriteFixture.entry(1)));
    await tester.pumpAndSettle();

    final searchPlayer = find.byKey(const ValueKey('search-mobile-player'));
    expect(searchPlayer, findsOneWidget);
    expect(tester.widget<BottomPlayer>(searchPlayer).mobile, isTrue);

    // 点击底部队列按钮可在搜索页之上弹出播放队列
    await tester.tap(
      find.descendant(of: searchPlayer, matching: find.byTooltip('播放队列')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QueuePane), findsOneWidget);
    Navigator.of(tester.element(find.byType(QueuePane))).pop();
    await tester.pumpAndSettle();

    // 点击底部信息区可直接滑入完整播放页，返回后仍停留在搜索页
    await tester.tap(
      find.descendant(of: searchPlayer, matching: find.byTooltip('打开正在播放')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(PlayingPage), findsOneWidget);
    Navigator.of(tester.element(find.byType(PlayingPage))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-type-tabs')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页打开与下拉关闭转场期间冻结高频子动画、复用轻量背景图且不回弹闪跳', (tester) async {
    const tinyPng =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
    await pumpMobileApp(
      tester,
      size: const Size(390, 844),
      seedPlayback: false,
    );
    app.setPreference('artworkStyle', 'record');
    await app.playback.playItems([
      PlaybackItem.source(
        const MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '1'),
          title: '转场性能验证曲目',
          artwork: tinyPng,
        ),
      ),
    ]);
    await tester.pump();

    double discRotationSin() {
      final vinylLabel = find.text('BILIMUSIC');
      final transforms = find
          .ancestor(of: vinylLabel, matching: find.byType(Transform))
          .evaluate()
          .map((e) => e.widget as Transform)
          .where(
            (t) =>
                t.transform.storage[0] != 1.0 || t.transform.storage[1] != 0.0,
          )
          .toList();
      return transforms.isEmpty ? 0.0 : transforms.first.transform.storage[1];
    }

    // 1. 点击底部栏打开全屏播放页：280ms 滑入转场期间黑胶旋转保持静止
    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 140));
    expect(find.byType(PlayingPage), findsOneWidget);
    expect(discRotationSin(), closeTo(0.0, 1e-6));

    // 背景使用预烘焙低分辨率静态底图（<= 96px）直接绘制，
    // 转场期间无每帧 ImageFiltered/ShaderMask 全屏离屏 SaveLayer
    expect(
      find.descendant(
        of: find.byType(PlayingPage),
        matching: find.byType(ImageFiltered),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(PlayingPage),
        matching: find.byType(ShaderMask),
      ),
      findsNothing,
    );
    final bakedImages = find
        .descendant(
          of: find.byType(PlayingPage),
          matching: find.byType(RawImage),
        )
        .evaluate()
        .map((e) => (e.widget as RawImage).image)
        .whereType<ui.Image>()
        .where((img) => img.width <= 96 && img.height <= 96)
        .toList();
    expect(bakedImages.length, 1);

    // 2. 转场落定后黑胶自动起转
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 500));
    final activeSin = discRotationSin();
    expect(activeSin, isNot(closeTo(0.0, 1e-4)));

    // 3. 下拉超过阈值松手关闭：页面直接从当前下拉位置顺滑继续下滑，不先闪回顶部
    final header = find.byKey(const ValueKey('playing-source-context'));
    final gesture = await tester.startGesture(tester.getCenter(header));
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 140));
    await tester.pump();
    final yBeforeRelease = tester.getTopLeft(header).dy;
    expect(yBeforeRelease, greaterThan(140));

    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final yAfterRelease = tester.getTopLeft(header).dy;
    expect(yAfterRelease, greaterThanOrEqualTo(yBeforeRelease));
    final dismissClip = tester.widget<ClipRRect>(
      find
          .descendant(
            of: find.byKey(const ValueKey('mobile-playing-dismissible')),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    expect(dismissClip.clipBehavior, Clip.none);

    // 退场动画期间黑胶旋转已冻结
    final sinOnExitStart = discRotationSin();
    await tester.pump(const Duration(milliseconds: 100));
    if (find.text('BILIMUSIC').evaluate().isNotEmpty) {
      expect(discRotationSin(), closeTo(sinOnExitStart, 1e-4));
    }

    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(PlayingPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发现页与关注页移动端分段栏左右对称对齐、滑动切页、重复点击不丢分页且宽窄屏同步', (tester) async {
    await pumpMobileApp(tester, size: const Size(390, 844));

    // 1. 发现页顶部等宽分段栏左右边距对称且与页面 16px 内容区对齐
    final discoverTabs = find
        .ancestor(
          of: find.byKey(const ValueKey('discover-tab-featured')),
          matching: find.byType(MusicSegmentedTabs<String>),
        )
        .first;
    final discoverTabsRect = tester.getRect(discoverTabs);
    expect(discoverTabsRect.left, closeTo(16, 1));
    expect(390 - discoverTabsRect.right, closeTo(16, 1));

    // 2. 关注页顶部等宽分段栏左右对称对齐，支持左右滑动切换与点击切换
    app.navigate(AppPage.follows);
    await tester.pumpAndSettle();
    final followTabs = find
        .ancestor(
          of: find.byKey(const ValueKey('browse-tab-videos')),
          matching: find.byType(MusicSegmentedTabs<String>),
        )
        .first;
    final followTabsRect = tester.getRect(followTabs);
    expect(followTabsRect.left, closeTo(16, 1));
    expect(390 - followTabsRect.right, closeTo(16, 1));

    final followsPager = find.byKey(const ValueKey('follows-mobile-pages'));
    expect(followsPager, findsOneWidget);
    expect(app.browseView('follows').tab, 'videos');

    await tester.drag(followsPager, const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(app.browseView('follows').tab, 'updates');

    // 3. 重复点击当前已选 Tab 不重置分页进度
    app.browseView('follows').page = 2;
    await tester.tap(find.byKey(const ValueKey('browse-tab-updates')));
    await tester.pumpAndSettle();
    expect(app.browseView('follows').page, 2);

    // 右滑切回「关注的 UP」
    await tester.drag(followsPager, const Offset(320, 0));
    await tester.pumpAndSettle();
    expect(app.browseView('follows').tab, 'videos');

    // 4. 宽屏切换至 updates 后再缩窄为移动端，PageView 初始页与选中态一致
    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('follows-mobile-pages')), findsNothing);
    app.selectFollowTab('updates');
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    final syncedPager = tester.widget<PageView>(
      find.byKey(const ValueKey('follows-mobile-pages')),
    );
    expect(syncedPager.controller?.page?.round(), 1);
    expect(tester.takeException(), isNull);
  });
}

class _MobileTestFilePicker extends FilePickerPlatform {
  int pickCount = 0;

  @override
  Future<PlatformFile?> pickFile({
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
  }) async {
    pickCount++;
    return null;
  }
}
