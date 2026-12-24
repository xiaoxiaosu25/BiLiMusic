part of 'library_store.dart';

extension LibraryExternalPlaylists on LibraryStore {
  int externalPlaylistCount({String? provider, List<String>? providers}) {
    if (provider != null && provider.isNotEmpty && provider != 'all') {
      final rows = db.select(
        'SELECT COUNT(*) AS c FROM external_playlists WHERE provider = ?',
        [provider],
      );
      return rows.first['c'] as int? ?? 0;
    }
    if (providers != null) {
      if (providers.isEmpty) return 0;
      final placeholders = List.filled(providers.length, '?').join(', ');
      final rows = db.select(
        'SELECT COUNT(*) AS c FROM external_playlists WHERE provider IN ($placeholders)',
        providers,
      );
      return rows.first['c'] as int? ?? 0;
    }
    final rows = db.select('SELECT COUNT(*) AS c FROM external_playlists');
    return rows.first['c'] as int? ?? 0;
  }

  CachedExternalPlaylist? externalPlaylist(String key) {
    final rows = db.select(
      'SELECT * FROM external_playlists WHERE key = ? LIMIT 1',
      [key],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return CachedExternalPlaylist.fromRow(row, _decodeRow(row));
  }

  static String _escapeLike(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  void upsertExternalPlaylists(
    List<CachedExternalPlaylist> items, {
    int maxUnbookmarked = 4000,
  }) {
    if (items.isEmpty) return;
    db.execute('BEGIN IMMEDIATE');
    try {
      for (final item in items) {
        final existing = db.select(
          'SELECT origin, quality, bookmarked, last_opened_at, tags, creator, play_count, track_count, data '
          'FROM external_playlists WHERE key = ? LIMIT 1',
          [item.key],
        );
        final prev = existing.isEmpty ? null : existing.single;
        final prevData = prev == null
            ? const <String, dynamic>{}
            : _decodeRow(prev);
        final prevQuality = prev?['quality'] as int? ?? -1;
        final useNewOrigin = prev == null || item.quality >= prevQuality;
        final origin = useNewOrigin ? item.origin : prev['origin'] as String;
        final quality = max(prevQuality, item.quality);
        final bookmarked =
            (prev?['bookmarked'] as int? ?? 0) != 0 || item.bookmarked;
        final lastOpened = max(
          prev?['last_opened_at'] as int? ?? 0,
          item.lastOpenedAt?.millisecondsSinceEpoch ?? 0,
        );
        final mergedTags = <String>{
          ...((prev?['tags'] as String? ?? '')
              .split(',')
              .map((tag) => tag.trim())
              .where((tag) => tag.isNotEmpty)),
          ...((prevData['tags'] as List? ?? const [])
              .whereType<String>()
              .map((tag) => tag.trim())
              .where((tag) => tag.isNotEmpty)),
          ...item.summary.tags
              .map((tag) => tag.trim())
              .where((t) => t.isNotEmpty),
        }.toList();
        final prevArtwork = prevData['artwork'] as String?;
        final artwork =
            (item.summary.artwork != null && item.summary.artwork!.isNotEmpty)
            ? item.summary.artwork
            : (prevArtwork != null && prevArtwork.isNotEmpty
                  ? prevArtwork
                  : null);
        final prevCreatorCol = prev?['creator'] as String? ?? '';
        final prevCreatorData = prevData['creator'] as String? ?? '';
        final creator =
            (item.summary.creator != null && item.summary.creator!.isNotEmpty)
            ? item.summary.creator
            : (prevCreatorCol.isNotEmpty
                  ? prevCreatorCol
                  : (prevCreatorData.isNotEmpty ? prevCreatorData : null));
        final prevDescription = prevData['description'] as String? ?? '';
        final description = item.summary.description.isNotEmpty
            ? item.summary.description
            : prevDescription;
        final prevTrackCount = prev?['track_count'] as int? ?? 0;
        final trackCount = item.summary.trackCount > 0
            ? item.summary.trackCount
            : prevTrackCount;
        final maxPlayCount = max(
          prev?['play_count'] as int? ?? 0,
          item.summary.playCount ?? 0,
        );
        final prevSourceUrl = prevData['sourceUrl'] as String?;
        final sourceUrl =
            (item.summary.sourceUrl != null &&
                item.summary.sourceUrl!.isNotEmpty)
            ? item.summary.sourceUrl
            : (prevSourceUrl != null && prevSourceUrl.isNotEmpty
                  ? prevSourceUrl
                  : null);
        final prevUpdatedAt = prevData['updatedAt'] is int
            ? DateTime.fromMillisecondsSinceEpoch(prevData['updatedAt'] as int)
            : null;
        final mergedSummary = CataloguePlaylistSummary(
          id: item.summary.id,
          provider: item.summary.provider,
          title: item.summary.title,
          artwork: artwork,
          creator: creator,
          description: description,
          trackCount: trackCount,
          playCount: maxPlayCount > 0 ? maxPlayCount : null,
          tags: mergedTags,
          sourceUrl: sourceUrl,
          updatedAt: item.summary.updatedAt ?? prevUpdatedAt,
        );
        final next = item.copyWith(
          summary: mergedSummary,
          origin: origin,
          quality: quality,
          bookmarked: bookmarked,
          lastOpenedAt: lastOpened > 0
              ? DateTime.fromMillisecondsSinceEpoch(lastOpened)
              : null,
        );
        db.execute(
          '''
          INSERT INTO external_playlists (
            key, provider, playlist_id, title, creator, tags, origin,
            quality, play_count, track_count, bookmarked, fetched_at, last_opened_at, data
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(key) DO UPDATE SET
            title = excluded.title,
            creator = CASE WHEN excluded.creator != '' THEN excluded.creator ELSE external_playlists.creator END,
            tags = excluded.tags,
            origin = excluded.origin,
            quality = excluded.quality,
            play_count = MAX(external_playlists.play_count, excluded.play_count),
            track_count = CASE WHEN excluded.track_count > 0 THEN excluded.track_count ELSE external_playlists.track_count END,
            bookmarked = excluded.bookmarked,
            fetched_at = excluded.fetched_at,
            last_opened_at = MAX(external_playlists.last_opened_at, excluded.last_opened_at),
            data = excluded.data
          ''',
          [
            next.key,
            next.provider,
            next.id,
            next.summary.title,
            next.summary.creator ?? '',
            mergedTags.join(','),
            next.origin,
            next.quality,
            next.summary.playCount ?? 0,
            next.summary.trackCount,
            next.bookmarked ? 1 : 0,
            next.fetchedAt.millisecondsSinceEpoch,
            lastOpened,
            jsonEncode(next.toDataJson()),
          ],
        );
      }
      // Keep local cache bounded without touching bookmarked playlists.
      final count =
          db
                  .select(
                    'SELECT COUNT(*) AS c FROM external_playlists WHERE bookmarked = 0',
                  )
                  .first['c']
              as int? ??
          0;
      if (count > maxUnbookmarked) {
        final overflow = count - maxUnbookmarked;
        db.execute(
          '''
          DELETE FROM external_playlists WHERE key IN (
            SELECT key FROM external_playlists
            WHERE bookmarked = 0
            ORDER BY last_opened_at ASC, quality ASC, fetched_at ASC, play_count ASC
            LIMIT ?
          )
          ''',
          [overflow],
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  List<CachedExternalPlaylist> queryExternalPlaylists({
    String? provider,
    List<String>? providers,
    String? query,
    String? tag,
    bool onlyBookmarked = false,
    bool onlyHighQuality = false,
    int limit = 200,
    int offset = 0,
  }) {
    final where = <String>[];
    final args = <Object?>[];
    if (provider != null && provider.isNotEmpty && provider != 'all') {
      where.add('provider = ?');
      args.add(provider);
    } else if (providers != null) {
      if (providers.isEmpty) return const [];
      final placeholders = List.filled(providers.length, '?').join(', ');
      where.add('provider IN ($placeholders)');
      args.addAll(providers);
    }
    if (onlyBookmarked) {
      where.add('bookmarked = 1');
    }
    if (onlyHighQuality) {
      where.add('quality >= 3');
    }
    final trimmedTag = tag?.trim() ?? '';
    if (trimmedTag.isNotEmpty && trimmedTag != '全部' && trimmedTag != '10000000') {
      where.add(
        "(tags LIKE ? ESCAPE '\\' OR origin LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\')",
      );
      final pattern = '%${_escapeLike(trimmedTag)}%';
      args
        ..add(pattern)
        ..add(pattern)
        ..add(pattern);
    }
    final tokens = (query ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .take(5)
        .toList();
    for (final token in tokens) {
      final pattern = '%${_escapeLike(token)}%';
      where.add(
        "(title LIKE ? ESCAPE '\\' OR creator LIKE ? ESCAPE '\\' OR tags LIKE ? ESCAPE '\\' "
        "OR origin LIKE ? ESCAPE '\\' OR COALESCE(json_extract(data, '\$.description'), '') LIKE ? ESCAPE '\\')",
      );
      args
        ..add(pattern)
        ..add(pattern)
        ..add(pattern)
        ..add(pattern)
        ..add(pattern);
    }
    final sql = StringBuffer('SELECT * FROM external_playlists');
    if (where.isNotEmpty) {
      sql.write(' WHERE ${where.join(' AND ')}');
    }
    sql.write(
      onlyBookmarked
          ? ' ORDER BY last_opened_at DESC, fetched_at DESC LIMIT ? OFFSET ?'
          : ' ORDER BY quality DESC, play_count DESC, fetched_at DESC LIMIT ? OFFSET ?',
    );
    args
      ..add(limit)
      ..add(offset);
    return [
      for (final row in db.select(sql.toString(), args))
        CachedExternalPlaylist.fromRow(row, _decodeRow(row)),
    ];
  }

  void setExternalPlaylistBookmarked(String key, bool bookmarked) {
    db.execute(
      'UPDATE external_playlists SET bookmarked = ? WHERE key = ?',
      [bookmarked ? 1 : 0, key],
    );
  }

  void markExternalPlaylistOpened(String key, DateTime now) {
    db.execute(
      'UPDATE external_playlists SET last_opened_at = ? WHERE key = ?',
      [now.millisecondsSinceEpoch, key],
    );
  }

  Map<String, DiscoveryDrawHistory> playlistDrawHistory() =>
      _discoveryDrawHistory('playlist_draw_history');

  void recordPlaylistDraw(List<CachedExternalPlaylist> picks, DateTime now) {
    if (picks.isEmpty) return;
    db.execute('SAVEPOINT playlist_draw');
    try {
      for (final item in picks) {
        db.execute(
          'INSERT INTO playlist_draw_history VALUES (?, 1, ?) '
          'ON CONFLICT(key) DO UPDATE SET draws = draws + 1, last_drawn = excluded.last_drawn',
          [item.key, now.millisecondsSinceEpoch],
        );
      }
      db.execute('RELEASE playlist_draw');
    } catch (_) {
      db.execute('ROLLBACK TO playlist_draw');
      db.execute('RELEASE playlist_draw');
      rethrow;
    }
  }

  Map<String, dynamic> harvestState(String key) {
    final rows = db.select(
      'SELECT data FROM playlist_harvest_state WHERE key = ? LIMIT 1',
      [key],
    );
    if (rows.isEmpty) return {};
    try {
      return Map<String, dynamic>.from(
        jsonDecode(rows.single['data'] as String) as Map,
      );
    } catch (_) {
      return {};
    }
  }

  void saveHarvestState(String key, Map<String, dynamic> state) {
    db.execute(
      'INSERT INTO playlist_harvest_state VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET data = excluded.data',
      [key, jsonEncode(state)],
    );
  }
}
