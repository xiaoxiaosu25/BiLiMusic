import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/search_policy.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/validation/browse_fixture.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:material_ui/material_ui.dart';

import 'test_support.dart';

class NoLyrics extends LyricsClient {
  @override
  Future<LyricSearchResult> search(
    LyricQuery query, {
    CancelToken? cancelToken,
    void Function(LyricSearchResult)? onResults,
  }) async => const LyricSearchResult([], {});
}

class PendingBrowseFixture extends BrowseFixtureAdapter {
  final chartReads = <(RequestOptions, Completer<void>)>[];
  final collectionReads = <(RequestOptions, Completer<void>)>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    final path = request.uri.path;
    final reads = path.endsWith('music_list')
        ? chartReads
        : path.endsWith('seasons_archives_list') ||
              path.endsWith('/series/archives')
        ? collectionReads
        : null;
    if (reads != null) {
      final done = Completer<void>();
      reads.add((request, done));
      await Future.any([
        done.future,
        if (cancelFuture != null)
          cancelFuture.then((_) {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.cancel,
            );
          }),
      ]);
    }
    return super.fetch(request, body, cancelFuture);
  }
}

class AvatarBackfillSource extends BilibiliClient {
  AvatarBackfillSource({this.gate});

  final Completer<void>? gate;
  final queries = <String>[];
  CancelToken? profileToken;

