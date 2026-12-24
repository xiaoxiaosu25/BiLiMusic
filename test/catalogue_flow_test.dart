import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/artwork_url.dart';
import 'package:bilimusic/data/catalogue_policy.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/data/artwork_cache.dart' show dataArtworkBytes;
import 'package:bilimusic/ui/artwork_image.dart';
import 'package:bilimusic/ui/song_dialog.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

MediaEntry source(
  String cid, {
  String title = '原歌名',
  List<String> artists = const ['歌手'],
}) => MediaEntry(
  ref: SourceRef('BV1GJ411x7h7', cid: cid),
  title: title,
  artists: artists,
  artwork: 'https://i0.hdslb.com/source.jpg',
  duration: const Duration(seconds: 120),
);
CatalogueSong record(
  String id, {
  String title = '目录歌名',
  List<String> artists = const ['目录歌手'],
  String? album,
}) => CatalogueSong(
  id: id,
  provider: 'netease',
  title: title,
  artists: artists,
  artwork: 'https://p1.music.126.net/catalogue.jpg',
  album: album ?? '录音室专辑',
  duration: const Duration(seconds: 120),
  sourceUrl: 'https://music.163.com/#/song?id=$id',
);

class Catalogues extends CatalogueClient {
  final requests = <int>[];
  final records = <String>[];
  Future<SourcePage<CatalogueSong>> Function(String, int, CancelToken?)? search;
  CatalogueSong? detail;
  @override
  Future<SourcePage<CatalogueSong>> searchNeteasePage(
    String query, {
    int page = 1,
    CancelToken? cancelToken,
  }) {
    requests.add(page);
    return search?.call(query, page, cancelToken) ??
        Future.value(
          SourcePage([record('$page')], total: 21, page: page, pageSize: 20),
        );
  }

  @override
  Future<CatalogueSong> neteaseRecord(
    String id, {
    CancelToken? cancelToken,
  }) async {
    records.add(id);
    return detail ?? record(id);
  }
}

class LibraryResolver extends TestResolver {
  LibraryResolver(this.library);
  final LibraryStore library;
  @override
  Future<AudioLease> resolve(
    PlaybackItem item, {
    required AudioQuality quality,
    MediaEntry? exactEntry,
    String? formatId,
    CancelToken? cancelToken,
  }) async {
    if (item.songId == null) {
      return lease(item, formatId, exactEntry ?? item.entry);
    }
    final version = library.version(
      item.explicitVersionId ??
          item.pinnedVersionId ??
          library.song(item.songId!)!.defaultVersionId!,
    );
    return lease(item, formatId, exactEntry ?? version!.entry);
  }
}

