import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/data/playlist_discovery.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _NoLyrics extends LyricsClient {
  @override
  Future<LyricSearchResult> search(
    LyricQuery query, {
    CancelToken? cancelToken,
    void Function(LyricSearchResult)? onResults,
  }) async => const LyricSearchResult([], {});
}

class _FakePlaylistAdapter implements HttpClientAdapter {
  final requests = <Uri>[];

  ResponseBody _json(
    Object payload, {
    int statusCode = 200,
    Map<String, List<String>>? headers,
  }) => ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      ...?headers,
    },
  );

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(uri);
    final host = uri.host.toLowerCase();
    final path = uri.path;

    // Short link redirect tests
    if (host == '163cn.tv' && path == '/goodpl') {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://y.music.163.com/m/playlist?id=2936255937'],
        },
      );
    }
    if (host == '163cn.tv' && path == '/evil') {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://evil.example.com/playlist?id=123'],
        },
      );
    }

    // Netease categories
    if (host == 'music.163.com' && path == '/api/playlist/catalogue') {
      return _json({
        'code': 200,
        'categories': {'0': '语种', '1': '风格'},
        'sub': [
          {'name': '华语', 'category': 0, 'hot': true},
          {'name': '电子', 'category': 1, 'hot': true},
          {'name': '爵士', 'category': 1, 'hot': false},
        ],
      });
    }

    // Netease personalized playlists
    if (host == 'music.163.com' && path == '/api/personalized/playlist') {
      return _json({
        'code': 200,
        'result': [
          {
            'id': 2936255937,
            'name': '深夜敲代码 R&B 精选',
            'picUrl': 'https://p1.music.126.net/cover1.jpg',
            'playCount': 128500,
            'trackCount': 3,
            'creator': {'nickname': '夜行乐迷'},
          },
          {
            'id': 18428485896,
            'name': '午后轻音乐放松集',
            'picUrl': 'https://p1.music.126.net/cover2.jpg',
            'playCount': 45000,
            'trackCount': 20,
            'creator': {'nickname': '白噪音电台'},
          },
        ],
      });
    }

    // Netease top/hot playlists
    if (host == 'music.163.com' && path == '/api/playlist/list') {
      final cat = uri.queryParameters['cat'] ?? '全部';
      return _json({
        'code': 200,
        'total': 40,
        'more': true,
        'playlists': [
          {
            'id': 555001,
            'name': '$cat热门网友精选',
            'coverImgUrl': 'https://p1.music.126.net/hot.jpg',
            'playCount': 99000,
            'trackCount': 35,
            'creator': {'nickname': '网友甲'},
          },
        ],
      });
    }

    // Netease highquality playlists
    if (host == 'music.163.com' && path == '/api/playlist/highquality/list') {
      final before = uri.queryParameters['before'];
      if (before == '1700000000000') {
        return _json({
          'code': 200,
          'total': 10,
          'more': false,
          'lasttime': 1600000000000,
          'playlists': [
            {
              'id': 555009,
              'name': '精品爵士第二页',
              'coverImgUrl': 'https://p1.music.126.net/hq2.jpg',
              'playCount': 180000,
              'trackCount': 30,
              'creator': {'nickname': '编辑部'},
            },
          ],
        });
      }
      return _json({
        'code': 200,
        'total': 10,
        'more': true,
        'lasttime': 1700000000000,
        'playlists': [
          {
            'id': 555002,
            'name': '精品爵士夜色',
            'coverImgUrl': 'https://p1.music.126.net/hq.jpg',
            'playCount': 320000,
            'trackCount': 50,
            'creator': {'nickname': '编辑部'},
          },
        ],
      });
    }

    // Netease search playlists
    if (host == 'music.163.com' && path == '/api/cloudsearch/pc') {
      final q = uri.queryParameters['s'] ?? '';
      return _json({
        'code': 200,
        'result': {
          'playlistCount': 1,
          'playlists': [
            {
              'id': 555003,
              'name': '搜索命中：$q 歌单',
              'coverImgUrl': 'https://p1.music.126.net/search.jpg',
              'playCount': 12345,
              'trackCount': 15,
              'creator': {'nickname': '搜歌人'},
            },
          ],
        },
      });
    }

    // Netease playlist detail (only 1 track in `tracks`, 3 full IDs in `trackIds`)
    if (host == 'music.163.com' && path == '/api/v6/playlist/detail') {
      return _json({
        'code': 200,
        'playlist': {
          'id': 2936255937,
          'name': '深夜敲代码 R&B 精选',
          'coverImgUrl': 'https://p1.music.126.net/cover1.jpg',
          'description': '适合深夜写代码的顺滑节奏',
          'tags': ['R&B', '夜晚'],
          'trackCount': 3,
          'playCount': 128500,
          'creator': {'nickname': '夜行乐迷'},
          'tracks': [
            {
              'id': 101,
              'name': '第一首夜曲',
              'ar': [
                {'name': '歌手甲'},
              ],
              'al': {
                'name': '夜色专辑',
                'picUrl': 'https://p1.music.126.net/s1.jpg',
              },
              'dt': 210000,
            },
          ],
          'trackIds': [
            {'id': 101},
            {'id': 102},
            {'id': 103},
          ],
        },
      });
    }

    // Netease song detail batch
    if (host == 'music.163.com' && path == '/api/song/detail') {
      final rawIds = (uri.queryParameters['ids'] ?? '[]')
          .replaceAll('[', '')
          .replaceAll(']', '')
          .split(',')
          .where((value) => value.isNotEmpty)
          .toList();
      return _json({
        'code': 200,
        'songs': [
          for (final id in rawIds)
            {
              'id': int.parse(id),
              'name': '补全歌曲 $id',
              'artists': [
                {'name': '歌手 $id'},
              ],
              'album': {
                'name': '专辑 $id',
                'picUrl': 'https://p1.music.126.net/s$id.jpg',
              },
              'duration': 200000,
            },
        ],
      });
    }

    // QQ Music endpoints
    if (host == 'c.y.qq.com' &&
        path == '/splcloud/fcgi-bin/fcg_get_diss_tag_conf.fcg') {
      return _json({
        'code': 0,
        'data': {
          'categories': [
            {
              'categoryGroupName': '热门',
              'items': [
                {'categoryId': 6, 'categoryName': '流行'},
              ],
            },
          ],
        },
      });
    }
    if (host == 'u.y.qq.com' && path == '/cgi-bin/musicu.fcg') {
      final raw = jsonDecode(uri.queryParameters['data'] ?? '{}') as Map;
      final req = raw['req_0'] as Map;
      if (req['method'] == 'GetRecommendFeed') {
        return _json({
          'req_0': {
            'code': 0,
            'data': {
              'HasMore': 1,
              'List': [
                {
                  'Playlist': {
                    'basic': {
                      'tid': 7707261125,
                      'title': 'QQ 音乐推荐歌单',
                      'desc': '顺耳节奏',
                      'song_cnt': 2,
                      'play_cnt': 88000,
                      'creator': {'nick': '西柚'},
                      'cover': {
                        'medium_url': 'https://qpic.y.qq.com/cover.jpg',
                      },
                      'v_tag': [
                        {'name': '流行'},
                      ],
                    },
                  },
                },
              ],
            },
          },
        });
      }
      if (req['method'] == 'uniform_get_Dissinfo') {
        final param = req['param'] as Map;
        final disstid = param['disstid'];
        final begin = param['song_begin'] as int? ?? 0;
        if (disstid == 7707261126) {
          final songs = begin == 0
              ? [
                  {
                    'mid': 'qq101',
                    'title': 'QQ 有效首曲',
                    'interval': 180,
                    'singer': [
                      {'name': 'QQ歌手1'},
                    ],
                  },
                  {
                    'mid': '',
                    'title': '',
                    'interval': 0,
                  },
                ]
              : [
                  {
                    'mid': 'qq103',
                    'title': 'QQ 下一页新曲',
                    'interval': 200,
                    'singer': [
                      {'name': 'QQ歌手3'},
                    ],
                  },
                ];
          return _json({
            'req_0': {
              'code': 0,
              'data': {
                'total_song_num': 3,
                'dirinfo': {
                  'id': 7707261126,
                  'title': 'QQ 含失效行歌单',
                  'songnum': 3,
                },
                'songlist': songs,
              },
            },
          });
        }
        final songs = begin == 0
            ? [
                {
                  'mid': 'qq001',
                  'title': 'QQ 第一首',
                  'interval': 180,
                  'singer': [
                    {'name': 'QQ歌手1'},
                  ],
                  'album': {'mid': 'alb1', 'name': 'QQ专辑1'},
                },
              ]
            : [
                {
                  'mid': 'qq002',
                  'title': 'QQ 第二首',
                  'interval': 195,
                  'singer': [
                    {'name': 'QQ歌手2'},
                  ],
                  'album': {'mid': 'alb2', 'name': 'QQ专辑2'},
                },
              ];
        return _json({
          'req_0': {
            'code': 0,
            'data': {
              'total_song_num': 2,
              'dirinfo': {
                'id': 7707261125,
                'title': 'QQ 音乐推荐歌单',
                'picurl': 'https://qpic.y.qq.com/cover.jpg',
                'host_nick': '西柚',
                'desc': '顺耳节奏',
                'songnum': 2,
                'listennum': 88000,
              },
              'songlist': songs,
            },
          },
        });
      }
    }
    if (host == 'c.y.qq.com' &&
        path == '/soso/fcgi-bin/client_music_search_songlist') {
      return _json({
        'code': 0,
        'data': {
          'sum': 1,
          'list': [
            {
              'dissid': '7747451867',
              'dissname': '深夜&#32;情歌',
              'imgurl': 'http://qpic.y.qq.com/s.jpg',
              'listennum': 50000,
              'song_count': 12,
              'creator': {'name': '下雨天&#46;'},
            },
          ],
        },
      });
    }

    // Apple Music playlist page
    if (host == 'music.apple.com' && path.contains('/playlist/')) {
      final serverData = jsonEncode({
        'data': [
          {
            'data': {
              'sections': [
                {
                  'id': 'playlist-detail-header-section - pl.u-abc1234',
                  'items': [
                    {
                      'title': 'Apple 精选夜色',
                      'subtitle': 'Apple Music 编辑',
                      'trackCount': 1,
                      'artwork': {
                        'dictionary': {
                          'url': 'https://is1-ssl.mzstatic.com/{w}x{h}.{f}',
                        },
                      },
                    },
                  ],
                },
                {
                  'id': 'track-list - pl.u-abc1234',
                  'items': [
                    {
                      'title': 'Unavailable Region Track',
                      'artistName': 'Blocked Artist',
                      'contentDescriptor': {
                        'identifiers': <String, Object?>{},
                      },
                    },
                    {
                      'title': 'Midnight Drive',
                      'artistName': 'City Artist',
                      'duration': 205000,
                      'contentDescriptor': {
                        'identifiers': {'storeAdamID': '123456789'},
                        'url': 'https://music.apple.com/cn/song/123456789',
                      },
                    },
                  ],
                },
              ],
            },
          },
        ],
      });
      return ResponseBody.fromString(
        '<html><script id="serialized-server-data">$serverData</script></html>',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        },
      );
    }

    return _json({'code': 200, 'data': {}});
  }
}

