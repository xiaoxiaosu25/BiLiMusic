import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

/// Only installed by the explicitly isolated browse verification entry point.
/// These are synthetic records, never an account or production credential.
class BrowseFixtureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  String? chartFailure,
      searchFailure,
      creatorFailure,
      commentsFailure,
      discoverFailure;
  final unavailable = <String>{};
  bool failWrite = false;
  int active = 0, cancellations = 0;
  int chartSize = 36;
  static String bvid(int index) => 'BV${index.toString().padLeft(10, '0')}';
  static String title(int index) => index == 0
      ? '有何不可'
      : index == 1
      ? '清明雨上'
      : index == 2
      ? '연애의 조건 (LOVE OPTIONS)（恋爱的条件）'
      : '音乐 $index';
  static Map<String, dynamic> video(int index) => {
    'bvid': bvid(index),
    'cid': index * 10 + 1,
    'aid': index + 1000,
    'title': '许嵩 《${title(index)}》',
    'author': '音乐作者',
    'mid': 9,
    'owner': {'mid': 9, 'name': '音乐作者'},
    'duration': 180,
    'tid_v2': 2017,
    'play': 100000 + index,
    'pubdate': 1700000000 + index,
  };
  static SourceException error(String kind) =>
      SourceException(kind, switch (kind) {
        'authentication' => '测试账号已失效，请重新登录',
        'rate-limited' => '来源请求过于频繁，请稍后再试',
        'not-found' => '这个视频或分 P 已不存在',
        _ => '来源网络暂时无法读取',
      });
  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(request);
    active++;
    try {
      final params = request.uri.queryParameters, path = request.uri.path;
      if (request.uri.host == 'audio.bilivideo.com') {
        final bytes = Uint8List(4096)..setRange(4, 8, 'ftyp'.codeUnits);
        return ResponseBody(
          Stream.value(bytes),
          206,
          headers: {
            'content-type': ['audio/mp4'],
            'content-range': ['bytes 0-4095/4096'],
          },
        );
      }
      final keyword = params['keyword'] ?? '';
      final delay = Duration(milliseconds: keyword.contains('旧') ? 120 : 8);
      await Future.any([
        Future<void>.delayed(delay),
        if (cancelFuture != null)
          cancelFuture.then((_) {
            cancellations++;
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.cancel,
            );
          }),
      ]);
      final failure = path.endsWith('/search/type')
          ? searchFailure
          : path.contains('/region/feed/rcmd')
          ? discoverFailure
          : path.endsWith('/arc/search')
          ? creatorFailure
          : path.contains('/reply')
          ? commentsFailure
          : path.endsWith('music_list') ||
                [
                  'music.163.com',
                  'u.y.qq.com',
                  'rss.marketingtools.apple.com',
                ].contains(request.uri.host)
          ? chartFailure
          : null;
      if (failure != null) {
        return ResponseBody.fromString(
          jsonEncode({'code': failure == 'not-found' ? -404 : 0, 'data': {}}),
          switch (failure) {
            'authentication' => 401,
            'rate-limited' => 429,
            'not-found' => 200,
            _ => 500,
          },
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      final Object data;
      int code = 0, status = 200;
      if (path.endsWith('/finger/spi')) {
        data = {'b_3': 'fixture-visitor-3', 'b_4': 'fixture-visitor-4'};
      } else if (path.endsWith('/nav')) {
        data = {
          'wbi_img': {
            'img_url':
                'https://i0.hdslb.com/7cd084941338484aae1ad9425b84077c.png',
            'sub_url':
                'https://i0.hdslb.com/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        };
      } else if (path.endsWith('/spi')) {
        data = {'b_3': 'isolated-three', 'b_4': 'isolated-four'};
      } else if (path.endsWith('/view')) {
        final ref = params['bvid']!;
        final index = int.tryParse(ref.substring(2)) ?? 0;
        if (unavailable.contains(ref)) {
          code = -404;
          data = {};
        } else {
          data = {
            ...video(index),
            'bvid': ref,
            'pages': [
              {'cid': index * 10 + 1, 'part': title(index), 'duration': 180},
              {
                'cid': index * 10 + 2,
                'part': '${title(index)} 现场',
                'duration': 180,
              },
            ],
          };
        }
      } else if (path.endsWith('/playurl')) {
        final ref = params['bvid']!;
        if (unavailable.contains(ref)) {
          code = -404;
          data = {};
        } else {
          data = {
            'dash': {
              'audio': [
                {
                  'id': 30280,
                  'codecs': 'mp4a.40.2',
                  'mimeType': 'audio/mp4',
                  'bandwidth': 192000,
                  'baseUrl': 'https://audio.bilivideo.com/fixture.m4s',
                },
              ],
            },
          };
        }
      } else if (path.endsWith('all_period')) {
        data = {
          'list': {
            '2026': [
              {'ID': 20, 'priod': 100, 'publish_time': 1700000200},
              {'ID': 10, 'priod': 99, 'publish_time': 1700000100},
            ],
          },
        };
      } else if (path.endsWith('music_list')) {
        if (chartFailure != null) throw error(chartFailure!);
        final old = params['list_id'] == '10';
        data = {
          'list': [
            for (var i = 0; i < chartSize; i++)
              {
                'music_id': 'MA${(i + 100).toString().padLeft(18, '0')}',
                'music_title': old ? '历史 ${title(i)}' : title(i),
                'singer': '许嵩',
                'creation_bvid': bvid(i),
                'creation_first_cid': i * 10 + 1,
              },
          ],
        };
      } else if (path.contains('music.163') ||
          request.uri.host == 'music.163.com') {
        if (chartFailure != null) throw error(chartFailure!);
        code = 200;
        data = {};
        return ResponseBody.fromString(
          jsonEncode({
            'code': code,
            'result': {
              'updateTime': 1700000200000,
              'tracks': [
                for (var i = 0; i < chartSize; i++)
                  {
                    'id': i + 100,
                    'name': title(i),
                    'ar': [
                      {'name': '许嵩'},
                    ],
                    'dt': 180000,
                  },
              ],
            },
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      } else if (request.uri.host == 'u.y.qq.com') {
        if (chartFailure != null) throw error(chartFailure!);
        return ResponseBody.fromString(
          jsonEncode({
            'req_0': {
              'data': {
                'data': {'totalNum': chartSize},
                'songInfoList': [
                  for (var i = 0; i < chartSize; i++)
                    {
                      'mid': 'qq$i',
                      'title': title(i),
                      'singer': [
                        {'name': '许嵩'},
                      ],
                      'interval': 180,
                    },
                ],
              },
            },
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/plain'],
          },
        );
      } else if (request.uri.host.contains('apple.com')) {
        if (chartFailure != null) throw error(chartFailure!);
        return ResponseBody.fromString(
          jsonEncode({
            'feed': {
              'results': [
                for (var i = 0; i < chartSize; i++)
                  {'id': 'apple$i', 'name': title(i), 'artistName': '许嵩'},
              ],
            },
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      } else if (path.endsWith('/search/type')) {
        if (searchFailure != null) throw error(searchFailure!);
        if (params['search_type'] == 'bili_user') {
          final page = int.tryParse(params['page'] ?? '1') ?? 1;
          data = {
            'numResults': 90,
            'result': [
              for (var i = 0; i < 30; i++)
                {
                  'mid': page * 100 + i,
                  'uname': i == 0 && page == 2
                      ? '第二页作者'
                      : '音乐作者 ${page * 100 + i}',
                  'fans': params['order'] == 'fans' ? 12000 - i : 1000 + i,
                  'usign': '创作歌曲与现场演出，和你分享音乐日常。',
                },
            ],
          };
        } else {
          final base = [for (var i = 0; i < 30; i++) video(i)];
          if (keyword.contains('不存在')) base.clear();
          if (keyword.contains('筛选')) {
            base[1] = {...base[1], 'title': '许嵩 翻唱', 'tid_v2': 2020};
            base[2] = {...base[2], 'title': '音乐教学 教程', 'tid_v2': 2025};
            base[3] = {...base[3]}..remove('tid_v2');
          }
          data = {'numResults': 60, 'result': base};
        }
      } else if (path.contains('/reply')) {
        if (commentsFailure != null) throw error(commentsFailure!);
        final reply = path.endsWith('/reply/reply');
        final offset = jsonDecode(params['pagination_str'] ?? '{}') as Map;
        final page = reply
            ? int.tryParse(params['pn'] ?? '1') ?? 1
            : offset['offset'] == null || offset['offset'] == ''
            ? 1
            : (jsonDecode(offset['offset'] as String) as Map)['page'] as int;
        final newest = params['mode'] == '2';
        data = {
          'page': {'count': reply ? 42 : 60},
          if (!reply)
            'cursor': {
              'all_count': 60,
              'is_end': page >= 3,
              'pagination_reply': {
                'next_offset': jsonEncode({'page': page + 1}),
              },
            },
          'replies': [
            for (var i = 0; i < 20; i++)
              {
                'rpid': page * 100 + i,
                'member': {'mid': 8, 'uname': '读者 ${page * 100 + i}'},
                'content': {
                  'message':
                      '${reply
                          ? '回复'
                          : newest
                          ? '最新评论'
                          : '热门评论'} ${page * 100 + i}\n<script>原样显示</script> 音乐让日常有了不同的色彩。',
                },
                'like': 12,
                'ctime': 1700000000,
                'rcount': reply ? 0 : 42,
              },
          ],
        };
      } else if (path.endsWith('seasons_series_list')) {
        data = {
          'items_lists': {
            'seasons_list': [
              for (var i = 1; i <= 3; i++)
                {
                  'meta': {'season_id': i, 'name': '音乐合集 $i', 'total': 60},
                },
            ],
            'series_list': [],
          },
        };
      } else if (path.endsWith('resource/list')) {
        final page = params['pn'] == '1' ? 1 : 2;
        data = {
          'info': {'title': '公开音乐歌单', 'attr': 0, 'media_count': 22},
          'has_more': page == 1,
          'medias': page == 1
              ? [
                  for (var i = 0; i < 20; i++) {...video(i), 'type': 2},
                ]
              : [
                  {...video(0), 'type': 2},
                  {'title': '失效视频', 'type': 2},
                ],
        };
      } else if (path.contains('seasons_archives_list') ||
          path.endsWith('/series/archives')) {
        data = {
          'page': {'total': 60},
          'archives': [for (var i = 0; i < 30; i++) video(i)],
        };
      } else if (path.endsWith('/arc/search')) {
        if (creatorFailure != null) throw error(creatorFailure!);
        final page = int.tryParse(params['pn'] ?? '1') ?? 1;
        data = {
          'page': {'count': 90},
          'list': {
            'vlist': [for (var i = 0; i < 30; i++) video((page - 1) * 30 + i)],
          },
        };
      } else if (path.contains('/region/feed/rcmd')) {
        final batch = int.parse(params['display_id']!);
        data = {
          'archives': [
            for (var i = 0; i < 20; i++) video((batch - 1) * 20 + i),
          ],
        };
      } else {
        status = 404;
        data = {};
      }
      return ResponseBody.fromString(
        jsonEncode({'code': code, 'data': data}),
        status,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    } finally {
      active--;
    }
  }

  @override
  void close({bool force = false}) {}
}
