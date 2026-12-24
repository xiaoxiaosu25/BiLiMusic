part of 'catalogues.dart';

const _appleWeeklyGlobal = 'pl.921750b485a6496ea58b16d46c097557';
const _shazamGlobal = 'pl.92d704ba99a3411289a34fab82866a62';

String _applePlaylistUrl(String id) =>
    'https://music.apple.com/cn/playlist/$id';

String? _appleArtwork(Object? raw) {
  final url = asObject(asObject(raw)['dictionary'])['url'];
  return url is String
      ? sourceImage(
          url
              .replaceAll('{w}', '400')
              .replaceAll('{h}', '400')
              .replaceAll('{f}', 'jpg'),
        )
      : null;
}

String? _sodaArtwork(Object? raw) {
  final cover = asObject(raw);
  final base = asList(cover['urls']).firstOrNull;
  final uri = cover['uri'];
  final template = cover['template_prefix'];
  return base is String && uri is String && template is String
      ? sourceImage('$base$uri~$template-resize:400:400.jpg')
      : null;
}

DateTime? _uniChartTime(Object? raw) {
  if (raw is! String ||
      !RegExp(r'^\d{4}\.\d{2}\.\d{2} \d{2}:\d{2}$').hasMatch(raw)) {
    return null;
  }
  final stamp = raw.replaceAll('.', '-').replaceFirst(' ', 'T');
  return DateTime.tryParse('$stamp:00+08:00');
}

extension _ExternalCharts on CatalogueClient {
  Future<_ChartContents> _readApplePlaylist(
    String playlistId,
    String provider,
    CancelToken? token,
  ) async {
    final root = await _get(
      _applePlaylistUrl(playlistId),
      scriptId: 'serialized-server-data',
      cancelToken: token,
    );
    final document = asObject(asList(root['data']).firstOrNull);
    final sections = asList(
      asObject(document['data'])['sections'],
    ).map(asObject);
    final header = sections
        .where(
          (item) =>
              item['id'] == 'playlist-detail-header-section - $playlistId',
        )
        .firstOrNull;
    final metadata = asObject(asList(header?['items']).firstOrNull);
    final list = sections
        .where((item) => item['id'] == 'track-list - $playlistId')
        .firstOrNull;
    final rows = asList(list?['items']);
    if (rows.isEmpty || rows.length != sourceInt(metadata['trackCount'])) {
      throw const SourceException('upstream', 'Apple Music 网页未返回完整榜单');
    }
    final songs = [
      for (final raw in rows) _applePlaylistSong(asObject(raw), provider),
    ];
    return _ChartContents(
      songs,
      artwork: _appleArtwork(metadata['artwork']),
      updateFrequency: provider == 'apple' ? 'weekly' : 'daily',
    );
  }

  CatalogueSong _applePlaylistSong(Map<String, dynamic> raw, String provider) {
    final reference = asObject(raw['contentDescriptor']);
    final id = sourceText(asObject(reference['identifiers'])['storeAdamID']);
    final title = sourceText(raw['title']);
    if (id.isEmpty || title.isEmpty) {
      throw const SourceException('upstream', 'Apple Music 网页榜单歌曲资料不完整');
    }
    final artists = asList(raw['subtitleLinks'])
        .map((link) => sourceText(asObject(link)['title']))
        .where((name) => name.isNotEmpty)
        .toList();
    final artist = sourceText(raw['artistName']);
    final duration = sourceInt(raw['duration']);
    final rank = sourceInt(raw['rankingText']);
    return CatalogueSong(
      id: id,
      provider: provider,
      title: title,
      artists: artists.isNotEmpty ? artists : [if (artist.isNotEmpty) artist],
      duration: duration > 0 ? Duration(milliseconds: duration) : null,
      artwork: _appleArtwork(raw['artwork']),
      sourceUrl: reference['url'] as String?,
      rank: rank > 0 ? rank : null,
    );
  }