void main() {
  test('identifies external playlist share text and resolves allowlisted short links', () async {
    expect(
      identifyExternalPlaylist(
        '分享夜行乐迷的歌单《深夜》 https://music.163.com/#/playlist?id=2936255937 (@网易云音乐)',
      ),
      const ExternalPlaylistRef('netease', '2936255937'),
    );
    expect(
      identifyExternalPlaylist('https://y.qq.com/n/ryqq/playlist/7707261125'),
      const ExternalPlaylistRef('qq', '7707261125'),
    );
    expect(
      identifyExternalPlaylist(
        'https://i.y.qq.com/n2/m/share/details/taoge.html?id=7707261125',
      ),
      const ExternalPlaylistRef('qq', '7707261125'),
    );
    expect(
      identifyExternalPlaylist(
        'https://music.apple.com/cn/playlist/test-mix/pl.u-abc1234',
      ),
      const ExternalPlaylistRef('apple', 'pl.u-abc1234'),
    );

    final adapter = _FakePlaylistAdapter();
    final client = CatalogueClient(
      http: Dio()..httpClientAdapter = adapter,
    );
    addTearDown(client.dispose);

    final resolved = await client.resolveExternalPlaylist(
      '分享歌单 https://163cn.tv/goodpl (@网易云音乐)',
    );
    expect(resolved, const ExternalPlaylistRef('netease', '2936255937'));

    await expectLater(
      client.resolveExternalPlaylist('https://163cn.tv/evil'),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          'invalid-input',
        ),
      ),
    );
  });

  test('loads Netease, QQ, and Apple playlists with lazy paging', () async {
    final adapter = _FakePlaylistAdapter();
    final client = CatalogueClient(
      http: Dio()..httpClientAdapter = adapter,
    );
    addTearDown(client.dispose);

    // Netease plaza + lazy paging (2 first, then remaining 1)
    final recommend = await client.playlists('netease', mode: 'recommend');
    expect(recommend.items, hasLength(2));
    final hq = await client.playlists('netease', mode: 'highquality');
    expect(hq.nextCursor, '1700000000000');
    final search = await client.searchPlaylists('netease', '深夜');
    expect(search.items.single.title, '搜索命中：深夜 歌单');

    final firstPage = await client.playlistDetail(
      const ExternalPlaylistRef('netease', '2936255937'),
      pageSize: 2,
    );
    expect(firstPage.summary.trackCount, 3);
    expect(firstPage.songs, hasLength(2));
    expect(firstPage.songs.first.title, '第一首夜曲');
    expect(firstPage.songs[1].title, '补全歌曲 102');
    expect(firstPage.hasMore, isTrue);

    final secondPage = await client.playlistMoreSongs(firstPage, pageSize: 2);
    expect(secondPage.songs, hasLength(3));
    expect(secondPage.songs[2].title, '补全歌曲 103');
    expect(secondPage.hasMore, isFalse);

    // QQ recommend + search (HTML entity decode) + paging
    final qqRec = await client.playlists('qq', mode: 'recommend');
    expect(qqRec.items.single.id, '7707261125');
    final qqSearch = await client.searchPlaylists('qq', '深夜');
    expect(qqSearch.items.single.title, '深夜 情歌');
    expect(qqSearch.items.single.creator, '下雨天.');

    final qqFirst = await client.playlistDetail(
      const ExternalPlaylistRef('qq', '7707261125'),
      pageSize: 1,
    );
    expect(qqFirst.songs, hasLength(1));
    expect(qqFirst.hasMore, isTrue);
    final qqAll = await client.playlistAllSongs(qqFirst, pageSize: 1);
    expect(qqAll.map((song) => song.id), ['qq001', 'qq002']);

    // Apple Music playlist detail
    final apple = await client.playlistDetail(
      const ExternalPlaylistRef(
        'apple',
        'pl.u-abc1234',
        sourceUrl: 'https://music.apple.com/cn/playlist/night/pl.u-abc1234',
      ),
    );
    expect(apple.summary.title, 'Apple 精选夜色');
    expect(apple.songs.single.title, 'Midnight Drive');
  });

  test('local playlist cache supports origin labels, bookmarks, and multi-token search', () {
    final temp = Directory.systemTemp.createTempSync('bilimusic-pl-cache-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final library = LibraryStore.open(p.join(temp.path, 'library.db'));
    addTearDown(library.close);

    final now = DateTime.now();
    expect(
      formatPlaylistOrigin('netease', mode: 'highquality', categoryName: '日语'),
      '网易云 · 日语精品',
    );
    expect(
      formatPlaylistOrigin('qq', mode: 'recommend'),
      'QQ 音乐 · 官方推荐',
    );
    expect(
      formatPlaylistOrigin('apple', fromShare: true),
      'Apple · 分享链接',
    );

    library.upsertExternalPlaylists([
      CachedExternalPlaylist(
        summary: const CataloguePlaylistSummary(
          id: '1001',
          provider: 'netease',
          title: '深夜写代码爵士纯音乐',
          creator: '夜猫',
          tags: ['爵士', '轻音乐'],
          trackCount: 40,
          playCount: 99000,
        ),
        origin: '网易云 · 精品歌单',
        quality: 3,
        fetchedAt: now,
      ),
      CachedExternalPlaylist(
        summary: const CataloguePlaylistSummary(
          id: '2002',
          provider: 'qq',
          title: '公路兜风欧美热歌',
          creator: '电台君',
          tags: ['欧美', '流行'],
          trackCount: 55,
          playCount: 150000,
        ),
        origin: 'QQ 音乐 · 热门歌单',
        quality: 1,
        fetchedAt: now,
      ),
    ]);

    expect(library.externalPlaylistCount(), 2);
    expect(library.queryExternalPlaylists(query: '网易云 爵士'), hasLength(1));
    expect(library.queryExternalPlaylists(query: 'QQ 欧美'), hasLength(1));
    expect(library.queryExternalPlaylists(onlyHighQuality: true), hasLength(1));

    library.setExternalPlaylistBookmarked('qq:2002', true);
    final bookmarked = library.queryExternalPlaylists(onlyBookmarked: true);
    expect(bookmarked.map((item) => item.key), ['qq:2002']);
  });

  test('addCatalogueSongsChecked enforces skip, allow, and reject policies', () {
    final temp = Directory.systemTemp.createTempSync('bilimusic-pl-store-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final library = LibraryStore.open(p.join(temp.path, 'library.db'));
    addTearDown(library.close);

    const s1 = CatalogueSong(
      id: '101',
      provider: 'netease',
      title: '第一首',
      artists: ['歌手A'],
    );
    const s2 = CatalogueSong(
      id: '102',
      provider: 'netease',
      title: '第二首',
      artists: ['歌手B'],
    );

    final first = library.addCatalogueSongsChecked(
      const [s1, s2],
      newPlaylistName: '分享导入歌单',
      duplicatePolicy: 'skip',
    );
    expect(first.added, 2);
    expect(first.skipped, 0);
    expect(first.playlistId, isNotNull);

    final skipped = library.addCatalogueSongsChecked(
      const [s1, s2],
      playlistId: first.playlistId,
      duplicatePolicy: 'skip',
    );
    expect(skipped.added, 0);
    expect(skipped.skipped, 2);

    expect(
      () => library.addCatalogueSongsChecked(
        const [s1],
        playlistId: first.playlistId,
        duplicatePolicy: 'reject',
      ),
      throwsA(isA<LibraryException>()),
    );

    final allowed = library.addCatalogueSongsChecked(
      const [s1],
      playlistId: first.playlistId,
      duplicatePolicy: 'allow',
    );
    expect(allowed.added, 1);
    expect(library.members(first.playlistId!), hasLength(3));
  });

  testWidgets(
    'Desktop sidebar exposes Playlist Square and imports external playlist',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final temp = Directory.systemTemp.createTempSync('bilimusic-pl-desktop-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final adapter = _FakePlaylistAdapter();
      final library = LibraryStore.open(p.join(temp.path, 'library.db'));
      final source = BilibiliClient();
      final catalogues = CatalogueClient(
        http: Dio()..httpClientAdapter = adapter,
      );
      final playback = PlaybackController(
        engine: TestEngine(),
        resolver: DevicePlaybackResolver(source, library),
      );
      final app = AppState(
        library: library,
        vault: IsolatedCredentialVault(),
        source: source,
        catalogues: catalogues,
        lyricsClient: _NoLyrics(),
        playback: playback,
        dataDirectory: temp.path,
      )..starting = false;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        final closing = app.shutdown(persistQueue: false);
        await tester.pump();
        await closing;
        app.playback.dispose();
        app.dispose();
      });

      await tester.pumpWidget(MusicApp(app: app));
      await tester.pump(const Duration(milliseconds: 100));

      // Desktop sidebar has dedicated 歌单广场 entry
      expect(find.text('歌单广场'), findsOneWidget);
      await tester.tap(find.text('歌单广场'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(app.page, AppPage.playlistSquare);
      // Both Netease and QQ recommendations are bootstrapped into local SQLite cache with clear origin labels
      expect(find.text('深夜敲代码 R&B 精选'), findsOneWidget);
      expect(find.text('QQ 音乐推荐歌单'), findsOneWidget);
      expect(find.text('网易云 · 官方推荐'), findsWidgets);
      expect(find.text('QQ 音乐 · 官方推荐'), findsWidgets);
      expect(library.externalPlaylistCount(), 3);

      // Gentle slow-drip harvest pulls 1 extra seed page into local SQLite cache
      await tester.tap(find.byKey(const ValueKey('playlist-square-harvest')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(library.externalPlaylistCount(), greaterThanOrEqualTo(3));

      // Instant local search works offline across cached titles & origins
      await tester.enterText(
        find.byKey(const ValueKey('playlist-square-search')),
        'QQ',
      );
      await tester.pump();
      expect(find.text('QQ 音乐推荐歌单'), findsOneWidget);
      expect(find.text('深夜敲代码 R&B 精选'), findsNothing);

      // Clear search and draw random batch again
      await tester.tap(find.byKey(const ValueKey('playlist-square-draw')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('深夜敲代码 R&B 精选'), findsOneWidget);

      // Open external playlist detail (tracks fetched on click)
      await tester.tap(find.text('深夜敲代码 R&B 精选'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(app.page, AppPage.externalPlaylist);
      expect(find.text('网易云 · 官方推荐'), findsOneWidget);
      expect(find.text('第一首夜曲'), findsOneWidget);
      expect(find.text('补全歌曲 102'), findsOneWidget);

      // Bookmark external playlist without importing tracks
      await tester.tap(find.byKey(const ValueKey('external-playlist-bookmark')));
      await tester.pump();
      expect(
        app.isExternalPlaylistBookmarked('netease:2936255937'),
        isTrue,
      );

      // Open import dialog and create a local playlist
      await tester.tap(find.byKey(const ValueKey('external-playlist-import')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('external-import-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('已导入 3 首'), findsOneWidget);
      final created = library.playlists();
      expect(created, hasLength(1));
      expect(created.single.name, '深夜敲代码 R&B 精选');
      expect(library.members(created.single.id), hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mobile Discover (360x800 1.4x font) has clean two-row Playlist Square without overflow and opens shared link',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final temp = Directory.systemTemp.createTempSync('bilimusic-pl-mobile-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final adapter = _FakePlaylistAdapter();
      final library = LibraryStore.open(p.join(temp.path, 'library.db'));
      final source = BilibiliClient();
      final catalogues = CatalogueClient(
        http: Dio()..httpClientAdapter = adapter,
      );
      final playback = PlaybackController(
        engine: TestEngine(),
        resolver: DevicePlaybackResolver(source, library),
      );
      final app = AppState(
        library: library,
        vault: IsolatedCredentialVault(),
        source: source,
        catalogues: catalogues,
        lyricsClient: _NoLyrics(),
        playback: playback,
        dataDirectory: temp.path,
      )..starting = false;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        final closing = app.shutdown(persistQueue: false);
        await tester.pump();
        await closing;
        app.playback.dispose();
        app.dispose();
      });

      await tester.pumpWidget(MusicApp(app: app));
      await tester.pump(const Duration(milliseconds: 100));

      // Mobile Discover has 精选 & 歌单广场 tabs; bottom bar remains 4 destinations
      expect(find.byKey(const ValueKey('discover-tab-featured')), findsOneWidget);
      expect(find.byKey(const ValueKey('discover-tab-playlists')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('discover-tab-playlists')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(app.discoverTab, 'playlists');
      expect(find.text('深夜敲代码 R&B 精选'), findsOneWidget);
      expect(find.text('网易云 · 官方推荐'), findsWidgets);

      // Open source picker bottom sheet and verify clean layout
      await tester.tap(
        find.byKey(const ValueKey('playlist-mobile-source-picker')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('筛选来源与模式'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('playlist-sheet-provider-netease')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(app.playlistSquareProvider, 'netease');

      // Paste short share link via Import Link dialog
      await tester.tap(find.byKey(const ValueKey('playlist-square-link-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(
        find.byKey(const ValueKey('external-playlist-link-input')),
        '分享歌单 https://163cn.tv/goodpl (@网易云音乐)',
      );
      await tester.pump();
      expect(find.textContaining('分享短链'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('external-playlist-link-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(app.page, AppPage.externalPlaylist);
      expect(find.text('第一首夜曲'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'local playlist cache preserves sparse upsert fields and escapes LIKE wildcards',
    () {
      final temp = Directory.systemTemp.createTempSync('bilimusic-pl-merge-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final library = LibraryStore.open(p.join(temp.path, 'library.db'));
      addTearDown(library.close);

      final t1 = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      library.upsertExternalPlaylists([
        CachedExternalPlaylist(
          summary: CataloguePlaylistSummary(
            id: '3001',
            provider: 'netease',
            title: '100% 专注电子',
            artwork: 'https://p1.music.126.net/full.jpg',
            creator: '电音君',
            description: '适合深夜编码',
            trackCount: 42,
            playCount: 50000,
            tags: const ['电子', '深夜'],
            sourceUrl: 'https://music.163.com/#/playlist?id=3001',
            updatedAt: t1,
          ),
          origin: '网易云 · 精品歌单',
          quality: 3,
          fetchedAt: t1,
        ),
      ]);

      // Upserting a sparser summary (null artwork, empty description, duplicate tags)
      // must keep rich fields and merge tags cleanly.
      library.upsertExternalPlaylists([
        CachedExternalPlaylist(
          summary: const CataloguePlaylistSummary(
            id: '3001',
            provider: 'netease',
            title: '100% 专注电子',
            tags: ['专注', '专注', ''],
            trackCount: 0,
          ),
          origin: '网易云 · 搜索',
          quality: 0,
          fetchedAt: t1.add(const Duration(minutes: 5)),
        ),
      ]);

      final merged = library.externalPlaylist('netease:3001')!;
      expect(merged.summary.artwork, 'https://p1.music.126.net/full.jpg');
      expect(merged.summary.description, '适合深夜编码');
      expect(
        merged.summary.sourceUrl,
        'https://music.163.com/#/playlist?id=3001',
      );
      expect(merged.summary.updatedAt, t1);
      expect(merged.summary.creator, '电音君');
      expect(merged.summary.trackCount, 42);
      expect(merged.summary.tags, containsAll(['电子', '深夜', '专注']));

      // JSON keys / URL fragments must NOT match local search; wildcards are literal.
      expect(library.queryExternalPlaylists(query: 'trackCount'), isEmpty);
      expect(library.queryExternalPlaylists(query: 'http'), isEmpty);
      expect(library.queryExternalPlaylists(query: '深夜编码'), hasLength(1));
      expect(library.queryExternalPlaylists(query: '100%'), hasLength(1));
      expect(library.queryExternalPlaylists(query: '%'), hasLength(1));
      expect(library.queryExternalPlaylists(query: '_'), isEmpty);
    },
  );

  test(
    'QQ paging advances by raw row count, all-provider highquality keeps cursor, and back refreshes bookmarks',
    () async {
      final temp = Directory.systemTemp.createTempSync('bilimusic-pl-paging-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final adapter = _FakePlaylistAdapter();
      final library = LibraryStore.open(p.join(temp.path, 'library.db'));
      final source = BilibiliClient();
      final catalogues = CatalogueClient(
        http: Dio()..httpClientAdapter = adapter,
      );
      final playback = PlaybackController(
        engine: TestEngine(),
        resolver: DevicePlaybackResolver(source, library),
      );
      final app = AppState(
        library: library,
        vault: IsolatedCredentialVault(),
        source: source,
        catalogues: catalogues,
        lyricsClient: _NoLyrics(),
        playback: playback,
        dataDirectory: temp.path,
      )..starting = false;
      addTearDown(() async {
        await app.shutdown(persistQueue: false);
        app.playback.dispose();
        app.dispose();
      });

      // QQ paging with filtered invalid rows advances by raw row count (2 -> offset 2)
      final qqPage1 = await catalogues.playlistDetail(
        const ExternalPlaylistRef('qq', '7707261126'),
        pageSize: 2,
      );
      expect(qqPage1.songs.map((s) => s.id), ['qq101']);
      expect(qqPage1.nextOffset, 2);
      final qqPage2 = await catalogues.playlistMoreSongs(qqPage1, pageSize: 2);
      expect(qqPage2.songs.map((s) => s.id), ['qq101', 'qq103']);
      expect(qqPage2.hasMore, isFalse);

      // Switching QQ 'new' -> 'all' resets mode to 'hot'
      app.configurePlaylistSquare(provider: 'qq', mode: 'new');
      expect(app.playlistSquareMode, 'new');
      app.configurePlaylistSquare(provider: 'all');
      expect(app.playlistSquareMode, 'hot');

      // All-provider highquality preserves nextCursor across append
      app.configurePlaylistSquare(provider: 'all', mode: 'highquality');
      await app.loadPlaylistSquare(clear: true);
      expect(app.playlistSquare.data?.items.map((i) => i.id), ['555002']);
      expect(app.playlistSquare.data?.nextCursor, '1700000000000');
      await app.loadPlaylistSquare(append: true);
      expect(app.playlistSquare.data?.items.map((i) => i.id), [
        '555002',
        '555009',
      ]);
      expect(app.playlistSquare.data?.hasMore, isFalse);

      // Unbookmarking in detail page updates bookmarked list on back navigation
      const summary = CataloguePlaylistSummary(
        id: '2936255937',
        provider: 'netease',
        title: '深夜敲代码 R&B 精选',
      );
      app.toggleExternalPlaylistBookmark(summary);
      app.page = AppPage.playlistSquare;
      app.configurePlaylistSquare(provider: 'all', mode: 'bookmarked');
      await app.loadPlaylistSquare();
      expect(app.playlistSquare.data?.items.map((i) => i.key), [
        'netease:2936255937',
      ]);
      await app.openExternalPlaylist(summary.ref, preview: summary);
      app.toggleExternalPlaylistBookmark(summary);
      expect(app.isExternalPlaylistBookmarked(summary.key), isFalse);
      app.back();
      expect(app.playlistSquare.data?.items, isEmpty);
    },
  );
}
