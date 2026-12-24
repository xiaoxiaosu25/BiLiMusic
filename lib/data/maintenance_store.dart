part of 'library_store.dart';

extension LibraryMaintenance on LibraryStore {
  List<({LibrarySong song, LibraryVersion version})> maintenanceRows() => db
      .select('''
    SELECT s.data AS song_data, v.data FROM versions v JOIN songs s ON s.id = v.song_id
    WHERE EXISTS(SELECT 1 FROM favorites f WHERE f.song_id=s.id) OR EXISTS(SELECT 1 FROM playlist_members m WHERE m.song_id=s.id)
    ORDER BY s.title, v.rowid''')
      .map(
        (row) => (
          song: LibrarySong(
            Map<String, dynamic>.from(
              jsonDecode(row['song_data'] as String) as Map,
            ),
          ),
          version: LibraryVersion(_decodeRow(row)),
        ),
      )
      .toList();
  MaintenancePreview previewMaintenance(MaintenanceAction action) {
    final base = revision;
    final before = snapshot();
    final linksBefore = syncLinks();
    final oldSongs = (before['songs'] as List).cast<Map>();
    final oldVersions = (before['versions'] as List).cast<Map>();
    final affectedVersions =
        action.type == 'merge-songs' || action.type == 'delete-song'
        ? oldVersions
              .where((v) => v['songId'] == action.songId)
              .map((v) => v['id'] as String)
              .toList()
        : action.versionId != null
        ? [action.versionId!]
        : [...action.versionIds];
    final affectedSongs = {
      if (action.songId != null) action.songId!,
      if (action.targetId != null) action.targetId!,
      ...oldVersions
          .where((v) => affectedVersions.contains(v['id']))
          .map((v) => v['songId'] as String),
    }.toList();
    if (_transactionDepth != 0) throw const LibraryException('资料操作正在提交');
    Map<String, dynamic> after;
    List<Map<String, dynamic>> linksAfter;
    db.execute('SAVEPOINT maintenance_preview');
    _transactionDepth++;
    try {
      _applyMaintenance(action);
      after = snapshot();
      linksAfter = syncLinks();
      validateBackupSyncLinks(portableSyncLinks(linksAfter), after);
    } finally {
      db.execute('ROLLBACK TO maintenance_preview');
      db.execute('RELEASE maintenance_preview');
      _transactionDepth--;
      _preferences.clear();
    }
    final newSongs = (after['songs'] as List).cast<Map>();
    final newVersions = (after['versions'] as List).cast<Map>();
    final newVersionMap = {for (final v in newVersions) v['id']: v};
    final newSongMap = {for (final s in newSongs) s['id']: s};
    final affectedVersionSet = affectedVersions.toSet();
    final oldMembers = (before['playlists'] as List)
        .cast<Map>()
        .expand((p) => (p['entries'] as List).cast<Map>())
        .toList();
    final newMembers = (after['playlists'] as List)
        .cast<Map>()
        .expand((p) => (p['entries'] as List).cast<Map>())
        .toList();
    final newMemberMap = {for (final m in newMembers) m['entryId']: m};
    int mappings(List<Map<String, dynamic>> links) => links.fold(
      0,
      (n, link) => n + (link['mappings'] as List? ?? []).length,
    );
    final remoteRemovals = linksAfter
        .expand(
          (link) => (link['maintenanceRemovals'] as List? ?? [])
              .cast<String>()
              .map((bv) => {'linkId': link['id'], 'bvid': bv}),
        )
        .toList();
    final lyricCount = oldVersions
        .where((v) => affectedVersionSet.contains(v['id']))
        .where(
          (v) =>
              lyrics(LibraryVersion(Map<String, dynamic>.from(v)).sourceKey) !=
              null,
        )
        .length;
    return MaintenancePreview(
      action: action,
      revision: base,
      expiresAt: DateTime.now().millisecondsSinceEpoch + 300000,
      affectedSongs: List.unmodifiable(affectedSongs),
      affectedVersions: List.unmodifiable(affectedVersions),
      impact: {
        'songs': oldSongs.length - newSongs.length,
        'versions': oldVersions
            .where((v) => newVersionMap[v['id']]?['songId'] != v['songId'])
            .length,
        'favorites':
            (before['favorites'] as List).length -
            (after['favorites'] as List).length,
        'members': oldMembers.length - newMembers.length,
        'defaults': oldSongs
            .where(
              (s) =>
                  s['defaultVersionId'] != null &&
                  newSongMap[s['id']]?['defaultVersionId'] !=
                      s['defaultVersionId'],
            )
            .length,
        'pins': oldMembers
            .where(
              (m) =>
                  m['pinnedVersionId'] != null &&
                  newMemberMap[m['entryId']]?['pinnedVersionId'] !=
                      m['pinnedVersionId'],
            )
            .length,
        'mappings': mappings(linksBefore) - mappings(linksAfter),
        'lyrics': lyricCount,
        'remoteRemovals': remoteRemovals,
      },
    );
  }