void main() {
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  late AppState app;
  late Catalogues catalogues;
  late TestEngine engine;
  late String directory;
  void create({WidgetTester? tester}) {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    directory = root.createTempSync('catalogue-final-').path;
    final library = LibraryStore.open(p.join(directory, 'library.sqlite'));
    catalogues = Catalogues();
    engine = TestEngine();
    app = AppState(
      library: library,
      source: BilibiliClient(),
      catalogues: catalogues,
      playback: PlaybackController(
        engine: engine,
        resolver: LibraryResolver(library),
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

  test('自动目录仅接受唯一明确事实，拒绝歧义、合集和版本差异', () {
    final query = (title: '原歌名', artists: ['歌手']);
    final correct = record('1', title: '原歌名', artists: ['歌手']);
    expect(clearCatalogueMatch(query, [correct])?.id, '1');
    expect(
      clearCatalogueMatch(query, [
        correct,
        record('2', title: '原歌名', artists: ['歌手']),
      ]),
      isNull,
    );
    expect(
      clearCatalogueMatch(query, [
        record('1', title: '原歌名', artists: ['别人']),
      ]),
      isNull,
    );
    expect(
      clearCatalogueMatch(query, [
        record('1', title: '原歌名', artists: ['歌手'], album: 'Live演唱会'),
      ]),
      isNull,
    );
    expect(
      catalogueQuery(
        LibrarySong({
          'id': '1',
          'title': '精选合集',
          'artists': ['歌手'],
        }),
      ),
      isNull,
    );
    expect(
      catalogueQuery(LibrarySong({'id': '1', 'title': '原歌名', 'artists': []})),
      isNull,
    );
  });

  test('目录显示不覆盖来源事实，不合并同目录歌曲，固定成员、音轨及歌词保持', () async {
    create();
    final library = app.library;
    final song = library.saveSource(source('1'), favorite: true);
    library.saveSource(source('2'), targetSongId: song.id);
    final versions = library.versions(song.id);
    final playlist = library.createPlaylist('独立成员');
    library.addMember(playlist, song.id, pinnedVersionId: versions.first.id);
    library.addMember(playlist, song.id);
    library.saveLyrics(
      SavedLyrics(
        refKey: versions.first.ref.key,
        text: '[00:00]已选歌词',
        offsetMs: 750,
      ),
    );
    await app.playback.playOne(
      app.songItem(song, pinnedVersionId: versions.first.id),
    );
    await app.playback.seek(const Duration(seconds: 18));
    await app.playback.pause();
    final opened = [...engine.opened],
        members = library.members(playlist).map((m) => m.id).toList();
    final actual = app.playback.committed!.entry!.ref.key;
    await app.adoptCatalogueForSong(
      song.id,
      '1',
      expectedRevision: library.revision,
    );
    expect(library.song(song.id)!.title, '目录歌名');
    expect(library.song(song.id)!.sourceTitle, '原歌名');
    library.setDefaultVersion(song.id, versions.last.id);
    app.refreshSong(song.id);
    expect(engine.opened, opened);
    expect(app.playback.committed!.entry!.ref.key, actual);
    expect(app.playback.position.inSeconds, 18);
    expect(app.playback.wantsPlaying, false);
    expect(library.members(playlist).map((m) => m.id), members);
    expect(library.members(playlist).first.pinnedVersionId, versions.first.id);
    expect(library.lyrics(actual)!.offsetMs, 750);
    final other = library.saveSource(source('3'), favorite: true);
    await app.adoptCatalogueForSong(
      other.id,
      '1',
      expectedRevision: library.revision,
    );
    expect(library.allSongs(), hasLength(2));
    expect(library.song(other.id)!.displayCatalogue!.id, '1');
    library.setCatalogueSelection(
      song.id,
      null,
      expectedRevision: library.revision,
    );
    app.refreshSong(song.id);
    expect(library.song(song.id)!.title, '原歌名');
    expect(library.song(song.id)!.artists, ['歌手']);
    expect(library.song(song.id)!.desktopCatalog!['state'], 'disabled');
    expect(engine.opened, opened);
  });

  test('手工只保护改过字段，目录更换和恢复继续保留人工资料；备份往返', () async {
    create();
    final library = app.library;
    final song = library.saveSource(source('1'), favorite: true);
    await app.adoptCatalogueForSong(
      song.id,
      '1',
      expectedRevision: library.revision,
    );
    library.editSong(song.id, '人工歌名', [
      '目录歌手',
    ], defaultVersionId: song.defaultVersionId);
    expect(library.song(song.id)!.fieldProtected('title'), true);
    expect(library.song(song.id)!.fieldProtected('artists'), false);
    catalogues.detail = record('2', title: '另一目录', artists: ['另一歌手']);
    await app.adoptCatalogueForSong(
      song.id,
      '2',
      expectedRevision: library.revision,
    );
    expect(library.song(song.id)!.title, '人工歌名');
    expect(library.song(song.id)!.artists, ['另一歌手']);
    final exported = await library.exportBackup();
    final copy = LibraryStore.open(p.join(directory, 'copy.sqlite'));
    try {
      await copy.commitImport(
        await copy.previewImport(exported, replace: true),
      );
      expect(copy.song(song.id)!.title, '人工歌名');
      expect(copy.song(song.id)!.displayCatalogue!.id, '2');
      copy.setCatalogueSelection(
        song.id,
        null,
        expectedRevision: copy.revision,
      );
      expect(copy.song(song.id)!.title, '人工歌名');
      expect(copy.song(song.id)!.artists, ['歌手']);
    } finally {
      copy.close();
    }
    final legacy = jsonDecode(await library.exportBackup(legacy: true)) as Map;
    expect(
      (legacy['songs'] as List).single['desktopCatalog']['record']['id'],
      '2',
    );
  });

  test('整理建议提供确切依据，按字段采用；陈旧建议整笔拒绝', () {
    create();
    final library = app.library;
    final song = library.saveSource(
      source('1', title: '歌手 - 素颜', artists: []),
      favorite: true,
    );
    final preview = library.previewOrganization(song.id);
    final proposal = preview.candidates.first;
    expect(proposal.evidence.join(), contains('bilibili:BV1GJ411x7h7:1'));
    expect(proposal.patch['title'], '素颜');
    expect(library.song(song.id)!.title, '歌手 - 素颜');
    library.adoptOrganization(preview, proposal.id, {'title'});
    expect(library.song(song.id)!.title, '素颜');
    expect(library.song(song.id)!.artists, isEmpty);
    expect(library.song(song.id)!.fieldProtected('title'), true);
    final stale = library.previewOrganization(song.id);
    library.setFavorite(song.id, false);
    final before = jsonEncode(library.song(song.id)!.data);
    expect(
      () => library.adoptOrganization(stale, stale.candidates.first.id, {
        'artists',
      }),
      throwsA(isA<LibraryException>()),
    );
    expect(jsonEncode(library.song(song.id)!.data), before);
  });

  test('自动匹配核对后续页的同名版本，搜索缺少封面仍先重读确切详情', () async {
    create();
    final song = app.library.saveSource(source('1'), favorite: true);
    const first = CatalogueSong(
      id: '1',
      provider: 'netease',
      title: '原歌名',
      artists: ['歌手'],
    );
    var ambiguous = true;
    catalogues.search = (_, page, _) async => SourcePage(
      page == 1
          ? [first]
          : [
              record('2', title: ambiguous ? '原歌名' : '另一首', artists: ['歌手']),
            ],
      total: 21,
      page: page,
      pageSize: 20,
    );
    catalogues.detail = record('1', title: '原歌名', artists: ['歌手']);
    await app.matchCatalogueForSong(song.id);
    expect(catalogues.requests, [1, 2]);
    expect(catalogues.records, isEmpty);
    expect(app.library.song(song.id)!.desktopCatalog!['state'], 'review');
    ambiguous = false;
    await app.matchCatalogueForSong(song.id);
    expect(catalogues.records, ['1']);
    expect(app.library.song(song.id)!.displayCatalogue!.id, '1');
    expect(
      app.library.song(song.id)!.desktopCatalog!['selection'],
      'automatic',
    );
  });

  test('后台目录迟到不覆盖手工改动，详情变化不能冒充明确匹配', () async {
    create();
    final library = app.library;
    final song = library.saveSource(source('1'), favorite: true);
    final gate = Completer<SourcePage<CatalogueSong>>();
    catalogues.search = (_, _, _) => gate.future;
    final pending = app.matchCatalogueForSong(song.id);
    library.renameSong(song.id, '人工新歌名', ['歌手']);
    gate.complete(
      SourcePage([
        record('1', title: '原歌名', artists: ['歌手']),
      ], total: 1),
    );
    await pending;
    expect(library.song(song.id)!.title, '人工新歌名');
    expect(library.song(song.id)!.desktopCatalog, isNull);
    final second = library.saveSource(source('2'), favorite: true);
    catalogues.search = (_, _, _) async => SourcePage([
      record('1', title: '原歌名', artists: ['歌手']),
    ], total: 1);
    catalogues.detail = record('1', title: '别的歌曲', artists: ['歌手']);
    await app.matchCatalogueForSong(second.id);
    expect(library.song(second.id)!.desktopCatalog!['state'], 'review');
    expect(library.song(second.id)!.title, '原歌名');
  });

  testWidgets('歌曲入口可搜索分页、采用与恢复来源；保存后保留默认版本', (tester) async {
    create(tester: tester);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final song = app.library.saveSource(source('1'), favorite: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showSongEditor(context, app, song.id),
              child: const Text('编辑歌曲'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('编辑歌曲'));
    await step(tester);
    await tester.tap(find.text('匹配或更换目录资料'));
    await step(tester);
    await tester.tap(find.text('搜索目录'));
    await step(tester);
    expect(find.textContaining('网易云 ID 1'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页目录'));
    await step(tester);
    expect(catalogues.requests, [1, 2]);
    await tester.tap(find.text('采用这份资料'));
    await step(tester);
    expect(catalogues.records, ['2']);
    expect(app.library.song(song.id)!.title, '目录歌名');
    expect(app.library.song(song.id)!.defaultVersionId, song.defaultVersionId);
    await tester.tap(find.text('匹配或更换目录资料'));
    await step(tester);
    await tester.tap(find.text('保留来源资料，停止自动匹配'));
    await step(tester);
    expect(app.library.song(song.id)!.title, '原歌名');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await step(tester);
  });

  test('B站标题清洗、目录封面同步到播放与收藏封面，及歌曲封面/版本演唱者编辑', () async {
    create();
    final extracted = catalogueQuery(
      LibrarySong({
        'id': 'q1',
        'title': '【Hi-Res】周杰伦《七里香》官方MV',
        'artists': <String>[],
      }),
    );
    expect(extracted?.title, '七里香');
    expect(extracted?.artists, ['周杰伦']);

    final song = app.library.saveSource(
      source('1', title: '【4K】周杰伦《七里香》', artists: const []),
      favorite: true,
    );
    final org = app.library.previewOrganization(song.id);
    expect(org.candidates.first.patch['title'], '七里香');
    expect(org.candidates.first.patch['artists'], ['周杰伦']);

    await app.playback.playOne(app.songItem(song));
    expect(app.playback.artwork, 'https://i0.hdslb.com/source.jpg');

    catalogues.detail = record('1', title: '七里香', artists: ['周杰伦']);
    await app.adoptCatalogueForSong(
      song.id,
      '1',
      expectedRevision: app.library.revision,
    );
    expect(
      app.library.firstFavoriteArtwork,
      'https://p1.music.126.net/catalogue.jpg',
    );
    expect(app.playback.artwork, 'https://p1.music.126.net/catalogue.jpg');

    app.library.editSong(
      song.id,
      '七里香',
      ['周杰伦'],
      artwork: 'https://example.com/custom.jpg',
      contentKind: 'single',
      defaultVersionId: song.defaultVersionId,
    );
    app.refreshSong(song.id);
    expect(app.library.song(song.id)!.fieldProtected('artwork'), isTrue);
    expect(app.playback.artwork, 'https://example.com/custom.jpg');

    app.library.labelVersion(
      song.defaultVersionId!,
      '录音室版',
      'cover',
      performers: ['翻唱歌手'],
    );
    expect(app.library.versions(song.id).single.performers, ['翻唱歌手']);
  });

  test('网易云封面 URL 按尺寸加 param、带 Referer；热门歌超百首与括号别名也能匹配标准封面', () async {
    expect(
      sizedArtworkUrl('https://p2.music.126.net/abc==/123.jpg', pixelSize: 200),
      'https://p2.music.126.net/abc==/123.jpg?param=200y200',
    );
    expect(
      sizedArtworkUrl(
        'https://p2.music.126.net/abc==/123.jpg?param=100y100',
        pixelSize: 200,
      ),
      'https://p2.music.126.net/abc==/123.jpg?param=200y200',
    );
    expect(
      sizedArtworkUrl('https://i0.hdslb.com/bfs/archive/a.jpg', pixelSize: 200),
      'https://i0.hdslb.com/bfs/archive/a.jpg@200w_200h_1c.webp',
    );
    expect(
      sizedArtworkUrl(
        'https://i1.hdslb.com/bfs/face/a.jpg?x=1',
        pixelSize: 400,
      ),
      'https://i1.hdslb.com/bfs/face/a.jpg@400w_400h_1c.webp?x=1',
    );
    expect(
      sizedArtworkUrl(
        'https://i0.hdslb.com/bfs/archive/a.jpg@100w_100h.webp',
        pixelSize: 200,
      ),
      'https://i0.hdslb.com/bfs/archive/a.jpg@200w_200h_1c.webp',
    );
    expect(
      sizedArtworkUrl('https://example.com/cover.jpg', pixelSize: 200),
      'https://example.com/cover.jpg',
    );
    expect(
      artworkRequestHeaders(
        'https://p2.music.126.net/abc==/123.jpg',
      )['Referer'],
      'https://music.163.com/',
    );
    expect(
      artworkRequestHeaders(
        'https://i0.hdslb.com/bfs/archive/a.jpg',
      )['Referer'],
      'https://www.bilibili.com/',
    );

    expect(
      clearCatalogueMatch(
        (title: '起风了', artists: ['买辣椒也用券']),
        [
          record('88', title: '起风了', artists: ['冯沁苑(买辣椒也用券)']),
        ],
      )?.id,
      '88',
    );

    create();
    final song = app.library.saveSource(
      source('1', title: '七里香', artists: const ['周杰伦']),
      favorite: true,
    );
    catalogues.search = (_, page, _) async => SourcePage(
      page == 1
          ? [
              record('77', title: '七里香', artists: const ['周杰伦']),
            ]
          : [
              record('77-$page', title: '七里香 (翻唱)', artists: const ['路人']),
            ],
      total: 250,
      page: page,
      pageSize: 20,
    );
    catalogues.detail = record('77', title: '七里香', artists: const ['周杰伦']);
    await app.matchCatalogueForSong(song.id);
    expect(catalogues.requests, [1, 2, 3, 4, 5]);
    expect(app.library.song(song.id)!.displayCatalogue?.id, '77');
    expect(
      app.library.song(song.id)!.artwork,
      'https://p1.music.126.net/catalogue.jpg',
    );
  });

  test('非曲库临时播放自动补齐标准歌曲封面，翻唱与串烧保留来源封面', () async {
    final queries = playbackCoverQueries('【4K】周杰伦 - 稻香', const [
      '搬运UP',
    ], uploader: '搬运UP');
    expect(
      queries.any((q) => q.title == '稻香' && q.artists.join(',') == '周杰伦'),
      isTrue,
    );
    expect(playbackCoverQueries('稻香（翻唱）', const ['路人']), isEmpty);

    create();
    await app.initialize(loadRemote: false);
    catalogues.search = (query, page, _) async {
      if (query.contains('稻香')) {
        return SourcePage([
          const CatalogueSong(
            id: '9001',
            provider: 'netease',
            title: '稻香',
            artists: ['周杰伦'],
            artwork: 'https://p1.music.126.net/daoxiang.jpg',
            album: '魔杰座',
          ),
        ], total: 1);
      }
      return const SourcePage([], total: 0);
    };

    final tempEntry = MediaEntry(
      ref: const SourceRef('BV1xx411c7mD', cid: '101'),
      title: '周杰伦 - 稻香',
      artists: const ['搬运UP'],
      uploader: '搬运UP',
      artwork: 'https://i0.hdslb.com/video-cover.jpg',
      duration: const Duration(seconds: 223),
    );
    await app.playback.playOne(PlaybackItem.source(tempEntry));
    expect(app.playback.artwork, 'https://i0.hdslb.com/video-cover.jpg');
    await app.matchPlaybackArtwork(app.playback.committed!);
    expect(app.playback.artwork, 'https://p1.music.126.net/daoxiang.jpg');
    expect(app.library.allSongs(), isEmpty);

    final coverEntry = MediaEntry(
      ref: const SourceRef('BV1xx411c7mD', cid: '102'),
      title: '稻香 (翻唱)',
      artists: const ['翻唱UP'],
      artwork: 'https://i0.hdslb.com/cover-video.jpg',
      duration: const Duration(seconds: 200),
    );
    await app.playback.playOne(PlaybackItem.source(coverEntry));
    await app.matchPlaybackArtwork(app.playback.committed!);
    expect(app.playback.artwork, 'https://i0.hdslb.com/cover-video.jpg');
  });

  test('ArtworkNetworkImage 相等性、哈希与 data 封面缓存保持一致', () {
    final first = ArtworkNetworkImage(
      'https://i0.hdslb.com/bfs/archive/a.jpg',
      headers: const {
        'User-Agent': 'test-agent',
        'Referer': 'https://www.bilibili.com/',
      },
    );
    final second = ArtworkNetworkImage(
      'https://i0.hdslb.com/bfs/archive/a.jpg',
      headers: const {
        'Referer': 'https://www.bilibili.com/',
        'User-Agent': 'test-agent',
      },
    );
    expect(first, equals(second));
    expect(first.hashCode, second.hashCode);
    final different = ArtworkNetworkImage(
      'https://i0.hdslb.com/bfs/archive/a.jpg',
      headers: const {
        'User-Agent': 'test-agent',
        'Referer': 'https://music.163.com/',
      },
    );
    expect(first == different, isFalse);

    const dataUrl =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final bytes = dataArtworkBytes(dataUrl);
    expect(bytes, isNotEmpty);
    expect(identical(dataArtworkBytes(dataUrl), bytes), isTrue);
  });

  testWidgets('ArtworkNetworkImage 使用纯净 UA 且不混入 Dart 默认 UA', (tester) async {
    const pngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final pngBytes = base64Decode(pngBase64);
    late List<String>? userAgents;
    late String? referer;

    await tester.runAsync(() async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = previous;
      });
      server.listen((req) async {
        userAgents = req.headers[HttpHeaders.userAgentHeader];
        referer = req.headers.value(HttpHeaders.refererHeader);
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'image/jpg');
        req.response.add(pngBytes);
        await req.response.close();
      });

      final url = 'http://127.0.0.1:${server.port}/cover.jpg';
      final provider = ArtworkNetworkImage(
        url,
        headers: const {
          'User-Agent': sourceUserAgent,
          'Referer': 'https://music.163.com/',
        },
      );
      final completer = Completer<ImageInfo>();
      final stream = provider.resolve(const ImageConfiguration());
      late ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (!completer.isCompleted) completer.complete(info);
          stream.removeListener(listener);
        },
        onError: (err, stack) {
          if (!completer.isCompleted) completer.completeError(err, stack);
          stream.removeListener(listener);
        },
      );
      stream.addListener(listener);
      final info = await completer.future.timeout(const Duration(seconds: 5));
      expect(info.image.width, 1);
      expect(info.image.height, 1);
      expect(userAgents, [sourceUserAgent]);
      expect(referer, 'https://music.163.com/');
    });
  });

  test('artworkTargetPixels 按显示尺寸与 DPR 选档，各图床按目标尺寸改写', () {
    expect(artworkTargetPixels(44), 120);
    expect(artworkTargetPixels(44, devicePixelRatio: 3), 200);
    expect(artworkTargetPixels(180, devicePixelRatio: 2), 400);
    expect(artworkTargetPixels(360, devicePixelRatio: 3), 1080);
    expect(artworkTargetPixels(400, devicePixelRatio: 4), 1080);
    expect(artworkTargetPixels(0), 120);
    expect(artworkTargetPixels(double.nan), 120);
    expect(artworkTargetPixels(double.infinity), 120);

    expect(
      sizedArtworkUrl(
        'https://i0.hdslb.com/bfs/archive/a.jpg@100w_100h.webp?x=1#frag',
        pixelSize: 400,
      ),
      'https://i0.hdslb.com/bfs/archive/a.jpg@400w_400h_1c.webp?x=1#frag',
    );
    expect(
      sizedArtworkUrl(
        'https://i0.biliimg.com/bfs/archive/a.jpg',
        pixelSize: 200,
      ),
      'https://i0.biliimg.com/bfs/archive/a.jpg@200w_200h_1c.webp',
    );
    expect(
      sizedArtworkUrl(
        'https://y.gtimg.cn/music/photo_new/T002R150x150M000abc.jpg',
        pixelSize: 200,
      ),
      'https://y.gtimg.cn/music/photo_new/T002R300x300M000abc.jpg',
    );
    expect(
      sizedArtworkUrl(
        'https://y.gtimg.cn/music/photo_new/T002R300x300M000abc.jpg',
        pixelSize: 450,
      ),
      'https://y.gtimg.cn/music/photo_new/T002R500x500M000abc.jpg',
    );
    expect(
      sizedArtworkUrl(
        'https://y.gtimg.cn/music/photo_new/T002R500x500M000abc.jpg',
        pixelSize: 600,
      ),
      'https://y.gtimg.cn/music/photo_new/T002R800x800M000abc.jpg',
    );
    expect(
      sizedArtworkUrl(
        'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/ab/cd/source/400x400bb.jpg',
        pixelSize: 600,
      ),
      'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/ab/cd/source/600x600bb.jpg',
    );
    expect(
      sizedArtworkUrl(
        'https://p3.douyinpic.com/img/a~tplv-dy-resize:200:200.jpg',
        pixelSize: 600,
      ),
      'https://p3.douyinpic.com/img/a~tplv-dy-resize:600:600.jpg',
    );
    expect(
      sizedArtworkUrl('http://i0.hdslb.com/bfs/archive/a.jpg', pixelSize: 200),
      'https://i0.hdslb.com/bfs/archive/a.jpg@200w_200h_1c.webp',
    );
    expect(
      sizedArtworkUrl('http://example.com/cover.jpg', pixelSize: 200),
      'http://example.com/cover.jpg',
    );
    expect(
      artworkRequestHeaders(
        'https://i0.biliimg.com/bfs/archive/a.jpg',
      )['Referer'],
      'https://www.bilibili.com/',
    );
  });

  testWidgets('ImageCache 按平台配置上限', (tester) async {
    final cache = PaintingBinding.instance.imageCache;
    configureArtworkImageCache(desktop: true);
    expect(cache.maximumSize, 1200);
    expect(cache.maximumSizeBytes, 256 * 1024 * 1024);
    configureArtworkImageCache(desktop: false);
    expect(cache.maximumSize, 800);
    expect(cache.maximumSizeBytes, 128 * 1024 * 1024);
  });
}
