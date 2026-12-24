part of 'catalogues.dart';

const _externalPlaylistAllowedHosts = <String>{
  'music.163.com',
  'y.music.163.com',
  '163cn.tv',
  'y.qq.com',
  'i.y.qq.com',
  'c6.y.qq.com',
  'c.y.qq.com',
  'music.apple.com',
};

const _externalPlaylistShortHosts = <String>{
  '163cn.tv',
  'c6.y.qq.com',
  'c.y.qq.com',
};

final _httpUrlPattern = RegExp(
  r'https?://[^\s　<>()\[\]{}"\x27，。！？；：、（）【】《》]+',
);
final _validQqPlaylistId = RegExp(r'^[1-9]\d{4,17}$');
final _validApplePlaylistId = RegExp(r'^pl\.[a-zA-Z0-9._-]{4,64}$');

Uri? extractExternalPlaylistUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  for (final match in _httpUrlPattern.allMatches(trimmed)) {
    final candidate = match.group(0)!;
    final uri = Uri.tryParse(candidate);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.userInfo.isEmpty &&
        _externalPlaylistAllowedHosts.contains(uri.host.toLowerCase())) {
      return uri;
    }
  }
  return null;
}

bool isExternalPlaylistShortUrl(Uri uri) =>
    _externalPlaylistShortHosts.contains(uri.host.toLowerCase());

ExternalPlaylistRef? identifyExternalPlaylist(String input) {
  final uri = extractExternalPlaylistUrl(input);
  if (uri == null) return null;
  return _identifyExternalPlaylistUri(uri);
}

ExternalPlaylistRef? _identifyExternalPlaylistUri(Uri uri) {
  final host = uri.host.toLowerCase();
  if (host == 'music.163.com' || host == 'y.music.163.com') {
    final fragmentUri = uri.fragment.isNotEmpty
        ? Uri.tryParse(
            'https://music.163.com${uri.fragment.startsWith('/') ? '' : '/'}${uri.fragment}',
          )
        : null;
    final candidateUris = [uri, ?fragmentUri];
    for (final item in candidateUris) {
      final path = item.path.toLowerCase();
      if (path.contains('playlist') || path.contains('toplist')) {
        final id = item.queryParameters['id']?.trim() ?? '';
        if (CatalogueClient._isValidNeteaseId(id)) {
          return ExternalPlaylistRef(
            'netease',
            id,
            sourceUrl: 'https://music.163.com/#/playlist?id=$id',
          );
        }
        final seg = RegExp(
          r'/playlist/([1-9]\d{0,15})\b',
        ).firstMatch(path)?.group(1);
        if (seg != null && CatalogueClient._isValidNeteaseId(seg)) {
          return ExternalPlaylistRef(
            'netease',
            seg,
            sourceUrl: 'https://music.163.com/#/playlist?id=$seg',
          );
        }
      }
    }
    return null;
  }

  if (host == 'y.qq.com' || host == 'i.y.qq.com') {
    final path = uri.path;
    final direct = RegExp(
      r'/(?:playlist|playsquare|taoge)/([1-9]\d{4,17})(?:\.html)?(?:/|$)',
      caseSensitive: false,
    ).firstMatch(path)?.group(1);
    if (direct != null && _validQqPlaylistId.hasMatch(direct)) {
      return ExternalPlaylistRef(
        'qq',
        direct,
        sourceUrl: 'https://y.qq.com/n/ryqq/playlist/$direct',
      );
    }
    final queryId =
        (uri.queryParameters['id'] ?? uri.queryParameters['disstid'] ?? '')
            .trim();
    if (_validQqPlaylistId.hasMatch(queryId) &&
        (path.toLowerCase().contains('taoge') ||
            path.toLowerCase().contains('playlist') ||
            path.toLowerCase().contains('details'))) {
      return ExternalPlaylistRef(
        'qq',
        queryId,
        sourceUrl: 'https://y.qq.com/n/ryqq/playlist/$queryId',
      );
    }
    return null;
  }

  if (host == 'music.apple.com') {
    final segments = uri.pathSegments;
    final playlistIndex = segments.indexOf('playlist');
    if (playlistIndex >= 0) {
      for (var i = segments.length - 1; i > playlistIndex; i--) {
        final candidate = segments[i].trim();
        if (_validApplePlaylistId.hasMatch(candidate)) {
          return ExternalPlaylistRef(
            'apple',
            candidate,
            sourceUrl: uri.replace(query: '', fragment: '').toString(),
          );
        }
      }
    }
    return null;
  }

  return null;
}

