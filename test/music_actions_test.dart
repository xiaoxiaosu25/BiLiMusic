import 'dart:async';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/chart_discovery.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/actions.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _CreatorSource extends BilibiliClient {
  final List<String> videoRequests = [];
  final List<String> collectionRequests = [];
  final Set<String> failingAuthors = {};
  int videosPerCreator = 1;

  @override
  Future<SourcePage<MediaEntry>> creatorVideos(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    videoRequests.add(mid);
    if (failingAuthors.contains(mid)) {
      throw const SourceException('network', '读取失败');
    }
    return SourcePage([
      for (var i = 0; i < videosPerCreator; i++)
        MediaEntry(
          ref: SourceRef(
            'BV${mid.padLeft(2, '0')}${i.toString().padLeft(8, '0')}',
            cid: '${11 + i}',
          ),
          title: '投稿-$mid-$i',
          uploader: '作者-$mid',
          uploaderId: mid,
          publishedAt: DateTime(2026, 1, 1).add(Duration(hours: i)),
          board: i.isEven ? 31 : 4,
        ),
    ], page: page);
  }

  @override
  Future<SourcePage<VideoCollection>> collectionPage(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    collectionRequests.add(mid);
    return SourcePage([], page: page);
  }
}

class _ActionContext implements BuildContext {
  @override
  bool get mounted => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('P02 错误条重试 B 保留完整队列身份', (tester) async {
    final directory = Directory(Platform.environment['BILIMUSIC_TEST_RUNTIME']!)
        .createTempSync('retry-');
    final engine = TestEngine();
    final pc = PlaybackController(engine: engine, resolver: TestResolver());
    final app = AppState(
      library: LibraryStore.open(p.join(directory.path, 'test.sqlite')),
      playback: pc,
      source: _CreatorSource(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: directory.path,
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      await pc.playItems([
        for (final title in ['A', 'B', 'C']) PlaybackItem(title: title),
      ]);
      final ids = pc.queue.items.map((e) => e.id).toList();
      engine.failOnce = 'B:30280';
      await pc.next();
      expect(pc.failedItem?.title, 'B');
      await tester.pumpWidget(MusicApp(app: app));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(pc.queue.items.map((e) => e.id), ids);
      expect(pc.queue.currentId, ids[1]);
      expect(engine.active, 'B:30280');
      expect(engine.isPlaying, isTrue);
      expect(find.text('重试'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      var closed = false;
      unawaited(app.shutdown(persistQueue: false).then((_) => closed = true));
      for (var i = 0; i < 30 && !closed; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(closed, isTrue);
      pc.dispose();
      app.dispose();
      directory.deleteSync(recursive: true);
    }
  });

  test('音乐库作者导航保留 B站 版本的来源与作者身份', () async {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final directory = root.createTempSync('music-actions-');
    final library = LibraryStore.open(
      p.join(directory.path, 'library.sqlite3'),
    );
    final app = AppState(
      library: library,
      playback: PlaybackController(
        engine: TestEngine(),
        resolver: TestResolver(),
        library: library,
      ),
      source: _CreatorSource(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: directory.path,
    );
    const id = '42';
    try {
      final song = library.saveSource(
        const MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '11'),
          title: '来源导航夹具',
          uploader: '测试作者',
          uploaderId: id,
        ),
      );
      await MusicActions(_ActionContext(), app).actSong('creator', song);
      expect(app.page, AppPage.creator);
      expect(app.creator?.id, id);
      expect(app.creator?.name, '测试作者');
      expect(app.creator?.provider, 'bilibili');
    } finally {
      await app.shutdown();
      app.playback.dispose();
      app.dispose();
    }
  });

  test('已下线来源的关注作者不会请求 B站作者或合集接口，且关注更新自动跳过', () async {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final directory = root.createTempSync('music-actions-unsupported-');
    final library = LibraryStore.open(
      p.join(directory.path, 'library.sqlite3'),
    );
    final source = _CreatorSource();
    final app = AppState(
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
      dataDirectory: directory.path,
    );
    const legacyAuthor = Creator(
      'UCuAXFkgsw1L7xaCfnd5JJOw',
      '旧版作者',
      provider: 'youtube',
    );
    const bilibiliAuthor = Creator('42', 'B站作者', provider: 'bilibili');
    try {
      library.setFollow(legacyAuthor, true);
      library.setFollow(bilibiliAuthor, true);

      app.navigate(AppPage.creator, author: legacyAuthor);
      await Future<void>.delayed(Duration.zero);
      expect(source.videoRequests, isEmpty);
      expect(source.collectionRequests, isEmpty);
      expect(app.creatorVideos.error, '该作者来自当前不支持的来源');
      expect(app.creatorCollections.error, '该作者来自当前不支持的来源');

      final now = DateTime.now();
      for (final group in chartChoices.entries) {
        for (final kind in group.value.keys) {
          library.saveChartSnapshot(
            '${group.key}:$kind:latest',
            MusicChart(
              provider: group.key,
              title: group.value[kind]!,
              songs: [
                CatalogueSong(id: kind, provider: group.key, title: '榜单夹具'),
              ],
              sourceUrl: 'https://example.test/chart',
              fetchedAt: now,
              refreshAfter: now.add(const Duration(hours: 1)),
            ),
          );
        }
      }
      app.navigate(AppPage.discover);
      await app.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(source.videoRequests, ['42']);
      expect(app.followUpdates.error, isNull);
      expect(app.followUpdates.data?.map((e) => e.uploaderId), ['42']);
      expect(app.followPicks.single.uploaderId, '42');
      app.drawFollowPicks();
      expect(source.videoRequests, ['42']);
      expect(library.followDrawHistory().values.single.count, 2);

      app.navigate(AppPage.follows);
      app.selectFollowTab('updates');
      expect(source.videoRequests, ['42']);

      source.videosPerCreator = 30;
      app.setFollow(const Creator('43', 'B站作者2', provider: 'bilibili'), true);
      await Future<void>.delayed(Duration.zero);
      expect(app.followUpdates.data!.length, 60);
      final timeline = app.followUpdates.data;
      final requestCount = source.videoRequests.length;
      app.drawFollowPicks();
      expect(app.followUpdates.data, same(timeline));
      expect(source.videoRequests, hasLength(requestCount));
      expect(app.followPicks, hasLength(12));
      expect(app.followPicks.every((entry) => entry.board == 31), isTrue);
      expect(
        app.followPicks.map((entry) => entry.ref.id).toSet(),
        hasLength(12),
      );

      source.failingAuthors.add('43');
      await app.loadFollowUpdates();
      expect(app.followUpdates.data, hasLength(60));
      expect(app.followUpdateIssue, contains('B站作者2'));

      app.setFollow(bilibiliAuthor, false);
      expect(
        app.followUpdates.data?.every((e) => e.uploaderId == '43'),
        isTrue,
      );
      expect(
        app.followPicks.every((entry) => entry.uploaderId == '43'),
        isTrue,
      );
      await Future<void>.delayed(Duration.zero);
      expect(app.followUpdates.data, hasLength(30));
      app.drawFollowPicks();
      expect(app.followPicks, hasLength(12));
      expect(
        app.followPicks.every((entry) => entry.uploaderId == '43'),
        isTrue,
      );
    } finally {
      await app.shutdown();
      app.playback.dispose();
      app.dispose();
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    }
  });
}
