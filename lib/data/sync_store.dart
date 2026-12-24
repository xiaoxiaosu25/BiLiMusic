part of 'library_store.dart';

extension LibrarySyncStore on LibraryStore {
  void _putSyncLink(Map<String, dynamic> link) {
    db.execute(
      'INSERT INTO sync_links VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data',
      [link['id'], jsonEncode(link)],
    );
  }

  void removeSyncLink(String id) => _transaction(() {
    db.execute('DELETE FROM sync_links WHERE id = ?', [id]);
  });

  /// A removed local member is no longer a live mapping. Keep localBase as a
  /// tombstone so a later preview can identify its last remote contribution.
  void _removeLiveSyncMember(String memberId) {
    for (final link in syncLinks()) {
      final rows = (link['mappings'] as List? ?? []);
      final kept = rows
          .where((m) => (m as Map)['memberId'] != memberId)
          .toList();
      if (kept.length == rows.length) continue;
      link['mappings'] = kept;
      if (link['state'] == 'ready') link['state'] = 'review';
      _putSyncLink(link);
    }
  }

  Map<String, dynamic>? syncLink(String id) =>
      syncLinks().where((link) => link['id'] == id).firstOrNull;
  List<Map<String, dynamic>> syncMembers(String targetId) {
    if (targetId == 'system:favorites') {
      return db
          .select('SELECT id, song_id FROM favorites ORDER BY position')
          .map(
            (row) => {
              'memberId': row['id'],
              'songId': row['song_id'],
              'pinnedVersionId': null,
            },
          )
          .toList();
    }
    if (!playlists().any((p) => p.id == targetId)) {
      throw const LibraryException('本地目标歌单已不存在');
    }
    return members(targetId)
        .map(
          (m) => {
            'memberId': m.id,
            'songId': m.songId,
            'pinnedVersionId': m.pinnedVersionId,
          },
        )
        .toList();
  }

  void atomicSync(int expected, void Function() operation) => _transaction(() {
    if (revision != expected) throw const LibraryException('资料在同步期间变化，请核对当前结果');
    operation();
  });
  Map<String, dynamic> addSyncMember(String target, MediaEntry entry) {
    final saved = _saveSource(entry);
    final chosen = versionForRef(entry.ref)!;
    final before = syncMembers(target);
    var created = false;
    Map<String, dynamic>? member;
    if (target == 'system:favorites') {
      created = !isFavorite(saved.id);
      _favorite(saved.id, true);
      member = syncMembers(target).firstWhere((m) => m['songId'] == saved.id);
    } else {
      _addMember(target, saved.id, pinnedVersionId: chosen.id);
      created = true;
      final ids = before.map((m) => m['memberId']).toSet();
      member = syncMembers(target)
          .firstWhere((m) => !ids.contains(m['memberId']));
    }
    return {
      ...member,
      'versionId': chosen.id,
      'pinnedAtLink': member['pinnedVersionId'],
      'created': created,
    };
  }

  void removeSyncMember(String target, String id) {
    final m = syncMembers(target).where((m) => m['memberId'] == id).firstOrNull;
    if (m == null) return;
    if (target == 'system:favorites') {
      _favorite(m['songId'] as String, false);
    } else {
      removeMember(id);
    }
  }
}
