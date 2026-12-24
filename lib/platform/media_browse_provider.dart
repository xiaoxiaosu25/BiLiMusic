import 'dart:async';
import 'dart:math';

import 'package:studio_player/studio_player.dart';

import '../app_state.dart';
import '../data/artwork_url.dart';
import '../data/models.dart';
import '../data/artwork_cache.dart';

const _carPlayPlayModeCycle = <PlayMode>[
  PlayMode.sequence,
  PlayMode.listLoop,
  PlayMode.singleLoop,
  PlayMode.shuffle,
];

class MediaBrowseItem {
  const MediaBrowseItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.kind,
    this.containerId,
    this.artworkUrl,
    this.artworkFile,
    this.artworkHeaders,
    this.isPlaying = false,
    this.itemCount,
    this.index,
  });

  final String id;
  final String title;
  final String subtitle;

  /// `track` | `playlist` | `queue_item`
  final String kind;
  final String? containerId;
  final String? artworkUrl;
  final String? artworkFile;
  final Map<String, String>? artworkHeaders;
  final bool isPlaying;
  final int? itemCount;
  final int? index;

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'kind': kind,
    if (containerId != null) 'containerId': containerId,
    if (artworkUrl != null) 'artworkUrl': artworkUrl,
    if (artworkFile != null) 'artworkFile': artworkFile,
    if (artworkHeaders != null && artworkHeaders!.isNotEmpty)
      'artworkHeaders': artworkHeaders,
    'isPlaying': isPlaying,
    if (itemCount != null) 'itemCount': itemCount,
    if (index != null) 'index': index,
  };
}

class MediaNowPlayingState {
  const MediaNowPlayingState({
    required this.hasItem,
    required this.isPlaying,
    required this.isFavorite,
    required this.canFavorite,
    required this.playMode,
    required this.queueCount,
    this.title,
    this.artist,
  });

  final bool hasItem;
  final bool isPlaying;
  final bool isFavorite;
  final bool canFavorite;
  final PlayMode playMode;
  final int queueCount;
  final String? title;
  final String? artist;

  Map<String, Object?> toMap() => {
    'hasItem': hasItem,
    'isPlaying': isPlaying,
    'isFavorite': isFavorite,
    'canFavorite': canFavorite,
    'playMode': playMode.name,
    'queueCount': queueCount,
    if (title != null) 'title': title,
    if (artist != null) 'artist': artist,
  };
}

/// Platform-agnostic media browsing & quick playback facade used by CarPlay
/// (and reusable by future Android Auto MediaBrowser integration).
class MediaBrowseProvider {
  MediaBrowseProvider(this.app, {Random? random})
    : _random = random ?? Random();

  final AppState app;
  final Random _random;

  static const int defaultItemLimit = 100;

  List<Map<String, Object?>> rootTabs() => [
    {
      'id': 'favorites',
      'title': '收藏',
      'symbol': 'heart.fill',
      'count': app.library.favoriteCount,
    },
    {
      'id': 'playlists',
      'title': '歌单',
      'symbol': 'music.note.list',
      'count': app.library.playlists().length,
    },
    {
      'id': 'songs',
      'title': '歌库',
      'symbol': 'music.note',
      'count': app.library.managedSongs(limit: defaultItemLimit).length,
    },
    {
      'id': 'queue',
      'title': '待播',
      'symbol': 'list.bullet',
      'count': app.playback.queue.items.length,
    },
  ];

  Future<List<MediaBrowseItem>> loadItems({
    required String tab,
    String? containerId,
    int limit = defaultItemLimit,
  }) async {
    final boundedLimit = limit.clamp(1, 200);
    switch (tab) {
      case 'favorites':
        return _rowsToItems(
          app.library.collectionRows(),
          containerId: null,
          limit: boundedLimit,
        );
      case 'playlists':
        if (containerId != null && containerId.isNotEmpty) {
          return _rowsToItems(
            app.library.collectionRows(playlistId: containerId),
            containerId: containerId,
            limit: boundedLimit,
          );
        }
        return _playlistsToItems(boundedLimit);
      case 'songs':
        return _songsToItems(boundedLimit);
      case 'queue':
        return _queueToItems(boundedLimit);
      default:
        return const [];
    }
  }

