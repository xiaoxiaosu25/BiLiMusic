import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/chart_discovery.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/discovery_draw.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _ControlledRandom implements Random {
  _ControlledRandom(this.roll, {this.pickLast = false});
  final double roll;
  final bool pickLast;
  @override
  bool nextBool() => roll >= .5;
  @override
  double nextDouble() => roll;
  @override
  int nextInt(int max) => pickLast ? max - 1 : 0;
}

CatalogueSong _song(
  int id, {
  String provider = 'netease',
  String? title,
  String artist = '歌手',
}) => CatalogueSong(
  id: '$id',
  provider: provider,
  title: title ?? '歌曲 $id',
  artists: [artist],
  artwork: 'https://example.test/song.png',
);

MusicChart _chart(
  String provider,
  List<CatalogueSong> songs, {
  String? title,
  DateTime? refreshAfter,
  bool partial = false,
}) => MusicChart(
  provider: provider,
  title: title ?? '$provider 榜单',
  artwork: 'https://example.test/chart.png',
  songs: songs,
  sourceUrl: 'https://example.test/chart/$provider',
  fetchedAt: DateTime.utc(2026, 12, 10),
  refreshAfter: refreshAfter,
  partial: partial,
);

class _FixtureCatalogues extends CatalogueClient {
  _FixtureCatalogues(this.read);

  final Future<MusicChart> Function(String provider, String kind) read;
  final requests = <(String, String)>[];

  @override
  Future<MusicChart> chart(
    String provider, {
    String kind = 'hot',
    CancelToken? cancelToken,
  }) {
    requests.add((provider, kind));
    return read(provider, kind);
  }
}

class _UnclassifiedPosts extends BilibiliClient {
  final metadataRequests = <SourceRef>[];

  @override
  Future<SourcePage<MediaEntry>> creatorVideos(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async => SourcePage([
    for (var index = 1; index <= 30; index++)
      MediaEntry(
        ref: SourceRef('BV1G${index.toString().padLeft(8, '0')}', cid: '11'),
        title: '投稿 $index',
        uploaderId: mid,
        publishedAt: DateTime.utc(2026, 12, 10, 0, index),
      ),
  ], page: page);

  @override
  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) async {
    metadataRequests.add(ref);
    final index = int.parse(ref.bvid.substring(4));
    if (index == 28) throw const SourceException('network', '读取失败');
    return MediaEntry(
      ref: ref,
      title: '投稿 $index',
      board: index.isEven ? 31 : 4,
    );
  }
}

class _PendingFollowPosts extends BilibiliClient {
  final started = Completer<void>();
  final release = Completer<void>();
  var reads = 0;
  CancelToken? pendingToken;

  @override
  Future<SourcePage<MediaEntry>> creatorVideos(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (++reads == 2) {
      pendingToken = cancelToken;
      started.complete();
      await release.future;
    }
    return SourcePage([
      MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '$reads'),
        title: '已读取投稿 $reads',
        uploaderId: mid,
        board: 31,
      ),
    ], page: page);
  }
}

AppState _openApp(CatalogueClient catalogues, {BilibiliClient? source}) {
  final root = Directory(
    Platform.environment['BILIMUSIC_TEST_RUNTIME'] ?? Directory.systemTemp.path,
  )..createSync(recursive: true);
  final directory = root.createTempSync('chart-discovery-app-');
  final library = LibraryStore.open(p.join(directory.path, 'library.sqlite'));
  final app = AppState(
    library: library,
    playback: PlaybackController(
      engine: TestEngine(),
      resolver: TestResolver(),
      library: library,
    ),
    source: source ?? BilibiliClient(),
    catalogues: catalogues,
    lyricsClient: LyricsClient(),
    vault: IsolatedCredentialVault(),
    dataDirectory: directory.path,
  );
  addTearDown(() async {
    await app.shutdown();
    app.playback.dispose();
    app.dispose();
    for (final file in directory.listSync().whereType<File>()) {
      file.deleteSync();
    }
    directory.deleteSync();
  });
  return app;
}

