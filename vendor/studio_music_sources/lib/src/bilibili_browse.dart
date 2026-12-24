part of 'bilibili.dart';

SourceComment _comment(Object? raw, {bool pinned = false}) {
  final row = asObject(raw), member = asObject(asObject(raw)['member']);
  final id = '${row['rpid_str'] ?? row['rpid'] ?? ''}';
  if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(id)) {
    throw const SourceException('upstream', '评论身份无效');
  }
  final message = asObject(row['content'])['message'];
  if (message is! String) throw const SourceException('upstream', '评论正文不完整');
  return SourceComment(
    id,
    sourceText(member['uname']),
    message,
    likes: sourceInt(row['like']),
    replyCount: sourceInt(row['rcount']),
    pinned: pinned,
    authorId: member['mid']?.toString(),
    avatar: sourceImage(member['avatar']),
    publishedAt: sourceInt(row['ctime']) > 0
        ? DateTime.fromMillisecondsSinceEpoch(sourceInt(row['ctime']) * 1000)
        : null,
    children: asList(row['replies']).take(3).map(_comment).toList(),
  );
}

/// Match the public Bilibili list forms recognized by the existing TS client.
PublicListRef identifyPublicList(String input) {
  final uri = Uri.tryParse(input.trim());
  final owner = uri == null
      ? null
      : RegExp(
          r'^/([1-9]\d{0,19})/(?:favlist|lists|channel/(?:collectiondetail|seriesdetail))(?:/|$)',
        ).firstMatch(uri.path)?.group(1);
  if (input.length > 4096 ||
      uri == null ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host != 'space.bilibili.com' ||
      owner == null) {
    throw const SourceException('invalid-input', '请输入 B站公开收藏夹或作者合集的完整链接');
  }
  final fid = uri.queryParameters['fid'], sid = uri.queryParameters['sid'];
  if (fid != null && RegExp(r'^[1-9]\d{0,19}$').hasMatch(fid)) {
    return PublicListRef('favorite', fid, owner);
  }
  if (sid != null &&
      RegExp(r'^[1-9]\d{0,19}$').hasMatch(sid) &&
      uri.path.contains('collectiondetail')) {
    return PublicListRef('season', sid, owner);
  }
  throw const SourceException(
    'unsupported',
    '这个公开列表链接暂不能识别，请使用收藏夹 fid 或合集 collectiondetail/sid 链接',
  );
}