  Future<List<MediaBrowseItem>> _playlistsToItems(int limit) async {
    final playlists = app.library.playlists().take(limit).toList();
    final items = <MediaBrowseItem>[];
    for (final playlist in playlists) {
      String? cover = playlist.cover;
      if (cover == null || cover.isEmpty) {
        final rows = app.library.collectionRows(playlistId: playlist.id);
        for (final row in rows) {
          final art = row.song.artwork;
          if (art != null && art.isNotEmpty) {
            cover = art;
            break;
          }
        }
      }
      final art = await _artworkDescriptor(cover);
      items.add(
        MediaBrowseItem(
          id: playlist.id,
          title: playlist.name,
          subtitle: '${playlist.count} 首歌曲',
          kind: 'playlist',
          containerId: playlist.id,
          artworkUrl: art.url,
          artworkFile: art.filePath,
          artworkHeaders: art.headers,
          itemCount: playlist.count,
        ),
      );
    }
    return items;
  }

  Future<List<MediaBrowseItem>> _rowsToItems(
    List<LibraryRow> rows, {
    required String? containerId,
    required int limit,
  }) async {
    final playable = rows.where(app.canQueueRow).take(limit).toList();
    final currentSongId = _currentSongId();
    final currentMemberId = app.playback.queue.current?.value.playlistMemberId;
    final items = <MediaBrowseItem>[];
    for (var i = 0; i < playable.length; i++) {
      final row = playable[i];
      final art = await _artworkDescriptor(row.song.artwork);
      final isPlaying =
          (row.member != null && row.member!.id == currentMemberId) ||
          (row.member == null &&
              currentSongId != null &&
              row.song.id == currentSongId);
      items.add(
        MediaBrowseItem(
          id: row.id,
          title: row.song.title,
          subtitle: _artistText(row.song.artists),
          kind: 'track',
          containerId: containerId,
          artworkUrl: art.url,
          artworkFile: art.filePath,
          artworkHeaders: art.headers,
          isPlaying: isPlaying,
          index: i,
        ),
      );
    }
    return items;
  }

  Future<List<MediaBrowseItem>> _songsToItems(int limit) async {
    final songs = app.library.managedSongs(limit: limit);
    final currentSongId = _currentSongId();
    final items = <MediaBrowseItem>[];
    for (var i = 0; i < songs.length; i++) {
      final song = songs[i];
      final art = await _artworkDescriptor(song.artwork);
      items.add(
        MediaBrowseItem(
          id: song.id,
          title: song.title,
          subtitle: _artistText(song.artists),
          kind: 'track',
          artworkUrl: art.url,
          artworkFile: art.filePath,
          artworkHeaders: art.headers,
          isPlaying: currentSongId != null && song.id == currentSongId,
          index: i,
        ),
      );
    }
    return items;
  }

  Future<List<MediaBrowseItem>> _queueToItems(int limit) async {
    final entries = app.playback.queue.items;
    final currentIndex = app.playback.queue.currentIndex;
    final currentId = app.playback.queue.currentId;
    // Keep a window around the current track when the queue exceeds limit.
    var startOffset = 0;
    if (entries.length > limit && currentIndex >= 0) {
      startOffset = (currentIndex - 10).clamp(0, entries.length - limit);
    }
    final slice = entries.skip(startOffset).take(limit).toList();
    final items = <MediaBrowseItem>[];
    for (var i = 0; i < slice.length; i++) {
      final entry = slice[i];
      final item = entry.value;
      final artists = item.artists.isNotEmpty
          ? item.artists
          : (item.entry?.artists ?? const <String>[]);
      final subtitle = artists.isNotEmpty
          ? artists.join(' / ')
          : (item.entry?.uploader ?? 'BiLiMusic');
      final art = await _artworkDescriptor(item.artwork ?? item.entry?.artwork);
      items.add(
        MediaBrowseItem(
          id: entry.id,
          title: item.title,
          subtitle: subtitle,
          kind: 'queue_item',
          artworkUrl: art.url,
          artworkFile: art.filePath,
          artworkHeaders: art.headers,
          isPlaying: entry.id == currentId,
          index: startOffset + i,
        ),
      );
    }
    return items;
  }

