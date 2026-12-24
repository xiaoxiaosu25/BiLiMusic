import 'dart:async';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/ui/actions.dart';
import 'package:bilimusic/ui/browse_pages.dart';
import 'package:bilimusic/ui/comments_dialog.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

MediaEntry bili(int id, {int? current = 2018, int? legacy = 3}) => MediaEntry(
  ref: SourceRef('BV${id.toString().padLeft(10, '0')}', cid: '$id'),
  title: '音乐$id',
  aid: '$id',
  board: legacy,
  boardV2: current,
  boardNameV2: current == 2018 ? '音乐' : '游戏',
  uploaderId: '$id',
);

class AccountSource extends BilibiliClient {
  final commentReads =
      <
        ({String id, bool newest, int page, String? cursor, CancelToken? token})
      >[];
  final replyReads = <({String root, int page, CancelToken? token})>[];
  bool failReplyOnce = false;
  String? commentFailure, replyFailure;
  Completer<SourcePage<SourceComment>>? commentGate;
  Completer<SourcePage<SourceComment>>? replyGate;
  @override
  Future<SourcePage<SourceComment>> comments(
    MediaEntry entry, {
    bool newest = false,
    int page = 1,
    String? cursor,
    CancelToken? cancelToken,
  }) async {
    commentReads.add((
      id: entry.ref.id,
      newest: newest,
      page: page,
      cursor: cursor,
      token: cancelToken,
    ));
    if (commentGate != null && entry.ref.id == bili(1).ref.id) {
      return commentGate!.future;
    }
    if (commentFailure case final kind?) {
      throw SourceException(kind, '评论读取失败');
    }
    if (newest) {
      return const SourcePage([], total: 0, pageSize: 20, more: false);
    }
    return SourcePage(
      [
        SourceComment(
          'root',
          '作者',
          '${entry.ref.id}评论$page',
          replyCount: 40,
          replyCursor: 'root-first',
          publishedText: '2 days ago',
        ),
      ],
      page: page,
      pageSize: 20,
      more: page == 1,
      nextCursor: page == 1 ? 'main-next' : null,
    );
  }

  Future<SourcePage<SourceComment>> mockCommentReplies(
    MediaEntry entry,
    String rootId, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    replyReads.add((root: rootId, page: page, token: cancelToken));
    if (replyGate != null) return replyGate!.future;
    if (replyFailure case final kind?) {
      throw SourceException(kind, '回复读取失败');
    }
    if (page == 2 && failReplyOnce) {
      failReplyOnce = false;
      throw const SourceException('network', '回复读取失败');
    }
    return SourcePage(
      [SourceComment('reply$page', '回复作者', '回复$page')],
      page: page,
      pageSize: 20,
      more: page == 1,
    );
  }
}

class _TestCommentsApp extends AppState {
  _TestCommentsApp({
    required super.library,
    required super.playback,
    required AccountSource super.source,
    required super.catalogues,
    required super.lyricsClient,
    required super.vault,
    required super.dataDirectory,
  });

  @override
  Future<SourcePage<SourceComment>> sourceCommentReplies(
    MediaEntry entry,
    String rootId, {
    int page = 1,
    String? cursor,
    CancelToken? cancelToken,
  }) => (source as AccountSource).mockCommentReplies(
    entry,
    rootId,
    page: page,
    cancelToken: cancelToken,
  );
}