extension BilibiliBrowse on BilibiliClient {
  Future<MusicChart> musicChart({
    String period = 'latest',
    bool force = false,
    bool useCache = false,
    CancelToken? cancelToken,
  }) async {
    final periods = await _periodReads.run('periods', cancelToken, (
      token,
    ) async {
      if (!force &&
          _periods != null &&
          _periodsUntil != null &&
          now().isBefore(_periodsUntil!)) {
        return _periods!;
      }
      final data = await _request(
        '/x/copyright-music-publicity/toplist/all_period',
        {'list_type': 1},
        cancelToken: token,
      );
      final list = data['list'];
      final rows = list is Map ? list.values.expand(asList) : asList(list);
      final values =
          rows
              .map(asObject)
              .where(
                (row) =>
                    sourceInt(row['ID']) > 0 &&
                    sourceInt(row['priod']) > 0 &&
                    sourceInt(row['publish_time']) > 0,
              )
              .map(
                (row) => ChartPeriod(
                  '${row['ID']}',
                  sourceInt(row['priod']),
                  DateTime.fromMillisecondsSinceEpoch(
                    sourceInt(row['publish_time']) * 1000,
                  ),
                ),
              )
              .toList()
            ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      if (values.isEmpty) {
        throw const SourceException('upstream', 'B站榜单期次暂时无法读取');
      }
      _periods = values.take(300).toList();
      _periodsUntil = nextChartRefresh(
        now(),
        _periods!.first.publishedAt,
        'weekly',
      );
      return _periods!;
    });
    final selected = period == 'latest'
        ? periods.first
        : periods.where((value) => value.id == period).firstOrNull;
    if (selected == null) throw const SourceException('not-found', '这个榜单期次不存在');
    final refreshAfter =
        _periodsUntil ??
        nextChartRefresh(now(), periods.first.publishedAt, 'weekly');
    final cached = !force && useCache ? _chartCache[selected.id] : null;
    if (cached != null) {
      return MusicChart(
        provider: cached.provider,
        title: cached.title,
        songs: cached.songs,
        sourceUrl: cached.sourceUrl,
        fetchedAt: cached.fetchedAt,
        updatedAt: cached.updatedAt,
        refreshAfter: refreshAfter,
        updateFrequency: 'weekly',
        period: selected,
        periods: [...periods],
      );
    }
    final data = await _request(
      '/x/copyright-music-publicity/toplist/music_list',
      {'list_id': selected.id},
      cancelToken: cancelToken,
    );
    if (data['list'] is! List) {
      throw const SourceException('upstream', 'B站榜单内容不完整');
    }
    final songs = <CatalogueSong>[];
    for (final (index, raw) in asList(data['list']).take(200).indexed) {
      final row = asObject(raw);
      final title = sourceText(row['music_title']);
      if (title.isEmpty) continue;
      final rawMusicId = row['music_id'];
      final musicId = rawMusicId is String
          ? rawMusicId.trim()
          : rawMusicId is int && rawMusicId > 0
          ? '$rawMusicId'
          : '';
      if (musicId.isEmpty || musicId.length > 200) {
        throw const SourceException('upstream', 'B站榜单歌曲身份不完整');
      }
      final mv = SourceRef('${row['mv_bvid'] ?? ''}').isValid;
      final bvid = '${row[mv ? 'mv_bvid' : 'creation_bvid'] ?? ''}';
      final cid = mv ? 0 : sourceInt(row['creation_first_cid']);
      final ref = SourceRef(bvid, cid: cid > 0 ? '$cid' : null);
      final artists = sourceText(
        row['singer'],
      ).split(',').where((name) => name.isNotEmpty).toList();
      final artwork =
          sourceImage(row['mv_cover']) ?? sourceImage(row['creation_cover']);
      songs.add(
        CatalogueSong(
          id: musicId,
          provider: 'bilibili',
          title: title,
          artists: artists,
          artwork: artwork,
          rank: sourceInt(row['rank']) > 0 ? sourceInt(row['rank']) : index + 1,
          directEntry: ref.isValid
              ? MediaEntry(
                  ref: ref,
                  title: title,
                  artwork: artwork,
                  artists: artists,
                  duration: Duration(
                    seconds: sourceInt(row['creation_duration']),
                  ),
                )
              : null,
        ),
      );
    }
    final chart = MusicChart(
      provider: 'bilibili',
      title: 'B站热歌榜',
      songs: songs,
      sourceUrl:
          'https://music.bilibili.com/pc/rank?list_type=1&list_id=${selected.id}',
      fetchedAt: now(),
      updatedAt: selected.publishedAt,
      refreshAfter: refreshAfter,
      updateFrequency: 'weekly',
      period: selected,
      periods: [...periods],
    );
    _chartCache.remove(selected.id);
    _chartCache[selected.id] = chart;
    while (_chartCache.length > 16) {
      _chartCache.remove(_chartCache.keys.first);
    }
    return chart;
  }