void main() {
  final now = DateTime.utc(2026, 12, 10);

  test('从完整榜单抽取，跨榜合并来源，显示的歌名在批次内唯一', () {
    final rows = [for (var i = 1; i <= 200; i++) _song(i)];
    final charts = [
      _chart('netease', rows),
      _chart('qq', [
        _song(1, provider: 'qq'),
        _song(2, provider: 'qq', title: '歌曲 1', artist: '另一位歌手'),
      ]),
    ];
    final last = drawFromCharts(
      [charts.first],
      {},
      random: _ControlledRandom(0, pickLast: true),
      now: now,
      count: 1,
    ).single;
    expect(last.song.id, '200');
    final first = drawFromCharts(
      charts,
      {},
      random: _ControlledRandom(0),
      now: now,
      count: 500,
    );
    expect(first, hasLength(200));
    expect(first.first.appearances.map((entry) => entry.title), [
      'netease 榜单',
      'qq 榜单',
    ]);
    expect(first.map((item) => item.titleKey).toSet(), hasLength(200));
  });

  test('抽取优先新歌，允许旧歌回流，越久和越少出现权重越高', () {
    final songs = _chart('netease', [_song(1), _song(2)]);
    final old = ChartPick(songs.songs.first, []);
    final history = {old.key: (count: 1, lastDrawn: now)};
    ChartPick pick(double roll) => drawFromCharts(
      [songs],
      history,
      random: _ControlledRandom(roll),
      now: now,
      count: 1,
    ).single;
    expect(pick(.79).song.id, '2');
    expect(pick(.81).song.id, '1');
    expect(
      weightForHistory((
        count: 1,
        lastDrawn: now.subtract(const Duration(days: 9)),
      ), now),
      greaterThan(weightForHistory(history[old.key]!, now)),
    );
    expect(
      weightForHistory((count: 9, lastDrawn: now), now),
      lessThan(weightForHistory(history[old.key]!, now)),
    );
  });

  test('榜单快照与抽取历史在重开后恢复，保存新期只替换同一张榜', () {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final directory = root.createTempSync('chart-discovery-');
    final path = p.join(directory.path, 'library.sqlite');
    final first = LibraryStore.open(path);
    final initialRevision = first.revision;
    for (final key in ['netease:hot:latest', 'netease:new:latest']) {
      first.saveChartSnapshot(key, _chart('netease', [_song(1), _song(2)]));
    }
    final pick = ChartPick(_song(2), [(title: '网易云新歌榜', rank: 2)]);
    first.saveChartDraw([pick], now);
    first.saveChartDraw([pick], now.add(const Duration(minutes: 1)));
    const followed = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '101'),
      title: '关注投稿',
      uploaderId: '42',
      board: 31,
    );
    first.saveFollowDraw([followed], now);
    first.saveChartSnapshot(
      'netease:new:latest',
      _chart('netease', [_song(3)]),
    );
    expect(first.revision, initialRevision);
    first.close();

    final next = LibraryStore.open(path);
    addTearDown(next.close);
    expect(
      next.readChartSnapshots()['netease:hot:latest']!.songs,
      hasLength(2),
    );
    expect(
      next.readChartSnapshots()['netease:new:latest']!.songs.single.id,
      '3',
    );
    expect(next.chartDrawHistory()[pick.key]!.count, 2);
    expect(
      next.chartDrawHistory()[pick.key]!.lastDrawn.toUtc(),
      now.add(const Duration(minutes: 1)),
    );
    final batch = next.preference<List<dynamic>>('chartDiscoveryBatch', []);
    expect(jsonEncode(batch.single), jsonEncode(pick.toJson()));
    expect(next.chartDrawHistory().keys, [pick.key]);
    expect(next.followDrawHistory(), {
      'bilibili:BV1GJ411x7h7': (count: 1, lastDrawn: now.toLocal()),
    });
    final follows = next.preference<List<dynamic>>('followDiscoveryBatch', []);
    expect(jsonEncode(follows.single), jsonEncode(followed.toJson()));
  });

  test('旧 QQ 首屏可浏览，并在有效期内重读完整榜单', () async {
    var available = false;
    final source = _FixtureCatalogues((provider, kind) async {
      if (!available) throw const SourceException('network', '读取失败');
      return _chart('qq', [
        for (var i = 1; i <= 300; i++) _song(i, provider: 'qq'),
      ]);
    });
    final app = _openApp(source);
    final legacy = _chart('qq', [
      for (var i = 1; i <= 100; i++) _song(i, provider: 'qq'),
    ], refreshAfter: DateTime.now().add(const Duration(days: 1)));
    app.library.db.execute('INSERT INTO preferences VALUES (?, ?)', [
      'chartCache',
      jsonEncode({
        'version': 1,
        'view': {'provider': 'qq', 'kind': 'rising', 'period': 'latest'},
        'charts': {'qq:rising:latest': legacy.toJson()},
      }),
    ]);

    await app.initialize(loadRemote: false);
    expect((app.chartProvider, app.chartKind), ('qq', 'hot'));
    expect(app.charts.data, hasLength(100));
    expect(app.chartDetails!.partial, isTrue);
    expect(app.canDrawChartPicks, isFalse);
    expect(app.library.readChartSnapshots(), isEmpty);

    await app.loadCharts(onlyIfStale: true);
    expect(source.requests, [('qq', 'hot')]);
    expect(app.charts.error, '读取失败');
    expect(app.charts.data, hasLength(100));

    available = true;
    await app.loadCharts(onlyIfStale: true);
    expect(app.charts.data, hasLength(300));
    expect(app.chartDetails!.partial, isFalse);
    expect(app.canDrawChartPicks, isTrue);
    expect(
      app.library.readChartSnapshots()['qq:hot:latest']!.songs,
      hasLength(300),
    );
  });

  test('Apple 部分榜单可浏览，已有完整快照时继续使用完整榜单', () async {
    var partial = true;
    final app = _openApp(
      _FixtureCatalogues((provider, kind) async {
        return _chart('apple', [
          for (var i = 1; i <= (partial ? 50 : 100); i++)
            _song(i, provider: 'apple'),
        ], partial: partial);
      }),
    );
    app.chartProvider = 'apple';
    await app.loadCharts(clear: true);
    expect(app.charts.data, hasLength(50));
    expect(app.chartDetails!.partial, isTrue);
    expect(app.charts.error, isNull);
    expect(app.canDrawChartPicks, isFalse);
    expect(app.library.readChartSnapshots(), isEmpty);

    partial = false;
    await app.loadCharts(force: true);
    partial = true;
    await app.loadCharts(force: true);
    expect(app.charts.data, hasLength(100));
    expect(app.chartDetails!.partial, isFalse);
    expect(
      app.library.readChartSnapshots()['apple:hot:latest']!.songs,
      hasLength(100),
    );
  });

  test('首批等待当轮榜单读取并合并同曲排名', () async {
    final delayedChart = Completer<MusicChart>();
    final source = _FixtureCatalogues((provider, kind) async {
      switch ((provider, kind)) {
        case ('netease', 'hot'):
          return _chart('netease', [_song(1)], title: '热歌榜');
        case ('netease', 'new'):
          return delayedChart.future;
        default:
          throw const SourceException('network', '读取失败');
      }
    });
    final app = _openApp(source);
    final finished = Completer<void>();
    var started = false;
    app.addListener(() {
      if (app.chartDiscoveryBusy) {
        started = true;
      } else if (started && !finished.isCompleted) {
        finished.complete();
      }
    });
    await app.initialize();
    await Future<void>.delayed(Duration.zero);
    expect(app.canDrawChartPicks, isTrue);
    expect(app.chartPicks, isEmpty);
    expect(app.library.chartDrawHistory(), isEmpty);

    delayedChart.complete(
      _chart('netease', [for (var i = 1; i <= 12; i++) _song(i)], title: '新歌榜'),
    );
    await finished.future;
    expect(app.chartPicks, hasLength(12));
    expect(app.library.chartDrawHistory(), hasLength(12));
    expect(
      app.chartPicks.singleWhere((pick) => pick.song.id == '1').appearances,
      [(title: '热歌榜', rank: 1), (title: '新歌榜', rank: 1)],
    );
  });

  test('关注投稿有界补查分区，保留最近更新和原投稿身份', () async {
    final source = _UnclassifiedPosts();
    final app = _openApp(
      _FixtureCatalogues((_, _) async => throw StateError('Unexpected chart')),
      source: source,
    );
    app.library.setFollow(const Creator('42', '关注作者'), true);

    await app.loadFollowUpdates();
    expect(source.metadataRequests, hasLength(24));
    expect(source.metadataRequests.every((ref) => !ref.exact), isTrue);
    expect(app.followUpdates.data, hasLength(30));
    expect(app.followUpdates.error, isNull);
    expect(app.followPicks.map((entry) => entry.title).toSet(), {
      for (var index = 8; index <= 30; index += 2)
        if (index != 28) '投稿 $index',
    });
    expect(app.followPicks.every((entry) => entry.ref.cid == '11'), isTrue);
    app.drawFollowPicks();
    expect(source.metadataRequests, hasLength(24));
  });

  test('替换备份后清理旧关注精选和动态，旧请求无法回填', () async {
    final source = _PendingFollowPosts();
    final app = _openApp(
      _FixtureCatalogues((_, _) async => throw StateError('Unexpected chart')),
      source: source,
    );
    final library = app.library;
    library.setFollow(const Creator('43', '备份中的作者'), true);
    final backup = await library.exportBackup();
    library.setFollow(const Creator('43', '备份中的作者'), false);
    library.setFollow(const Creator('42', '旧关注作者'), true);
    await app.loadFollowUpdates();
    expect(app.followPicks.single.uploaderId, '42');
    expect(app.followUpdates.data?.single.uploaderId, '42');

    final pending = app.loadFollowUpdates();
    await source.started.future;
    await app.importBackup(await library.previewImport(backup, replace: true));
    expect(app.needsImportReload, isFalse, reason: app.globalError);
    expect(app.follows.single.id, '43');
    await Future<void>.delayed(Duration.zero);
    expect(source.pendingToken?.isCancelled, isTrue);
    expect(app.followUpdates.busy, isFalse);
    expect(app.followPicks, isEmpty);
    expect(app.followUpdates.data, isEmpty);
    source.release.complete();
    await pending;
    expect(app.followUpdates.data, isEmpty);
    expect(app.followPicks, isEmpty);
  });
}
