import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/search_policy.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _PendingSearch {
  _PendingSearch(this.query, this.page, this.token);
  final String query;
  final int page;
  final CancelToken token;
  final response = Completer<SourcePage<MediaEntry>>();
}

class _SearchSource extends BilibiliClient {
  String accountId = '100';
  @override
  Future<AccountInfo?> account({CancelToken? cancelToken}) async =>
      AccountInfo(accountId, '测试用户', null);
  final requests = <_PendingSearch>[];
  final users = <_PendingUser>[];
  final orders = <String>[];
  bool failOrder = false;
  Stopwatch? watch;
  int? requestUs, responseUs, parseUs;
  int calls = 0, cancelled = 0;
  late final body = jsonEncode([
    for (var i = 1; i <= 30; i++) _entry(i).toJson(),
  ]);

  @override
  Future<SourcePage<Creator>> searchUsers(
    String query, {
    int page = 1,
    bool fansFirst = false,
    CancelToken? cancelToken,
  }) {
    final request = _PendingUser(cancelToken!);
    users.add(request);
    return request.response.future;
  }

  @override
  Future<SourcePage<MediaEntry>> searchVideos(
    String query, {
    int page = 1,
    int pageSize = 30,
    String order = 'totalrank',
    bool musicOnly = true,
    CancelToken? cancelToken,
  }) {
    calls++;
    orders.add('$order-$page');
    if (failOrder) {
      if (order == 'click' && page == 1) {
        return Future.error(const SourceException('network', '排序失败'));
      }
      return Future.value(
        SourcePage(
          [_entry(page, title: '$order-$page')],
          page: page,
          total: 3,
          pageSize: 1,
        ),
      );
    }
    if (watch != null) {
      requestUs = watch!.elapsedMicroseconds;
      return Future.delayed(const Duration(milliseconds: 24), () {
        responseUs = watch!.elapsedMicroseconds;
        if (cancelToken!.isCancelled) cancelled++;
        final entries = (jsonDecode(body) as List)
            .map((e) => MediaEntry.fromJson(e as Map<String, dynamic>))
            .toList();
        parseUs = watch!.elapsedMicroseconds;
        return SourcePage(entries, page: page, total: 30);
      });
    }
    final request = _PendingSearch(query, page, cancelToken!);
    requests.add(request);
    return request.response.future;
  }
}

class _PendingUser {
  _PendingUser(this.token);
  final CancelToken token;
  final response = Completer<SourcePage<Creator>>();
}

MediaEntry _entry(int index, {String? title, int board = 2017}) => MediaEntry(
  ref: SourceRef('BV1GJ411x${index.toString().padLeft(3, '0')}', cid: '$index'),
  title: title ?? '回归曲目 $index',
  boardV2: board,
);