extension ExternalPlaylists on CatalogueClient {
  Future<ExternalPlaylistRef> resolveExternalPlaylist(
    String input, {
    CancelToken? cancelToken,
  }) async {
    final direct = identifyExternalPlaylist(input);
    if (direct != null) return direct;

    final initial = extractExternalPlaylistUrl(input);
    if (initial == null) {
      throw const SourceException(
        'invalid-input',
        '未识别到网易云、QQ 音乐或 Apple Music 歌单链接',
      );
    }
    if (!isExternalPlaylistShortUrl(initial)) {
      throw const SourceException(
        'invalid-input',
        '该链接不是可识别的公开歌单地址',
      );
    }

    var current = initial;
    for (var hop = 0; hop < 3; hop++) {
      final host = current.host.toLowerCase();
      if (!_externalPlaylistAllowedHosts.contains(host)) {
        throw const SourceException('invalid-input', '短链跳转到了非歌单平台域名');
      }
      try {
        final response = await http.get<dynamic>(
          current.toString(),
          options: Options(
            headers: {'User-Agent': sourceUserAgent},
            followRedirects: false,
            responseType: ResponseType.plain,
            validateStatus: (status) =>
                status != null && status >= 200 && status < 400,
          ),
          cancelToken: cancelToken,
        );
        final status = response.statusCode ?? 0;
        if (status >= 300 && status < 400) {
          final location = response.headers.value('location')?.trim();
          if (location == null || location.isEmpty) {
            throw const SourceException('upstream', '分享短链未返回目标地址');
          }
          final next = current.resolve(location);
          if ((next.scheme != 'http' && next.scheme != 'https') ||
              next.userInfo.isNotEmpty ||
              !_externalPlaylistAllowedHosts.contains(
                next.host.toLowerCase(),
              )) {
            throw const SourceException('invalid-input', '分享短链跳转目标不受支持');
          }
          final found = _identifyExternalPlaylistUri(next);
          if (found != null) return found;
          current = next;
          continue;
        }
        final found = _identifyExternalPlaylistUri(current);
        if (found != null) return found;
        throw const SourceException('invalid-input', '短链未指向可识别的公开歌单');
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) {
          throw const SourceException('cancelled', '请求已取消');
        }
        if ([
          DioExceptionType.connectionTimeout,
          DioExceptionType.receiveTimeout,
        ].contains(error.type)) {
          throw const SourceException('timeout', '解析分享短链超时，请稍后重试');
        }
        throw const SourceException('network', '分享短链暂时无法解析，请稍后重试');
      }
    }
    throw const SourceException('invalid-input', '分享短链跳转层级过多，未能识别歌单');
  }

  Future<List<CataloguePlaylistCategory>> playlistCategories(
    String provider, {
    CancelToken? cancelToken,
  }) async {
    return switch (provider) {
      'netease' => _neteasePlaylistCategories(cancelToken),
      'qq' => _qqPlaylistCategories(cancelToken),
      _ => throw const SourceException('unsupported', '该平台暂不支持歌单分类'),
    };
  }

  Future<List<CataloguePlaylistCategory>> _neteasePlaylistCategories(
    CancelToken? cancelToken,
  ) async {
    final data = await _get(
      'https://music.163.com/api/playlist/catalogue',
      cancelToken: cancelToken,
    );
    if (data['code'] != 200) {
      throw const SourceException('upstream', '网易云歌单分类读取失败');
    }
    final groups = asObject(data['categories']);
    final items = <CataloguePlaylistCategory>[
      const CataloguePlaylistCategory(
        id: '全部',
        name: '全部',
        group: '全部',
        hot: true,
      ),
    ];
    final seen = <String>{'全部'};
    for (final raw in asList(data['sub'])) {
      final row = asObject(raw);
      final name = sourceText(row['name']);
      if (name.isEmpty || !seen.add(name)) continue;
      final groupKey = '${row['category'] ?? ''}';
      items.add(
        CataloguePlaylistCategory(
          id: name,
          name: name,
          group: sourceText(groups[groupKey]).isEmpty
              ? null
              : sourceText(groups[groupKey]),
          hot: row['hot'] == true,
        ),
      );
    }
    return items;
  }

  Future<List<CataloguePlaylistCategory>> _qqPlaylistCategories(
    CancelToken? cancelToken,
  ) async {
    final data = await _get(
      'https://c.y.qq.com/splcloud/fcgi-bin/fcg_get_diss_tag_conf.fcg',
      params: const {
        'format': 'json',
        'inCharset': 'utf8',
        'outCharset': 'utf-8',
      },
      cancelToken: cancelToken,
    );
    if (data['code'] != 0) {
      throw const SourceException('upstream', 'QQ 音乐歌单分类读取失败');
    }
    final items = <CataloguePlaylistCategory>[
      const CataloguePlaylistCategory(
        id: '10000000',
        name: '全部',
        group: '全部',
        hot: true,
      ),
    ];
    final seen = <String>{'10000000'};
    for (final rawGroup in asList(asObject(data['data'])['categories'])) {
      final groupObj = asObject(rawGroup);
      final groupName = sourceText(groupObj['categoryGroupName']);
      for (final rawItem in asList(groupObj['items'])) {
        final item = asObject(rawItem);
        final id = '${item['categoryId'] ?? ''}'.trim();
        final name = sourceText(item['categoryName']);
        if (id.isEmpty || name.isEmpty || !seen.add(id)) continue;
        items.add(
          CataloguePlaylistCategory(
            id: id,
            name: name,
            group: groupName.isEmpty ? null : groupName,
            hot: groupName == '热门' || items.length <= 12,
          ),
        );
      }
    }
    return items;
  }

  Future<SourcePage<CataloguePlaylistSummary>> playlists(
    String provider, {
    String mode = 'recommend',
    String category = '',
    int page = 1,
    int pageSize = 24,
    String? cursor,
    CancelToken? cancelToken,
  }) async {
    if (page < 1 || page > 100 || pageSize < 1 || pageSize > 50) {
      throw const SourceException('invalid-input', '歌单页码或数量无效');
    }
    return switch (provider) {
      'netease' => _neteasePlaylists(
        mode: mode,
        category: category,
        page: page,
        pageSize: pageSize,
        cursor: cursor,
        cancelToken: cancelToken,
      ),
      'qq' => _qqPlaylists(
        mode: mode,
        category: category,
        page: page,
        pageSize: pageSize,
        cancelToken: cancelToken,
      ),
      _ => throw const SourceException('unsupported', '该平台暂不支持歌单广场'),
    };
  }

  Future<SourcePage<CataloguePlaylistSummary>> _neteasePlaylists({
    required String mode,
    required String category,
    required int page,
    required int pageSize,
    String? cursor,
    CancelToken? cancelToken,
  }) async {
    final cat = category.trim().isEmpty ? '全部' : category.trim();
    if (mode == 'recommend' && cat == '全部') {
      final data = await _get(
        'https://music.163.com/api/personalized/playlist',
        params: {'limit': pageSize},
        cancelToken: cancelToken,
      );
      if (data['code'] != 200) {
        throw const SourceException('upstream', '网易云推荐歌单读取失败');
      }
      final items = asList(data['result'])
          .map((raw) => _neteasePlaylistSummary(asObject(raw)))
          .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
          .toList();
      return SourcePage(
        items,
        total: items.length,
        page: 1,
        pageSize: pageSize,
        more: false,
      );
    }

    if (mode == 'highquality') {
      final data = await _get(
        'https://music.163.com/api/playlist/highquality/list',
        params: {
          'cat': cat,
          'limit': pageSize,
          if (cursor != null && cursor.isNotEmpty) 'before': cursor,
        },
        cancelToken: cancelToken,
      );
      if (data['code'] != 200) {
        throw const SourceException('upstream', '网易云精品歌单读取失败');
      }
      final items = asList(data['playlists'])
          .map((raw) => _neteasePlaylistSummary(asObject(raw)))
          .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
          .toList();
      final lastTime = '${data['lasttime'] ?? ''}'.trim();
      return SourcePage(
        items,
        total: sourceInt(data['total']),
        page: page,
        pageSize: pageSize,
        more: data['more'] == true && lastTime.isNotEmpty && lastTime != '0',
        nextCursor: lastTime.isEmpty || lastTime == '0' ? null : lastTime,
      );
    }

    final data = await _get(
      'https://music.163.com/api/playlist/list',
      params: {
        'cat': cat,
        'order': mode == 'new' ? 'new' : 'hot',
        'limit': pageSize,
        'offset': (page - 1) * pageSize,
      },
      cancelToken: cancelToken,
    );
    if (data['code'] != 200) {
      throw const SourceException('upstream', '网易云歌单广场读取失败');
    }
    final items = asList(data['playlists'])
        .map((raw) => _neteasePlaylistSummary(asObject(raw)))
        .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
        .toList();
    final total = sourceInt(data['total']);
    return SourcePage(
      items,
      total: total,
      page: page,
      pageSize: pageSize,
      more: data['more'] == true && items.isNotEmpty,
    );
  }

  Future<SourcePage<CataloguePlaylistSummary>> _qqPlaylists({
    required String mode,
    required String category,
    required int page,
    required int pageSize,
    CancelToken? cancelToken,
  }) async {
    final cat = category.trim().isEmpty ? '10000000' : category.trim();
    if (mode == 'recommend' && cat == '10000000') {
      final payload = {
        'comm': {'ct': 24, 'cv': 0},
        'req_0': {
          'module': 'music.playlist.PlaylistSquare',
          'method': 'GetRecommendFeed',
          'param': {'From': (page - 1) * pageSize, 'Size': pageSize},
        },
      };
      final root = await _get(
        'https://u.y.qq.com/cgi-bin/musicu.fcg',
        params: {'data': jsonEncode(payload)},
        cancelToken: cancelToken,
      );
      final req = asObject(root['req_0']);
      if (req['code'] != 0) {
        throw const SourceException('upstream', 'QQ 音乐推荐歌单读取失败');
      }
      final data = asObject(req['data']);
      final items = asList(data['List'])
          .map((raw) {
            final basic = asObject(asObject(asObject(raw)['Playlist'])['basic']);
            final id = '${basic['tid'] ?? ''}'.trim();
            final cover = asObject(basic['cover']);
            final creator = asObject(basic['creator']);
            final tags = asList(basic['v_tag'])
                .map((tag) => sourceText(asObject(tag)['name']))
                .where((name) => name.isNotEmpty)
                .toList();
            return CataloguePlaylistSummary(
              id: id,
              provider: 'qq',
              title: sourceText(basic['title']),
              artwork: sourceImage(
                cover['medium_url'] ??
                    cover['default_url'] ??
                    cover['small_url'] ??
                    cover['big_url'],
              ),
              creator: sourceText(creator['nick']).isEmpty
                  ? null
                  : sourceText(creator['nick']),
              description: sourceText(basic['desc']),
              trackCount: sourceInt(basic['song_cnt']),
              playCount: sourceInt(basic['play_cnt']) > 0
                  ? sourceInt(basic['play_cnt'])
                  : null,
              tags: tags,
              sourceUrl: id.isEmpty
                  ? null
                  : 'https://y.qq.com/n/ryqq/playlist/$id',
              updatedAt: CatalogueClient._parseTimestamp(basic['modify_time']),
            );
          })
          .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
          .toList();
      return SourcePage(
        items,
        total: items.length,
        page: page,
        pageSize: pageSize,
        more: data['HasMore'] == 1 || data['HasMore'] == true,
      );
    }

    final sin = (page - 1) * pageSize;
    final ein = sin + pageSize - 1;
    final data = await _get(
      'https://c.y.qq.com/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg',
      params: {
        'picmid': 1,
        'rnd': 0.5,
        'g_tk': 5381,
        'loginUin': 0,
        'hostUin': 0,
        'format': 'json',
        'inCharset': 'utf8',
        'outCharset': 'utf-8',
        'notice': 0,
        'platform': 'yqq.json',
        'needNewCode': 0,
        'categoryId': cat,
        'sortId': mode == 'new' ? 2 : 5,
        'sin': sin,
        'ein': ein,
      },
      cancelToken: cancelToken,
    );
    if (data['code'] != 0) {
      throw const SourceException('upstream', 'QQ 音乐分类歌单读取失败');
    }
    final payload = asObject(data['data']);
    final total = sourceInt(payload['sum']);
    final items = asList(payload['list'])
        .map((raw) => _qqLegacyPlaylistSummary(asObject(raw)))
        .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
        .toList();
    return SourcePage(
      items,
      total: total,
      page: page,
      pageSize: pageSize,
      more: items.isNotEmpty && sin + items.length < total,
    );
  }

  Future<SourcePage<CataloguePlaylistSummary>> searchPlaylists(
    String provider,
    String query, {
    int page = 1,
    int pageSize = 20,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || trimmed.length > 200 || page < 1 || page > 100) {
      throw const SourceException('invalid-input', '歌单搜索词或页码无效');
    }
    if (provider == 'netease') {
      final data = await _get(
        'https://music.163.com/api/cloudsearch/pc',
        params: {
          's': trimmed,
          'type': 1000,
          'limit': pageSize,
          'offset': (page - 1) * pageSize,
        },
        cancelToken: cancelToken,
      );
      if (data['code'] != 200 || data['result'] is! Map) {
        throw const SourceException('upstream', '网易云歌单搜索失败');
      }
      final result = asObject(data['result']);
      final total = sourceInt(result['playlistCount']);
      final items = asList(result['playlists'])
          .map((raw) => _neteasePlaylistSummary(asObject(raw)))
          .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
          .toList();
      return SourcePage(
        items,
        total: total,
        page: page,
        pageSize: pageSize,
        more: items.isNotEmpty && (page - 1) * pageSize + items.length < total,
      );
    }

    if (provider == 'qq') {
      final data = await _get(
        'https://c.y.qq.com/soso/fcgi-bin/client_music_search_songlist',
        params: {
          'remoteplace': 'txt.yqq.playlist',
          'page_no': page - 1,
          'num_per_page': pageSize,
          'query': trimmed,
          'format': 'json',
          'inCharset': 'utf8',
          'outCharset': 'utf-8',
        },
        cancelToken: cancelToken,
      );
      if (data['code'] != 0) {
        throw const SourceException('upstream', 'QQ 音乐歌单搜索失败');
      }
      final payload = asObject(data['data']);
      final total = sourceInt(payload['sum']);
      final items = asList(payload['list'])
          .map((raw) => _qqLegacyPlaylistSummary(asObject(raw)))
          .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
          .toList();
      return SourcePage(
        items,
        total: total,
        page: page,
        pageSize: pageSize,
        more: items.isNotEmpty && (page - 1) * pageSize + items.length < total,
      );
    }

    throw const SourceException('unsupported', '该平台暂不支持歌单搜索');
  }

  Future<CataloguePlaylistDetail> playlistDetail(
    ExternalPlaylistRef ref, {
    int pageSize = 50,
    CancelToken? cancelToken,
  }) async {
    return switch (ref.provider) {
      'netease' => _neteasePlaylistDetail(
        ref.id,
        pageSize: pageSize,
        cancelToken: cancelToken,
      ),
      'qq' => _qqPlaylistDetail(
        ref.id,
        offset: 0,
        pageSize: pageSize,
        cancelToken: cancelToken,
      ),
      'apple' => _applePlaylistDetail(ref, cancelToken: cancelToken),
      _ => throw const SourceException('unsupported', '该平台暂不支持读取歌单详情'),
    };
  }

  Future<CataloguePlaylistDetail> playlistMoreSongs(
    CataloguePlaylistDetail detail, {
    int pageSize = 50,
    CancelToken? cancelToken,
  }) async {
    if (!detail.hasMore) return detail;
    if (detail.summary.provider == 'netease') {
      final start = detail.nextOffset;
      if (start >= detail.trackIds.length) {
        return CataloguePlaylistDetail(
          summary: detail.summary,
          songs: detail.songs,
          trackIds: detail.trackIds,
          hasMore: false,
          nextOffset: detail.trackIds.length,
        );
      }
      final end = start + pageSize > detail.trackIds.length
          ? detail.trackIds.length
          : start + pageSize;
      final slice = detail.trackIds.sublist(start, end);
      final fetched = await neteaseRecords(slice, cancelToken: cancelToken);
      final nextSongs = [...detail.songs, ...fetched];
      return CataloguePlaylistDetail(
        summary: detail.summary,
        songs: nextSongs,
        trackIds: detail.trackIds,
        hasMore: end < detail.trackIds.length,
        nextOffset: end,
      );
    }

    if (detail.summary.provider == 'qq') {
      final page = await _qqPlaylistDetail(
        detail.summary.id,
        offset: detail.nextOffset,
        pageSize: pageSize,
        cancelToken: cancelToken,
      );
      final seen = {for (final song in detail.songs) song.id};
      final merged = [
        ...detail.songs,
        for (final song in page.songs)
          if (seen.add(song.id)) song,
      ];
      final total = detail.summary.trackCount > 0
          ? detail.summary.trackCount
          : page.summary.trackCount;
      final nextOffset = page.nextOffset;
      return CataloguePlaylistDetail(
        summary: detail.summary,
        songs: merged,
        hasMore:
            page.hasMore && nextOffset > detail.nextOffset && nextOffset < total,
        nextOffset: nextOffset,
      );
    }

    return detail;
  }

  Future<List<CatalogueSong>> playlistAllSongs(
    CataloguePlaylistDetail detail, {
    int pageSize = 50,
    int maxSongs = 1000,
    void Function(int loaded, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    var current = detail;
    final total = current.trackIds.isNotEmpty
        ? current.trackIds.length
        : current.summary.trackCount > 0
        ? current.summary.trackCount
        : current.songs.length;
    final targetTotal = total > maxSongs ? maxSongs : total;
    onProgress?.call(current.songs.length, targetTotal);
    while (current.hasMore && current.songs.length < maxSongs) {
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '读取已取消');
      }
      final remaining = maxSongs - current.songs.length;
      final next = await playlistMoreSongs(
        current,
        pageSize: remaining < pageSize ? remaining : pageSize,
        cancelToken: cancelToken,
      );
      if (next.songs.length <= current.songs.length &&
          next.nextOffset <= current.nextOffset) {
        break;
      }
      current = next;
      onProgress?.call(current.songs.length, targetTotal);
    }
    return current.songs.length > maxSongs
        ? current.songs.sublist(0, maxSongs)
        : current.songs;
  }

  Future<CataloguePlaylistDetail> _neteasePlaylistDetail(
    String id, {
    required int pageSize,
    CancelToken? cancelToken,
  }) async {
    if (!CatalogueClient._isValidNeteaseId(id)) {
      throw const SourceException('invalid-input', '网易云歌单 ID 无效');
    }
    final detail = await _readNeteasePlaylist(id, cancelToken);
    final summary = _neteasePlaylistSummary(detail);
    final initialTracks = asList(detail['tracks'])
        .map(_netease)
        .where((song) => song.id.isNotEmpty && song.title.isNotEmpty)
        .toList();
    final trackIds = asList(detail['trackIds'])
        .map((raw) => '${asObject(raw)['id'] ?? ''}')
        .where(CatalogueClient._isValidNeteaseId)
        .toList();
    final orderedIds = trackIds.isNotEmpty
        ? trackIds
        : initialTracks.map((song) => song.id).toList();
    final firstEnd = orderedIds.length < pageSize ? orderedIds.length : pageSize;
    final firstIds = orderedIds.sublist(0, firstEnd);
    final byId = <String, CatalogueSong>{
      for (final song in initialTracks) song.id: song,
    };
    final missing = firstIds
        .where(
          (songId) =>
              byId[songId] == null ||
              byId[songId]!.artwork == null ||
              byId[songId]!.artwork!.isEmpty,
        )
        .toList();
    if (missing.isNotEmpty) {
      try {
        for (final detailed in await neteaseRecords(
          missing,
          cancelToken: cancelToken,
        )) {
          final existing = byId[detailed.id];
          byId[detailed.id] = existing == null
              ? detailed
              : CatalogueSong(
                  id: existing.id,
                  provider: existing.provider,
                  title: existing.title.isEmpty ? detailed.title : existing.title,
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
        if (initialTracks.isEmpty) rethrow;
      }
    }
    final firstSongs = [for (final songId in firstIds) ?byId[songId]];
    final effectiveSummary = CataloguePlaylistSummary(
      id: summary.id.isEmpty ? id : summary.id,
      provider: 'netease',
      title: summary.title.isEmpty ? '网易云歌单 $id' : summary.title,
      artwork:
          summary.artwork ??
          firstSongs
              .map((song) => song.artwork)
              .whereType<String>()
              .firstOrNull,
      creator: summary.creator,
      description: summary.description,
      trackCount: orderedIds.isNotEmpty ? orderedIds.length : summary.trackCount,
      playCount: summary.playCount,
      tags: summary.tags,
      sourceUrl: 'https://music.163.com/#/playlist?id=$id',
      updatedAt: summary.updatedAt,
    );
    return CataloguePlaylistDetail(
      summary: effectiveSummary,
      songs: firstSongs,
      trackIds: orderedIds,
      hasMore: firstEnd < orderedIds.length,
      nextOffset: firstEnd,
    );
  }

  Future<CataloguePlaylistDetail> _qqPlaylistDetail(
    String id, {
    required int offset,
    required int pageSize,
    CancelToken? cancelToken,
  }) async {
    final numericId = int.tryParse(id);
    if (!_validQqPlaylistId.hasMatch(id) || numericId == null) {
      throw const SourceException('invalid-input', 'QQ 音乐歌单 ID 无效');
    }
    try {
      final payload = {
        'comm': {'ct': 24, 'cv': 0},
        'req_0': {
          'module': 'music.srfDissInfo.aiDissInfo',
          'method': 'uniform_get_Dissinfo',
          'param': {
            'disstid': numericId,
            'userinfo': 1,
            'tag': 1,
            'song_begin': offset,
            'song_num': pageSize,
          },
        },
      };
      final root = await _get(
        'https://u.y.qq.com/cgi-bin/musicu.fcg',
        params: {'data': jsonEncode(payload)},
        cancelToken: cancelToken,
      );
      final req = asObject(root['req_0']);
      if (req['code'] == 0) {
        final data = asObject(req['data']);
        final info = asObject(data['dirinfo']);
        final total = sourceInt(data['total_song_num']) > 0
            ? sourceInt(data['total_song_num'])
            : sourceInt(info['songnum']);
        final rawSongs = asList(data['songlist']);
        final songs = rawSongs
            .map((raw) => _qqPlaylistSong(asObject(raw)))
            .where((song) => song.id.isNotEmpty && song.title.isNotEmpty)
            .toList();
        final tags = asList(info['tag'])
            .map((raw) => sourceText(asObject(raw)['name']))
            .where((name) => name.isNotEmpty)
            .toList();
        final summary = CataloguePlaylistSummary(
          id: id,
          provider: 'qq',
          title: sourceText(info['title']).isEmpty
              ? 'QQ 音乐歌单 $id'
              : sourceText(info['title']),
          artwork:
              sourceImage(info['picurl']) ??
              songs.map((song) => song.artwork).whereType<String>().firstOrNull,
          creator: sourceText(info['host_nick']).isEmpty
              ? null
              : sourceText(info['host_nick']),
          description: sourceText(info['desc']),
          trackCount: total > 0 ? total : songs.length,
          playCount: sourceInt(info['listennum']) > 0
              ? sourceInt(info['listennum'])
              : null,
          tags: tags,
          sourceUrl: 'https://y.qq.com/n/ryqq/playlist/$id',
          updatedAt: CatalogueClient._parseTimestamp(
            info['mtime'] ?? info['ctime'],
          ),
        );
        final nextOffset = offset + rawSongs.length;
        return CataloguePlaylistDetail(
          summary: summary,
          songs: songs,
          hasMore: rawSongs.isNotEmpty && nextOffset < summary.trackCount,
          nextOffset: nextOffset,
        );
      }
    } on SourceException catch (failure) {
      if (cancelToken?.isCancelled == true ||
          failure.kind == 'cancelled' ||
          failure.kind == 'rate-limited') {
        rethrow;
      }
    }

    // Legacy fallback returns the full playlist at once.
    final fallback = await _get(
      'https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg',
      params: {
        'type': 1,
        'json': 1,
        'utf8': 1,
        'onlysong': 0,
        'disstid': id,
        'format': 'json',
      },
      cancelToken: cancelToken,
    );
    final cd = asObject(asList(fallback['cdlist']).firstOrNull);
    if (fallback['code'] != 0 || cd.isEmpty) {
      throw const SourceException('upstream', 'QQ 音乐歌单详情读取失败');
    }
    final allSongs = asList(cd['songlist'])
        .map((raw) => _qqPlaylistSong(asObject(raw)))
        .where((song) => song.id.isNotEmpty && song.title.isNotEmpty)
        .toList();
    final slice = offset < allSongs.length
        ? allSongs.sublist(offset)
        : const <CatalogueSong>[];
    final summary = CataloguePlaylistSummary(
      id: id,
      provider: 'qq',
      title: sourceText(cd['dissname']).isEmpty
          ? 'QQ 音乐歌单 $id'
          : sourceText(cd['dissname']),
      artwork: sourceImage(cd['logo']),
      creator: sourceText(cd['nickname']).isEmpty
          ? null
          : sourceText(cd['nickname']),
      description: sourceText(cd['desc']),
      trackCount: allSongs.length,
      playCount: sourceInt(cd['visitnum']) > 0
          ? sourceInt(cd['visitnum'])
          : null,
      tags: asList(cd['tags'])
          .map((raw) => sourceText(asObject(raw)['name']))
          .where((name) => name.isNotEmpty)
          .toList(),
      sourceUrl: 'https://y.qq.com/n/ryqq/playlist/$id',
    );
    return CataloguePlaylistDetail(
      summary: summary,
      songs: slice,
      hasMore: false,
      nextOffset: allSongs.length,
    );
  }

  Future<CataloguePlaylistDetail> _applePlaylistDetail(
    ExternalPlaylistRef ref, {
    CancelToken? cancelToken,
  }) async {
    if (!_validApplePlaylistId.hasMatch(ref.id)) {
      throw const SourceException('invalid-input', 'Apple Music 歌单 ID 无效');
    }
    final url = ref.sourceUrl ?? _applePlaylistUrl(ref.id);
    final root = await _get(
      url,
      scriptId: 'serialized-server-data',
      cancelToken: cancelToken,
    );
    final document = asObject(asList(root['data']).firstOrNull);
    final sections = asList(
      asObject(document['data'])['sections'],
    ).map(asObject);
    final header = sections
        .where(
          (item) =>
              item['id'] == 'playlist-detail-header-section - ${ref.id}' ||
              '${item['id']}'.startsWith('playlist-detail-header-section'),
        )
        .firstOrNull;
    final metadata = asObject(asList(header?['items']).firstOrNull);
    final list = sections
        .where(
          (item) =>
              item['id'] == 'track-list - ${ref.id}' ||
              '${item['id']}'.startsWith('track-list'),
        )
        .firstOrNull;
    final rows = asList(list?['items']);
    if (rows.isEmpty) {
      throw const SourceException('upstream', 'Apple Music 歌单未返回歌曲列表');
    }
    final songs = <CatalogueSong>[];
    for (final raw in rows) {
      final row = asObject(raw);
      final reference = asObject(row['contentDescriptor']);
      final id = sourceText(asObject(reference['identifiers'])['storeAdamID']);
      final title = sourceText(row['title']);
      if (id.isEmpty || title.isEmpty) continue;
      songs.add(_applePlaylistSong(row, 'apple'));
    }
    if (songs.isEmpty) {
      throw const SourceException('upstream', 'Apple Music 歌单未返回有效歌曲');
    }
    final title = sourceText(metadata['title']);
    final creator = sourceText(
      metadata['subtitle'] ??
          asObject(asList(metadata['subtitleLinks']).firstOrNull)['title'],
    );
    final description = sourceText(
      asObject(metadata['description'])['standard'] ??
          asObject(metadata['description'])['short'] ??
          metadata['description'],
    );
    final summary = CataloguePlaylistSummary(
      id: ref.id,
      provider: 'apple',
      title: title.isEmpty ? 'Apple Music 歌单' : title,
      artwork: _appleArtwork(metadata['artwork']) ?? songs.first.artwork,
      creator: creator.isEmpty ? null : creator,
      description: description,
      trackCount: songs.length,
      sourceUrl: url,
    );
    return CataloguePlaylistDetail(
      summary: summary,
      songs: songs,
      hasMore: false,
      nextOffset: songs.length,
    );
  }

  CataloguePlaylistSummary _neteasePlaylistSummary(Map<String, dynamic> raw) {
    final id = '${raw['id'] ?? ''}'.trim();
    final creator = asObject(raw['creator']);
    final playCount = sourceInt(raw['playCount']);
    final tags = asList(raw['tags'])
        .map(sourceText)
        .where((tag) => tag.isNotEmpty)
        .toList();
    return CataloguePlaylistSummary(
      id: id,
      provider: 'netease',
      title: sourceText(raw['name']),
      artwork: sourceImage(raw['coverImgUrl'] ?? raw['picUrl']),
      creator: sourceText(creator['nickname']).isEmpty
          ? null
          : sourceText(creator['nickname']),
      description: sourceText(raw['description'] ?? raw['copywriter']),
      trackCount: sourceInt(raw['trackCount']),
      playCount: playCount > 0 ? playCount : null,
      tags: tags,
      sourceUrl: id.isEmpty ? null : 'https://music.163.com/#/playlist?id=$id',
      updatedAt: CatalogueClient._parseTimestamp(
        raw['updateTime'] ?? raw['trackNumberUpdateTime'],
      ),
    );
  }

  CataloguePlaylistSummary _qqLegacyPlaylistSummary(Map<String, dynamic> raw) {
    final id = '${raw['dissid'] ?? ''}'.trim();
    final creator = asObject(raw['creator']);
    final playCount = sourceInt(raw['listennum']);
    return CataloguePlaylistSummary(
      id: id,
      provider: 'qq',
      title: sourceText(raw['dissname']),
      artwork: sourceImage(raw['imgurl']),
      creator: sourceText(creator['name']).isEmpty
          ? null
          : sourceText(creator['name']),
      description: sourceText(raw['introduction']),
      trackCount: sourceInt(raw['song_count']),
      playCount: playCount > 0 ? playCount : null,
      sourceUrl: id.isEmpty ? null : 'https://y.qq.com/n/ryqq/playlist/$id',
      updatedAt: CatalogueClient._parseTimestamp(
        raw['commit_time'] ?? raw['createtime'],
      ),
    );
  }

  CatalogueSong _qqPlaylistSong(Map<String, dynamic> value) {
    final album = asObject(value['album']);
    final albumMid = sourceText(album['mid'] ?? value['albummid']);
    final songMid = sourceText(value['mid'] ?? value['songmid']);
    final id = songMid.isNotEmpty
        ? songMid
        : sourceText(value['id'] ?? value['songid']);
    final durationSec = sourceInt(value['interval']);
    final albumName = sourceText(album['name'] ?? value['albumname']);
    return CatalogueSong(
      id: id,
      provider: 'qq',
      title: sourceText(value['title'] ?? value['name'] ?? value['songname']),
      artists: asList(value['singer'])
          .map((singer) => sourceText(asObject(singer)['name']))
          .where((name) => name.isNotEmpty)
          .toList(),
      artwork: albumMid.isEmpty
          ? null
          : 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$albumMid.jpg',
      duration: durationSec > 0 ? Duration(seconds: durationSec) : null,
      album: albumName.isEmpty ? null : albumName,
      sourceUrl: songMid.isEmpty
          ? null
          : 'https://y.qq.com/n/ryqq/songDetail/$songMid',
    );
  }
}