void main() {
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  late AppState app;
  late AccountSource source;
  void create({WidgetTester? tester}) {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final directory = root.createTempSync('discovery-final-').path;
    final library = LibraryStore.open(p.join(directory, 'library.sqlite'));
    source = AccountSource();
    app = _TestCommentsApp(
      library: library,
      source: source,
      catalogues: CatalogueClient(),
      playback: PlaybackController(
        engine: TestEngine(),
        resolver: TestResolver(),
        library: library,
      ),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: directory,
    );
    addTearDown(() async {
      if (tester != null) await tester.pumpWidget(const SizedBox.shrink());
      final closing = app.shutdown();
      if (tester != null) await tester.pump();
      await closing;
      app.playback.dispose();
      app.dispose();
    });
  }

  Future<void> scene(WidgetTester tester, Widget body) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.light),
        home: Scaffold(body: body),
      ),
    );
    await step(tester);
  }

  testWidgets('主评论与回复游标分页、错误重试保留目标页，最新空页', (tester) async {
    create(tester: tester);
    await scene(tester, CommentsDialog(app: app, entry: bili(2)));
    expect(find.text('2 days ago · 0 赞'), findsOneWidget);
    final main = tester.widget<PagePagination>(
      find.byKey(const ValueKey('comments-pagination')),
    );
    main.onPage(2);
    await step(tester);
    expect(source.commentReads.last.cursor, 'main-next');
    expect(source.commentReads.last.page, 2);
    await tester.tap(find.byKey(const ValueKey('comment-replies-root')));
    await step(tester);
    expect(source.replyReads.last.page, 1);
    source.failReplyOnce = true;
    tester.widget<PagePagination>(find.byType(PagePagination).first).onPage(2);
    await step(tester);
    expect(find.text('回复1'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await step(tester);
    expect(source.replyReads.last.page, 2);
    expect(find.text('回复2'), findsOneWidget);
    await tester.tap(find.text('最新'));
    await step(tester);
    expect(source.commentReads.last.newest, true);
    expect(source.commentReads.last.page, 1);
    expect(find.text('暂无评论'), findsOneWidget);
    expect(find.text('回复2'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await step(tester);
  });

  testWidgets('刷新失败或取消保留主评论及回复，重试成功才替换首屏', (tester) async {
    create(tester: tester);
    await scene(tester, CommentsDialog(app: app, entry: bili(1)));
    tester
        .widget<PagePagination>(
          find.byKey(const ValueKey('comments-pagination')),
        )
        .onPage(2);
    await step(tester);
    await tester.tap(find.byKey(const ValueKey('comment-replies-root')));
    await step(tester);
    tester.widget<PagePagination>(find.byType(PagePagination).first).onPage(2);
    await step(tester);
    source.commentFailure = 'network';
    await tester.tap(find.byKey(const ValueKey('comments-refresh')));
    await step(tester);
    expect(find.text('${bili(1).ref.id}评论2'), findsOneWidget);
    expect(find.text('回复2'), findsOneWidget);
    expect(
      tester
          .widget<PagePagination>(
            find.byKey(const ValueKey('comments-pagination')),
          )
          .page,
      2,
    );
    expect(source.commentReads.last.page, 1);
    expect(source.commentReads.last.cursor, isNull);
    source.commentFailure = null;
    final gate = source.commentGate = Completer<SourcePage<SourceComment>>();
    await tester.tap(find.text('重试'));
    await step(tester);
    await tester.tap(find.text('取消'));
    await step(tester);
    expect(find.text('${bili(1).ref.id}评论2'), findsOneWidget);
    expect(find.text('回复2'), findsOneWidget);
    expect(source.commentReads.last.token!.isCancelled, true);
    gate.complete(
      const SourcePage([SourceComment('late', '作者', '已取消的首屏')], pageSize: 20),
    );
    await step(tester);
    expect(find.text('已取消的首屏'), findsNothing);
    source.commentGate = null;
    await tester.tap(find.byKey(const ValueKey('comments-refresh')));
    await step(tester);
    expect(find.text('${bili(1).ref.id}评论1'), findsOneWidget);
    expect(find.text('回复2'), findsNothing);
    expect(
      tester
          .widget<PagePagination>(
            find.byKey(const ValueKey('comments-pagination')),
          )
          .page,
      1,
    );
  });

  testWidgets('主评论和回复游标失效时从首页重读，不重复失效游标', (tester) async {
    create(tester: tester);
    await scene(tester, CommentsDialog(app: app, entry: bili(2)));
    source.commentFailure = 'stale-cursor';
    tester
        .widget<PagePagination>(
          find.byKey(const ValueKey('comments-pagination')),
        )
        .onPage(2);
    await step(tester);
    expect(find.text('${bili(2).ref.id}评论1'), findsOneWidget);
    source.commentFailure = null;
    await tester.tap(find.text('从首页重读'));
    await step(tester);
    expect(source.commentReads.last.page, 1);
    expect(source.commentReads.last.cursor, isNull);
    await tester.tap(find.byKey(const ValueKey('comment-replies-root')));
    await step(tester);
    source.replyFailure = 'stale-cursor';
    tester.widget<PagePagination>(find.byType(PagePagination).first).onPage(2);
    await step(tester);
    expect(find.text('回复1'), findsOneWidget);
    final before = source.replyReads.length;
    source.replyFailure = null;
    await tester.tap(find.text('从首页重读'));
    await step(tester);
    expect(source.replyReads.length, before);
    expect(source.commentReads.last.page, 1);
    expect(find.text('回复1'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('comment-replies-root')));
    await step(tester);
    expect(source.replyReads.last.page, 1);
  });

  testWidgets('切视频取消主评论和回复，迟到响应不污染新视频', (tester) async {
    create(tester: tester);
    final selected = ValueNotifier(bili(1));
    addTearDown(selected.dispose);
    source.commentGate = Completer<SourcePage<SourceComment>>();
    await scene(
      tester,
      ValueListenableBuilder(
        valueListenable: selected,
        builder: (context, value, _) => CommentsDialog(
          key: const ValueKey('comments'),
          app: app,
          entry: value,
        ),
      ),
    );
    selected.value = bili(2);
    await step(tester);
    source.commentGate!.complete(
      const SourcePage([SourceComment('old', '旧作者', '旧评论')], total: 1),
    );
    await step(tester);
    expect(source.commentReads.first.token!.isCancelled, true);
    expect(find.text('旧评论'), findsNothing);
    source.replyGate = Completer<SourcePage<SourceComment>>();
    await tester.tap(find.byKey(const ValueKey('comment-replies-root')));
    await step(tester);
    selected.value = bili(3);
    await step(tester);
    source.replyGate!.complete(
      const SourcePage([SourceComment('old-reply', '旧回复者', '旧回复')], total: 1),
    );
    await step(tester);
    expect(source.replyReads.last.token!.isCancelled, true);
    expect(find.text('旧回复'), findsNothing);
    expect(find.text('${bili(3).ref.id}评论1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await step(tester);
  });

  testWidgets('评论弹窗显示完整分页样式并禁用游标尾页直跳；窄屏榜单支持翻页', (tester) async {
    create(tester: tester);
    await scene(tester, CommentsDialog(app: app, entry: bili(2)));
    final paging = find.byKey(const ValueKey('comments-pagination'));
    expect(tester.widget<PagePagination>(paging).collectionStyle, true);
    expect(tester.widget<PagePagination>(paging).allowJump, false);
    expect(
      find.descendant(of: paging, matching: find.text('页')),
      findsOneWidget,
    );
    final lastButton = tester.widget<IconButton>(
      find.descendant(
        of: paging,
        matching: find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == '最后一页',
        ),
      ),
    );
    expect(lastButton.onPressed, isNull);
    await tester.tap(find.descendant(of: paging, matching: find.text('下一页')));
    await step(tester);
    expect(source.commentReads.last.page, 2);
    await tester.tap(find.descendant(of: paging, matching: find.text('上一页')));
    await step(tester);
    expect(source.commentReads.last.page, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await step(tester);
  });

  testWidgets('窄屏榜单分页懒加载而不是一次堆满全部曲目，触底自动加载更多', (tester) async {
    create(tester: tester);
    app.chartDetails = MusicChart(
      provider: 'netease',
      title: '网易云热歌榜',
      sourceUrl: 'https://music.163.com/#/discover/toplist?id=3778678',
      fetchedAt: DateTime(2026, 11, 28),
      songs: [
        for (var i = 1; i <= 45; i++)
          CatalogueSong(
            id: '$i',
            provider: 'netease',
            title: '榜单歌曲$i',
            artists: const ['歌手'],
            rank: i,
          ),
      ],
    );
    app.charts.data = app.chartDetails!.songs;
    app.chartPage = 1;
    await scene(
      tester,
      ListenableBuilder(
        listenable: app,
        builder: (context, _) =>
            ChartsBrowsePage(app: app, actions: MusicActions(context, app)),
      ),
    );
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    await step(tester);
    expect(find.text('榜单歌曲1'), findsOneWidget);
    expect(find.text('榜单歌曲31'), findsNothing);
    expect(find.text('下一页'), findsNothing);
    final list = find.byKey(const ValueKey('browse-list-netease'));
    final verticalScroll = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.text('榜单歌曲31'),
      500,
      scrollable: verticalScroll,
    );
    await step(tester);
    expect(app.chartPage, 2);
    expect(find.text('榜单歌曲31'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('已加载全部 45 项'),
      500,
      scrollable: verticalScroll,
    );
    expect(find.text('已加载全部 45 项'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await step(tester);
  });

  testWidgets('关注作者仅有一两位时卡片保持固定列宽不横向铺满', (tester) async {
    create(tester: tester);
    app.library.setFollow(
      const Creator('42', '测试作者', provider: 'bilibili'),
      true,
    );
    await scene(
      tester,
      Builder(
        builder: (context) =>
            FollowsBrowsePage(app: app, actions: MusicActions(context, app)),
      ),
    );
    final card = find.byKey(const ValueKey('follow-author-42'));
    expect(card, findsOneWidget);
    expect(tester.getSize(card).width, lessThan(400));
    await tester.pumpWidget(const SizedBox.shrink());
    await step(tester);
  });
}