void main() {
  late Directory folder;
  late AppState app;
  late _SearchSource source;

  setUp(() {
    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    folder = base.createTempSync('search-perf-');
    final library = LibraryStore.open(p.join(folder.path, 'library.sqlite'));
    source = _SearchSource();
    app = AppState(
      library: library,
      playback: PlaybackController(
        engine: TestEngine(),
        resolver: TestResolver(),
        library: library,
      ),
      source: source,
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: folder.path,
    );
  });

  tearDown(() async {
    await app.shutdown();
    app.playback.dispose();
    app.dispose();
    folder.deleteSync(recursive: true);
  });

  Future<void> openSearch(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  final input = find.byKey(const ValueKey('desktop-search-input'));
  final submit = find.byKey(const ValueKey('mobile-search-submit'));
  final results = find.byKey(const ValueKey('desktop-search-results'));

  test('S01 同词新排序失败，手动追加不得混入新条件第二页', () async {
    source.failOrder = true;
    await app.search('同词', navigateToPage: false);
    app.searchOrder = 'click';
    await app.search('同词', navigateToPage: false);
    await app.search('同词', navigateToPage: false, pageNumber: 2, append: true);
    expect(app.videos.data!.items.map((e) => e.title), ['totalrank-1']);
    expect(app.videos.data!.page, 1);
    expect(app.searchPage, 1);
    expect(source.orders, ['totalrank-1', 'click-1']);
    expect(app.videos.error, contains('综合排序'));
    expect(app.canPageSearch, isFalse);
    source.failOrder = false;
    final retry = app.retrySearch(navigateToPage: false);
    source.requests.single.response.complete(
      SourcePage([_entry(3, title: 'click-1')], total: 2, pageSize: 1),
    );
    await retry;
    expect(app.videos.data!.items.single.title, 'click-1');
    expect(app.displayedSearch!.order, 'click');
    expect(app.canPageSearch, isTrue);
    expect(app.videos.error, isNull);
  });

  test('相同请求合并、快速改词及切换分区和类型，迟到响应不清新状态', () async {
    Future<void> run(String word) => app.search(word, navigateToPage: false);
    final first = run('旧');
    final same = run('旧');
    expect(source.requests, hasLength(1));
    final second = run('新');
    app.musicOnly = false;
    final third = run('新');
    expect(source.requests.take(2).every((r) => r.token.isCancelled), isTrue);
    source.requests.last.response.complete(SourcePage([_entry(3)]));
    await third;
    source.requests[0].response.completeError(StateError('late'));
    source.requests[1].response.complete(SourcePage([_entry(2)]));
    await Future.wait([first, same, second]);
    expect(app.videos.data!.items.single.title, '回归曲目 3');
    expect(app.displayedSearch!.musicOnly, isFalse);
    expect(app.videos.error, isNull);
    app.userSearch = true;
    final user = run('新');
    expect(app.videos.data, isNull);
    app.fansFirst = true;
    final fans = run('新');
    expect(source.users.first.token.isCancelled, isTrue);
    source.users.last.response.complete(
      const SourcePage([
        Creator('1', 'A'),
        Creator('1', 'A副本'),
        Creator('1', '另一来源', provider: 'youtube'),
      ], more: true),
    );
    await fans;
    source.users.first.response.complete(const SourcePage([]));
    await user;
    final next = app.search(
      '新',
      pageNumber: 2,
      append: true,
      navigateToPage: false,
    );
    source.users.last.response.complete(
      const SourcePage([Creator('1', 'A'), Creator('2', 'B')], page: 2),
    );
    await next;
    expect(app.users.data!.items.map((c) => c.name), ['A', '另一来源', 'B']);
    expect(app.searchPage, 2);
    expect(app.displayedSearch!.fansFirst, isTrue);
  });

  test('追加失败重试只提交一次，分 P 与重名独立，空页及重复页终止接续', () async {
    final first = app.search('同名', navigateToPage: false);
    const p1 = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '1'),
      title: '同名',
    );
    const p2 = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '2'),
      title: '同名',
    );
    source.requests.single.response.complete(
      const SourcePage([p1, p1], more: true),
    );
    await first;
    Future<void> append(int n) =>
        app.search('同名', pageNumber: n, append: true, navigateToPage: false);
    final failure = append(2);
    source.requests.last.response.completeError(
      const SourceException('network', '加载失败'),
    );
    await failure;
    expect(app.searchPage, 1);
    expect(app.videos.error, '加载失败');
    final retry = app.retrySearch(navigateToPage: false);
    final other = append(2);
    expect(source.requests, hasLength(3));
    source.requests.last.response.complete(
      SourcePage([p1, p2, _entry(11, title: '同名')], page: 2, more: true),
    );
    await Future.wait([retry, other]);
    expect(app.videos.data!.items.map((e) => e.ref.cid), ['1', '2', '11']);
    await append(2);
    expect(source.requests, hasLength(3));
    final invalid = append(3);
    source.requests.last.response.complete(const SourcePage([p1], page: 2));
    await invalid;
    expect(app.searchPage, 2);
    expect(app.videos.error, contains('请求不一致'));
    final duplicate = append(3);
    source.requests.last.response.complete(
      const SourcePage([p1, p2], page: 3, more: true),
    );
    await duplicate;
    expect(app.videos.data!.items, hasLength(3));
    expect(app.videos.data!.hasMore, isFalse);
    final empty = app.search('空', navigateToPage: false);
    source.requests.last.response.complete(const SourcePage([], more: true));
    await empty;
    expect(app.videos.data!.hasMore, isFalse);
    expect(app.videos.data!.items, isEmpty);
  });

  test('缓存原始页重筛、强制刷新、退出和换号取消并隔离缓存', () async {
    Future<void> run({bool refresh = false}) =>
        app.search('词', navigateToPage: false, refresh: refresh);
    final first = run();
    source.requests.last.response.complete(
      SourcePage([_entry(1, title: '词 Cover')]),
    );
    await first;
    expect(app.filteredSearch, isEmpty);
    app.setPreference('searchConfig', <String, dynamic>{
      'versions': {'cover': 'allow'},
    });
    await run();
    expect(source.calls, 1);
    expect(app.filteredSearch.single.title, '词 Cover');
    final refresh = run(refresh: true);
    expect(source.calls, 2);
    source.requests.last.response.complete(SourcePage([_entry(2)]));
    await refresh;
    final pending = app.search('迟到', navigateToPage: false);
    final stale = source.requests.last;
    await app.logout();
    expect(stale.token.isCancelled, isTrue);
    expect(app.videos.data, isNull);
    final postLogout = run();
    expect(source.calls, 4);
    source.requests.last.response.complete(SourcePage([_entry(4)]));
    await postLogout;
    stale.response.complete(SourcePage([_entry(3)]));
    await pending;
    expect(app.videos.data!.items.single.ref.cid, '4');
    for (final id in ['100', '200']) {
      source.accountId = id;
      await app.checkAccount();
      expect(app.videos.data, isNull);
      final next = run();
      source.requests.last.response.complete(
        SourcePage([_entry(int.parse(id))]),
      );
      await next;
      expect(app.videos.data!.items.single.ref.cid, id);
    }
    expect(source.calls, 6);
  });

  test('缓存时间到期和最近最少使用淘汰都重新读取', () async {
    var elapsed = Duration.zero;
    final session = SearchSession(now: () => elapsed);
    source.failOrder = true;
    Future<void> read(String keyword) => session.request(
      identity: (
        keyword: keyword,
        provider: 'bilibili',
        order: 'totalrank',
        users: false,
        musicOnly: true,
        fansFirst: false,
        account: 0,
      ),
      number: 1,
      append: false,
      refresh: false,
      source: source,
      current: () => true,
      notify: () {},
      remember: (_) {},
    );
    await read('a');
    await read('a');
    expect(source.calls, 1);
    elapsed = SearchSession.lifetime;
    await read('a');
    expect(source.calls, 2);
    for (var i = 0; i < SearchSession.maxPages; i++) {
      await read('item$i');
    }
    await read('a');
    expect(source.calls, SearchSession.maxPages + 3);
  });

  testWidgets('换序失败标出旧条件，禁用加载更多，点击重试后可主动刷新', (tester) async {
    source.failOrder = true;
    await openSearch(tester);
    await tester.enterText(input, '试验');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    app.searchOrder = 'click';
    await app.search('试验', navigateToPage: false);
    await tester.pumpAndSettle();
    expect(find.textContaining('当前仍为综合排序'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
    source.failOrder = false;
    await tester.tap(find.text('重试'));
    await tester.pump();
    source.requests.last.response.complete(SourcePage([_entry(9)], more: true));
    await tester.pumpAndSettle();
    expect(find.text('回归曲目 9'), findsOneWidget);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.tap(find.byTooltip('刷新搜索结果'));
    await tester.pump();
    expect(source.requests, hasLength(2));
    source.requests.last.response.complete(SourcePage([_entry(10)]));
    await tester.pumpAndSettle();
    expect(find.text('回归曲目 10'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('首屏计时 固定来源分段及请求次数', (tester) async {
    await openSearch(tester);
    expect(source.body, isNotEmpty);
    final watch = source.watch = Stopwatch()..start();
    final samples = <String, List<int>>{};
    var errors = 0, empty = 0;
    Future<void> sample(String kind, String keyword) async {
      await tester.enterText(input, keyword);
      await tester.pump();
      source.requestUs = source.responseUs = source.parseUs = null;
      final calls = source.calls;
      watch.reset();
      await tester.runAsync(() async {
        await app.search(
          keyword,
          navigateToPage: false,
          refresh: kind == 'refresh',
        );
      });
      final raw = app.videos.data;
      if (app.videos.error != null) errors++;
      if (raw == null || app.visibleSearch.isEmpty) empty++;
      final filtered = watch.elapsedMicroseconds;
      await tester.pump();
      final frame = watch.elapsedMicroseconds;
      expect(find.text('回归曲目 1'), findsOneWidget);
      (samples[kind] ??= []).add(frame);
      debugPrint(
        'SEARCH us $kind 0 ${source.requestUs} ${source.responseUs} ${source.parseUs} $filtered $frame calls=${source.calls - calls}',
      );
    }

    for (var i = 0; i < 30; i++) {
      await sample('first', '回归 $i');
      await sample('repeat', '回归 $i');
      await sample('refresh', '回归 $i');
      await sample('revisit', '回归 0');
    }
    for (final entry in samples.entries) {
      final list = entry.value..sort();
      debugPrint(
        'SEARCH ${entry.key} n=${list.length} p50=${list[14]} p95=${list[28]} max=${list.last}',
      );
    }
    debugPrint(
      'SEARCH calls=${source.calls} errors=$errors empty=$empty cancelled=${source.cancelled}',
    );
    expect([errors, empty, source.cancelled], [0, 0, 0]);
    expect(source.calls, 60);
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('筛选快照保留原顺序并响应无版本变化的搜索偏好更新', () async {
    final standard = _entry(1, title: '夜曲');
    final cover = _entry(2, title: '夜曲 Cover');
    final other = _entry(3, title: '夜曲 recover');
    app.query = '夜曲';
    app.videos.data = SourcePage([standard, cover, other], total: 3);
    final filtered = app.filteredSearch;
    expect(filtered, [standard, other]);
    expect(identical(app.visibleSearch, filtered), isTrue);
    expect(identical(app.filteredSearch, filtered), isTrue);
    expect(() => filtered.clear(), throwsUnsupportedError);

    app.searchShowAll = true;
    expect(app.visibleSearch, [standard, cover, other]);
    expect(identical(app.filteredSearch, filtered), isTrue);
    final revision = app.library.revision;
    app.setPreference('searchConfig', <String, dynamic>{
      'versions': {'cover': 'allow'},
      'exclude': ['recover'],
    });
    expect(app.library.revision, revision);
    expect(app.filteredSearch, [standard, cover]);
    expect(app.visibleSearch, [standard, cover, other]);

    app.searchShowAll = false;
    final updated = app.filteredSearch;
    app.library.invalidatePreferences();
    expect(identical(app.filteredSearch, updated), isTrue);
    await app.search('未提交', pageNumber: 2, append: true);
    expect(source.requests, isEmpty);
    expect(app.query, '夜曲');
  });

  test('搜索匹配保留单词边界、分区例外、排除原因和明确版本关键词', () {
    const config = SearchConfig(exclude: ['DJ', '鬼畜', '鬼畜']);
    final result = _entry(1, title: '鬼畜 AI_cover · live / DJ', board: 2018);
    expect(SearchFilter(config, '普通搜索').reasons(result), [
      '音乐现场',
      '现场／饭拍',
      '翻唱',
      'AI版本',
      '排除词：DJ',
      '排除词：鬼畜',
    ]);
    expect(searchFilterReasons(result, config, 'LIVE AI COVER'), [
      '排除词：DJ',
      '排除词：鬼畜',
    ]);
    expect(
      SearchFilter(config, '').allows(_entry(2, title: 'deliver Adjacent')),
      isTrue,
    );
  });

  test('收藏与关注批量查询保留来源键、分 P 和提供方边界', () {
    final one = _entry(1);
    app.library.addSources([one], favorite: true);
    final differentPart = SourceRef(one.ref.bvid, cid: '900');
    const otherProvider = SourceRef.youtube('00000000001');
    expect(
      app.library.sourceFavoriteKeys([
        for (var i = 0; i < 600; i++) SourceRef('unmatched-$i'),
        one.ref,
        differentPart,
        otherProvider,
        one.ref,
      ]),
      {one.ref.key},
    );
    expect(app.library.isSourceFavorite(one.ref), isTrue);
    expect(app.library.isSourceFavorite(differentPart), isFalse);
    const author = Creator('7', '关注对象');
    const sameId = Creator('7', '另一站', provider: 'qq');
    app.library.setFollow(author, true);
    expect(app.library.followedCreatorKeys([author, sameId]), {author.key});
  });

  testWidgets('手机窄屏等候和取消不挤压搜索头，也不重建 MaterialApp', (tester) async {
    await openSearch(tester);
    final root = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final tabs = find.byKey(const ValueKey('search-type-tabs'));
    final actions = find.byKey(const ValueKey('mobile-search-actions'));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    for (final width in [320.0, 360.0, 390.0]) {
      tester.view.physicalSize = Size(width, 844);
      await tester.pumpAndSettle();
      await tester.enterText(input, '搜索 $width');
      await tester.tap(submit);
      await tester.pump(const Duration(milliseconds: 160));
      final request = source.requests.last;
      expect(app.videos.busy, isTrue);
      expect(find.byTooltip('取消搜索'), findsOneWidget);
      expect(find.text('取消'), findsNothing);
      final busyTabs = tester.getRect(tabs);
      final busyActions = tester.getRect(actions);
      final busySubmit = tester.getRect(submit);
      expect(busyTabs.right, lessThanOrEqualTo(width));
      expect(tester.takeException(), isNull);

      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(request.token.isCancelled, isTrue);
      expect(app.videos.busy, isFalse);
      expect(find.byTooltip('搜索'), findsOneWidget);
      expect(tester.getRect(tabs), busyTabs);
      expect(tester.getRect(actions), busyActions);
      expect(tester.getRect(submit), busySubmit);
      expect(
        identical(tester.widget<MaterialApp>(find.byType(MaterialApp)), root),
        isTrue,
      );
      request.response.complete(SourcePage([_entry(1)]));
      await tester.pump();
      expect(app.videos.data, isNull);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('IME 变化只收起底部播放栏，继续编辑草稿不重建已有歌曲行', (tester) async {
    final song = _entry(1);
    app.query = '旧词';
    app.videos.data = SourcePage([song], total: 1);
    app.playback.addItems([PlaybackItem.source(song)]);
    await openSearch(tester);

    final row = find.byKey(ValueKey('search-video-${song.ref.bvid}'));
    final footer = find.byKey(const ValueKey('search-mobile-player'));
    expect(footer, findsOneWidget);
    final initialRow = tester.widget<TrackRow>(row);
    final oldHeight = tester.getSize(results).height;
    for (final inset in [80.0, 140.0, 260.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pump(const Duration(milliseconds: 16));
      expect(footer, findsNothing);
      final bottom = tester.getBottomRight(results).dy;
      expect(bottom, lessThanOrEqualTo(844 - inset));
      if (inset >= 140) {
        expect(tester.getSize(results).height, lessThan(oldHeight));
      }
      expect(identical(tester.widget<TrackRow>(row), initialRow), isTrue);
    }
    await tester.enterText(input, '新');
    await tester.pump();
    final firstDraftRow = tester.widget<TrackRow>(row);
    await tester.enterText(input, '新的草稿');
    await tester.pump();
    expect(identical(tester.widget<TrackRow>(row), firstDraftRow), isTrue);
    expect(source.requests, isEmpty);

    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(footer, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('未提交草稿不能触底串页；已读全被过滤仍可加载下一页', (tester) async {
    final oldSearch = app.search('旧搜索', navigateToPage: false);
    source.requests.single.response.complete(
      SourcePage(
        [for (var i = 1; i <= 18; i++) _entry(i)],
        page: 1,
        pageSize: 18,
        total: 36,
        more: true,
      ),
    );
    await oldSearch;
    expect(app.canPageSearch, isTrue);
    source.requests.clear();
    await openSearch(tester);
    await tester.enterText(input, '新搜索');
    await tester.pump();
    await tester.drag(results, const Offset(0, -2200));
    await tester.pumpAndSettle();
    expect(app.query, '旧搜索');
    expect(source.requests, isEmpty);

    await tester.tap(submit);
    await tester.pump();
    expect(source.requests.map((r) => (r.query, r.page)), [('新搜索', 1)]);
    source.requests.last.response.complete(
      SourcePage(
        [_entry(40, title: '某曲现场', board: 2018)],
        page: 1,
        pageSize: 1,
        total: 2,
        more: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的结果'), findsOneWidget);
    expect(find.textContaining('已筛除 1 条'), findsOneWidget);
    expect(find.textContaining('音乐现场'), findsOneWidget);
    expect(find.text('显示全部'), findsOneWidget);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.ensureVisible(find.text('加载更多'));
    await tester.tap(find.text('加载更多'));
    await tester.pump();
    expect(source.requests.map((r) => (r.query, r.page)), [
      ('新搜索', 1),
      ('新搜索', 2),
    ]);
    source.requests.last.response.complete(
      SourcePage([_entry(41)], page: 2, pageSize: 1, total: 2, more: false),
    );
    await tester.pumpAndSettle();
    expect(find.text('回归曲目 41'), findsOneWidget);
    expect(app.videos.data!.items, hasLength(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
