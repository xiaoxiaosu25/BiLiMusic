import 'dart:convert';
import 'package:dio/dio.dart';
import 'bilibili.dart'
    show asObject, asList, sourceInt, sourceText, sourceImage, sourceUserAgent;
import 'contracts.dart';
import 'request_pool.dart';

part 'chart_sources.dart';
part 'playlist_sources.dart';

class _ChartContents {
  const _ChartContents(
    this.songs, {
    this.artwork,
    this.updatedAt,
    this.updateFrequency = 'daily',
    this.refreshAfter,
    this.partial = false,
  });

  final List<CatalogueSong> songs;
  final String? artwork;
  final DateTime? updatedAt;
  final String updateFrequency;
  final DateTime? refreshAfter;
  final bool partial;
}

class CatalogueClient {
  CatalogueClient({Dio? http, DateTime Function()? now})
    : http =
          http ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
            ),
          ),
      now = now ?? DateTime.now;
  final Dio http;
  final DateTime Function() now;
  final _reads = RequestPool();
  static final _validNeteaseId = RegExp(r'^[1-9]\d{0,15}$');
  static bool _isValidNeteaseId(String id) =>
      _validNeteaseId.hasMatch(id) &&
      (int.tryParse(id) ?? 0) <= 9007199254740991;
  void dispose() {
    _reads.cancelAll();
    http.close(force: true);
  }

  static String _frequency(Object? description) =>
      description is String &&
          RegExp(
            r'每周|每星期|weekly|every\s+week',
            caseSensitive: false,
          ).hasMatch(description)
      ? 'weekly'
      : 'daily';

  static DateTime? _parseTimestamp(Object? value) {
    if (value is num && value.isFinite && value > 0) {
      final millis = value < 1000000000000
          ? (value * 1000).round()
          : value.round();
      return DateTime.fromMillisecondsSinceEpoch(millis);
    }
    if (value is String && value.trim().isNotEmpty) {
      final trimmed = value.trim();
      final parsed =
          DateTime.tryParse(trimmed) ??
          (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)
              ? DateTime.tryParse('${trimmed}T00:00:00+08:00')
              : null);
      return parsed;
    }
    return null;
  }

  Future<Map<String, dynamic>> _get(
    String url, {
    Map<String, dynamic>? params,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
    String? scriptId,
  }) async {
    return _reads.run('$url:${jsonEncode(params)}:$scriptId', cancelToken, (
      token,
    ) async {
      final host = Uri.tryParse(url)?.host.toLowerCase();
      final isNetease =
          host == 'music.163.com' || (host?.endsWith('.163.com') ?? false);
      final isQq = host == 'y.qq.com' || (host?.endsWith('.qq.com') ?? false);
      try {
        final response = await http.get<dynamic>(
          url,
          queryParameters: params,
          options: Options(
            headers: {
              'User-Agent': sourceUserAgent,
              if (isNetease) 'Referer': 'https://music.163.com/',
              if (isQq) 'Referer': 'https://y.qq.com/',
            },
            responseType: ResponseType.plain,
            receiveTimeout: receiveTimeout,
            validateStatus: (status) =>
                status != null && status >= 200 && status < 500,
          ),
          cancelToken: token,
        );
        if (response.statusCode == 429) {
          throw const SourceException(
            'rate-limited',
            '榜单来源请求过于频繁，请稍后重试',
            code: 429,
          );
        }
        if ([401, 403].contains(response.statusCode)) {
          throw const SourceException('authentication', '榜单来源需要鉴权或不允许读取');
        }
        if (response.statusCode != 200) {
          throw SourceException(
            'network',
            '榜单来源读取失败（HTTP ${response.statusCode}）',
          );
        }
        // QQ Music returns JSON with a text/plain content type.
        var body = response.data;
        if (body is String &&
            (body.length > 4 * 1024 * 1024 ||
                utf8.encode(body).length > 4 * 1024 * 1024)) {
          throw const SourceException('upstream', '榜单响应超过读取上限');
        }
        if (scriptId != null) {
          if (body is! String) throw const FormatException();
          final escaped = RegExp.escape(scriptId);
          body = RegExp(
            '<script\\b[^>]*\\bid=["\']$escaped["\'][^>]*>([\\s\\S]*?)</script>',
            caseSensitive: false,
          ).firstMatch(body)?.group(1);
          if (body == null) throw const FormatException();
        }
        return asObject(body is String ? jsonDecode(body) : body);
      } on FormatException {
        throw const SourceException('upstream', '榜单返回了无法识别的数据');
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) {
          throw const SourceException('cancelled', '请求已取消');
        }
        if ([
          DioExceptionType.connectionTimeout,
          DioExceptionType.receiveTimeout,
        ].contains(error.type)) {
          throw const SourceException('timeout', '榜单读取超时，请稍后重试');
        }
        throw const SourceException('network', '榜单暂时无法读取，请稍后重试');
      }
    });
  }

  CatalogueSong _netease(Object? value) {
    final row = asObject(value);
    final album = asObject(row['al'] ?? row['album']);
    return CatalogueSong(
      id: '${row['id']}',
      provider: 'netease',
      title: sourceText(row['name']),
      artists: asList(
        row['ar'] ?? row['artists'],
      ).map((raw) => sourceText(asObject(raw)['name'])).toList(),
      artwork: sourceImage(album['picUrl']),
      duration: Duration(milliseconds: sourceInt(row['dt'] ?? row['duration'])),
      album: sourceText(album['name']).isEmpty
          ? null
          : sourceText(album['name']),
      sourceUrl: 'https://music.163.com/#/song?id=${row['id']}',
    );
  }

  Future<List<CatalogueSong>> neteaseRecords(
    List<String> ids, {
    CancelToken? cancelToken,
  }) async {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final id in ids) {
      if (!_isValidNeteaseId(id)) {
        throw const SourceException('invalid-input', '网易云目录身份无效');
      }
      if (seen.add(id)) cleaned.add(id);
    }
    if (cleaned.isEmpty) return const [];
    final byId = <String, CatalogueSong>{};
    for (var start = 0; start < cleaned.length; start += 50) {
      final chunk = cleaned.sublist(
        start,
        start + 50 > cleaned.length ? cleaned.length : start + 50,
      );
      final data = await _get(
        'https://music.163.com/api/song/detail',
        params: {
          if (chunk.length == 1) 'id': chunk.single,
          'ids': '[${chunk.join(',')}]',
        },
        cancelToken: cancelToken,
      );
      if (data['code'] != 200 || data['songs'] is! List) {
        throw const SourceException('upstream', '网易云目录详情未返回有效资料');
      }
      for (final raw in asList(data['songs'])) {
        final song = _netease(raw);
        if (_isValidNeteaseId(song.id) && song.title.isNotEmpty) {
          byId[song.id] = song;
        }
      }
    }
    return [for (final id in cleaned) ?byId[id]];
  }

  Future<CatalogueSong> neteaseRecord(
    String id, {
    CancelToken? cancelToken,
  }) async {
    if (!_isValidNeteaseId(id)) {
      throw const SourceException('invalid-input', '网易云目录身份无效');
    }
    final data = await _get(
      'https://music.163.com/api/song/detail',
      params: {'id': id, 'ids': '[$id]'},
      cancelToken: cancelToken,
    );
    if (data['code'] != 200 || data['songs'] is! List) {
      throw const SourceException('upstream', '网易云目录详情未返回有效资料');
    }
    final rows = asList(data['songs']);
    if (rows.isEmpty) throw const SourceException('not-found', '这份目录资料已不存在');
    if (rows.length != 1 || '${asObject(rows.single)['id']}' != id) {
      throw const SourceException('upstream', '网易云目录详情身份不一致');
    }
    final song = _netease(rows.single);
    if (song.title.isEmpty) {
      throw const SourceException('upstream', '网易云目录详情缺少歌名');
    }
    return song;
  }

  Future<Map<String, dynamic>> _readNeteasePlaylist(
    String id,
    CancelToken? cancelToken,
  ) async {
    try {
      final v6 = await _get(
        'https://music.163.com/api/v6/playlist/detail',
        params: {'id': id, 'n': 1000},
        cancelToken: cancelToken,
      );
      if (v6['code'] == 200) {
        final detail = asObject(v6['playlist'] ?? v6['result']);
        if (asList(detail['tracks']).isNotEmpty ||
            asList(detail['trackIds']).isNotEmpty) {
          return detail;
        }
      }
    } on SourceException catch (failure) {
      if (cancelToken?.isCancelled == true ||
          failure.kind == 'cancelled' ||
          failure.kind == 'rate-limited') {
        rethrow;
      }
    }
    final legacy = await _get(
      'https://music.163.com/api/playlist/detail',
      params: {'id': id},
      cancelToken: cancelToken,
    );
    if (legacy['code'] != 200) {
      throw const SourceException('upstream', '网易云榜单读取失败');
    }
    return asObject(legacy['result'] ?? legacy['playlist']);
  }

  Future<List<CatalogueSong>> neteaseChart(
    String kind, {
    CancelToken? cancelToken,
  }) async => (await _neteaseChart(kind, cancelToken)).songs;

  Future<_ChartContents> _neteaseChart(
    String kind,
    CancelToken? cancelToken,
  ) async {
    final id = switch (kind) {
      'new' => '3779629',
      'rising' => '19723756',
      _ => '3778678',
    };
    final detail = await _readNeteasePlaylist(id, cancelToken);
    final tracks = asList(detail['tracks'])
        .map(_netease)
        .where((song) => song.id.isNotEmpty && song.title.isNotEmpty)
        .toList();
    final trackIds = asList(detail['trackIds'])
        .map((raw) => '${asObject(raw)['id'] ?? ''}')
        .where(_isValidNeteaseId)
        .toList();
    final byId = <String, CatalogueSong>{
      for (final song in tracks) song.id: song,
    };
    final orderedIds = trackIds.isNotEmpty
        ? trackIds
        : tracks.map((song) => song.id).toList();
    final missingIds = orderedIds
        .where(
          (songId) =>
              byId[songId]?.artwork == null || byId[songId]!.artwork!.isEmpty,
        )
        .toList();
    if (missingIds.isNotEmpty) {
      try {
        for (final detailed in await neteaseRecords(
          missingIds,
          cancelToken: cancelToken,
        )) {
          final existing = byId[detailed.id];
          byId[detailed.id] = existing == null
              ? detailed
              : CatalogueSong(
                  id: existing.id,
                  provider: existing.provider,
                  title: existing.title.isEmpty
                      ? detailed.title
                      : existing.title,
                  artists: existing.artists.isEmpty
                      ? detailed.artists
                      : existing.artists,
                  artwork: existing.artwork?.isNotEmpty == true
                      ? existing.artwork
                      : detailed.artwork,
                  duration: existing.duration ?? detailed.duration,
                  album: existing.album ?? detailed.album,
                  sourceUrl: existing.sourceUrl ?? detailed.sourceUrl,
                );
        }
      } on SourceException catch (failure) {
        if (cancelToken?.isCancelled == true || failure.kind == 'cancelled') {
          rethrow;
        }
        if (tracks.isEmpty) rethrow;
      }
    }
    final orderedSongs = [for (final songId in orderedIds) ?byId[songId]];
    if (orderedSongs.length != orderedIds.length) {
      throw const SourceException('upstream', '网易云未返回完整榜单');
    }
    final fallbackArtwork = orderedSongs
        .map((song) => song.artwork)
        .whereType<String>()
        .where((value) => value.isNotEmpty)
        .firstOrNull;
    return _ChartContents(
      orderedSongs,
      artwork: sourceImage(detail['coverImgUrl']) ?? fallbackArtwork,
      updatedAt: _parseTimestamp(detail['updateTime']),
      updateFrequency: _frequency(detail['description']),
    );
  }

  Future<SourcePage<CatalogueSong>> searchNeteasePage(
    String query, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (query.trim().isEmpty || query.length > 200 || page < 1 || page > 100) {
      throw const SourceException('invalid-input', '目录搜索词或页码无效');
    }
    final data = await _get(
      'https://music.163.com/api/search/get/web',
      params: {
        's': query.trim(),
        'type': 1,
        'limit': 20,
        'offset': (page - 1) * 20,
      },
      cancelToken: cancelToken,
    );
    if (data['code'] != 200 || data['result'] is! Map) {
      throw const SourceException('upstream', '网易云目录搜索未返回有效资料');
    }
    final result = asObject(data['result']);
    final total = result['songCount'];
    if (total is! int || total < 0 || total > 1000000) {
      throw const SourceException('upstream', '网易云目录搜索缺少有效分页计数');
    }
    if (result['songs'] != null && result['songs'] is! List) {
      throw const SourceException('upstream', '网易云目录搜索缺少歌曲列表');
    }
    final items = asList(result['songs']).map(_netease).toList();
    if (items.length > 20 || items.isEmpty && (page - 1) * 20 < total) {
      throw const SourceException('upstream', '网易云目录搜索分页资料不完整');
    }
    if (items.any(
      (song) =>
          !RegExp(r'^[1-9]\d{0,19}$').hasMatch(song.id) || song.title.isEmpty,
    )) {
      throw const SourceException('upstream', '网易云目录搜索缺少确切身份或歌名');
    }
    return SourcePage(items, total: total, page: page, pageSize: 20);
  }

  Future<SourcePage<CatalogueSong>> searchNeteaseDetailedPage(
    String query, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final found = await searchNeteasePage(
      query,
      page: page,
      cancelToken: cancelToken,
    );
    final missing = found.items
        .where(
          (song) =>
              (song.artwork == null || song.artwork!.isEmpty) &&
              _isValidNeteaseId(song.id),
        )
        .map((song) => song.id)
        .toList();
    if (missing.isEmpty) return found;
    try {
      final detailed = await neteaseRecords(missing, cancelToken: cancelToken);
      final byId = {for (final item in detailed) item.id: item};
      return SourcePage(
        [
          for (final item in found.items)
            byId[item.id] == null
                ? item
                : CatalogueSong(
                    id: item.id,
                    provider: item.provider,
                    title: item.title,
                    artists: item.artists.isEmpty
                        ? byId[item.id]!.artists
                        : item.artists,
                    artwork: item.artwork?.isNotEmpty == true
                        ? item.artwork
                        : byId[item.id]!.artwork,
                    duration: item.duration ?? byId[item.id]!.duration,
                    album: item.album ?? byId[item.id]!.album,
                    sourceUrl: item.sourceUrl ?? byId[item.id]!.sourceUrl,
                  ),
        ],
        total: found.total,
        page: found.page,
        pageSize: found.pageSize,
        more: found.more,
        nextCursor: found.nextCursor,
      );
    } on SourceException catch (failure) {
      if (cancelToken?.isCancelled == true || failure.kind == 'cancelled') {
        rethrow;
      }
      return found;
    }
  }

  Future<List<CatalogueSong>> appleChart({CancelToken? cancelToken}) async =>
      (await _appleChart(cancelToken)).songs;

  Future<_ChartContents> _appleChart(CancelToken? cancelToken) async {
    try {
      return await _readAppleChart(100, cancelToken);
    } on SourceException catch (failure) {
      if (cancelToken?.isCancelled == true ||
          !['timeout', 'network', 'upstream'].contains(failure.kind)) {
        rethrow;
      }
      return _readAppleChart(50, cancelToken);
    }
  }

  Future<_ChartContents> _readAppleChart(
    int count,
    CancelToken? cancelToken,
  ) async {
    final data = await _get(
      'https://rss.marketingtools.apple.com/api/v2/cn/music/most-played/$count/songs.json',
      cancelToken: cancelToken,
      receiveTimeout: const Duration(seconds: 6),
    );
    final feed = asObject(data['feed']);
    final rows = asList(feed['results']);
    if (rows.isEmpty || rows.length > count) {
      throw const SourceException('upstream', 'Apple Music 榜单缺少有效歌曲列表');
    }
    final songs = rows.map((raw) {
      final value = asObject(raw);
      final id = value['id']?.toString() ?? '';
      final title = sourceText(value['name']);
      if (id.isEmpty || title.isEmpty) {
        throw const SourceException('upstream', 'Apple Music 榜单歌曲资料不完整');
      }
      final artist = sourceText(value['artistName']);
      return CatalogueSong(
        id: id,
        provider: 'apple',
        title: title,
        artists: [if (artist.isNotEmpty) artist],
        artwork: sourceImage(
          value['artworkUrl100']?.toString().replaceAll('100x100', '400x400'),
        ),
      );
    }).toList();
    return _ChartContents(
      songs,
      updatedAt: _parseTimestamp(feed['updated']),
      partial: count < 100,
    );
  }

  Future<List<CatalogueSong>> qqChart({CancelToken? cancelToken}) async =>
      (await _qqChart(cancelToken)).songs;

  Future<_ChartContents> _qqChart(CancelToken? cancelToken) async {
    Future<Map<String, dynamic>> page(int offset) async {
      final params = {
        'comm': {'ct': 24, 'cv': 0},
        'req_0': {
          'module': 'musicToplist.ToplistInfoServer',
          'method': 'GetDetail',
          'param': {'topid': 26, 'num': 100, 'offset': offset},
        },
      };
      final root = await _get(
        'https://u.y.qq.com/cgi-bin/musicu.fcg',
        params: {'data': jsonEncode(params)},
        cancelToken: cancelToken,
      );
      return asObject(asObject(root['req_0'])['data']);
    }

    final data = await page(0);
    final info = asObject(data['data']);
    final values = [...asList(data['songInfoList'])];
    final total = int.tryParse(info['totalNum']?.toString() ?? '');
    final period = sourceText(info['period']);
    if (values.isEmpty ||
        total == null ||
        total < values.length ||
        total > 5000 ||
        (values.length < total && period.isEmpty)) {
      throw const SourceException('upstream', 'QQ 音乐榜单总数或期次无效');
    }
    while (values.length < total) {
      final next = await page(values.length);
      final nextInfo = asObject(next['data']);
      final rows = asList(next['songInfoList']);
      if (rows.isEmpty ||
          sourceText(nextInfo['period']) != period ||
          int.tryParse(nextInfo['totalNum']?.toString() ?? '') != total ||
          values.length + rows.length > total) {
        throw const SourceException('upstream', 'QQ 音乐未返回同一期的完整榜单');
      }
      values.addAll(rows);
    }
    final songs = values.map((raw) {
      final value = asObject(raw);
      final album = asObject(value['album']);
      final mid = '${album['mid'] ?? ''}';
      return CatalogueSong(
        id: '${value['mid'] ?? value['id']}',
        provider: 'qq',
        title: sourceText(value['title'] ?? value['name']),
        artists: asList(
          value['singer'],
        ).map((singer) => sourceText(asObject(singer)['name'])).toList(),
        artwork: mid.isEmpty
            ? null
            : 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$mid.jpg',
        duration: Duration(seconds: sourceInt(value['interval'])),
      );
    }).toList();
    if (songs.any(
          (song) => song.id.isEmpty || song.id == 'null' || song.title.isEmpty,
        ) ||
        songs.map((song) => song.id).toSet().length != songs.length) {
      throw const SourceException('upstream', 'QQ 音乐榜单歌曲资料不完整');
    }
    return _ChartContents(
      songs,
      artwork: sourceImage(
        info['frontPicUrl'] ??
            info['headPicUrl'] ??
            info['picUrl'] ??
            data['frontPicUrl'],
      ),
      updatedAt: _parseTimestamp(
        data['updateTime'] ?? info['updateTime'] ?? data['update_time'],
      ),
      updateFrequency: _frequency(
        info['info'] ?? info['intro'] ?? data['info'],
      ),
    );
  }

  Future<List<CatalogueSong>> searchNetease(
    String query, {
    CancelToken? cancelToken,
  }) async => (await searchNeteasePage(query, cancelToken: cancelToken)).items;

  Future<MusicChart> chart(
    String provider, {
    String kind = 'hot',
    CancelToken? cancelToken,
  }) async {
    final contents = switch (provider) {
      'netease' => await _neteaseChart(kind, cancelToken),
      'qq' => await _qqChart(cancelToken),
      'apple' when kind == 'global' => await _readApplePlaylist(
        _appleWeeklyGlobal,
        'apple',
        cancelToken,
      ),
      'apple' => await _appleChart(cancelToken),
      'shazam' => await _readApplePlaylist(
        _shazamGlobal,
        'shazam',
        cancelToken,
      ),
      'soda' => await _readSodaChart(kind, cancelToken),
      'tme' => await _readUniChart(cancelToken),
      _ => throw const SourceException('unsupported', '这个榜单平台尚未启用'),
    };
    final title = switch (provider) {
      'netease' =>
        '网易云${switch (kind) {
          'new' => '新歌榜',
          'rising' => '飙升榜',
          _ => '热歌榜',
        }}',
      'qq' => 'QQ 音乐热歌榜',
      'apple' when kind == 'global' => 'Apple Music 全球周榜',
      'apple' => 'Apple Music 热播榜',
      'shazam' => 'Shazam 全球榜',
      'soda' => kind == 'new' ? '汽水音乐新歌榜' : '汽水音乐热歌榜',
      _ => '腾讯音乐由你榜',
    };
    final current = now();
    return MusicChart(
      provider: provider,
      title: title,
      artwork: contents.artwork,
      songs: [
        for (final (index, song) in contents.songs.indexed)
          CatalogueSong(
            id: song.id,
            provider: song.provider,
            title: song.title,
            artists: song.artists,
            artwork: song.artwork,
            duration: song.duration,
            album: song.album,
            sourceUrl: song.sourceUrl,
            rank: song.rank ?? index + 1,
          ),
      ],
      sourceUrl: switch (provider) {
        'netease' =>
          'https://music.163.com/#/playlist?id=${switch (kind) {
            'new' => '3779629',
            'rising' => '19723756',
            _ => '3778678',
          }}',
        'qq' => 'https://y.qq.com/n/ryqq/toplist/26',
        'apple' when kind == 'global' => _applePlaylistUrl(_appleWeeklyGlobal),
        'apple' => 'https://music.apple.com/cn/browse',
        'shazam' => _applePlaylistUrl(_shazamGlobal),
        'soda' => 'https://music.douyin.com/qishui',
        _ => 'https://yobang.tencentmusic.com/chart/uni-chart/rankList/',
      },
      fetchedAt: current,
      updatedAt: contents.updatedAt,
      refreshAfter:
          contents.refreshAfter ??
          nextChartRefresh(
            current,
            contents.updatedAt,
            contents.updateFrequency,
          ),
      updateFrequency: contents.updateFrequency,
      partial: contents.partial,
    );
  }
}