  @override
  Future<SourcePage<Creator>> searchUsers(
    String query, {
    int page = 1,
    bool fansFirst = false,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    profileToken = cancelToken;
    if (gate != null) await gate!.future;
    return const SourcePage([
      Creator(
        '301',
        '待补全作者',
        avatar: 'https://i0.hdslb.com/bfs/face/backfill.jpg',
        description: '回填简介',
        fans: 5,
      ),
    ], total: 1);
  }
}

Future<void> waitForBrowse(bool Function() ready) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    if (ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  throw StateError('浏览请求没有进入预期状态');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState app;
  late BrowseFixtureAdapter fixture;
  late TestEngine engine;
  AppState create({
    BilibiliClient? source,
    BrowseFixtureAdapter? adapter,
    String? dataDirectory,
  }) {
    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final runtime = dataDirectory == null
        ? base.createTempSync('browse-')
        : Directory(dataDirectory);
    final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
    fixture = adapter ?? BrowseFixtureAdapter();
    final client =
        source ?? BilibiliClient(http: Dio()..httpClientAdapter = fixture);
    engine = TestEngine();
    final instance = AppState(
      library: library,
      source: client,
      playback: PlaybackController(
        engine: engine,
        resolver: DevicePlaybackResolver(client, library),
        library: library,
      ),
      catalogues: CatalogueClient(http: Dio()..httpClientAdapter = fixture),
      lyricsClient: NoLyrics(),
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
    );
    app = instance;
    addTearDown(() async {
      await instance.shutdown();
      instance.playback.dispose();
      instance.dispose();
    });
    return instance;
  }

  const song = CatalogueSong(
    id: '100',
    provider: 'netease',
    title: '有何不可',
    artists: ['许嵩'],
  );

  test('退出取消作者资料回填，迟到结果不通知界面', () async {
    final gate = Completer<void>();
    final source = AvatarBackfillSource(gate: gate);
    create(source: source);
    var notifications = 0;
    app.addListener(() => notifications++);
    app.setFollow(const Creator('301', '待补全作者'), true);
    expect(source.queries, ['待补全作者']);
    expect(source.profileToken?.isCancelled, isFalse);
    final before = notifications;
    await app.shutdown(persistQueue: false);
    expect(source.profileToken?.isCancelled, isTrue);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(notifications, before);
  });

  testWidgets('S02 点击选错了改为第二 P，当前重复项、原队列和默认版本正确', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    create();
    final pc = app.playback;
    final item = PlaybackItem.chart(song);
    final original = pc.playItems([item, item], start: 1);
    Future<void> advance() async {
      for (var i = 0; i < 18; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 4)),
        );
      }
    }

    try {
      await advance();
      expect(await original, isTrue);
      final ids = pc.queue.items.map((row) => row.id).toList();
      await tester.pumpWidget(MusicApp(app: app));
      await advance();
      await tester.tap(find.text('选错了，换版本'));
      await advance();
      await tester.tap(find.text('选择').first);
      await advance();
      await tester.tap(find.text('2. 有何不可 现场'));
      await advance();
      expect(pc.queue.items.map((row) => row.id), ids);
      expect(pc.queue.currentId, ids[1]);
      expect(pc.committed!.entry!.ref.cid, '2');
      expect(pc.committed!.inferred, isFalse);
      expect(
        app.library.findCatalogueSong(song)!.defaultVersionId,
        app.library.versionForRef(pc.committed!.entry!.ref)!.id,
      );
      expect(find.text('选错了，换版本'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      final closed = app.shutdown(persistQueue: false);
      await advance();
      await closed;
    }
  });

  test('榜单无音源也可收藏、重开和导出；入队不预取其后来源', () async {
    create();
    app.favoriteCatalogue(song);
    final saved = app.library.songForCatalogue('netease', '100')!;
    expect(app.library.isFavorite(saved.id), true);
    expect(app.library.versions(saved.id), isEmpty);
    expect(fixture.requests, isEmpty);
    final exported = await app.library.exportBackup();
    expect(jsonDecode(exported)['library']['catalogLinks'], isNotEmpty);
    final reopened = LibraryStore.open(app.library.filePath);
    expect(reopened.songForCatalogue('netease', '100')!.id, saved.id);
    reopened.close();
    final songs = [
      song,
      const CatalogueSong(
        id: '101',
        provider: 'netease',
        title: '清明雨上',
        artists: ['许嵩'],
      ),
    ];
    app.playback.addItems(songs.map(PlaybackItem.chart).toList());
    expect(fixture.requests, isEmpty);
    await app.playback.select(app.playback.queue.items.first.id, play: true);
    expect(app.playback.committed!.entry!.ref.cid, '1');
    expect(
      fixture.requests.where((r) => r.uri.path.endsWith('/playurl')).length,
      1,
    );
    expect(app.playback.queue.items.map((item) => item.value.title), [
      '有何不可',
      '清明雨上',
    ]);
  });
  test('明确、本成员固定、歌曲默认优先于优先结果和自动匹配', () async {
    create();
    app.favoriteCatalogue(song);
    final metadata = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(0)),
    );
    final saved = app.library.selectCatalogueSource(song, metadata.parts[1]);
    final explicit = app.library.versionForRef(metadata.parts[1].ref)!.id;
    app.library.saveSource(metadata.parts.first, targetSongId: saved.id);
    final pinned = app.library.versionForRef(metadata.parts.first.ref)!.id;
    await app.preferSearchResult(
      await app.source.metadata(SourceRef(BrowseFixtureAdapter.bvid(2))),
      song.title,
    );
    await app.playback.playItems([
      app.songItem(saved, pinnedVersionId: pinned, explicitVersionId: explicit),
    ]);
    expect(app.playback.committed!.entry!.ref.cid, '2');
    await app.playback.playItems([
      app.songItem(saved, pinnedVersionId: pinned),
    ]);
    expect(app.playback.committed!.entry!.ref.cid, '1');
    await app.playback.playItems([app.songItem(saved)]);
    expect(app.playback.committed!.entry!.ref.cid, '2');
  });

  test('S02 自动推断与优先词不会写成默认，重开后清除偏好并显式改选', () async {
    create();
    app.favoriteCatalogue(song);
    final saved = app.library.findCatalogueSong(song)!;
    final item = app.songItem(saved);
    expect(await app.playback.playItems([item]), isTrue);
    expect(app.playback.committed!.inferred, isTrue);
    expect(app.library.versions(saved.id), isEmpty);
    expect(await app.playback.refreshCurrent(), isTrue);
    expect(app.playback.committed!.inferred, isTrue);
    final preferred = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(1)),
    );
    await app.preferSearchResult(preferred, song.title, artists: song.artists);
    expect(await app.playback.playItems([item]), isTrue);
    expect(app.playback.committed!.entry!.ref, preferred.ref);
    expect(app.library.song(saved.id)!.defaultVersionId, isNull);
    final runtime = app.dataDirectory;
    await app.shutdown();
    create(dataDirectory: runtime);
    await app.initialize(loadRemote: false);
    expect(await app.playback.playItems([item]), isTrue);
    expect(app.playback.committed!.entry!.ref, preferred.ref);
    app.clearPreferred(preferredKey(song.title, song.artists));
    expect(await app.playback.playItems([item]), isTrue);
    expect(app.playback.committed!.entry!.ref.cid, '1');
    final chosen = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(0), cid: '2'),
    );
    app.library.selectCatalogueSource(song, chosen);
    await app.shutdown();
    create(dataDirectory: runtime);
    await app.initialize(loadRemote: false);
    expect(await app.playback.playItems([item]), isTrue);
    expect(app.playback.committed!.entry!.ref.cid, '2');
    expect(app.playback.committed!.inferred, isFalse);
    expect(
      fixture.requests.where((r) => r.uri.path.endsWith('/search/type')),
      isEmpty,
    );
  });
  test('搜索与榜单收藏复用确切来源，直达变化后仍沿用已选默认版本', () async {
    create();
    final parts = (await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(0)),
    )).parts;
    final saved = app.library.saveSource(parts.first, favorite: true);
    app.library.saveSource(parts[1], targetSongId: saved.id);
    final defaultId = app.library.versionForRef(parts[1].ref)!.id;
    app.library.setDefaultVersion(saved.id, defaultId);
    final catalogue = CatalogueSong(
      provider: 'bilibili',
      id: '100',
      title: song.title,
      artists: song.artists,
      directEntry: parts.first,
    );
    expect(app.library.findCatalogueSong(catalogue)!.id, saved.id);
    expect(app.library.saveCatalogue(catalogue, favorite: true).id, saved.id);
    expect(app.library.favoriteCount, 1);
    await app.playback.playItems([PlaybackItem.chart(catalogue)]);
    expect(app.playback.committed!.entry!.ref.cid, '2');
    expect(app.library.favoriteCount, 1);

    app.favoriteCatalogue(catalogue);
    expect(app.library.favoriteCount, 0);
    expect(app.library.songForCatalogue('bilibili', '100')!.id, saved.id);
    await app.toggleFavorite(parts.first);
    expect(app.library.favoriteCount, 1);
    final selected = app.library.selectCatalogueSource(
      catalogue,
      parts.first,
      makeDefault: false,
    );
    expect(selected.id, saved.id);
    expect(selected.defaultVersionId, defaultId);

    final nextPeriod = CatalogueSong(
      provider: 'bilibili',
      id: '100',
      title: song.title,
      artists: song.artists,
      directEntry: await app.source.metadata(
        SourceRef(BrowseFixtureAdapter.bvid(2)),
      ),
    );
    expect(app.library.saveCatalogue(nextPeriod, favorite: true).id, saved.id);
    expect(app.library.favoriteCount, 1);
    expect(app.library.versions(saved.id).length, 2);
    await app.playback.playItems([PlaybackItem.chart(nextPeriod)]);
    expect(app.playback.committed!.entry!.ref.cid, '2');
  });
  test('旧备份的缺失或不完整目录上下文可从收藏和歌单恢复播放', () async {
    create();
    app.favoriteCatalogue(song);
    final saved = app.library.songForCatalogue(song.provider, song.id)!;
    final list = app.library.createPlaylist('旧目录关联');
    app.library.addMember(list, saved.id);
    final backup = await app.library.exportBackup();
    for (final context in [
      null,
      <String, dynamic>{},
      <String, dynamic>{'durationSeconds': 180, 'entry': <String, dynamic>{}},
    ]) {
      final document = jsonDecode(backup) as Map<String, dynamic>;
      final link = (document['library']['catalogLinks'] as List).single as Map;
      if (context == null) {
        link.remove('context');
      } else {
        link['context'] = context;
      }
      await app.library.commitImport(
        await app.library.previewImport(jsonEncode(document), replace: true),
      );
      final recovered = app.library.song(saved.id)!;
      final favoriteItem = app.songItem(recovered);
      expect(favoriteItem.catalogue!.id, song.id);
      expect(favoriteItem.catalogue!.provider, song.provider);
      expect(favoriteItem.catalogue!.title, song.title);
      expect(favoriteItem.catalogue!.artists, song.artists);
      expect(favoriteItem.catalogue!.directEntry, isNull);
      final member = app.library.members(list).single;
      final playlistItem = app.songItem(
        recovered,
        playlistMemberId: member.id,
        pinnedVersionId: member.pinnedVersionId,
      );
      app.playback.addItems([favoriteItem, playlistItem]);
      await app.playback.select(app.playback.queue.items.last.id, play: true);
      expect(app.playback.committed!.entry!.ref.cid, '1');
      expect(app.playback.error, isNull);
    }
  });
  test('优先结果命中完整歌手与歌名搜索词，兼容可选歌手字段', () async {
    create();
    final preferred = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(2)),
    );
    final resolver = DevicePlaybackResolver(app.source, app.library);
    for (final query in ['许嵩 有何不可', '有何不可 许嵩']) {
      for (final artists in [
        <String>[],
        ['许嵩'],
      ]) {
        app.setPreference('searchPreferred', <dynamic>[]);
        await app.preferSearchResult(preferred, query, artists: artists);
        final reads = fixture.requests.length;
        final resolved = await resolver.resolve(
          PlaybackItem.chart(song),
          quality: AudioQuality.automatic,
        );
        expect(resolved.entry!.ref, preferred.ref);
        expect(
          fixture.requests
              .skip(reads)
              .any((request) => request.uri.path.endsWith('/search/type')),
          false,
        );
      }
    }
  });
  test('重开旧队列后自然接续和下一首都跳过已退役的直接来源及固定版本', () async {
    create();
    final first = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(0)),
    );
    final last = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(1)),
    );
    const retired = MediaEntry(
      ref: SourceRef.youtube('dQw4w9WgXcQ'),
      title: '旧版本来源',
    );
    final saved = app.library.saveSource(retired);
    app.playback.addItems([
      PlaybackItem.source(first),
      PlaybackItem.source(retired),
      app.songItem(saved, pinnedVersionId: saved.defaultVersionId),
      PlaybackItem.source(last),
    ]);
    final ids = app.playback.queue.items.map((item) => item.id).toList();
    app.saveQueue();
    await app.playback.clear();
    await app.initialize(loadRemote: false);
    expect(app.playback.queue.items.map((item) => item.id), ids);

    expect(await app.playback.select(ids.first, play: true), isTrue);
    engine.completeEvents.add(true);
    await waitForBrowse(() => app.playback.queue.currentId == ids.last);
    expect(app.playback.skippedItems.map((item) => item.kind), [
      'source-disabled',
      'source-disabled',
    ]);
    expect(await app.playback.select(ids.first, play: true), isTrue);
    await app.playback.next();
    expect(app.playback.queue.currentId, ids.last);
    expect(app.playback.queue.items.map((item) => item.id), ids);
  });

  test('整榜跳过单曲失效但保留原队列；鉴权网络限流停止取源', () async {
    create();
    final songs = [
      song,
      const CatalogueSong(
        id: '101',
        provider: 'netease',
        title: '清明雨上',
        artists: ['许嵩'],
      ),
    ];
    fixture.unavailable.add(BrowseFixtureAdapter.bvid(0));
    expect(
      await app.playback.playItems(songs.map(PlaybackItem.chart).toList()),
      true,
    );
    expect(app.playback.queue.items.length, 2);
    expect(app.playback.committed!.item.title, '清明雨上');
    expect(app.playback.skippedItems.single.kind, 'not-found');
    final original = app.playback.queue.items.map((entry) => entry.id).toList();
    for (final kind in ['authentication', 'network', 'rate-limited']) {
      fixture.searchFailure = kind;
      final prior = fixture.requests.length;
      expect(
        await app.playback.playItems([
          PlaybackItem.chart(song),
          PlaybackItem.chart(song),
        ]),
        false,
      );
      expect(app.playback.errorKind, kind);
      expect(fixture.requests.length - prior, 1);
      expect(app.playback.queue.items.map((entry) => entry.id), original);
    }
  });
  test('四平台榜单与历史期次；刷新失败保留已有内容和期次', () async {
    create();
    for (final provider in ['netease', 'qq', 'apple', 'bilibili']) {
      app.chartProvider = provider;
      await app.loadCharts(clear: true);
      expect(app.charts.data!.length, 36);
    }
    app.chartPeriod = '10';
    await app.loadCharts();
    final before = app.charts.data!;
    expect(app.chartDetails!.period!.number, 99);
    fixture.chartFailure = 'network';
    app.chartPeriod = '20';
    await app.loadCharts();
    expect(app.charts.data, same(before));
    expect(app.chartPeriod, '10');
    expect(app.charts.error, isNotNull);
  });
  test('短历史榜成功后约束页码，加载失败保留原榜及有效页码', () async {
    create();
    await app.loadCharts(clear: true);
    app.chartPage = 2;
    fixture.chartSize = 5;
    app.chartPeriod = '10';
    await app.loadCharts();
    expect(app.charts.data!.length, 5);
    expect(app.chartPage, 1);
    fixture.chartSize = 36;
    app.chartPeriod = 'latest';
    await app.loadCharts();
    app.chartPage = 2;
    final before = app.charts.data;
    fixture.chartFailure = 'network';
    app.chartPeriod = '10';
    await app.loadCharts();
    expect(app.charts.data, same(before));
    expect(app.chartPage, 2);
    expect(app.charts.error, isNotNull);
  });
  test('榜单在离开页面后成功读取，返回保留结果和榜单上下文', () async {
    final pending = PendingBrowseFixture();
    create(adapter: pending);
    app.chartProvider = 'bilibili';
    app.navigate(AppPage.charts);
    await waitForBrowse(() => pending.chartReads.length == 1);
    app.navigate(AppPage.favorites);
    pending.chartReads.single.$2.complete();
    await waitForBrowse(() => !app.charts.busy);
    final result = app.charts.data, details = app.chartDetails;
    app.back();
    expect(app.page, AppPage.charts);
    expect(app.charts.data, same(result));
    expect(app.charts.data!.length, 36);
    expect(app.chartDetails, same(details));
    expect(app.charts.busy, false);
    expect(pending.chartReads.length, 1);
  });
  test('历史榜离开页面后加载失败，返回保留原榜、期次和页码', () async {
    final pending = PendingBrowseFixture();
    create(adapter: pending);
    app.chartProvider = 'bilibili';
    app.navigate(AppPage.charts);
    await waitForBrowse(() => pending.chartReads.length == 1);
    pending.chartReads.single.$2.complete();
    await waitForBrowse(() => !app.charts.busy);
    final result = app.charts.data;
    app.chartPage = 2;
    app.chartPeriod = '10';
    final loading = app.loadCharts();
    await waitForBrowse(() => pending.chartReads.length == 2);
    app.navigate(AppPage.favorites);
    fixture.chartFailure = 'network';
    pending.chartReads.last.$2.complete();
    await loading;
    app.back();
    expect(app.charts.data, same(result));
    expect(app.charts.error, isNotNull);
    expect(app.chartPeriod, '20');
    expect(app.chartPage, 2);
    expect(app.charts.busy, false);
    expect(pending.chartReads.length, 2);
  });
  test('榜单读取尚未完成时返回，继续原读取并保留加载提示', () async {
    final pending = PendingBrowseFixture();
    create(adapter: pending);
    app.chartProvider = 'bilibili';
    app.navigate(AppPage.charts);
    await waitForBrowse(() => pending.chartReads.length == 1);
    app.navigate(AppPage.favorites);
    app.back();
    expect(app.charts.busy, true);
    pending.chartReads.single.$2.complete();
    await waitForBrowse(() => !app.charts.busy);
    expect(app.charts.data!.length, 36);
    expect(pending.chartReads.length, 1);
  });
  test('合集在离开页面后读取成功，返回保留成功内容和页码', () async {
    final pending = PendingBrowseFixture();
    create(adapter: pending);
    const collection = VideoCollection(
      id: '12',
      creatorId: '9',
      title: '原合集',
      kind: 'season',
    );
    final loading = app.openCollection(collection, pageNumber: 2);
    await waitForBrowse(() => pending.collectionReads.length == 1);
    app.navigate(AppPage.favorites);
    pending.collectionReads.single.$2.complete();
    await loading;
    final result = app.collectionVideos.data;
    app.back();
    expect(app.page, AppPage.collection);
    expect(app.collectionVideos.data, same(result));
    expect(app.collectionVideos.data!.page, 2);
    expect(app.collectionVideos.busy, false);
    expect(pending.collectionReads.length, 1);
  });
  test('另一个合集取消旧读取后，返回重新读取原合集的请求页码', () async {
    final pending = PendingBrowseFixture();
    create(adapter: pending);
    const first = VideoCollection(
      id: '12',
      creatorId: '9',
      title: '原合集',
      kind: 'season',
    );
    const second = VideoCollection(
      id: '34',
      creatorId: '9',
      title: '另一个合集',
      kind: 'season',
    );
    final old = app.openCollection(first, pageNumber: 2);
    await waitForBrowse(() => pending.collectionReads.length == 1);
    app.navigate(AppPage.favorites);
    final newer = app.openCollection(second);
    await waitForBrowse(() => pending.collectionReads.length == 2);
    pending.collectionReads.last.$2.complete();
    await newer;
    await old;
    app.back();
    app.back();
    expect(app.collection!.id, first.id);
    expect(app.collectionVideos.busy, true);
    await waitForBrowse(() => pending.collectionReads.length == 3);
    expect(
      pending.collectionReads.last.$1.uri.queryParameters['season_id'],
      '12',
    );
    expect(
      pending.collectionReads.last.$1.uri.queryParameters['page_num'],
      '2',
    );
    pending.collectionReads.last.$2.complete();
    await waitForBrowse(() => !app.collectionVideos.busy);
    expect(app.collectionVideos.data!.page, 2);
    expect(app.collectionVideos.error, isNull);
  });
  test('下一首不可用优先项能继续，取源等待和瞬态失败保留真实选中', () async {
    create();
    final source = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(2)),
    );
    const second = CatalogueSong(
      id: '101',
      provider: 'netease',
      title: '清明雨上',
      artists: ['许嵩'],
    );
    await app.playback.playItems([
      PlaybackItem.source(source),
      PlaybackItem.chart(second),
    ]);
    final original = app.playback.queue.currentId;
    app.playback.addItems([PlaybackItem.chart(song)], next: true);
    fixture.unavailable.add(BrowseFixtureAdapter.bvid(0));
    final preparingSelections = <String?>[];
    app.playback.addListener(() {
      if (app.playback.preparing) {
        preparingSelections.add(app.playback.queue.currentId);
      }
    });
    await app.playback.next();
    expect(app.playback.committed!.item.title, '清明雨上');
    expect(preparingSelections.toSet(), {original});
    expect(app.playback.queue.items.length, 3);
    expect(app.playback.skippedItems.single.kind, 'not-found');
    final current = app.playback.queue.currentId;
    fixture.searchFailure = 'authentication';
    app.playback.addItems([PlaybackItem.chart(song)], next: true);
    await app.playback.next();
    expect(app.playback.errorKind, 'authentication');
    expect(app.playback.queue.currentId, current);
    expect(app.playback.committed!.item.title, '清明雨上');
  });
  test('从视频或歌曲进入作者页及重新关注时保留已有作者头像与资料', () async {
    create();
    const avatar = 'https://i0.hdslb.com/bfs/face/avatar.jpg';
    const full = Creator(
      '201',
      '完整作者',
      avatar: avatar,
      description: '作者简介',
      fans: 1234,
    );
    app.library.setFollow(full, true);

    app.navigate(AppPage.creator, author: const Creator('201', '完整作者'));
    expect(app.creator?.avatar, avatar);
    expect(app.creator?.description, '作者简介');
    expect(app.creator?.fans, 1234);

    app.setFollow(const Creator('201', '完整作者'), true);
    expect(app.library.follow('201')?.avatar, avatar);
    expect(app.library.follow('201')?.description, '作者简介');

    app.setFollow(full, false);
    expect(app.library.follow('201'), isNull);
    app.setFollow(const Creator('201', '完整作者'), true);
    expect(app.library.follow('201')?.avatar, avatar);
  });

  test('关注缺少头像的作者时后台补全头像与资料', () async {
    final source = AvatarBackfillSource();
    create(source: source);
    app.setFollow(const Creator('301', '待补全作者'), true);
    await waitForBrowse(() => app.library.follow('301')?.avatar != null);
    expect(
      app.library.follow('301')?.avatar,
      'https://i0.hdslb.com/bfs/face/backfill.jpg',
    );
    expect(app.library.follow('301')?.description, '回填简介');
    expect(source.queries, ['待补全作者']);
  });

  test('用户粉丝排序、作者合集返回恢复查询排序和原页码，成功内容不重读', () async {
    create();
    app.userSearch = true;
    app.fansFirst = true;
    await app.search('许嵩', pageNumber: 2);
    final author = app.users.data!.items.first;
    expect(fixture.requests.last.uri.queryParameters['order'], 'fans');
    app.navigate(AppPage.creator, author: author);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await app.loadCreator(author, pageNumber: 2);
    final before = app.creatorVideos.data;
    final collection = app.creatorCollections.data!.first;
    await app.openCollection(collection, pageNumber: 2);
    final requests = fixture.requests.length;
    app.back();
    expect(app.creatorVideos.data, same(before));
    expect(app.creatorVideos.data!.page, 2);
    app.back();
    expect(app.query, '许嵩');
    expect(app.fansFirst, true);
    expect(app.users.data!.page, 2);
    expect(fixture.requests.length, requests);
  });
  test('搜索历史恢复完整身份，退出账号后返回不显示旧页', () async {
    create();
    await app.search('筛选');
    final first = app.displayedSearch;
    app.navigate(AppPage.favorites);
    await app.search('其他', navigateToPage: false);
    app.back();
    expect(app.displayedSearch, first);
    expect(app.canPageSearch, isTrue);
    app.navigate(AppPage.favorites);
    await app.logout();
    app.back();
    expect(app.videos.data, isNull);
    expect(app.displayedSearch, isNull);
    expect(app.canPageSearch, isFalse);
  });

  test('搜索显示全部仅影响展示；批量操作采用已读筛选范围', () async {
    create();
    await app.search('筛选');
    expect(app.filteredSearch.length, 27);
    expect(app.visibleSearch.length, 27);
    final requests = fixture.requests.length;
    app.searchShowAll = true;
    expect(app.visibleSearch.length, 30);
    expect(app.filteredSearch.length, 27);
    expect(fixture.requests.length, requests);
    await app.playback.playItems(
      app.filteredSearch.map(PlaybackItem.source).toList(),
    );
    expect(app.playback.queue.items.length, 27);
    final list = app.library.createPlaylist('筛选范围');
    app.library.addSourcesChecked(
      app.filteredSearch,
      expectedRevision: app.library.revision,
      playlistId: list,
    );
    expect(app.library.members(list).length, 27);
    app.setPreference('searchConfig', {'filterByDefault': false});
    app.searchShowAllOverride = null;
    expect(app.visibleSearch.length, 30);
    app.searchShowAll = false;
    expect(app.visibleSearch.length, 27);
  });
  test('来源加入歌单固定所选分 P', () async {
    create();
    final source = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(0)),
    );
    final saved = app.library.saveSource(source.parts.first);
    app.library.saveSource(source.parts[1], targetSongId: saved.id);
    final list = app.library.createPlaylist('明确选择分 P');
    app.library.addSources([source.parts[1]], playlistId: list);
    final member = app.library.members(list).single;
    expect(
      app.library.version(member.pinnedVersionId!)!.ref,
      source.parts[1].ref,
    );
    expect(
      app.library.song(saved.id)!.defaultVersionId,
      app.library.versionForRef(source.parts.first.ref)!.id,
    );
  });
  for (final policy in ['allow', 'skip', 'reject']) {
    test('公开列表 $policy 重复策略、失败确认与完整事务', () async {
      create();
      final list = app.library.createPlaylist('公开音乐');
      final preview = await app.previewPublicList(
        const PublicListRef('favorite', '12', '9'),
      );
      expect(preview.source.rows.length, 22);
      expect(preview.duplicateRows.length, 1);
      expect(preview.source.rows.where((row) => row.error != null).length, 1);
      final selected = preview.source.rows.indexed
          .where((pair) => pair.$2.entry != null)
          .map((pair) => pair.$1)
          .toSet();
      await expectLater(
        app.commitPublicList(preview, selected, playlistId: list),
        throwsA(isA<Exception>()),
      );
      final before = app.library.snapshot();
      if (policy == 'reject') {
        await expectLater(
          app.commitPublicList(
            preview,
            selected,
            playlistId: list,
            duplicatePolicy: policy,
            allowPartial: true,
          ),
          throwsA(isA<Exception>()),
        );
        expect(app.library.snapshot(), before);
      } else {
        final result = await app.commitPublicList(
          preview,
          selected,
          playlistId: list,
          duplicatePolicy: policy,
          allowPartial: true,
        );
        expect(result.added, policy == 'allow' ? 21 : 20);
        expect(result.skipped, policy == 'allow' ? 0 : 1);
        expect(
          app.library
              .members(list)
              .every((member) => member.pinnedVersionId != null),
          true,
        );
      }
    });
  }
  test('同 BV 多 P 确认只重新读取一次元信息，成员仍固定各自 cid', () async {
    create();
    final list = app.library.createPlaylist('同 BV 的不同 P');
    final preview = await app.previewPublicList(
      const PublicListRef('favorite', '12', '9'),
      expandParts: true,
    );
    final requests = fixture.requests
        .where((r) => r.uri.path.endsWith('/view'))
        .length;
    await app.commitPublicList(
      preview,
      {0, 1},
      playlistId: list,
      allowPartial: true,
    );
    expect(
      fixture.requests.where((r) => r.uri.path.endsWith('/view')).length -
          requests,
      1,
    );
    expect(
      app.library
          .members(list)
          .map(
            (member) => app.library.version(member.pinnedVersionId!)!.ref.cid,
          ),
      ['1', '2'],
    );
  });
  test('已有歌曲的两个确切版本在预览中计为重复歌曲，跳过与实际写入一致', () async {
    create();
    final parts = (await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(0)),
    )).parts;
    final saved = app.library.saveSource(parts.first);
    app.library.saveSource(parts[1], targetSongId: saved.id);
    final list = app.library.createPlaylist('已有版本的重复歌曲');
    final preview = await app.previewPublicList(
      const PublicListRef('favorite', '12', '9'),
      expandParts: true,
    );
    expect(preview.duplicateRows, contains(1));
    final result = await app.commitPublicList(
      preview,
      {0, 1},
      playlistId: list,
      duplicatePolicy: 'skip',
      allowPartial: true,
    );
    expect(result.added, 1);
    expect(result.skipped, 1);
    expect(
      app.library.members(list).single.pinnedVersionId,
      app.library.versionForRef(parts.first.ref)!.id,
    );
  });
  test('确认后部分失效只在明确范围内加入；写入失败连新歌单一起回滚', () async {
    create();
    final preview = await app.previewPublicList(
      const PublicListRef('favorite', '12', '9'),
    );
    fixture.unavailable.add(BrowseFixtureAdapter.bvid(1));
    final selected = {0, 1, 2};
    final partial = await app.commitPublicList(
      preview,
      selected,
      newPlaylistName: '部分加入',
      allowPartial: true,
    );
    expect(partial.added, 2);
    expect(partial.failures.single.ref!.bvid, BrowseFixtureAdapter.bvid(1));
    fixture.unavailable.clear();
    final again = await app.previewPublicList(
      const PublicListRef('favorite', '12', '9'),
    );
    final before = app.library.snapshot(), revision = app.library.revision;
    app.library.db.execute(
      """CREATE TRIGGER fail_public_write BEFORE INSERT ON playlist_members
      WHEN NEW.position = 1 BEGIN SELECT RAISE(ABORT, 'fixture write failure'); END""",
    );
    await expectLater(
      app.commitPublicList(
        again,
        {3, 4, 5},
        newPlaylistName: '不得留下空歌单',
        allowPartial: true,
      ),
      throwsA(isA<Exception>()),
    );
    expect(app.library.snapshot(), before);
    expect(app.library.revision, revision);
  });

  test('榜单按 refreshAfter 命中本地缓存，强制刷新绕过缓存', () async {
    create();
    app.chartProvider = 'bilibili';
    await app.loadCharts(onlyIfStale: true);
    final afterFirst = fixture.requests
        .where((r) => r.uri.path.endsWith('music_list'))
        .length;
    expect(afterFirst, 1);

    await app.loadCharts(onlyIfStale: true);
    final afterCached = fixture.requests
        .where((r) => r.uri.path.endsWith('music_list'))
        .length;
    expect(afterCached, 1);

    await app.loadCharts(force: true);
    final afterForced = fixture.requests
        .where((r) => r.uri.path.endsWith('music_list'))
        .length;
    expect(afterForced, 2);
  });

  test('无封面旧网易云榜单缓存会自动失效刷新，榜单选源保留标准封面', () async {
    create();
    app.chartProvider = 'netease';
    app.chartCache['netease:hot:latest'] = MusicChart(
      provider: 'netease',
      title: '网易云热歌榜',
      songs: const [
        CatalogueSong(
          id: '100',
          provider: 'netease',
          title: '有何不可',
          artists: ['许嵩'],
        ),
      ],
      sourceUrl: 'https://music.163.com/#/playlist?id=3778678',
      fetchedAt: DateTime.now(),
      refreshAfter: DateTime.now().add(const Duration(days: 1)),
    );
    await app.loadCharts(onlyIfStale: true);
    expect(
      fixture.requests.where((r) => r.uri.host == 'music.163.com').length,
      greaterThan(0),
    );

    const chartSong = CatalogueSong(
      id: '167876',
      provider: 'netease',
      title: '有何不可',
      artists: ['许嵩'],
      artwork: 'https://p2.music.126.net/chart-art.jpg',
      album: '自定义',
    );
    final metadata = await app.source.metadata(
      SourceRef(BrowseFixtureAdapter.bvid(0)),
    );
    final saved = app.library.selectCatalogueSource(
      chartSong,
      metadata.parts[1],
    );
    expect(saved.artwork, 'https://p2.music.126.net/chart-art.jpg');
    expect(saved.displayCatalogue?.id, '167876');

    fixture.requests.clear();
    app.chartCache['netease:hot:latest'] = MusicChart(
      provider: 'netease',
      title: '网易云热歌榜',
      songs: const [
        CatalogueSong(
          id: '100',
          provider: 'netease',
          title: '有何不可',
          artists: ['许嵩'],
          artwork: 'https://p2.music.126.net/song.jpg',
        ),
      ],
      sourceUrl: 'https://music.163.com/#/playlist?id=3778678',
      fetchedAt: DateTime.now(),
      refreshAfter: DateTime.now().add(const Duration(days: 1)),
    );
    await app.loadCharts(onlyIfStale: true);
    expect(
      fixture.requests.where((r) => r.uri.host == 'music.163.com').length,
      greaterThan(0),
    );
  });

  test('B站榜单不直接播放剪辑直达视频，与其他榜单一样走自动匹配流程', () async {
    create();
    app.chartProvider = 'bilibili';
    await app.loadCharts(clear: true);
    final first = app.charts.data!.first;
    expect(first.provider, 'bilibili');
    expect(first.directEntry, isNull);
    final item = PlaybackItem.chart(first);
    expect(item.entry, isNull);

    // 即使旧本地偏好缓存中保留了 directEntry，恢复和解析时也忽略 B站榜单直达
    final staleChart = MusicChart(
      provider: 'bilibili',
      title: 'B站热歌榜',
      songs: [
        CatalogueSong(
          id: first.id,
          provider: 'bilibili',
          title: '有何不可',
          artists: const ['许嵩'],
          directEntry: MediaEntry(
            ref: SourceRef(BrowseFixtureAdapter.bvid(9), cid: '999'),
            title: '剪辑视频',
          ),
        ),
      ],
      sourceUrl: 'https://music.bilibili.com/pc/rank',
      fetchedAt: DateTime.now(),
    );
    final legacy = {
      'version': 1,
      'view': {'provider': 'bilibili', 'kind': 'hot', 'period': 'latest'},
      'charts': {'bilibili:hot:latest': staleChart.toJson()},
    };
    app.library.db.execute('INSERT INTO preferences VALUES (?, ?)', [
      'chartCache',
      jsonEncode(legacy),
    ]);
    final dataDir = app.dataDirectory;
    await app.shutdown();
    final restored = create(dataDirectory: dataDir);
    await restored.initialize(loadRemote: false);
    expect(restored.chartProvider, 'netease');
    expect(restored.chartPicks, isEmpty);

    fixture.requests.clear();
    final resolver = DevicePlaybackResolver(restored.source, restored.library);
    final resolved = await resolver.resolve(
      PlaybackItem.chart(staleChart.songs.single),
      quality: AudioQuality.automatic,
    );
    expect(resolved.entry!.ref.bvid, isNot(BrowseFixtureAdapter.bvid(9)));
    expect(
      fixture.requests.any((r) => r.uri.path.endsWith('/search/type')),
      true,
    );
  });
}