  void commitMaintenance(MaintenancePreview preview) => _transaction(() {
    requireCurrentPreview(revision, preview.revision, preview.expiresAt);
    _applyMaintenance(preview.action);
    final library = validateLibrarySnapshot(snapshot());
    validateBackupSyncLinks(portableSyncLinks(syncLinks()), library);
  });

  void _applyMaintenance(MaintenanceAction action) {
    if (hasUnresolvedRemoteWrites) {
      throw const LibraryException('远端写入结果尚未核对，请先核对关联后维护资料');
    }
    final versionsBefore =
        action.type == 'merge-songs' || action.type == 'delete-song'
        ? versions(action.songId!).map((v) => v.id).toSet()
        : {
            if (action.versionId != null) action.versionId!,
            ...action.versionIds,
          };
    final favoriteBefore = action.songId == null
        ? null
        : db.select('SELECT id FROM favorites WHERE song_id = ?', [
            action.songId,
          ]).firstOrNull?['id'];
    switch (action.type) {
      case 'label-version':
        if (![
          'other',
          'studio',
          'live',
          'cover',
          'instrumental',
          'remix',
        ].contains(action.kind)) {
          throw const LibraryException('版本类型无效');
        }
        labelVersion(
          action.versionId!,
          action.title!,
          action.kind!,
          performers: action.performers,
        );
      case 'delete-versions':
      case 'move-versions':
      case 'group-versions':
        if (action.versionIds.isEmpty ||
            action.versionIds.length > 500 ||
            action.versionIds.toSet().length != action.versionIds.length) {
          throw const LibraryException('请选择 1–500 个独立版本');
        }
        for (final id in action.versionIds) {
          final current = version(id);
          if (current == null) throw const LibraryException('选定版本已不存在');
          if (action.type != 'delete-versions' &&
              current.songId == action.targetId) {
            continue;
          }
          _applyMaintenance(
            MaintenanceAction(
              action.type == 'delete-versions'
                  ? 'delete-version'
                  : action.type == 'group-versions'
                  ? 'group-version'
                  : 'move-version',
              versionId: id,
              targetId: action.targetId,
            ),
          );
        }
        return;
      case 'edit-song':
        editSong(
          action.songId!,
          action.title!,
          action.artists ?? [],
          defaultVersionId: action.defaultVersionId,
          artwork: action.artwork,
          clearArtwork: action.clearArtwork,
          resetArtworkProtection: action.resetArtworkProtection,
          contentKind: action.contentKind,
        );
      case 'merge-songs':
        mergeSongs(action.songId!, action.targetId!);
      case 'move-version':
        moveVersion(action.versionId!, action.targetId!);
      case 'group-version':
        final moving = version(action.versionId!);
        if (moving == null) throw const LibraryException('版本已不存在');
        if (versions(moving.songId).length == 1) {
          _applyMaintenance(
            MaintenanceAction(
              'merge-songs',
              songId: moving.songId,
              targetId: action.targetId,
            ),
          );
          return;
        }
        moveVersion(action.versionId!, action.targetId!);
      case 'delete-version':
        if (version(action.versionId!) == null) {
          throw const LibraryException('版本已不存在');
        }
        deleteVersion(action.versionId!);
      case 'clean-unavailable':
        if (action.versionIds.isEmpty ||
            action.versionIds.length > 500 ||
            action.versionIds.toSet().length != action.versionIds.length) {
          throw const LibraryException('请选择有效的失效版本范围');
        }
        for (final id in action.versionIds) {
          final v = version(id);
          final availability = v?.data['availability'];
          if (availability is! Map ||
              availability['state'] != 'unavailable' ||
              availability['code'] != 'not-found') {
            throw const LibraryException('清理仅接受来源明确报告不存在的版本');
          }
        }
        for (final id in action.versionIds) {
          deleteVersion(id);
        }
      case 'delete-song':
        if (song(action.songId!) == null) {
          throw const LibraryException('歌曲已不存在');
        }
        deleteSong(action.songId!);
      default:
        throw const LibraryException('不支持这个维护操作');
    }
    if (action.type == 'edit-song' || action.type == 'label-version') return;
    for (final link in syncLinks()) {
      final mappings = (link['mappings'] as List? ?? [])
          .map((m) => Map<String, dynamic>.from(m as Map))
          .toList();
      final oldBvs = mappings.map((m) => m['bvid']).toSet();
      if (action.type == 'merge-songs') {
        final targetFavorite = db.select(
          'SELECT id FROM favorites WHERE song_id = ?',
          [action.targetId],
        ).firstOrNull?['id'];
        if (favoriteBefore != null &&
            targetFavorite != favoriteBefore &&
            mappings.any((m) => m['memberId'] == targetFavorite)) {
          // Favorites collapse to one local member during a song merge. Keep
          // the target member's selected contribution and preview the other
          // BV's last-contribution removal, without touching the remote here.
          mappings.removeWhere((m) => m['memberId'] == favoriteBefore);
        }
        for (final m in mappings) {
          if (m['songId'] == action.songId) m['songId'] = action.targetId;
          if (favoriteBefore != null && m['memberId'] == favoriteBefore) {
            m['memberId'] = targetFavorite;
          }
        }
      } else {
        final detached = mappings
            .where((m) => versionsBefore.contains(m['versionId']))
            .map((m) => m['memberId'] as String);
        link['detachedMembers'] = {
          ...(link['detachedMembers'] as List? ?? []).cast<String>(),
          ...detached,
        }.toList();
        mappings.removeWhere((m) => versionsBefore.contains(m['versionId']));
      }
      final newBvs = mappings.map((m) => m['bvid']).toSet();
      final removals = oldBvs.difference(newBvs).whereType<String>();
      link['mappings'] = mappings;
      link['maintenanceRemovals'] = {
        ...(link['maintenanceRemovals'] as List? ?? []).cast<String>(),
        ...removals,
      }.toList();
      if (removals.isNotEmpty && link['state'] != 'paused') {
        link['state'] = 'review';
      }
      _putSyncLink(link);
    }
  }