  Future<bool> play({
    required String tab,
    String? containerId,
    String? itemId,
    int? index,
    bool shuffle = false,
  }) async {
    switch (tab) {
      case 'favorites':
        return _playCollection(
          playlistId: null,
          title: '我喜欢的音乐',
          itemId: itemId,
          index: index,
          shuffle: shuffle,
        );
      case 'playlists':
        if (containerId == null || containerId.isEmpty) return false;
        final playlist = app.library
            .playlists()
            .where((p) => p.id == containerId)
            .firstOrNull;
        return _playCollection(
          playlistId: containerId,
          title: playlist?.name ?? '歌单',
          itemId: itemId,
          index: index,
          shuffle: shuffle,
        );
      case 'songs':
        return _playManagedSongs(
          itemId: itemId,
          index: index,
          shuffle: shuffle,
        );
      case 'queue':
        final items = app.playback.queue.items;
        if (items.isEmpty) return false;
        String? targetId = itemId;
        if ((targetId == null || targetId.isEmpty) && shuffle) {
          targetId = items[_random.nextInt(items.length)].id;
        } else if ((targetId == null || targetId.isEmpty) &&
            index != null &&
            index >= 0 &&
            index < items.length) {
          targetId = items[index].id;
        }
        targetId ??= app.playback.queue.currentId ?? items.first.id;
        final previousMode = app.playback.queue.mode;
        if (shuffle && previousMode != PlayMode.shuffle) {
          app.playback.setMode(PlayMode.shuffle);
        }
        final started = await app.playback.select(targetId, play: true);
        if (!started &&
            shuffle &&
            previousMode != PlayMode.shuffle &&
            app.playback.queue.mode == PlayMode.shuffle) {
          app.playback.setMode(previousMode);
        }
        return started;
      default:
        return false;
    }
  }

  Future<bool> _playCollection({
    required String? playlistId,
    required String title,
    String? itemId,
    int? index,
    required bool shuffle,
  }) async {
    final rows = app.library
        .collectionRows(playlistId: playlistId)
        .where(app.canQueueRow)
        .toList();
    if (rows.isEmpty) return false;
    var start = 0;
    if (itemId != null && itemId.isNotEmpty) {
      final matched = rows.indexWhere((row) => row.id == itemId);
      if (matched < 0) return false;
      start = matched;
    } else if (shuffle) {
      start = _random.nextInt(rows.length);
    } else if (index != null && index >= 0 && index < rows.length) {
      start = index;
    }
    final occurrences = rows
        .map(
          (row) => (
            songId: row.song.id,
            memberId: row.member?.id,
            pinnedVersionId: row.member?.pinnedVersionId,
          ),
        )
        .toList(growable: false);
    final previousMode = app.playback.queue.mode;
    if (shuffle && previousMode != PlayMode.shuffle) {
      app.playback.setMode(PlayMode.shuffle);
    }
    final started = await app.playback.playPlaylist(
      occurrences,
      title: title,
      query: '',
      sort: 'manual',
      start: start,
    );
    if (!started &&
        shuffle &&
        previousMode != PlayMode.shuffle &&
        app.playback.queue.mode == PlayMode.shuffle) {
      app.playback.setMode(previousMode);
    }
    return started;
  }

  Future<bool> _playManagedSongs({
    String? itemId,
    int? index,
    required bool shuffle,
  }) async {
    final songs = app.library.managedSongs(limit: 500);
    if (songs.isEmpty) return false;
    var start = 0;
    if (itemId != null && itemId.isNotEmpty) {
      final matched = songs.indexWhere((song) => song.id == itemId);
      if (matched < 0) return false;
      start = matched;
    } else if (shuffle) {
      start = _random.nextInt(songs.length);
    } else if (index != null && index >= 0 && index < songs.length) {
      start = index;
    }
    final occurrences = songs
        .map(
          (song) => (
            songId: song.id,
            memberId: null as String?,
            pinnedVersionId: null as String?,
          ),
        )
        .toList(growable: false);
    final previousMode = app.playback.queue.mode;
    if (shuffle && previousMode != PlayMode.shuffle) {
      app.playback.setMode(PlayMode.shuffle);
    }
    final started = await app.playback.playPlaylist(
      occurrences,
      title: '歌库',
      query: '',
      sort: 'title',
      start: start,
    );
    if (!started &&
        shuffle &&
        previousMode != PlayMode.shuffle &&
        app.playback.queue.mode == PlayMode.shuffle) {
      app.playback.setMode(previousMode);
    }
    return started;
  }