  Future<SourcePage<SourceComment>> commentReplies(
    MediaEntry entry,
    String root, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(root) ||
        page < 1 ||
        page > 10000) {
      throw const SourceException('invalid-input', '回复分页条件无效');
    }
    final exact = entry.aid == null
        ? await metadata(entry.ref, cancelToken: cancelToken)
        : entry;
    if (int.tryParse(exact.aid ?? '') == null || int.parse(exact.aid!) <= 0) {
      throw const SourceException('upstream', '来源评论身份不完整');
    }
    final data = await _request('/x/v2/reply/reply', {
      'type': 1,
      'oid': exact.aid,
      'root': root,
      'pn': page,
      'ps': 20,
    }, cancelToken: cancelToken);
    if (asObject(data['page'])['count'] is! num) {
      throw const SourceException('upstream', '回复分页信息不完整');
    }
    return SourcePage(
      asList(data['replies']).map(_comment).toList(),
      total: sourceInt(asObject(data['page'])['count']),
      page: page,
      pageSize: 20,
    );
  }

  Future<PublicListPreview> previewPublicList(
    PublicListRef reference, {
    bool expandParts = false,
    int limit = 500,
    CancelToken? cancelToken,
  }) async {
    if (!['favorite', 'season', 'series'].contains(reference.kind) ||
        !RegExp(r'^[1-9]\d{0,19}$').hasMatch(reference.id) ||
        !RegExp(r'^[1-9]\d{0,19}$').hasMatch(reference.creatorId) ||
        limit < 1 ||
        limit > 500) {
      throw const SourceException('invalid-input', '公开列表条件无效');
    }
    final rawRows = <Map<String, dynamic>>[];
    var title = reference.kind == 'favorite' ? 'B站公开收藏夹' : '作者合集';
    var incomplete = false;
    SourceException? issue;
    for (var page = 1; page <= 100; page++) {
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '请求已取消');
      }
      try {
        final Map<String, dynamic> data;
        if (reference.kind == 'favorite') {
          data = await _request('/x/v3/fav/resource/list', {
            'media_id': reference.id,
            'pn': page,
            'ps': 20,
            'order': 'mtime',
            'type': 0,
            'tid': 0,
            'platform': 'web',
          }, cancelToken: cancelToken);
          final info = asObject(data['info']);
          if ((sourceInt(info['attr']) & 1) != 0) {
            throw const SourceException('authentication', '这个收藏夹不是公开列表');
          }
          if (sourceText(info['title']).isNotEmpty) {
            title = sourceText(info['title']);
          }
        } else {
          final season = reference.kind == 'season';
          data = await _request(
            season
                ? '/x/polymer/web-space/seasons_archives_list'
                : '/x/series/archives',
            season
                ? {
                    'mid': reference.creatorId,
                    'season_id': reference.id,
                    'page_num': page,
                    'page_size': 30,
                    'sort_reverse': false,
                  }
                : {
                    'mid': reference.creatorId,
                    'series_id': reference.id,
                    'pn': page,
                    'ps': 30,
                    'only_normal': true,
                    'sort': 'asc',
                  },
            cancelToken: cancelToken,
          );
          final name = sourceText(asObject(data['meta'])['name']);
          if (name.isNotEmpty) title = name;
        }
        final values = asList(
          data[reference.kind == 'favorite' ? 'medias' : 'archives'],
        );
        final total = sourceInt(
          reference.kind == 'favorite'
              ? asObject(data['info'])['media_count']
              : asObject(data['page'])['total'],
        );
        if (rawRows.length + values.length > limit) incomplete = true;
        rawRows.addAll(values.take(limit - rawRows.length).map(asObject));
        final size = reference.kind == 'favorite' ? 20 : 30;
        final more =
            data['has_more'] == true ||
            total > page * size ||
            total == 0 && values.length == size;
        if (!more) break;
        if (rawRows.length >= limit || values.isEmpty || page == 100) {
          incomplete = true;
          break;
        }
      } on SourceException catch (failure) {
        if (failure.kind == 'cancelled' || rawRows.isEmpty) rethrow;
        incomplete = true;
        issue = failure;
        break;
      }
    }
    final rows = <PublicListRow>[];
    final resolved = <String, Future<MediaEntry>>{};
    for (var offset = 0; offset < rawRows.length; offset += 4) {
      final chunk = await Future.wait(
        rawRows.skip(offset).take(4).map((raw) async {
          final name = sourceText(raw['title']);
          final bvid = '${raw['bvid'] ?? ''}';
          final cid = sourceInt(raw['cid']);
          final ref = SourceRef(bvid, cid: cid > 0 ? '$cid' : null);
          if (!ref.isValid ||
              reference.kind == 'favorite' && raw['type'] != 2) {
            return (
              name: name,
              ref: ref.isValid ? ref : null,
              entries: <MediaEntry>[],
              error: const SourceException('not-found', '视频已失效或不是视频'),
            );
          }
          try {
            final exact = await resolved.putIfAbsent(
              ref.key,
              () => metadata(ref, cancelToken: cancelToken),
            );
            return (
              name: name,
              ref: ref,
              entries: expandParts
                  ? exact.parts
                  : [exact.detached(includeParts: false)],
              error: null as SourceException?,
            );
          } on SourceException catch (failure) {
            if (failure.kind == 'cancelled') rethrow;
            return (
              name: name,
              ref: ref,
              entries: <MediaEntry>[],
              error: failure,
            );
          }
        }),
      );
      for (final result in chunk) {
        if (rows.length >= limit) {
          incomplete = true;
          break;
        }
        if (result.entries.isEmpty) {
          rows.add(
            PublicListRow(
              ordinal: rows.length + 1,
              title: result.name,
              ref: result.ref,
              error: result.error,
            ),
          );
        } else {
          for (final entry in result.entries) {
            if (rows.length >= limit) {
              incomplete = true;
              break;
            }
            rows.add(
              PublicListRow(
                ordinal: rows.length + 1,
                title: entry.title,
                ref: entry.ref,
                entry: entry,
              ),
            );
          }
        }
      }
      final stopping = chunk
          .map((result) => result.error)
          .whereType<SourceException>()
          .where(
            (failure) => !['not-found', 'unsupported'].contains(failure.kind),
          )
          .firstOrNull;
      if (stopping != null) {
        incomplete = true;
        issue = stopping;
        for (final raw in rawRows.skip(offset + 4).take(limit - rows.length)) {
          final ref = SourceRef('${raw['bvid'] ?? ''}');
          rows.add(
            PublicListRow(
              ordinal: rows.length + 1,
              title: sourceText(raw['title']),
              ref: ref.isValid ? ref : null,
              error: stopping,
            ),
          );
        }
        break;
      }
      if (rows.length >= limit) {
        incomplete |= offset + 4 < rawRows.length;
        break;
      }
    }
    return PublicListPreview(
      reference: reference,
      title: title,
      rows: rows,
      incomplete: incomplete,
      issue: issue,
    );
  }
}