  Future<SourceCheckResult> checkVersions(
    List<String> ids, {
    required Future<MediaEntry> Function(SourceRef) read,
    required bool Function(String) enabled,
    required bool Function() cancelled,
  }) async {
    if (ids.isEmpty || ids.length > 20 || ids.toSet().length != ids.length) {
      throw const LibraryException('每次检查 1–20 个确切版本');
    }
    final base = revision;
    final results = <Map<String, dynamic>>[];
    var unavailable = 0, uncertain = 0, skipped = 0;
    String? stopped;
    void check() {
      if (cancelled()) throw const LibraryException('检查已取消，原资料保留');
    }

    for (final id in ids) {
      check();
      final v = version(id);
      if (v == null) throw const LibraryException('选定版本已不存在');
      if (!enabled(v.ref.provider)) {
        skipped++;
        continue;
      }
      final data = Map<String, dynamic>.from(v.data);
      try {
        final entry = await read(v.ref);
        check();
        if (entry.ref != v.ref) {
          throw const SourceException('upstream', '检查返回了其他来源身份');
        }
        data['facts'] = {
          ...Map<String, dynamic>.from(data['facts'] as Map),
          'title': entry.videoTitle ?? entry.title,
          'artists': entry.artists,
          'uploader': entry.uploader,
          'uploaderId': entry.uploaderId,
          'durationSeconds': entry.duration.inMilliseconds / 1000,
          'url': entry.sourceUrl,
          if (entry.artwork != null) 'artwork': entry.artwork,
        };
        data['availability'] = {
          'state': 'available',
          'checkedAt': DateTime.now().millisecondsSinceEpoch,
        };
      } catch (failure) {
        check();
        final code = failure is SourceException ? failure.kind : 'upstream';
        if (code == 'cancelled') rethrow;
        final missing = code == 'not-found';
        data['availability'] = {
          'state': missing ? 'unavailable' : 'uncertain',
          'code': code,
          'checkedAt': DateTime.now().millisecondsSinceEpoch,
        };
        if (missing) {
          unavailable++;
        } else {
          uncertain++;
          stopped = code;
        }
      }
      results.add(data);
      if (stopped != null) break;
    }
    check();
    _transaction(() {
      if (revision != base) {
        throw const LibraryException('检查期间资料已变化，原资料保留，请重新检查');
      }
      check();
      for (final data in results) {
        _putVersion(data);
      }
    });
    return SourceCheckResult(
      results.length,
      unavailable,
      uncertain,
      skipped,
      stopped,
    );
  }
}
