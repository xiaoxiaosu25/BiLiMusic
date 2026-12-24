import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

/// Anonymous, read-only probes. Never reads instance credentials or writes a
/// remote favorite/follow. Report contains identity/counts, never media leases.
Future<void> main(List<String> args) async {
  final source = BilibiliClient(), catalogue = CatalogueClient();
  final checks = <Map<String, Object?>>[];
  Future<void> check(
    String name,
    Future<Map<String, Object?>> Function(CancelToken) run,
  ) async {
    final token = CancelToken(), watch = Stopwatch()..start();
    var timedOut = false;
    final deadline = Timer(const Duration(seconds: 25), () {
      timedOut = true;
      token.cancel();
    });
    try {
      checks.add({
        'name': name,
        'status': 'passed',
        ...await run(token),
        'elapsedMs': watch.elapsedMilliseconds,
      });
    } catch (failure) {
      checks.add({
        'name': name,
        'status': 'failed',
        'kind': timedOut
            ? 'timeout'
            : failure is SourceException
            ? failure.kind
            : 'network',
        'code': failure is SourceException ? failure.code : null,
        'reason': timedOut
            ? '25 秒探针预算内未完成'
            : failure is SourceException
            ? failure.message
            : '来源未完成读取',
        'elapsedMs': watch.elapsedMilliseconds,
      });
    } finally {
      deadline.cancel();
    }
  }

  try {
    for (final provider in ['netease', 'qq', 'apple']) {
      await check('$provider-chart', (token) async {
        final chart = await catalogue.chart(provider, cancelToken: token);
        return {'count': chart.songs.length, 'title': chart.title};
      });
    }
    MusicChart? chart;
    await check('bilibili-chart-periods-latest', (token) async {
      chart = await source.musicChart(cancelToken: token);
      return {
        'count': chart!.songs.length,
        'period': chart!.period?.number,
        'periods': chart!.periods.length,
        'exactDirectSources': chart!.songs
            .where((song) => song.directEntry?.ref.cid != null)
            .length,
      };
    });
    if (chart != null && chart!.periods.length > 1) {
      await check('bilibili-chart-history', (token) async {
        final old = await source.musicChart(
          period: chart!.periods[1].id,
          cancelToken: token,
        );
        return {'count': old.songs.length, 'period': old.period?.number};
      });
    }
    await check('video-search-filter-facts', (token) async {
      final videos = await source.searchVideos('许嵩', cancelToken: token);
      return {
        'count': videos.items.length,
        'withPartition': videos.items
            .where((e) => e.board != null || e.boardV2 != null)
            .length,
      };
    });
    await check('user-search-fans-page2', (token) async {
      final users = await source.searchUsers(
        '许嵩',
        fansFirst: true,
        page: 2,
        cancelToken: token,
      );
      return {
        'count': users.items.length,
        'page': users.page,
        'total': users.total,
      };
    });
    for (final batch in [1, 2]) {
      await check(
        'recommendation-batch-$batch',
        (token) async => {
          'count': (await source.discoverBatch(
            batch: batch,
            cancelToken: token,
          )).length,
        },
      );
    }
    MediaEntry? entry;
    await check('exact-metadata', (token) async {
      entry = await source.metadata(
        const SourceRef('BV1k3411f7mX', cid: '900033694'),
        cancelToken: token,
      );
      return {
        'bvid': entry!.ref.bvid,
        'cid': entry!.ref.cid,
        'parts': entry!.parts.length,
        'authorId': entry!.uploaderId,
      };
    });
    if (entry != null) {
      SourceComment? root;
      for (final newest in [false, true]) {
        await check('comments-${newest ? 'newest' : 'hot'}', (token) async {
          final page = await source.comments(
            entry!,
            newest: newest,
            cancelToken: token,
          );
          root ??= page.items
              .where((comment) => comment.replyCount > 0)
              .firstOrNull;
          return {
            'count': page.items.length,
            'total': page.total,
            'page': page.page,
          };
        });
      }
      if (root != null) {
        await check('comment-replies-page2', (token) async {
          final page = await source.commentReplies(
            entry!,
            root!.id,
            page: 2,
            cancelToken: token,
          );
          return {
            'count': page.items.length,
            'page': page.page,
            'total': page.total,
          };
        });
      }
      final mid = entry!.uploaderId;
      if (mid != null && RegExp(r'^[1-9]\d*$').hasMatch(mid)) {
        await check('author-posts-page2', (token) async {
          final page = await source.creatorVideos(
            mid,
            page: 2,
            cancelToken: token,
          );
          return {
            'count': page.items.length,
            'page': page.page,
            'total': page.total,
          };
        });
        await check('author-collections-and-bounded-preview', (token) async {
          final page = await source.collectionPage(mid, cancelToken: token);
          if (page.items.isEmpty) {
            return {'count': 0, 'preview': 'not applicable; no collection'};
          }
          final collection = page.items.first;
          final preview = await source.previewPublicList(
            PublicListRef(collection.kind, collection.id, mid),
            limit: 12,
            cancelToken: token,
          );
          return {
            'count': page.items.length,
            'rows': preview.rows.length,
            'exact': preview.rows
                .where((row) => row.entry?.ref.cid != null)
                .length,
            'failed': preview.rows.where((row) => row.error != null).length,
            'incomplete': preview.incomplete,
          };
        });
        await check('public-favorite-and-bounded-preview', (token) async {
          final folders = await source.favoriteFolders(mid, cancelToken: token);
          if (folders.isEmpty) {
            return {
              'count': 0,
              'preview': 'not applicable; no public favorite',
            };
          }
          final reference = identifyPublicList(
            'https://space.bilibili.com/$mid/favlist?fid=${folders.first.id}',
          );
          final preview = await source.previewPublicList(
            reference,
            limit: 12,
            cancelToken: token,
          );
          return {
            'count': folders.length,
            'rows': preview.rows.length,
            'exact': preview.rows
                .where((row) => row.entry?.ref.cid != null)
                .length,
            'failed': preview.rows.where((row) => row.error != null).length,
            'incomplete': preview.incomplete,
          };
        });
      }
    }
  } finally {
    await source.close();
    catalogue.dispose();
  }
  final report = {
    'checkedAt': DateTime.now().toUtc().toIso8601String(),
    'environment': 'Windows Dart native',
    'scope': 'anonymous public reads; no remote writes, no instance credentials, preview limit 12',
    'checks': checks,
    'realAccount': 'not tested',
    'physicalDevice': 'not tested',
  };
  File(args.single)
      .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  stdout.writeln(jsonEncode(report));
}