  Future<_ChartContents> _readSodaChart(String kind, CancelToken? token) async {
    final chartId = kind == 'new'
        ? '7060812597884869927'
        : '7036274230471712007';
    final root = await _get(
      'https://api.qishui.com/luna/pc/charts/$chartId',
      cancelToken: token,
    );
    final chart = asObject(root['chart']);
    final rows = asList(chart['track_ranks']);
    if (chart['id'] != chartId ||
        rows.isEmpty ||
        rows.length != sourceInt(chart['count_tracks'])) {
      throw const SourceException('upstream', '汽水音乐未返回完整榜单');
    }
    final songs = rows.map((value) {
      final row = asObject(asObject(value)['track']);
      final id = sourceText(row['id']);
      final title = sourceText(row['name']);
      if (id.isEmpty || title.isEmpty) {
        throw const SourceException('upstream', '汽水音乐榜单歌曲资料不完整');
      }
      final album = asObject(row['album']);
      final duration = sourceInt(row['duration']);
      return CatalogueSong(
        id: id,
        provider: 'soda',
        title: title,
        artists: asList(row['artists'])
            .map((artist) => sourceText(asObject(artist)['name']))
            .where((artist) => artist.isNotEmpty)
            .toList(),
        album: sourceText(album['name']),
        artwork: _sodaArtwork(album['url_cover']),
        duration: duration > 0 ? Duration(milliseconds: duration) : null,
        sourceUrl: 'https://music.douyin.com/qishui/share/track?track_id=$id',
      );
    }).toList();
    return _ChartContents(
      songs,
      artwork: songs.first.artwork,
      updatedAt: CatalogueClient._parseTimestamp(chart['release_time']),
      updateFrequency: chart['period'] == 'weekly' ? 'weekly' : 'daily',
    );
  }

  Future<_ChartContents> _readUniChart(CancelToken? token) async {
    final root = await _get(
      'https://yobang.tencentmusic.com/unichartsapi/v1/songs/charts/dynamic',
      params: const {'offset': 0, 'limit': 200, 'platform': 'website'},
      cancelToken: token,
    );
    final data = asObject(root['data']);
    final rows = asList(data['chartsList']);
    if (root['code'].toString() != '0' || rows.length != 200) {
      throw const SourceException('upstream', '腾讯音乐由你榜未返回完整榜单');
    }
    final songs = [
      for (final (index, value) in rows.indexed)
        _uniChartSong(asObject(value), index + 1),
    ];
    final refreshedAt = _uniChartTime(data['nextUpdateTime']);
    final current = now();
    return _ChartContents(
      songs,
      artwork: songs.first.artwork,
      updatedAt: _uniChartTime(data['updateTime']),
      refreshAfter: refreshedAt != null && refreshedAt.isAfter(current)
          ? refreshedAt
          : current.add(const Duration(hours: 1)),
    );
  }

  CatalogueSong _uniChartSong(Map<String, dynamic> raw, int expectedRank) {
    final id = sourceText(raw['uniTrackId']?.toString());
    final title = sourceText(raw['songName'] ?? raw['trackNameShow']);
    final mid = sourceText(raw['qyTrackMid']);
    final rank = sourceInt(raw['rank']);
    if (id.isEmpty || title.isEmpty || rank != expectedRank) {
      throw const SourceException('upstream', '腾讯音乐由你榜歌曲资料不完整');
    }
    final artists = sourceText(
      raw['singerName'],
    ).split(RegExp(r'\s*[/、]\s*')).where((name) => name.isNotEmpty).toList();
    return CatalogueSong(
      id: id,
      provider: 'tme',
      title: title,
      artists: artists,
      artwork: sourceImage(raw['hdCoverImages'] ?? raw['coverImages']),
      sourceUrl: mid.isEmpty ? null : 'https://y.qq.com/n/ryqq/songDetail/$mid',
      rank: rank,
    );
  }
}
