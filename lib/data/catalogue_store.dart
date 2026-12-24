part of 'library_store.dart';

extension LibraryCatalogue on LibraryStore {
  String catalogueFingerprint(String songId) => jsonEncode([
    song(songId)?.data,
    versions(songId).map((v) => v.data).toList(),
  ]);

  LibrarySong? nextCatalogueCandidate() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = db.select(
      '''
      SELECT s.data FROM songs s
      WHERE (EXISTS(SELECT 1 FROM favorites f WHERE f.song_id=s.id)
        OR EXISTS(SELECT 1 FROM playlist_members m WHERE m.song_id=s.id))
      AND (json_extract(s.data, '\$.desktopCatalog.state') IS NULL
        OR (json_extract(s.data, '\$.desktopCatalog.state')='error'
          AND coalesce(json_extract(s.data, '\$.desktopCatalog.checkedAt'),0) <= ?)
        OR (json_extract(s.data, '\$.desktopCatalog.state')='not-found'
          AND coalesce(json_extract(s.data, '\$.desktopCatalog.checkedAt'),0) <= ?))
      ORDER BY s.rowid LIMIT 1
    ''',
      [now - 3600000, now - 7 * 86400000],
    );
    return rows.isEmpty ? null : LibrarySong(_decodeRow(rows.single));
  }

  void setCatalogueSelection(
    String songId,
    CatalogueSong? record, {
    required int expectedRevision,
    bool automatic = false,
    String? state,
    String? issue,
  }) => _transaction(() {
    if (revision != expectedRevision) {
      throw const LibraryException('资料已变化，请重新核对目录；草稿仍保留');
    }
    final saved = song(songId);
    if (saved == null) throw const LibraryException('歌曲已不存在');
    if (record != null &&
        (record.provider != 'netease' ||
            !RegExp(r'^[1-9]\d{0,15}$').hasMatch(record.id) ||
            record.title.trim().isEmpty)) {
      throw const LibraryException('目录资料身份或歌名无效');
    }
    final selection = <String, dynamic>{
      'state': record != null ? 'matched' : state ?? 'disabled',
      'checkedAt': DateTime.now().millisecondsSinceEpoch,
      if (record != null) ...{
        'selection': automatic ? 'automatic' : 'manual',
        'record': {
          'provider': 'netease',
          'id': record.id,
          'title': record.title,
          'artists': record.artists,
          if (record.album != null) 'album': record.album,
          if (record.artwork != null) 'artwork': record.artwork,
          if (record.duration != null)
            'durationSeconds': record.duration!.inMilliseconds / 1000,
          'url':
              record.sourceUrl ??
              'https://music.163.com/#/song?id=${record.id}',
        },
      },
      'issue': ?issue,
    };
    if (![
      'matched',
      'disabled',
      'review',
      'not-found',
      'error',
    ].contains(selection['state'])) {
      throw const LibraryException('目录状态无效');
    }
    _putSong(
      saved.data
        ..['desktopCatalog'] = selection
        ..['updatedAt'] = DateTime.now().millisecondsSinceEpoch,
    );
  });

  OrganizationPreview previewOrganization(String songId) {
    final saved = song(songId);
    if (saved == null) throw const LibraryException('歌曲已不存在');
    return organizationPreview(saved, versions(songId), revision);
  }

  void adoptOrganization(
    OrganizationPreview preview,
    String candidateId,
    Set<String> selected,
  ) => _transaction(() {
    requireCurrentPreview(revision, preview.revision, preview.expiresAt);
    final saved = song(preview.songId);
    final candidate = preview.candidates
        .where((c) => c.id == candidateId)
        .firstOrNull;
    if (saved == null ||
        candidate == null ||
        selected.isEmpty ||
        selected.any(
          (field) =>
              !candidate.patch.containsKey(field) ||
              saved.fieldProtected(field),
        )) {
      throw const LibraryException('建议或选择已变化，请重新生成');
    }
    final data = saved.data;
    final fields = Map<String, dynamic>.from(data['fields'] as Map? ?? {});
    for (final field in selected) {
      data[field] = candidate.patch[field];
      fields[field] = {'source': 'manual', 'protected': true};
    }
    _putSong(
      data
        ..['fields'] = fields
        ..['organization'] = 'organized'
        ..['updatedAt'] = DateTime.now().millisecondsSinceEpoch,
    );
  });
}
