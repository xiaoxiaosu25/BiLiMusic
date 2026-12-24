import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

/// The same fixture and public calls are used on 71a523c and the new input.
class ProbeAdapter implements HttpClientAdapter {
  ProbeAdapter({this.delay = const Duration(milliseconds: 12)});
  final Duration delay;
  final counts = <String, int>{};
  int active = 0, peak = 0, cancelled = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    final path = request.uri.path;
    counts.update(path, (n) => n + 1, ifAbsent: () => 1);
    active++;
    if (active > peak) peak = active;
    try {
      if (cancelFuture == null) {
        await Future<void>.delayed(delay);
      } else {
        await Future.any([
          Future<void>.delayed(delay),
          cancelFuture.then((_) {
            cancelled++;
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.cancel,
            );
          }),
        ]);
      }
      final Object data;
      if (path.endsWith('/nav')) {
        data = {
          'wbi_img': {
            'img_url':
                'https://i0.hdslb.com/7cd084941338484aae1ad9425b84077c.png',
            'sub_url':
                'https://i0.hdslb.com/4932caff0ff746eab6f01bf08b70ac45.png',
          },
        };
      } else if (path.endsWith('/spi')) {
        data = {'b_3': 'fixture-three', 'b_4': 'fixture-four'};
      } else if (path.endsWith('/view')) {
        data = {
          'bvid': 'BV1GJ411x7h7',
          'cid': 1,
          'aid': 9,
          'title': '同一视频',
          'owner': {'mid': 9, 'name': '作者'},
          'pages': [
            for (var i = 1; i <= 30; i++)
              {'cid': i, 'part': '歌曲 $i', 'duration': 180},
          ],
        };
      } else if (path.endsWith('/playurl')) {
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
      } else if (request.uri.queryParameters['search_type'] == 'bili_user') {
        data = {
          'numResults': 30,
          'result': [
            for (var i = 1; i <= 30; i++)
              {'mid': i, 'uname': '作者 $i', 'fans': 1000, 'usign': '音乐作者'},
          ],
        };
      } else {
        final entries = [
          for (var i = 0; i < 100; i++)
            {
              'bvid': 'BV${i.toString().padLeft(10, '0')}',
              'cid': i + 1,
              'title': '音乐候选 $i 许嵩 有何不可',
              'author': '音乐作者',
              'pic': '//i0.hdslb.com/fixture.jpg',
              'play': 10000,
              'duration': '03:00',
              'pubdate': 1700000000,
            },
        ];
        data = {
          'numResults': 2500,
          'result': entries,
          'list': {'vlist': entries},
          'page': {'count': 2500},
        };
      }
      return ResponseBody.fromString(
        jsonEncode({'code': 0, 'data': data}),
        200,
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

Future<Map<String, Object?>> burst(String kind) async {
  final adapter = ProbeAdapter();
  final client = BilibiliClient(http: Dio()..httpClientAdapter = adapter);
  final watch = Stopwatch()..start();
  try {
    if (kind == 'metadata') {
      await Future.wait([
        for (var i = 1; i <= 24; i++)
          client.metadata(SourceRef('BV1GJ411x7h7', cid: '$i')),
      ]);
    } else if (kind == 'visitor') {
      await Future.wait([
        for (var i = 0; i < 24; i++) client.searchUsers('作者'),
      ]);
    } else {
      await Future.wait([
        for (var i = 0; i < 24; i++) client.creatorVideos('9'),
      ]);
    }
    watch.stop();
    return {
      'requests': adapter.counts,
      'peak': adapter.peak,
      'completedMs': watch.elapsedMicroseconds / 1000,
      'callers': 24,
    };
  } finally {
    client.dispose();
  }
}

Future<Map<String, Object?>> cancellation() async {
  final adapter = ProbeAdapter(delay: const Duration(milliseconds: 60));
  final client = BilibiliClient(http: Dio()..httpClientAdapter = adapter);
  final tokens = [for (var i = 0; i < 12; i++) CancelToken()];
  final futures = tokens.map((token) async {
    try {
      await client.metadata(
        const SourceRef('BV1GJ411x7h7'),
        cancelToken: token,
      );
      return 'ok';
    } on SourceException catch (error) {
      return error.kind;
    } on DioException catch (_) {
      return 'cancelled';
    }
  }).toList();
  await Future<void>.delayed(const Duration(milliseconds: 10));
  final watch = Stopwatch()..start();
  for (final token in tokens.take(11)) {
    token.cancel();
  }
  final cancelledResults = await Future.wait(futures.take(11));
  watch.stop();
  final last = await futures.last;
  client.dispose();
  await Future<void>.delayed(Duration.zero);
  return {
    'requests': adapter.counts,
    'logicalCancelled': cancelledResults.length,
    'survivor': last,
    'cancelResponseMs': watch.elapsedMicroseconds / 1000,
    'activeAfterDispose': adapter.active,
    'physicalCancelled': adapter.cancelled,
  };
}

Future<void> main(List<String> args) async {
  final adapter = ProbeAdapter(delay: Duration.zero);
  final client = BilibiliClient(http: Dio()..httpClientAdapter = adapter);
  final samples = <double>[];
  try {
    for (var i = 1; i <= 30; i++) {
      final watch = Stopwatch()..start();
      final page = await client.searchVideos('许嵩', page: i, pageSize: 100);
      if (page.items.length != 100) {
        throw StateError('Fixture projection failed');
      }
      watch.stop();
      if (i > 5) samples.add(watch.elapsedMicroseconds / 1000);
    }
  } finally {
    client.dispose();
  }
  samples.sort();
  final report = {
    'label': args.first,
    'environment': 'Windows Dart native',
    'fixture': 'browse-sources-v1',
    'metadata': await burst('metadata'),
    'visitor': await burst('visitor'),
    'signedList': await burst('signed'),
    'cancellation': await cancellation(),
    'projection100': {
      'samplesMs': samples,
      'medianMs': samples[samples.length ~/ 2],
      'p95Ms': samples[(samples.length * .95).ceil() - 1],
    },
  };
  await File(args[1])
      .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
  stdout.writeln(jsonEncode(report));
}
