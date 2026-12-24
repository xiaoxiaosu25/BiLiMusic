import 'dart:convert';

import 'package:studio_music_sources/studio_music_sources.dart';

class LibraryException implements Exception {
  const LibraryException(this.message);
  final String message;
  @override
  String toString() => message;
}

const songContentKinds = {'single', 'medley', 'collection', 'unknown'};

void validateVersionPerformers(Object? value) {
  if (value == null) return;
  if (value is! List ||
      value.length > 100 ||
      value.any(
        (performer) =>
            performer is! String ||
            performer.length > 500 ||
            performer.contains('\u0000'),
      )) {
    throw const LibraryException('演唱者资料无效');
  }
}

class LibrarySong {
  LibrarySong(this.data);
  final Map<String, dynamic> data;
  String get id => data['id'] as String;
  String get sourceTitle => data['title'] as String;
  List<String> get sourceArtists =>
      (data['artists'] as List? ?? []).cast<String>();
  String? get sourceArtwork => data['artwork'] as String?;
  Map<String, dynamic>? get desktopCatalog => data['desktopCatalog'] is Map
      ? Map<String, dynamic>.from(data['desktopCatalog'] as Map)
      : null;
  bool fieldProtected(String field) =>
      data['fields'] is Map &&
      (data['fields'] as Map)[field] is Map &&
      ((data['fields'] as Map)[field] as Map)['protected'] == true;
  CatalogueSong? get displayCatalogue {
    final selection = desktopCatalog;
    if (selection?['state'] != 'matched' || selection?['record'] is! Map) {
      return null;
    }
    final record = Map<String, dynamic>.from(selection!['record'] as Map);
    try {
      return CatalogueSong.fromJson({
        ...record,
        if (record['sourceUrl'] == null && record['url'] is String)
          'sourceUrl': record['url'],
        if (record['durationMs'] == null && record['durationSeconds'] is num)
          'durationMs': ((record['durationSeconds'] as num) * 1000).round(),
      });
    } catch (_) {
      return null;
    }
  }

  String get contentKind => data['contentKind'] as String? ?? 'single';
  String get title => !fieldProtected('title')
      ? displayCatalogue?.title ?? sourceTitle
      : sourceTitle;
  List<String> get artists => !fieldProtected('artists')
      ? displayCatalogue?.artists ?? sourceArtists
      : sourceArtists;
  String? get artwork => !fieldProtected('artwork')
      ? displayCatalogue?.artwork ?? sourceArtwork
      : sourceArtwork;
  String? get defaultVersionId => data['defaultVersionId'] as String?;
}

class LibraryVersion {
  LibraryVersion(this.data);
  final Map<String, dynamic> data;
  String get id => data['id'] as String;
  String get songId => data['songId'] as String;
  String get label => data['label'] as String? ?? '';
  String get kind => data['kind'] as String? ?? 'other';
  List<String> get performers =>
      (data['performers'] as List? ?? []).cast<String>();
  String get provider => (data['ref'] as Map)['provider'] as String;
  Map<String, dynamic> get reference =>
      Map<String, dynamic>.from(data['ref'] as Map);
  bool get supported => reference['provider'] == 'bilibili';
  String get sourceKey =>
      '${reference['provider']}:${reference['id']}:${reference['part'] ?? ''}';
  SourceRef get ref => SourceRef.fromJson(reference);
  MediaEntry? get entry {
    if (!supported) return null;
    final facts = Map<String, dynamic>.from(data['facts'] as Map);
    return MediaEntry(
      ref: ref,
      title: facts['title'] as String,
      artists: (facts['artists'] as List? ?? []).cast<String>(),
      artwork: facts['artwork'] as String?,
      uploader: facts['uploader'] as String?,
      uploaderId: facts['uploaderId'] as String?,
      duration: Duration(
        milliseconds: ((facts['durationSeconds'] as num? ?? 0) * 1000).round(),
      ),
    );
  }
}

class LibraryPlaylist {
  const LibraryPlaylist({
    required this.id,
    required this.name,
    this.cover,
    this.count = 0,
  });
  final String id;
  final String name;
  final String? cover;
  final int count;
}

class PlaylistMember {
  const PlaylistMember({
    required this.id,
    required this.songId,
    required this.position,
    this.pinnedVersionId,
  });
  final String id;
  final String songId;
  final int position;
  final String? pinnedVersionId;
}

class LibrarySelection {
  const LibrarySelection({
    this.songId,
    this.pinnedVersionId,
    this.entry,
    this.catalogue,
  });
  final String? songId;
  final String? pinnedVersionId;
  final MediaEntry? entry;
  final CatalogueSong? catalogue;
}

class LibraryRow {
  LibraryRow({
    required this.id,
    required this.song,
    required this.position,
    required this.addedAt,
    required this.favorite,
    required this.versionCount,
    this.member,
    this.chosenVersion,
  });
  final String id;
  final LibrarySong song;
  final int position;
  final int addedAt;
  final bool favorite;
  final int versionCount;
  final PlaylistMember? member;
  final LibraryVersion? chosenVersion;
  late final String titleSortKey = song.title.toLowerCase();
  late final String artistSortKey = song.artists.join(' / ').toLowerCase();
  late final String searchText = '${song.title} ${song.artists.join(' ')}'
      .toLowerCase();
}

enum LibrarySort {
  manual('自定义顺序'),
  title('歌曲名称'),
  artist('歌手'),
  newest('最近加入');

  const LibrarySort(this.label);
  final String label;
}

/// Navigation context is local to this running client, separate from the library.
class LibraryViewState {
  String query = '';
  LibrarySort sort = LibrarySort.manual;
  double scrollOffset = 0;
  String? focusedRow;
  bool searchFocused = false;
}

class SavedLyrics {
  const SavedLyrics({
    required this.refKey,
    required this.text,
    this.translation,
    this.offsetMs = 0,
    this.provider = '用户导入',
    this.updatedAt = 0,
    this.candidateId,
  });
  final String refKey;
  final String text;
  final String? translation;
  final int offsetMs;
  final String provider;
  final int updatedAt;
  final String? candidateId;
  Map<String, dynamic> toJson() => {
    'refKey': refKey,
    'text': text,
    'translation': translation,
    'offsetMs': offsetMs,
    'provider': provider,
    'updatedAt': updatedAt,
    if (candidateId != null) 'candidateId': candidateId,
  };
  factory SavedLyrics.fromJson(Map<String, dynamic> value) => SavedLyrics(
    refKey: value['refKey'] as String,
    text: value['text'] as String,
    translation: value['translation'] as String?,
    offsetMs: value['offsetMs'] as int? ?? 0,
    provider: value['provider'] as String? ?? '用户导入',
    updatedAt: value['updatedAt'] as int? ?? 0,
    candidateId: value['candidateId'] as String?,
  );
}

class ImportPreview {
  ImportPreview({
    required this.document,
    required this.revision,
    required this.replace,
    required this.before,
    required this.after,
    this.conflicts = const [],
    this.retainedSyncIds = const [],
    this.impact = const [],
  }) : expiresAt = DateTime.now().millisecondsSinceEpoch + 300000,
       _approvedDocument = jsonEncode(document);
  final Map<String, dynamic> document;
  final int revision;
  final bool replace;
  final Map<String, int> before;
  final Map<String, int> after;
  final List<String> conflicts;
  final List<String> retainedSyncIds;
  final List<String> impact;
  final int expiresAt;
  final String _approvedDocument;
  bool get unchanged => jsonEncode(document) == _approvedDocument;
  bool get canCommit => conflicts.isEmpty;
}
