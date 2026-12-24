import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'backup.dart';
import 'chart_discovery.dart';
import 'discovery_draw.dart';
import 'follow_discovery.dart';
import 'models.dart';
import 'playlist_discovery.dart';
import 'settings.dart';
import 'maintenance_models.dart';
import 'catalogue_policy.dart';

part 'maintenance_store.dart';
part 'sync_store.dart';
part 'catalogue_store.dart';
part 'playlist_cache_store.dart';

String newId([String prefix = 'item']) {
  final random = Random.secure();
  return '$prefix-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${List.generate(8, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

Map<String, dynamic> _decodeRow(Row row) =>
    Map<String, dynamic>.from(jsonDecode(row['data'] as String) as Map);

class LibraryStore {
  LibraryStore._(this.filePath, this.db) {
    // Synchronous invalidation only. Never read or write SQLite in this hook.
    db.updatesSync.listen((update) {
      switch (update.tableName) {
        case 'songs':
        case 'versions':
          _songRowsRevision++;
          _playbackIdentityRevision++;
        case 'redirects':
        case 'catalog_links':
          _playbackIdentityRevision++;
        case 'favorites':
          _favoriteRevision++;
        case 'playlist_members':
          _memberRevision++;
        case 'playlists':
          _playlistRevision++;
      }
    });
  }
  final String filePath;
  final Database db;
  int _transactionDepth = 0;
  final Map<String, Object?> _preferences = {};
  int _playbackIdentityRevision = 0;
  int get playbackIdentityRevision => _playbackIdentityRevision;
  int _songRowsRevision = 0;
  int _favoriteRevision = 0;
  int _memberRevision = 0;
  int _playlistRevision = 0;

  (int, int, int, int) collectionRevision(String? playlistId) => (
    _songRowsRevision,
    _favoriteRevision,
    playlistId == null ? 0 : _memberRevision,
    playlistId == null ? 0 : _playlistRevision,
  );

  static LibraryStore open(String filePath) {
    Directory(p.dirname(filePath)).createSync(recursive: true);
    final db = sqlite3.open(filePath);
    try {
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA busy_timeout = 5000');
      final version =
          db.select('PRAGMA user_version').first.values.first as int;
      if (version > 1) {
        throw const LibraryException('歌库由更新版本创建，请使用对应客户端打开');
      }
      db.execute('''
      CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value INTEGER NOT NULL);
      INSERT OR IGNORE INTO meta VALUES ('revision', 0);
      CREATE TABLE IF NOT EXISTS songs (id TEXT PRIMARY KEY, title TEXT NOT NULL, artists TEXT NOT NULL, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS versions (id TEXT PRIMARY KEY, song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE, source_key TEXT NOT NULL UNIQUE, data TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS version_song ON versions(song_id);
      CREATE TABLE IF NOT EXISTS favorites (id TEXT PRIMARY KEY, song_id TEXT NOT NULL UNIQUE REFERENCES songs(id) ON DELETE CASCADE, position INTEGER NOT NULL, data TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS favorite_order ON favorites(position);
      CREATE TABLE IF NOT EXISTS playlists (id TEXT PRIMARY KEY, name TEXT NOT NULL, cover TEXT, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS playlist_members (id TEXT PRIMARY KEY, playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE, song_id TEXT NOT NULL REFERENCES songs(id) ON DELETE CASCADE, pinned_version TEXT REFERENCES versions(id) ON DELETE SET NULL, position INTEGER NOT NULL, added_at INTEGER NOT NULL);
      CREATE INDEX IF NOT EXISTS playlist_order ON playlist_members(playlist_id, position);
      CREATE INDEX IF NOT EXISTS member_song ON playlist_members(song_id);
      CREATE TABLE IF NOT EXISTS lyrics (ref_key TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS preferences (key TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS follows (id TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS catalog_links (id TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS catalog_link_song ON catalog_links(json_extract(data, '\$.songId'));
      CREATE TABLE IF NOT EXISTS redirects (id TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS sync_links (id TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS favorite_writes (id TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS chart_snapshots (key TEXT PRIMARY KEY, data TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS chart_draw_history (key TEXT PRIMARY KEY, draws INTEGER NOT NULL, last_drawn INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS follow_draw_history (key TEXT PRIMARY KEY, draws INTEGER NOT NULL, last_drawn INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS external_playlists (
        key TEXT PRIMARY KEY,
        provider TEXT NOT NULL,
        playlist_id TEXT NOT NULL,
        title TEXT NOT NULL,
        creator TEXT NOT NULL,
        tags TEXT NOT NULL,
        origin TEXT NOT NULL,
        quality INTEGER NOT NULL DEFAULT 0,
        play_count INTEGER NOT NULL DEFAULT 0,
        track_count INTEGER NOT NULL DEFAULT 0,
        bookmarked INTEGER NOT NULL DEFAULT 0,
        fetched_at INTEGER NOT NULL,
        last_opened_at INTEGER NOT NULL DEFAULT 0,
        data TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_ext_playlists_provider_fetched
        ON external_playlists(provider, fetched_at DESC);
      CREATE TABLE IF NOT EXISTS playlist_draw_history (key TEXT PRIMARY KEY, draws INTEGER NOT NULL, last_drawn INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS playlist_harvest_state (key TEXT PRIMARY KEY, data TEXT NOT NULL);
      PRAGMA user_version = 1;
    ''');
      if (db
          .select("SELECT 1 FROM meta WHERE key = 'settingsSchema'")
          .isEmpty) {
        db.execute('BEGIN IMMEDIATE');
        try {
          if (version == 1) {
            db.execute('INSERT OR IGNORE INTO preferences VALUES (?, ?)', [
              'closeToTray',
              'true',
            ]);
          }
          db.execute("INSERT INTO meta VALUES ('settingsSchema', 2)");
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
      }
      if (db.select("SELECT 1 FROM meta WHERE key = 'followsSchema'").isEmpty) {
        db.execute('BEGIN IMMEDIATE');
        try {
          for (final row
              in db.select('SELECT id, data FROM follows').toList()) {
            final author = Creator.fromJson(_decodeRow(row));
            if (row['id'] == author.key) continue;
            db.execute('INSERT OR IGNORE INTO follows VALUES (?, ?)', [
              author.key,
              row['data'],
            ]);
            db.execute('DELETE FROM follows WHERE id = ?', [row['id']]);
          }
          db.execute("INSERT INTO meta VALUES ('followsSchema', 2)");
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
      }
      return LibraryStore._(filePath, db);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  int get revision =>
      db.select("SELECT value FROM meta WHERE key = 'revision'").first['value']
          as int;
  void _touch() =>
      db.execute("UPDATE meta SET value = value + 1 WHERE key = 'revision'");
  T _transaction<T>(T Function() operation) {
    if (_transactionDepth > 0) return operation();
    db.execute('BEGIN IMMEDIATE');
    _transactionDepth++;
    try {
      final result = operation();
      _touch();
      db.execute('COMMIT');
      _preferences.clear();
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      _preferences.clear();
      rethrow;
    } finally {
      _transactionDepth--;
    }
  }

  void close() => db.close();
  void invalidatePreferences() => _preferences.clear();

  LibrarySong? song(String id) {
    final rows = db.select('SELECT data FROM songs WHERE id = ?', [id]);
    return rows.isEmpty ? null : LibrarySong(_decodeRow(rows.first));
  }

  LibraryVersion? version(String id) {
    final rows = db.select('SELECT data FROM versions WHERE id = ?', [id]);
    return rows.isEmpty ? null : LibraryVersion(_decodeRow(rows.first));
  }

  LibraryVersion? versionForRef(SourceRef ref) {
    final rows = db.select('SELECT data FROM versions WHERE source_key = ?', [
      ref.key,
    ]);
    return rows.isEmpty ? null : LibraryVersion(_decodeRow(rows.first));
  }

  List<LibraryVersion> versions(String songId) => db
      .select('SELECT data FROM versions WHERE song_id = ? ORDER BY rowid', [
        songId,
      ])
      .map((row) => LibraryVersion(_decodeRow(row)))
      .toList();
  List<LibrarySong> managedSongs({String query = '', int limit = 1000}) => db
      .select(
        '''SELECT s.data FROM songs s WHERE
    (EXISTS (SELECT 1 FROM favorites f WHERE f.song_id = s.id) OR EXISTS (SELECT 1 FROM playlist_members m WHERE m.song_id = s.id))
    AND instr(lower(s.title || ' ' || s.artists), lower(?)) > 0 ORDER BY s.title LIMIT ?''',
        [query, limit],
      )
      .map((row) => LibrarySong(_decodeRow(row)))
      .toList();
  List<LibrarySong> allSongs({String query = '', int limit = 1000}) => db
      .select(
        'SELECT data FROM songs WHERE instr(lower(title || ? || artists), lower(?)) > 0 ORDER BY title LIMIT ?',
        [' ', query, limit],
      )
      .map((row) => LibrarySong(_decodeRow(row)))
      .toList();
  List<LibrarySong> favoriteSongs({String query = ''}) => db
      .select(
        'SELECT s.data FROM favorites f JOIN songs s ON s.id = f.song_id WHERE instr(lower(s.title || ? || s.artists), lower(?)) > 0 ORDER BY f.position',
        [' ', query],
      )
      .map((row) => LibrarySong(_decodeRow(row)))
      .toList();
  bool isFavorite(String songId) => db.select(
    'SELECT 1 FROM favorites WHERE song_id = ?',
    [songId],
  ).isNotEmpty;
  bool isSourceFavorite(SourceRef ref) => db.select(
    'SELECT 1 FROM versions v JOIN favorites f ON f.song_id = v.song_id '
    'WHERE v.source_key = ?',
    [ref.key],
  ).isNotEmpty;

  /// Exact source keys only: a sibling part/provider is not the same version.
  Set<String> sourceFavoriteKeys(Iterable<SourceRef> refs) => _selectKeys(
    refs.map((ref) => ref.key),
    'SELECT v.source_key AS key FROM versions v '
    'JOIN favorites f ON f.song_id = v.song_id WHERE v.source_key',
  );

  Set<String> followedCreatorKeys(Iterable<Creator> authors) => _selectKeys(
    authors.map((author) => author.key),
    'SELECT id AS key FROM follows WHERE id',
  );

  Set<String> _selectKeys(Iterable<String> values, String sql) {
    final keys = values.toSet().toList(growable: false);
    const chunkSize = 256; // Stay below SQLite's legacy bind parameter limit.
    final found = <String>{};
    for (var start = 0; start < keys.length; start += chunkSize) {
      final end = start + chunkSize;
      final chunk = keys.sublist(start, end < keys.length ? end : keys.length);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      for (final row in db.select('$sql IN ($placeholders)', chunk)) {
        found.add(row['key'] as String);
      }
    }
    return found;
  }

  int get favoriteCount =>
      db.select('SELECT count(*) AS n FROM favorites').first['n'] as int;
  (int, int)? _favoriteArtworkRevision;
  String? _favoriteArtwork;
  String? get firstFavoriteArtwork {
    final revision = (_songRowsRevision, _favoriteRevision);
    if (_favoriteArtworkRevision != revision) {
      final rows = db.select('''
        SELECT s.data
        FROM favorites f JOIN songs s ON s.id = f.song_id
        WHERE json_extract(s.data, '\$.artwork') <> ''
          OR json_extract(s.data, '\$.desktopCatalog.record.artwork') <> ''
        ORDER BY f.position
      ''');
      _favoriteArtwork = rows
          .map((row) => LibrarySong(_decodeRow(row)).artwork)
          .where((art) => art != null && art.isNotEmpty)
          .firstOrNull;
      _favoriteArtworkRevision = revision;
    }
    return _favoriteArtwork;
  }

  /// Fetch the display facts together, without querying each member from build.
  List<LibraryRow> collectionRows({String? playlistId}) {
    final favorites = playlistId == null;
    final rows = db.select(
      favorites
          ? '''SELECT f.id AS row_id, f.position, f.data AS favorite_data,
             s.data, f.id AS favorite_id, v.data AS version_data,
             (SELECT count(*) FROM versions WHERE song_id = s.id) AS version_count
             FROM favorites f JOIN songs s ON s.id = f.song_id
             LEFT JOIN versions v ON v.id = COALESCE(
               json_extract(s.data, '\$.defaultVersionId'),
               (SELECT id FROM versions WHERE song_id = s.id ORDER BY rowid LIMIT 1))
             ORDER BY f.position'''
          : '''SELECT m.id AS row_id, m.position, m.pinned_version, m.added_at,
             s.data, f.id AS favorite_id, v.data AS version_data,
             (SELECT count(*) FROM versions WHERE song_id = s.id) AS version_count
             FROM playlist_members m JOIN songs s ON s.id = m.song_id
             LEFT JOIN favorites f ON f.song_id = s.id
             LEFT JOIN versions v ON v.id = COALESCE(m.pinned_version,
               json_extract(s.data, '\$.defaultVersionId'),
               (SELECT id FROM versions WHERE song_id = s.id ORDER BY rowid LIMIT 1))
             WHERE m.playlist_id = ? ORDER BY m.position''',
      favorites ? [] : [playlistId],
    );
    return rows.map((row) {
      final song = LibrarySong(_decodeRow(row));
      final position = row['position'] as int;
      final id = row['row_id'] as String;
      final versionData = row['version_data'] as String?;
      return LibraryRow(
        id: id,
        song: song,
        position: position,
        addedAt: favorites
            ? ((jsonDecode(row['favorite_data'] as String)['addedAt'] as num?)
                      ?.toInt() ??
                  0)
            : row['added_at'] as int,
        favorite: row['favorite_id'] != null,
        versionCount: row['version_count'] as int,
        member: favorites
            ? null
            : PlaylistMember(
                id: id,
                songId: song.id,
                position: position,
                pinnedVersionId: row['pinned_version'] as String?,
              ),
        chosenVersion: versionData == null
            ? null
            : LibraryVersion(
                Map<String, dynamic>.from(jsonDecode(versionData) as Map),
              ),
      );
    }).toList();
  }

  void _putSong(Map<String, dynamic> value) => db.execute(
    'INSERT INTO songs(id, title, artists, data) VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET title = excluded.title, artists = excluded.artists, data = excluded.data',
    [
      value['id'],
      value['title'],
      (value['artists'] as List? ?? []).join(' / '),
      jsonEncode(value),
    ],
  );
  void _putVersion(Map<String, dynamic> value) {
    final version = LibraryVersion(value);
    db.execute(
      'INSERT INTO versions(id, song_id, source_key, data) VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET song_id = excluded.song_id, source_key = excluded.source_key, data = excluded.data',
      [version.id, version.songId, version.sourceKey, jsonEncode(value)],
    );
  }

  LibrarySong _saveSource(
    MediaEntry entry, {
    String? targetSongId,
    bool favorite = false,
  }) {
    if (!entry.ref.isValid || !entry.ref.exact) {
      throw const LibraryException('保存前必须取得确切视频及分 P 身份');
    }
    final known = versionForRef(entry.ref);
    if (known != null) {
      if (targetSongId != null && targetSongId != known.songId) {
        throw const LibraryException('这个版本已属于另一首歌曲，请在歌曲管理中合并或移动');
      }
      if (favorite) _favorite(known.songId, true);
      return song(known.songId)!;
    }
    final time = DateTime.now().millisecondsSinceEpoch;
    final existing = targetSongId == null ? null : song(targetSongId);
    if (targetSongId != null && existing == null) {
      throw const LibraryException('目标歌曲已不存在');
    }
    final songId = existing?.id ?? newId('song');
    final versionId = newId('version');
    final value =
        existing?.data ??
        {
          'id': songId,
          'title': entry.title,
          'artists': entry.artists,
          if (entry.artwork != null) 'artwork': entry.artwork,
          'contentKind': 'single',
          'fields': {
            'title': {'source': 'parsed', 'protected': false},
            'artists': {'source': 'parsed', 'protected': false},
          },
          'originals': [
            {
              'title': entry.title,
              'artists': entry.artists,
              'ref': entry.ref.toJson(),
            },
          ],
          'aliases': [],
          'defaultVersionId': versionId,
          'organization': 'pending',
          'createdAt': time,
          'updatedAt': time,
        };
    if (value['defaultVersionId'] == null) {
      value['defaultVersionId'] = versionId;
    }
    value['updatedAt'] = time;
    _putSong(value);
    _putVersion({
      'id': versionId,
      'songId': songId,
      'ref': entry.ref.toJson(),
      'label': entry.title,
      'kind': 'other',
      'facts': {
        'title': entry.title,
        if (entry.artists.isNotEmpty) 'artists': entry.artists,
        if (entry.uploader != null) 'uploader': entry.uploader,
        if (entry.uploaderId != null) 'uploaderId': entry.uploaderId,
        if (entry.artwork != null) 'artwork': entry.artwork,
        'durationSeconds': entry.duration.inMilliseconds / 1000,
        'url': entry.sourceUrl,
      },
      'availability': {'state': 'available', 'checkedAt': time},
    });
    if (favorite) _favorite(songId, true);
    return LibrarySong(value);
  }

  LibrarySong saveSource(
    MediaEntry entry, {
    String? targetSongId,
    bool favorite = false,
  }) => _transaction(
    () => _saveSource(entry, targetSongId: targetSongId, favorite: favorite),
  );

  void _favorite(String songId, bool enabled) {
    if (song(songId) == null) throw const LibraryException('歌曲已不存在');
    if (enabled && !isFavorite(songId)) {
      final position =
          db.select('SELECT count(*) AS count FROM favorites').first['count']
              as int;
      final value = {
        'favoriteId': newId('favorite'),
        'songId': songId,
        'position': position,
        'addedAt': DateTime.now().millisecondsSinceEpoch,
      };
      db.execute('INSERT INTO favorites VALUES (?, ?, ?, ?)', [
        value['favoriteId'],
        songId,
        position,
        jsonEncode(value),
      ]);
    } else if (!enabled) {
      final removed = db.select(
        'SELECT id, position FROM favorites WHERE song_id = ?',
        [songId],
      ).firstOrNull;
      if (removed == null) return;
      db.execute('DELETE FROM favorites WHERE song_id = ?', [songId]);
      _removeLiveSyncMember(removed['id'] as String);
      db.execute(
        "UPDATE favorites SET position = position - 1, "
        "data = json_set(data, '\$.position', position - 1) WHERE position > ?",
        [removed['position']],
      );
    }
  }

  void setFavorite(String songId, bool enabled) =>
      _transaction(() => _favorite(songId, enabled));
  void _normalizeFavorites() {
    final rows = db.select('SELECT id, data FROM favorites ORDER BY position');
    for (var index = 0; index < rows.length; index++) {
      final value = _decodeRow(rows[index])..['position'] = index;
      db.execute('UPDATE favorites SET position = ?, data = ? WHERE id = ?', [
        index,
        jsonEncode(value),
        rows[index]['id'],
      ]);
    }
  }

  void reorderFavorites(List<String> ids) => _transaction(() {
    final rows = db.select(
      'SELECT id, position FROM favorites ORDER BY position',
    );
    final byId = {for (final row in rows) row['id'] as String: row['position']};
    if (ids.length != rows.length ||
        ids.toSet().length != ids.length ||
        !byId.keys.toSet().containsAll(ids)) {
      throw const LibraryException('收藏顺序已变化，请重新读取');
    }
    for (var i = 0; i < ids.length; i++) {
      if (byId[ids[i]] == i) continue;
      db.execute(
        "UPDATE favorites SET position = ?, data = json_set(data, '\$.position', ?) WHERE id = ?",
        [i, i, ids[i]],
      );
    }
  });

  List<LibraryPlaylist> playlists() => db
      .select(
        'SELECT p.id, p.name, p.cover, count(m.id) AS count FROM playlists p LEFT JOIN playlist_members m ON m.playlist_id = p.id GROUP BY p.id ORDER BY p.rowid',
      )
      .map(
        (row) => LibraryPlaylist(
          id: row['id'] as String,
          name: row['name'] as String,
          cover: row['cover'] as String?,
          count: row['count'] as int,
        ),
      )
      .toList();
  String? playlistNameForMember(String memberId) {
    final rows = db.select(
      'SELECT p.name FROM playlists p JOIN playlist_members m ON m.playlist_id = p.id WHERE m.id = ? LIMIT 1',
      [memberId],
    );
    return rows.isEmpty ? null : rows.first['name'] as String?;
  }

  String createPlaylist(String name) =>
      _transaction(() => _createPlaylist(name));
  String _createPlaylist(String name) {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 500) {
      throw const LibraryException('请输入 1–500 字的歌单名称');
    }
    final id = newId('playlist');
    final time = DateTime.now().millisecondsSinceEpoch;
    final data = {
      'id': id,
      'name': clean,
      'createdAt': time,
      'updatedAt': time,
    };
    db.execute('INSERT INTO playlists VALUES (?, ?, NULL, ?)', [
      id,
      clean,
      jsonEncode(data),
    ]);
    return id;
  }

  void renamePlaylist(String id, String name) => _transaction(() {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 500) {
      throw const LibraryException('歌单名称无效');
    }
    final rows = db.select('SELECT data FROM playlists WHERE id = ?', [id]);
    if (rows.isEmpty) throw const LibraryException('歌单已不存在');
    final data = _decodeRow(rows.first)
      ..['name'] = clean
      ..['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    db.execute('UPDATE playlists SET name = ?, data = ? WHERE id = ?', [
      clean,
      jsonEncode(data),
      id,
    ]);
  });
  void setPlaylistCover(String id, String? dataUri) => _transaction(() {
    if (dataUri != null &&
        (dataUri.length > 4 * 1024 * 1024 ||
            !RegExp(r'^data:image/(png|jpeg|webp);base64,')
                .hasMatch(dataUri))) {
      throw const LibraryException('请选择小于 3 MiB 的 JPG、PNG 或 WebP 图片');
    }
    final rows = db.select('SELECT data FROM playlists WHERE id = ?', [id]);
    if (rows.isEmpty) throw const LibraryException('歌单已不存在');
    final data = _decodeRow(rows.first);
    if (dataUri == null) {
      data.remove('desktopCover');
    } else {
      data['desktopCover'] = dataUri;
    }
    db.execute('UPDATE playlists SET cover = ?, data = ? WHERE id = ?', [
      dataUri,
      jsonEncode(data),
      id,
    ]);
  });
  void deletePlaylist(String id) => _transaction(() {
    final links = syncLinks().where((link) => link['targetId'] == id).toList();
    if (links.any(
      (link) => link['pending'] != null || link['creation'] != null,
    )) {
      throw const LibraryException('先核对已发出的远端操作，再删除关联歌单');
    }
    for (final link in links) {
      db.execute('DELETE FROM sync_links WHERE id = ?', [link['id']]);
    }
    db.execute('DELETE FROM playlists WHERE id = ?', [id]);
  });
  List<PlaylistMember> members(String playlistId) => db
      .select(
        'SELECT * FROM playlist_members WHERE playlist_id = ? ORDER BY position',
        [playlistId],
      )
      .map(
        (row) => PlaylistMember(
          id: row['id'] as String,
          songId: row['song_id'] as String,
          position: row['position'] as int,
          pinnedVersionId: row['pinned_version'] as String?,
        ),
      )
      .toList();
  PlaylistMember? member(String id) {
    final rows = db.select('SELECT * FROM playlist_members WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    final row = rows.first;
    return PlaylistMember(
      id: row['id'] as String,
      songId: row['song_id'] as String,
      position: row['position'] as int,
      pinnedVersionId: row['pinned_version'] as String?,
    );
  }

  void _addMember(String playlistId, String songId, {String? pinnedVersionId}) {
    if (song(songId) == null ||
        db.select('SELECT 1 FROM playlists WHERE id = ?', [
          playlistId,
        ]).isEmpty) {
      throw const LibraryException('歌曲或歌单已不存在');
    }
    if (pinnedVersionId != null && version(pinnedVersionId)?.songId != songId) {
      throw const LibraryException('固定版本不属于这个歌曲');
    }
    _insertMember(playlistId, songId, pinnedVersionId, _memberTail(playlistId));
  }

  int _memberTail(String playlistId) =>
      db.select(
            'SELECT coalesce(max(position) + 1, 0) AS tail FROM playlist_members WHERE playlist_id = ?',
            [playlistId],
          ).first['tail']
          as int;

  void _insertMember(
    String playlistId,
    String songId,
    String? pinnedVersionId,
    int position,
  ) {
    db.execute('INSERT INTO playlist_members VALUES (?, ?, ?, ?, ?, ?)', [
      newId('member'),
      playlistId,
      songId,
      pinnedVersionId,
      position,
      DateTime.now().millisecondsSinceEpoch,
    ]);
  }

  void _requirePlaylist(String playlistId) {
    if (db.select('SELECT 1 FROM playlists WHERE id = ?', [
      playlistId,
    ]).isEmpty) {
      throw const LibraryException('歌曲或歌单已不存在');
    }
  }

  Set<String> _memberSongIds(String playlistId) => db
      .select(
        'SELECT DISTINCT song_id FROM playlist_members WHERE playlist_id = ?',
        [playlistId],
      )
      .map((row) => row['song_id'] as String)
      .toSet();

  void addMember(String playlistId, String songId, {String? pinnedVersionId}) =>
      _transaction(
        () => _addMember(playlistId, songId, pinnedVersionId: pinnedVersionId),
      );
  void addSources(
    List<MediaEntry> entries, {
    String? playlistId,
    bool favorite = false,
    String duplicatePolicy = 'allow',
  }) => _transaction(() {
    if (entries.length > 500 ||
        !['allow', 'skip', 'reject'].contains(duplicatePolicy)) {
      throw const LibraryException('添加数量或重复策略无效');
    }
    if (playlistId != null && entries.isNotEmpty) _requirePlaylist(playlistId);
    final present = playlistId != null && duplicatePolicy != 'allow'
        ? _memberSongIds(playlistId)
        : null;
    var position = playlistId == null ? 0 : _memberTail(playlistId);
    for (final entry in entries) {
      final saved = _saveSource(entry, favorite: favorite);
      if (playlistId != null) {
        final duplicate = present?.add(saved.id) == false;
        if (duplicate && duplicatePolicy == 'reject') {
          throw const LibraryException('歌单存在重复歌曲，整批未添加');
        }
        if (!duplicate || duplicatePolicy == 'allow') {
          _insertMember(
            playlistId,
            saved.id,
            versionForRef(entry.ref)!.id,
            position++,
          );
        }
      }
    }
  });
  void addSelections(String playlistId, List<LibrarySelection> selections) =>
      _transaction(() {
        if (selections.length > 500) {
          throw const LibraryException('一次最多加入 500 项');
        }
        for (final selected in selections) {
          if (selected.songId != null) {
            _addMember(
              playlistId,
              resolveSongId(selected.songId!),
              pinnedVersionId: selected.pinnedVersionId,
            );
          } else if (selected.catalogue != null) {
            _addMember(playlistId, _saveCatalogue(selected.catalogue!).id);
          } else if (selected.entry != null) {
            final song = _saveSource(selected.entry!);
            _addMember(
              playlistId,
              song.id,
              pinnedVersionId: versionForRef(selected.entry!.ref)!.id,
            );
          } else {
            throw const LibraryException('队列项没有可保存的歌曲或来源');
          }
        }
      });
  void pinMember(String memberId, String? versionId) => _transaction(() {
    _pinMember(memberId, versionId);
  });

  /// Recheck revision and write the exact previewed versions in one transaction.
  (int, int) addSourcesChecked(
    List<MediaEntry> entries, {
    required int expectedRevision,
    String? playlistId,
    String? newPlaylistName,
    bool favorite = false,
    String duplicatePolicy = 'allow',
  }) => _transaction(() {
    if (revision != expectedRevision) {
      throw const LibraryException('资料在预览后发生变化，请重新预览');
    }
    if (entries.length > 500 ||
        !['allow', 'skip', 'reject'].contains(duplicatePolicy) ||
        playlistId == null && newPlaylistName == null && !favorite) {
      throw const LibraryException('批量添加条件无效');
    }
    final target = newPlaylistName == null
        ? playlistId
        : _createPlaylist(newPlaylistName);
    if (target != null && entries.isNotEmpty) _requirePlaylist(target);
    final present = target == null
        ? db
              .select('SELECT song_id FROM favorites')
              .map((row) => row['song_id'] as String)
              .toSet()
        : duplicatePolicy == 'allow'
        ? null
        : _memberSongIds(target);
    var position = target == null ? 0 : _memberTail(target);
    var added = 0, skipped = 0;
    for (final entry in entries) {
      final existing = versionForRef(entry.ref);
      final duplicate =
          existing != null && present?.contains(existing.songId) == true;
      if (duplicate && duplicatePolicy == 'reject') {
        throw const LibraryException('发现重复歌曲，整批未添加');
      }
      if (duplicate && (duplicatePolicy == 'skip' || target == null)) {
        skipped++;
        continue;
      }
      final saved = _saveSource(entry);
      if (target != null) {
        _insertMember(
          target,
          saved.id,
          existing?.id ?? versionForRef(entry.ref)!.id,
          position++,
        );
      }
      if (favorite) _favorite(saved.id, true);
      present?.add(saved.id);
      added++;
    }
    return (added, skipped);
  });
  void _pinMember(String memberId, String? versionId) {
    final rows = db.select(
      'SELECT song_id FROM playlist_members WHERE id = ?',
      [memberId],
    );
    if (rows.isEmpty) throw const LibraryException('歌单成员已不存在');
    if (versionId != null &&
        version(versionId)?.songId != rows.first['song_id']) {
      throw const LibraryException('固定版本不属于这个歌曲');
    }
    db.execute('UPDATE playlist_members SET pinned_version = ? WHERE id = ?', [
      versionId,
      memberId,
    ]);
  }

  void removeMember(String id) => _transaction(() {
    final rows = db.select(
      'SELECT playlist_id, position FROM playlist_members WHERE id = ?',
      [id],
    );
    if (rows.isEmpty) return;
    final playlistId = rows.first['playlist_id'] as String;
    db.execute('DELETE FROM playlist_members WHERE id = ?', [id]);
    _removeLiveSyncMember(id);
    db.execute(
      'UPDATE playlist_members SET position = position - 1 WHERE playlist_id = ? AND position > ?',
      [playlistId, rows.first['position']],
    );
  });
  void _reorder(String playlistId, List<String> ids) {
    final positions = {
      for (final item in members(playlistId)) item.id: item.position,
    };
    if (ids.length != positions.length ||
        ids.toSet().length != ids.length ||
        !ids.every(positions.containsKey)) {
      throw const LibraryException('歌单顺序已变化，请重新读取');
    }
    for (var index = 0; index < ids.length; index++) {
      if (positions[ids[index]] == index) continue;
      db.execute(
        'UPDATE playlist_members SET position = ? WHERE id = ? AND playlist_id = ?',
        [index, ids[index], playlistId],
      );
    }
  }

  void reorderMembers(String playlistId, List<String> ids) =>
      _transaction(() => _reorder(playlistId, ids));

  void renameSong(String id, String title, List<String> artists) => editSong(
    id,
    title,
    artists,
    defaultVersionId: song(id)?.defaultVersionId,
  );
  void editSong(
    String id,
    String title,
    List<String> artists, {
    String? defaultVersionId,
    String? artwork,
    bool clearArtwork = false,
    bool resetArtworkProtection = false,
    String? contentKind,
  }) => _transaction(() {
    final saved = song(id);
    if (saved == null) throw const LibraryException('歌曲已不存在');
    if (title.trim().isEmpty ||
        title.length > 1000 ||
        artists.any((artist) => artist.length > 500)) {
      throw const LibraryException('歌名或歌手无效');
    }
    if (defaultVersionId != null && version(defaultVersionId)?.songId != id) {
      throw const LibraryException('默认版本不属于这首歌曲');
    }
    if (contentKind != null && !songContentKinds.contains(contentKind)) {
      throw const LibraryException('曲目内容类型无效');
    }
    final normalizedArtwork = artwork?.trim();
    final data = saved.data;
    final fields = Map<String, dynamic>.from(data['fields'] as Map? ?? {});
    if (title.trim() != saved.title) {
      data['title'] = title.trim();
      fields['title'] = {'source': 'manual', 'protected': true};
    }
    if (jsonEncode(artists) != jsonEncode(saved.artists)) {
      data['artists'] = artists;
      fields['artists'] = {'source': 'manual', 'protected': true};
    }
    if (resetArtworkProtection) {
      fields.remove('artwork');
      final fallbackArtwork = versions(id)
          .map((v) => v.entry?.artwork)
          .whereType<String>()
          .firstOrNull;
      if (fallbackArtwork != null) {
        data['artwork'] = fallbackArtwork;
      } else {
        data.remove('artwork');
      }
    } else if (clearArtwork) {
      data.remove('artwork');
      fields['artwork'] = {'source': 'manual', 'protected': true};
    } else if (normalizedArtwork != null &&
        normalizedArtwork.isNotEmpty &&
        normalizedArtwork != saved.artwork) {
      validateSongArtworkUrl(normalizedArtwork);
      data['artwork'] = normalizedArtwork;
      fields['artwork'] = {'source': 'manual', 'protected': true};
    }
    if (contentKind != null) {
      data['contentKind'] = contentKind;
    }
    data['fields'] = fields;
    data['organization'] = 'organized';
    data['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    data['defaultVersionId'] = defaultVersionId;
    _putSong(data);
  });
  void setDefaultVersion(String songId, String versionId) => _transaction(() {
    final saved = song(songId);
    if (saved == null || version(versionId)?.songId != songId) {
      throw const LibraryException('版本不属于这个歌曲');
    }
    _putSong(
      saved.data
        ..['defaultVersionId'] = versionId
        ..['updatedAt'] = DateTime.now().millisecondsSinceEpoch,
    );
  });
  void labelVersion(
    String id,
    String label,
    String kind, {
    List<String>? performers,
  }) => _transaction(() {
    final saved = version(id);
    if (saved == null || label.length > 1000) {
      throw const LibraryException('版本资料无效');
    }
    validateVersionPerformers(performers);
    final data = Map<String, dynamic>.from(saved.data)
      ..['label'] = label
      ..['kind'] = kind;
    if (performers != null) {
      if (performers.isEmpty) {
        data.remove('performers');
      } else {
        data['performers'] = performers;
      }
    }
    _putVersion(data);
  });
  Map<String, int> deletionImpact(String songId) => {
    'versions': versions(songId).length,
    'favorites': isFavorite(songId) ? 1 : 0,
    'members':
        db.select(
              'SELECT count(*) AS count FROM playlist_members WHERE song_id = ?',
              [songId],
            ).first['count']
            as int,
  };
  void deleteSong(String songId) => _transaction(() {
    for (final table in ['catalog_links', 'redirects']) {
      for (final row in db.select('SELECT id, data FROM $table')) {
        final data = _decodeRow(row);
        if (data['songId'] == songId ||
            data['to'] == songId ||
            data['from'] == songId) {
          db.execute('DELETE FROM $table WHERE id = ?', [row['id']]);
        }
      }
    }
    db.execute('DELETE FROM songs WHERE id = ?', [songId]);
    _normalizeFavorites();
    for (final playlist in playlists()) {
      _reorder(
        playlist.id,
        members(playlist.id).map((member) => member.id).toList(),
      );
    }
  });
  void mergeSongs(String sourceId, String targetId) => _transaction(() {
    final original = song(sourceId);
    if (sourceId == targetId || original == null || song(targetId) == null) {
      throw const LibraryException('请选择两个不同的有效歌曲');
    }
    for (final old in versions(sourceId)) {
      _putVersion(old.data..['songId'] = targetId);
    }
    final sourceFavorite = db.select(
      'SELECT * FROM favorites WHERE song_id = ?',
      [sourceId],
    ).firstOrNull;
    final targetFavorite = db.select(
      'SELECT * FROM favorites WHERE song_id = ?',
      [targetId],
    ).firstOrNull;
    if (sourceFavorite != null && targetFavorite == null) {
      final data = _decodeRow(sourceFavorite)..['songId'] = targetId;
      db.execute('UPDATE favorites SET song_id = ?, data = ? WHERE id = ?', [
        targetId,
        jsonEncode(data),
        sourceFavorite['id'],
      ]);
    } else if (sourceFavorite != null && targetFavorite != null) {
      final data = _decodeRow(targetFavorite);
      final left = _decodeRow(sourceFavorite);
      data['addedAt'] = min(
        (data['addedAt'] as num? ?? 0).toInt(),
        (left['addedAt'] as num? ?? 0).toInt(),
      );
      db.execute('DELETE FROM favorites WHERE id = ?', [sourceFavorite['id']]);
      db.execute('UPDATE favorites SET position = ?, data = ? WHERE id = ?', [
        min(
          sourceFavorite['position'] as int,
          targetFavorite['position'] as int,
        ),
        jsonEncode(data),
        targetFavorite['id'],
      ]);
    }
    db.execute('UPDATE playlist_members SET song_id = ? WHERE song_id = ?', [
      targetId,
      sourceId,
    ]);
    db.execute('DELETE FROM songs WHERE id = ?', [sourceId]);
    for (final row in db.select('SELECT id, data FROM catalog_links')) {
      final data = _decodeRow(row);
      if (data['songId'] == sourceId) {
        data['songId'] = targetId;
        db.execute('UPDATE catalog_links SET data = ? WHERE id = ?', [
          jsonEncode(data),
          row['id'],
        ]);
      }
    }
    for (final row in db.select('SELECT id, data FROM redirects')) {
      final data = _decodeRow(row);
      if (data['to'] == sourceId) {
        data['to'] = targetId;
        db.execute('UPDATE redirects SET data = ? WHERE id = ?', [
          jsonEncode(data),
          row['id'],
        ]);
      }
    }
    db.execute(
      'INSERT INTO redirects VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data',
      [
        sourceId,
        jsonEncode({'from': sourceId, 'to': targetId}),
      ],
    );
    final target = song(targetId)!;
    target.data['aliases'] = {
      ...(target.data['aliases'] as List? ?? []),
      original.title,
      ...(original.data['aliases'] as List? ?? []),
    }.where((value) => value != target.title).toList();
    target.data['originals'] = [
      ...(target.data['originals'] as List? ?? []),
      ...(original.data['originals'] as List? ?? []),
    ];
    _putSong(target.data);
    _normalizeFavorites();
  });
  void moveVersion(String versionId, String targetId) => _transaction(() {
    final moving = version(versionId);
    final target = song(targetId);
    if (moving == null || target == null || moving.songId == targetId) {
      throw const LibraryException('目标歌曲无效');
    }
    final source = song(moving.songId)!;
    db.execute(
      'UPDATE playlist_members SET pinned_version = NULL WHERE pinned_version = ? AND song_id = ?',
      [versionId, source.id],
    );
    _putVersion(moving.data..['songId'] = targetId);
    if (source.defaultVersionId == versionId) {
      _putSong(source.data..['defaultVersionId'] = null);
    }
  });
  void deleteVersion(String id) => _transaction(() {
    final saved = version(id);
    if (saved == null) return;
    db.execute('DELETE FROM versions WHERE id = ?', [id]);
    final source = song(saved.songId)!;
    if (source.defaultVersionId == id) {
      _putSong(source.data..['defaultVersionId'] = null);
    }
  });

  SavedLyrics? lyrics(String refKey) {
    final rows = db.select('SELECT data FROM lyrics WHERE ref_key = ?', [
      refKey,
    ]);
    return rows.isEmpty ? null : SavedLyrics.fromJson(_decodeRow(rows.first));
  }

  void saveLyrics(
    SavedLyrics value, {
    SavedLyrics? expected,
    bool compare = false,
  }) => _transaction(() {
    if (compare &&
        jsonEncode(lyrics(value.refKey)?.toJson()) !=
            jsonEncode(expected?.toJson())) {
      throw const LibraryException('这份歌词已更新，请重读当前歌词后再保存');
    }
    parseLyrics(value.text, translation: value.translation);
    if (value.offsetMs.abs() > 3600000) {
      throw const LibraryException('歌词偏移超出范围');
    }
    db.execute(
      'INSERT INTO lyrics VALUES (?, ?) ON CONFLICT(ref_key) DO UPDATE SET data = excluded.data',
      [value.refKey, jsonEncode(value.toJson())],
    );
  });
  void deleteLyrics(
    String refKey, {
    SavedLyrics? expected,
    bool compare = false,
  }) => _transaction(() {
    if (compare &&
        jsonEncode(lyrics(refKey)?.toJson()) !=
            jsonEncode(expected?.toJson())) {
      throw const LibraryException('这份歌词已更新，请重读当前歌词后再操作');
    }
    db.execute('DELETE FROM lyrics WHERE ref_key = ?', [refKey]);
  });

  void setLyricsOffset(
    String refKey,
    int offsetMs, {
    SavedLyrics? expected,
    bool compare = false,
  }) {
    final saved = lyrics(refKey);
    if (saved == null) throw const LibraryException('请先选择或导入歌词');
    saveLyrics(
      SavedLyrics(
        refKey: refKey,
        text: saved.text,
        translation: saved.translation,
        provider: saved.provider,
        candidateId: saved.candidateId,
        offsetMs: offsetMs,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
      expected: expected,
      compare: compare,
    );
  }

  T preference<T>(String key, T fallback) {
    if (_preferences.containsKey(key)) {
      final value = _preferences[key];
      return value is T ? value : fallback;
    }
    final rows = db.select('SELECT data FROM preferences WHERE key = ?', [key]);
    if (rows.isEmpty) {
      _preferences[key] = null;
      return fallback;
    }
    try {
      final value = jsonDecode(rows.first['data'] as String);
      _preferences[key] = value;
      return value is T ? value : fallback;
    } catch (_) {
      return fallback;
    }
  }

  Map<String, MusicChart> readChartSnapshots() {
    final snapshots = <String, MusicChart>{};
    for (final row in db.select('SELECT key, data FROM chart_snapshots')) {
      try {
        snapshots[row['key'] as String] = MusicChart.fromJson(_decodeRow(row));
      } on Object {
        // Other snapshots can still be used when one row cannot be read.
      }
    }
    return snapshots;
  }

  void saveChartSnapshot(String key, MusicChart chart) => db.execute(
    'INSERT INTO chart_snapshots VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET data = excluded.data',
    [key, jsonEncode(chart.toJson())],
  );

  Map<String, DiscoveryDrawHistory> chartDrawHistory() =>
      _discoveryDrawHistory('chart_draw_history');

  Map<String, DiscoveryDrawHistory> followDrawHistory() =>
      _discoveryDrawHistory('follow_draw_history');

  Map<String, DiscoveryDrawHistory> _discoveryDrawHistory(String table) => {
    for (final row in db.select('SELECT key, draws, last_drawn FROM $table'))
      row['key'] as String: (
        count: row['draws'] as int,
        lastDrawn: DateTime.fromMillisecondsSinceEpoch(
          row['last_drawn'] as int,
        ),
      ),
  };

  void saveChartDraw(List<ChartPick> picks, DateTime now) => _saveDiscoveryDraw(
    table: 'chart_draw_history',
    preference: 'chartDiscoveryBatch',
    picks: {for (final pick in picks) pick.key: pick.toJson()},
    now: now,
  );

  void saveFollowDraw(List<MediaEntry> picks, DateTime now) =>
      _saveDiscoveryDraw(
        table: 'follow_draw_history',
        preference: 'followDiscoveryBatch',
        picks: {for (final pick in picks) followPickKey(pick): pick.toJson()},
        now: now,
      );

  void _saveDiscoveryDraw({
    required String table,
    required String preference,
    required Map<String, Map<String, dynamic>> picks,
    required DateTime now,
  }) {
    db.execute('SAVEPOINT discovery_draw');
    try {
      for (final key in picks.keys) {
        db.execute(
          'INSERT INTO $table VALUES (?, 1, ?) '
          'ON CONFLICT(key) DO UPDATE SET draws = draws + 1, last_drawn = excluded.last_drawn',
          [key, now.millisecondsSinceEpoch],
        );
      }
      _putPreference(preference, picks.values.toList());
      db.execute('RELEASE discovery_draw');
    } catch (_) {
      db.execute('ROLLBACK TO discovery_draw');
      db.execute('RELEASE discovery_draw');
      _preferences.remove(preference);
      rethrow;
    }
  }

  int get queueEpoch =>
      db
              .select("SELECT value FROM meta WHERE key = 'queueEpoch'")
              .firstOrNull?['value']
          as int? ??
      0;

  void saveQueueIfCurrent(int epoch, Map<String, Object?> queue) {
    // An old window may finish a background save after replacement commits.
    // Compare inside the same SQLite statement as the write.
    _putPreference('queue', queue, expectedEpoch: epoch);
  }

  void _putPreference(String key, Object? value, {int? expectedEpoch}) {
    if (!portableSettings.contains(key) &&
        !{
          'queue',
          'playbackPositions',
          'volume',
          'rate',
          'musicOnly',
          'searchOrder',
          'closeToTray',
          'floatingLyricsEnabled',
          'floatingDoubleLine',
          'floatingLyricsSize',
          'floatingTextColor',
          'floatingHighlightColor',
          'desktopFavoritesCover',
          'searchConfig',
          'searchPreferred',
          'searchHistory',
          'chartDiscoveryBatch',
          'followDiscoveryBatch',
          'chartView',
          'welcome',
        }.contains(key)) {
      throw const LibraryException('未知或不能持久化的设置');
    }
    validatePreference(key, value);
    final encoded = jsonEncode(value);
    if (encoded.length >
        (key == 'welcome' ? 4 * 1024 * 1024 + 16384 : 2 * 1024 * 1024)) {
      throw const LibraryException('设置超过保存上限');
    }
    db.execute(
      'INSERT INTO preferences SELECT ?, ? '
      "WHERE ? IS NULL OR ? = coalesce((SELECT value FROM meta WHERE key = 'queueEpoch'), 0) "
      'ON CONFLICT(key) DO UPDATE SET data = excluded.data',
      [key, encoded, expectedEpoch, expectedEpoch],
    );
    if (expectedEpoch != null && db.updatedRows == 0) {
      _preferences.remove(key);
      return;
    }
    _preferences[key] = value;
  }

  void setPreference(String key, Object? value) {
    if (portableSettings.contains(key) || key == 'desktopFavoritesCover') {
      _transaction(() => _putPreference(key, value));
    } else {
      _putPreference(key, value);
    }
  }

  void comparePreference(String key, Object? expected, Object? value) =>
      _transaction(() {
        final rows = db.select('SELECT data FROM preferences WHERE key = ?', [
          key,
        ]);
        final current = rows.isEmpty
            ? null
            : jsonDecode(rows.first['data'] as String);
        if (jsonEncode(current) != jsonEncode(expected)) {
          throw const LibraryException('设置已被其他操作更新，草稿仍保留，请重读后再保存');
        }
        _putPreference(key, value);
      });
  void comparePreferences(
    Map<String, Object?> expected,
    Map<String, Object?> values,
  ) => _transaction(() {
    for (final entry in values.entries) {
      validatePreference(entry.key, entry.value);
      final rows = db.select('SELECT data FROM preferences WHERE key = ?', [
        entry.key,
      ]);
      final current = rows.isEmpty
          ? null
          : jsonDecode(rows.first['data'] as String);
      if (jsonEncode(current) != jsonEncode(expected[entry.key])) {
        throw const LibraryException('设置已变化，草稿保留，请重读后保存');
      }
    }
    for (final entry in values.entries) {
      _putPreference(entry.key, entry.value);
    }
  });

  List<Creator> follows() => db
      .select('SELECT data FROM follows ORDER BY rowid')
      .map((row) => Creator.fromJson(_decodeRow(row)))
      .toList();
  Creator? follow(String key) {
    final rows = db.select('SELECT data FROM follows WHERE id = ?', [key]);
    return rows.isEmpty ? null : Creator.fromJson(_decodeRow(rows.first));
  }

  String resolveSongId(String id) {
    final rows = db.select('SELECT data FROM redirects WHERE id = ?', [id]);
    return rows.isEmpty ? id : _decodeRow(rows.first)['to'] as String;
  }

  LibrarySong? songForCatalogue(String provider, String id) {
    final key = '$provider:$id';
    final rows = db.select(
      "SELECT data FROM catalog_links WHERE id = ? OR json_extract(data, '\$.key') = ? LIMIT 1",
      [key, key],
    );
    return rows.isEmpty
        ? null
        : song(resolveSongId(_decodeRow(rows.first)['songId'] as String));
  }

  LibrarySong? findCatalogueSong(CatalogueSong catalogue) {
    final linked = songForCatalogue(catalogue.provider, catalogue.id);
    if (linked != null) return linked;
    final ref = catalogue.directEntry?.ref;
    if (ref == null || !ref.exact) return null;
    final owned = versionForRef(ref);
    return owned == null ? null : song(owned.songId);
  }

  CatalogueSong? catalogueForSong(String songId) {
    final rows = db.select(
      "SELECT data FROM catalog_links WHERE json_extract(data, '\$.songId') = ? LIMIT 1",
      [songId],
    );
    if (rows.isEmpty) return null;
    final link = _decodeRow(rows.first);
    final rawContext = link['context'];
    final data = rawContext is Map
        ? Map<String, dynamic>.from(rawContext)
        : <String, dynamic>{};
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value : null;
    final key = text(link['key']) ?? text(link['id']) ?? '';
    final separator = key.indexOf(':');
    final provider =
        text(data['provider']) ??
        (separator > 0 ? key.substring(0, separator) : null);
    final id =
        text(data['id']) ??
        (separator > 0 && separator < key.length - 1
            ? key.substring(separator + 1)
            : null);
    final saved = song(songId);
    if (provider == null || id == null || saved == null) return null;
    MediaEntry? directEntry;
    if (data['entry'] is Map) {
      try {
        final entry = MediaEntry.fromJson(
          Map<String, dynamic>.from(data['entry'] as Map),
        );
        if (entry.ref.isValid) directEntry = entry;
      } catch (_) {
        // Older links can contain only part of the optional source context.
      }
    }
    final duration = data['durationSeconds'];
    return CatalogueSong(
      id: id,
      provider: provider,
      title: text(data['title']) ?? saved.title,
      artists: data['artists'] is List
          ? (data['artists'] as List).whereType<String>().toList()
          : saved.artists,
      artwork: text(data['artwork']) ?? saved.artwork,
      duration: duration is num && duration.isFinite && duration >= 0
          ? Duration(seconds: duration.round())
          : null,
      directEntry: directEntry,
    );
  }

  /// A catalogue identity can be collected before any playable source is known.
  LibrarySong saveCatalogue(CatalogueSong catalogue, {bool favorite = false}) =>
      _transaction(() => _saveCatalogue(catalogue, favorite: favorite));

  void addChartSongs(List<CatalogueSong> songs, String playlistId) =>
      _transaction(() {
        for (final song in songs) {
          _addMember(playlistId, _saveCatalogue(song).id);
        }
      });

  ({int added, int skipped, String? playlistId}) addCatalogueSongsChecked(
    List<CatalogueSong> songs, {
    String? playlistId,
    String? newPlaylistName,
    bool favorite = false,
    String duplicatePolicy = 'skip',
  }) => _transaction(() {
    if (songs.length > 1000 ||
        !['allow', 'skip', 'reject'].contains(duplicatePolicy) ||
        playlistId == null && newPlaylistName == null && !favorite) {
      throw const LibraryException('批量导入歌单条件无效');
    }
    final target = newPlaylistName == null
        ? playlistId
        : _createPlaylist(newPlaylistName);
    final present = target == null
        ? favoriteSongs().map((song) => song.id).toSet()
        : members(target).map((member) => member.songId).toSet();
    var added = 0;
    var skipped = 0;
    for (final song in songs) {
      final existing = findCatalogueSong(song);
      final duplicate = existing != null && present.contains(existing.id);
      if (duplicate && duplicatePolicy == 'reject') {
        throw const LibraryException('发现重复歌曲，整批未导入');
      }
      if (duplicate && (duplicatePolicy == 'skip' || target == null)) {
        skipped++;
        continue;
      }
      final saved = _saveCatalogue(song);
      if (target != null) {
        _addMember(target, saved.id);
      }
      if (favorite) _favorite(saved.id, true);
      present.add(saved.id);
      added++;
    }
    return (added: added, skipped: skipped, playlistId: target);
  });

  void toggleCatalogueFavorite(CatalogueSong catalogue) => _transaction(() {
    final saved = _saveCatalogue(catalogue);
    _favorite(saved.id, !isFavorite(saved.id));
  });

  LibrarySong _saveCatalogue(CatalogueSong catalogue, {bool favorite = false}) {
    final known = findCatalogueSong(catalogue);
    final time = DateTime.now().millisecondsSinceEpoch;
    final saved =
        known ??
        LibrarySong({
          'id': newId('song'),
          'title': catalogue.title,
          'artists': catalogue.artists,
          if (catalogue.artwork != null) 'artwork': catalogue.artwork,
          'contentKind': 'single',
          'originals': [],
          'aliases': [],
          'fields': {
            'title': {'source': 'catalogue', 'protected': false},
            'artists': {'source': 'catalogue', 'protected': false},
          },
          'organization': 'pending',
          'createdAt': time,
          'updatedAt': time,
        });
    if (known == null) _putSong(saved.data);
    _linkCatalogue(catalogue, saved.id);
    if (favorite) _favorite(saved.id, true);
    return saved;
  }

  /// Save a chosen exact source and its catalogue relationship atomically.
  LibrarySong selectCatalogueSource(
    CatalogueSong catalogue,
    MediaEntry entry, {
    bool favorite = false,
    String? playlistId,
    bool makeDefault = true,
  }) => _transaction(() {
    final known = findCatalogueSong(catalogue);
    final owned = versionForRef(entry.ref);
    final saved = _saveSource(
      entry.withTitle(catalogue.title, singers: catalogue.artists),
      targetSongId: owned?.songId ?? known?.id,
      favorite: favorite,
    );
    // A source already owned by another song does not discard collected metadata.
    if (known != null && known.id != saved.id) {
      throw const LibraryException('这个版本已属于另一首歌曲，请在歌曲管理中合并或移动');
    }
    if (makeDefault) {
      saved.data['defaultVersionId'] = versionForRef(entry.ref)!.id;
    }
    var updatedSong = makeDefault;
    if (catalogue.provider == 'netease' &&
        RegExp(r'^[1-9]\d{0,15}$').hasMatch(catalogue.id) &&
        catalogue.artwork != null &&
        catalogue.artwork!.isNotEmpty &&
        saved.desktopCatalog == null) {
      saved.data['desktopCatalog'] = {
        'state': 'matched',
        'checkedAt': DateTime.now().millisecondsSinceEpoch,
        'selection': 'automatic',
        'record': {
          'provider': 'netease',
          'id': catalogue.id,
          'title': catalogue.title,
          'artists': catalogue.artists,
          if (catalogue.album != null) 'album': catalogue.album,
          'artwork': catalogue.artwork,
          if (catalogue.duration != null)
            'durationSeconds': catalogue.duration!.inMilliseconds / 1000,
          'url':
              catalogue.sourceUrl ??
              'https://music.163.com/#/song?id=${catalogue.id}',
        },
      };
      updatedSong = true;
    } else if (catalogue.provider != 'bilibili' &&
        catalogue.artwork != null &&
        catalogue.artwork!.isNotEmpty &&
        !saved.fieldProtected('artwork') &&
        (saved.sourceArtwork == null ||
            saved.sourceArtwork!.isEmpty ||
            saved.sourceArtwork == entry.artwork)) {
      saved.data['artwork'] = catalogue.artwork;
      updatedSong = true;
    }
    if (updatedSong) _putSong(saved.data);
    _linkCatalogue(catalogue, saved.id);
    if (playlistId != null) _addMember(playlistId, saved.id);
    return saved;
  });

  void linkCatalogue(CatalogueSong catalogue, String songId) =>
      _transaction(() => _linkCatalogue(catalogue, songId));
  void _linkCatalogue(CatalogueSong catalogue, String songId) {
    if (song(songId) == null) throw const LibraryException('关联歌曲已不存在');
    final key = '${catalogue.provider}:${catalogue.id}';
    final value = {
      'id': key,
      'key': key,
      'songId': songId,
      'context': {
        'provider': catalogue.provider,
        'id': catalogue.id,
        'title': catalogue.title,
        'artists': catalogue.artists,
        if (catalogue.artwork != null) 'artwork': catalogue.artwork,
        if (catalogue.duration != null)
          'durationSeconds': catalogue.duration!.inSeconds,
        if (catalogue.directEntry != null)
          'entry': catalogue.directEntry!.toJson(),
      },
    };
    db.execute(
      'INSERT INTO catalog_links VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data',
      [key, jsonEncode(value)],
    );
  }

  void setFollow(Creator creator, bool enabled) => _transaction(() {
    if (enabled) {
      db.execute(
        'INSERT INTO follows VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data',
        [creator.key, jsonEncode(creator.toJson())],
      );
    } else {
      db.execute('DELETE FROM follows WHERE id = ?', [creator.key]);
    }
  });
  void saveSyncLink(String id, Map<String, dynamic> value) => _transaction(() {
    db.execute(
      'INSERT INTO sync_links VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data',
      [id, jsonEncode(value)],
    );
  });
  List<Map<String, dynamic>> syncLinks() =>
      db.select('SELECT data FROM sync_links').map(_decodeRow).toList();

  List<Map<String, dynamic>> pendingFavoriteWrites() => db
      .select('SELECT data FROM favorite_writes')
      .map(_decodeRow)
      .where((row) => row['state'] != 'checked')
      .toList();

  void saveFavoriteWrite(String id, Map<String, dynamic> value) =>
      _transaction(() {
        db.execute(
          'INSERT INTO favorite_writes VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data',
          [id, jsonEncode(value)],
        );
      });

  bool get hasUnresolvedRemoteWrites =>
      pendingFavoriteWrites().isNotEmpty ||
      syncLinks().any(
        (link) => link['pending'] != null || link['creation'] != null,
      );

  Map<String, dynamic> snapshot() {
    final result = emptyLibrarySnapshot();
    result['desktopFavoritesCover'] = preference<String?>(
      'desktopFavoritesCover',
      null,
    );
    result['songs'] = db
        .select('SELECT data FROM songs ORDER BY rowid')
        .map(_decodeRow)
        .toList();
    result['versions'] = db
        .select('SELECT data FROM versions ORDER BY rowid')
        .map(_decodeRow)
        .toList();
    result['favorites'] = db
        .select('SELECT data FROM favorites ORDER BY position')
        .map(_decodeRow)
        .toList();
    result['playlists'] = db
        .select('SELECT id, data FROM playlists ORDER BY rowid')
        .map((row) {
          final data = _decodeRow(row);
          data['entries'] = db
              .select(
                'SELECT * FROM playlist_members WHERE playlist_id = ? ORDER BY position',
                [row['id']],
              )
              .map(
                (member) => {
                  'entryId': member['id'],
                  'songId': member['song_id'],
                  'position': member['position'],
                  'addedAt': member['added_at'],
                  'pinnedVersionId': member['pinned_version'],
                },
              )
              .toList();
          return data;
        })
        .toList();
    result['catalogLinks'] = db
        .select('SELECT data FROM catalog_links')
        .map(_decodeRow)
        .toList();
    result['redirects'] = db
        .select('SELECT data FROM redirects')
        .map(_decodeRow)
        .toList();
    return result;
  }

  Map<String, int> backupSummary() {
    final row = db.select('''
      SELECT (SELECT count(*) FROM songs) AS songs,
             (SELECT count(*) FROM versions) AS versions,
             (SELECT count(*) FROM favorites) AS favorites,
             (SELECT count(*) FROM playlists) AS playlists,
             (SELECT count(*) FROM playlist_members) AS entries
    ''').single;
    return Map.unmodifiable(row.cast<String, int>());
  }

  Map<String, dynamic> _portableDocument(Map<String, dynamic> library) => {
    'library': library,
    'lyrics': db.select('SELECT data FROM lyrics').map(_decodeRow).toList(),
    'follows': follows().map((creator) => creator.toJson()).toList(),
    'settings': {
      for (final key in portableSettings)
        if (db.select('SELECT 1 FROM preferences WHERE key = ?', [
          key,
        ]).isNotEmpty)
          key: preference<dynamic>(key, null),
    },
    'syncLinks': portableSyncLinks(syncLinks()),
  };

  Future<String> exportBackup({bool legacy = false}) async {
    final databasePath = filePath;
    return Isolate.run(() {
      final store = LibraryStore.open(databasePath);
      try {
        store.db.execute('BEGIN');
        if (!legacy && store.hasUnresolvedRemoteWrites) {
          throw const LibraryException('远端写入结果尚未核对，请先核对；仍可单独导出旧格式歌库');
        }
        final library = validateLibrarySnapshot(store.snapshot());
        final Object result = legacy
            ? library
            : {
                'format': 'bilimusic-backup',
                'version': 2,
                'exportedAt': DateTime.now().toUtc().toIso8601String(),
                ...store._portableDocument(library),
              };
        final encoded = const JsonEncoder.withIndent('  ').convert(result);
        decodeBackup(encoded);
        if (utf8.encode(encoded).length > maxBackupBytes) {
          throw const LibraryException('备份超过 64 MiB，请分开整理资料后导出');
        }
        store.db.execute('COMMIT');
        return encoded;
      } finally {
        store.close();
      }
    });
  }

  Future<ImportPreview> previewImport(String text, {required bool replace}) {
    final path = filePath;
    return Isolate.run(() {
      final reader = LibraryStore._(
        path,
        sqlite3.open(path, mode: OpenMode.readOnly),
      );
      try {
        reader.db.execute('BEGIN');
        return reader._readPreview(text, replace);
      } finally {
        reader.close();
      }
    });
  }

  ImportPreview _readPreview(String text, bool replace) {
    final revisionAtStart = revision;
    if (hasUnresolvedRemoteWrites) {
      throw const LibraryException('远端写入尚未核对，请先核对关联再导入资料');
    }
    final before = backupSummary();
    final retained = replace
        ? <String>[]
        : syncLinks().map((l) => l['id'] as String).toList();
    final current = replace ? null : _portableDocument(snapshot());
    db.execute('COMMIT');
    final document = decodeBackup(text);
    final (result, conflicts) = replace
        ? (document, <String>[])
        : mergeBackupDocuments(current!, document);
    return ImportPreview(
      document: result,
      revision: revisionAtStart,
      replace: replace,
      before: before,
      after: backupCounts(Map<String, dynamic>.from(result['library'] as Map)),
      conflicts: conflicts,
      retainedSyncIds: retained,
      impact: [
        if (!replace) '追加按确切来源重用已有版本，保留本地人工资料、默认版本与重复歌单成员；相同身份冲突整笔不提交。',
        if (replace) '替换会清空当前队列并替换歌库。原本地收藏夹关联解除，B站远端资源不在本次写入。',
        if (!replace) '当前播放、队列和已有收藏夹关联继续保留。',
        if ((document['syncLinks'] as List? ?? []).isNotEmpty)
          '备份内的 ${(document['syncLinks'] as List).length} 个关联恢复为暂停；登录对应账号后先读取差异再确认。',
        if (document['legacy'] == true) '旧格式只包含歌库；现有歌词、偏好和关注资料保留。',
        '歌词与偏移按确切来源保存。凭据及临时播放地址不迁移。',
      ],
    );
  }

  Future<void> commitImport(ImportPreview preview) async {
    if (!preview.canCommit) throw const LibraryException('请先处理导入冲突');
    final databasePath = filePath;
    await Isolate.run(() {
      if (!preview.unchanged) {
        throw const LibraryException('影响预览已变化或过期，请重新预览');
      }
      final store = LibraryStore.open(databasePath);
      try {
        store._transaction(() {
          if (store.revision != preview.revision ||
              DateTime.now().millisecondsSinceEpoch > preview.expiresAt) {
            throw const LibraryException('资料在预览后发生变化，请重新预览');
          }
          if (store.hasUnresolvedRemoteWrites) {
            throw const LibraryException('远端写入结果尚未核对，原资料保留');
          }
          final retained = {
            for (final link in store.syncLinks())
              if (!preview.replace &&
                  preview.retainedSyncIds.contains(link['id']))
                link['id']: link,
          };
          final document = preview.document['legacy'] == true
              ? preview.document
              : decodeBackup(
                  jsonEncode(
                    Map<String, dynamic>.from(preview.document)
                      ..remove('legacy'),
                  ),
                );
          final snapshot = validateLibrarySnapshot(
            Map<String, dynamic>.from(document['library'] as Map),
          );
          store._replaceLibrary(snapshot);
          if (preview.replace) {
            store.db.execute("DELETE FROM preferences WHERE key = 'queue'");
            store.db.execute(
              "INSERT INTO meta VALUES ('queueEpoch',1) ON CONFLICT(key) DO UPDATE SET value=value+1",
            );
          }
          if (document['legacy'] != true) {
            store.db.execute('DELETE FROM lyrics');
            store.db.execute('DELETE FROM follows');
            for (final raw in document['lyrics'] as List) {
              final value = Map<String, dynamic>.from(raw as Map);
              store.db.execute(
                'INSERT INTO lyrics VALUES (?, ?) ON CONFLICT(ref_key) DO UPDATE SET data = excluded.data',
                [value['refKey'], jsonEncode(value)],
              );
            }
            for (final raw in document['follows'] as List) {
              final value = Map<String, dynamic>.from(raw as Map);
              store.db.execute(
                'INSERT INTO follows VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET data = excluded.data',
                [Creator.fromJson(value).key, jsonEncode(value)],
              );
            }
            if (preview.replace) {
              for (final key in portableSettings) {
                store.db.execute('DELETE FROM preferences WHERE key = ?', [
                  key,
                ]);
              }
            }
            for (final entry in Map<String, dynamic>.from(
              document['settings'] as Map,
            ).entries) {
              store._putPreference(entry.key, entry.value);
            }
          }
          store.db.execute('DELETE FROM sync_links');
          if (document['legacy'] == true) {
            for (final link in retained.values) {
              store._putSyncLink(link);
            }
          } else {
            for (final raw in document['syncLinks'] as List) {
              final value = Map<String, dynamic>.from(raw as Map);
              final original = retained[value['id']];
              if (original != null) {
                store._putSyncLink(original);
              } else {
                value['state'] = 'paused';
                value['message'] = '从备份恢复，先登录对应账号并读取预览，再恢复关联。';
                store._putSyncLink(value);
              }
            }
          }
        });
      } finally {
        store.close();
      }
    });
    invalidatePreferences();
  }

  void _replaceLibrary(Map<String, dynamic> value) {
    _putPreference('desktopFavoritesCover', value['desktopFavoritesCover']);
    db.execute('DELETE FROM playlist_members');
    db.execute('DELETE FROM playlists');
    db.execute('DELETE FROM favorites');
    // SQLite may optimize whole-table deletes without reporting update hooks.
    _playbackIdentityRevision++;
    _songRowsRevision++;
    _favoriteRevision++;
    _memberRevision++;
    _playlistRevision++;
    db.execute('DELETE FROM versions');
    db.execute('DELETE FROM songs');
    db.execute('DELETE FROM catalog_links');
    db.execute('DELETE FROM redirects');
    for (final raw in value['songs'] as List) {
      _putSong(Map<String, dynamic>.from(raw as Map));
    }
    for (final raw in value['versions'] as List) {
      _putVersion(Map<String, dynamic>.from(raw as Map));
    }
    for (final raw in value['favorites'] as List) {
      final data = Map<String, dynamic>.from(raw as Map);
      db.execute('INSERT INTO favorites VALUES (?, ?, ?, ?)', [
        data['favoriteId'],
        data['songId'],
        data['position'],
        jsonEncode(data),
      ]);
    }
    for (final raw in value['playlists'] as List) {
      final data = Map<String, dynamic>.from(raw as Map);
      final entries = data.remove('entries') as List;
      db.execute('INSERT INTO playlists VALUES (?, ?, ?, ?)', [
        data['id'],
        data['name'],
        data['desktopCover'],
        jsonEncode(data),
      ]);
      for (final rawMember in entries) {
        final member = rawMember as Map;
        db.execute('INSERT INTO playlist_members VALUES (?, ?, ?, ?, ?, ?)', [
          member['entryId'],
          data['id'],
          member['songId'],
          member['pinnedVersionId'],
          member['position'],
          member['addedAt'],
        ]);
      }
    }
    for (final raw in value['catalogLinks'] as List) {
      final data = raw as Map;
      db.execute('INSERT INTO catalog_links VALUES (?, ?)', [
        data['id'],
        jsonEncode(data),
      ]);
    }
    for (final raw in value['redirects'] as List) {
      final data = raw as Map;
      db.execute('INSERT INTO redirects VALUES (?, ?)', [
        data['from'],
        jsonEncode(data),
      ]);
    }
  }
}