  MediaNowPlayingState nowPlayingState() {
    final player = app.playback;
    final current = player.queue.current?.value;
    final committed = player.committed;
    final hasItem = current != null || committed != null;
    final songId = _currentSongId();
    final entry = committed?.entry ?? current?.entry;
    final canFavorite = songId != null || entry != null;
    final isFavorite = songId != null
        ? app.library.isFavorite(songId)
        : (entry != null && app.library.isSourceFavorite(entry.ref));
    final artists = player.artists;
    return MediaNowPlayingState(
      hasItem: hasItem,
      isPlaying: player.playing || (player.preparing && player.wantsPlaying),
      isFavorite: isFavorite,
      canFavorite: canFavorite,
      playMode: player.queue.mode,
      queueCount: player.queue.items.length,
      title: hasItem ? player.title : null,
      artist: hasItem
          ? (artists.isNotEmpty
                ? artists.join(' / ')
                : (entry?.uploader ?? 'BiLiMusic'))
          : null,
    );
  }

  Future<MediaNowPlayingState> toggleCurrentFavorite() async {
    final songId = _currentSongId();
    if (songId != null && app.library.song(songId) != null) {
      app.library.setFavorite(songId, !app.library.isFavorite(songId));
      app.changed();
      return nowPlayingState();
    }
    final entry =
        app.playback.committed?.entry ??
        app.playback.queue.current?.value.entry;
    if (entry != null) {
      await app.toggleFavorite(entry);
    }
    return nowPlayingState();
  }

  MediaNowPlayingState cyclePlayMode() {
    final current = app.playback.queue.mode;
    final currentIndex = _carPlayPlayModeCycle.indexOf(current);
    final next =
        _carPlayPlayModeCycle[(currentIndex + 1) %
            _carPlayPlayModeCycle.length];
    app.playback.setMode(next);
    return nowPlayingState();
  }

  Future<String?> resolveArtworkFile(String rawUrl) async {
    final normalized = sizedArtworkUrl(rawUrl, pixelSize: 200);
    if (normalized == null || normalized.isEmpty) return null;
    return ArtworkDiskCache.ensureCachedFilePath(
      normalized,
      headers: artworkRequestHeaders(normalized),
    );
  }

  String? _currentSongId() {
    final current = app.playback.queue.current?.value;
    if (current?.songId != null) {
      return app.library.resolveSongId(current!.songId!);
    }
    final entry = app.playback.committed?.entry ?? current?.entry;
    if (entry == null) return null;
    final songId = app.library.versionForRef(entry.ref)?.songId;
    return songId == null ? null : app.library.resolveSongId(songId);
  }

  String _artistText(List<String> artists) =>
      artists.isNotEmpty ? artists.join(' / ') : 'BiLiMusic';

  Future<({String? url, String? filePath, Map<String, String>? headers})>
  _artworkDescriptor(String? raw) async {
    if (raw == null || raw.trim().isEmpty) {
      return (url: null, filePath: null, headers: null);
    }
    final normalized = sizedArtworkUrl(raw, pixelSize: 200);
    if (normalized == null || normalized.isEmpty) {
      return (url: null, filePath: null, headers: null);
    }
    if (normalized.startsWith('data:image/')) {
      final path = await ArtworkDiskCache.ensureCachedFilePath(normalized);
      return (url: null, filePath: path, headers: null);
    }
    final cached = await ArtworkDiskCache.cachedFilePath(normalized);
    final uri = Uri.tryParse(normalized);
    final isRemote =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    return (
      url: isRemote ? normalized : null,
      filePath: cached,
      headers: isRemote ? artworkRequestHeaders(normalized) : null,
    );
  }
}
