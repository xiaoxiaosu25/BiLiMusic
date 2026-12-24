class SourceException implements Exception {
  const SourceException(this.kind, this.message, {this.code, this.retryAfter});
  final String kind;
  final String message;
  final int? code;
  final Duration? retryAfter;
  @override
  String toString() => message;
}

class SourceRef {
  const SourceRef(this.bvid, {this.cid}) : provider = 'bilibili';
  const SourceRef.youtube(this.bvid) : provider = 'youtube', cid = null;
  final String provider;
  final String bvid;
  final String? cid;
  String get id => bvid;
  bool get exact => provider == 'youtube' || cid != null;
  String get key => '$provider:$bvid:${cid ?? ''}';
  bool get isValid => provider == 'youtube'
      ? RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(bvid) && cid == null
      : RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(bvid) &&
            (cid == null || RegExp(r'^[1-9]\d{0,19}$').hasMatch(cid!));
  Map<String, dynamic> toJson() => {
    'provider': provider,
    'kind': 'video',
    'id': bvid,
    if (cid != null) 'part': cid,
  };
  factory SourceRef.fromJson(Map<String, dynamic> json) {
    if (!['bilibili', 'youtube'].contains(json['provider']) ||
        json['kind'] != 'video' ||
        json['id'] is! String) {
      throw const SourceException('unsupported', '当前客户端暂未启用这个来源');
    }
    if (json['part'] != null && json['part'] is! String) {
      throw const SourceException('invalid-input', '分 P 身份类型无效');
    }
    final ref = json['provider'] == 'youtube'
        ? SourceRef.youtube(json['id'] as String)
        : SourceRef(json['id'] as String, cid: json['part'] as String?);
    if (ref.provider == 'youtube' && json['part'] != null) {
      throw const SourceException('invalid-input', 'YouTube 视频不能包含 B站分 P 身份');
    }
    if (!ref.isValid) {
      throw const SourceException('invalid-input', '视频或分 P 身份无效');
    }
    return ref;
  }
  @override
  bool operator ==(Object other) => other is SourceRef && key == other.key;
  @override
  int get hashCode => key.hashCode;
}

class MediaEntry {
  const MediaEntry({
    required this.ref,
    required this.title,
    this.videoTitle,
    this.artwork,
    this.uploader,
    this.uploaderId,
    this.duration = Duration.zero,
    this.aid,
    this.parts = const [],
    this.artists = const [],
    this.publishedAt,
    this.playCount,
    this.board,
    this.boardV2,
    this.boardName,
    this.boardNameV2,
    this.tags = const [],
  });
  final SourceRef ref;
  final String title;
  final String? videoTitle;
  final String? artwork;
  final String? uploader;
  final String? uploaderId;
  final Duration duration;
  final String? aid;
  final List<MediaEntry> parts;
  final List<String> artists;
  final DateTime? publishedAt;
  final int? playCount;
  final int? board;
  final int? boardV2;
  final String? boardName, boardNameV2;
  final List<String> tags;
  String get sourceUrl => ref.provider == 'youtube'
      ? 'https://www.youtube.com/watch?v=${ref.id}'
      : 'https://www.bilibili.com/video/${ref.bvid}';
  MediaEntry withTitle(
    String value, {
    List<String>? singers,
    String? artwork,
  }) => MediaEntry(
    ref: ref,
    title: value,
    videoTitle: videoTitle,
    artwork: artwork ?? this.artwork,
    uploader: uploader,
    uploaderId: uploaderId,
    duration: duration,
    aid: aid,
    parts: parts,
    artists: singers ?? artists,
    publishedAt: publishedAt,
    playCount: playCount,
    board: board,
    boardV2: boardV2,
    boardName: boardName,
    boardNameV2: boardNameV2,
    tags: tags,
  );
  MediaEntry detached({bool includeParts = true}) => MediaEntry(
    ref: ref,
    title: title,
    videoTitle: videoTitle,
    artwork: artwork,
    uploader: uploader,
    uploaderId: uploaderId,
    duration: duration,
    aid: aid,
    parts: includeParts
        ? parts.map((part) => part.detached()).toList()
        : const [],
    artists: [...artists],
    publishedAt: publishedAt,
    playCount: playCount,
    board: board,
    boardV2: boardV2,
    boardName: boardName,
    boardNameV2: boardNameV2,
    tags: [...tags],
  );

  /// Project one exact part from this video snapshot, without another read.
  MediaEntry selectPart(String cid, {bool includeParts = true}) {
    final selected = parts.isEmpty && ref.cid == cid
        ? this
        : parts
              .where((part) => part.ref.bvid == ref.bvid && part.ref.cid == cid)
              .firstOrNull;
    if (selected == null) {
      throw const SourceException('not-found', '指定分 P 已不存在');
    }
    return MediaEntry(
      ref: selected.ref,
      title: selected.title,
      videoTitle: selected.videoTitle,
      artwork: artwork,
      uploader: uploader,
      uploaderId: uploaderId,
      duration: selected.duration,
      aid: aid,
      parts: includeParts ? parts : const [],
      artists: artists,
      publishedAt: publishedAt,
      playCount: playCount,
      board: board,
      boardV2: boardV2,
      boardName: boardName,
      boardNameV2: boardNameV2,
      tags: tags,
    ).detached(includeParts: includeParts);
  }

  Map<String, dynamic> toJson() => {
    'ref': ref.toJson(),
    'title': title,
    if (videoTitle != null) 'videoTitle': videoTitle,
    if (artwork != null) 'artwork': artwork,
    if (uploader != null) 'uploader': uploader,
    if (uploaderId != null) 'uploaderId': uploaderId,
    'durationSeconds': duration.inMilliseconds / 1000,
    if (aid != null) 'aid': aid,
    'artists': artists,
    if (board != null) 'board': board,
    if (boardV2 != null) 'boardV2': boardV2,
    if (boardName != null) 'boardName': boardName,
    if (boardNameV2 != null) 'boardNameV2': boardNameV2,
    if (tags.isNotEmpty) 'tags': tags,
    if (publishedAt != null) 'publishedAt': publishedAt!.millisecondsSinceEpoch,
    if (playCount != null) 'playCount': playCount,
  };
  factory MediaEntry.fromJson(Map<String, dynamic> data) => MediaEntry(
    ref: SourceRef.fromJson(Map<String, dynamic>.from(data['ref'] as Map)),
    title: data['title'] as String,
    videoTitle: data['videoTitle'] as String?,
    artwork: data['artwork'] as String?,
    uploader: data['uploader'] as String?,
    uploaderId: data['uploaderId'] as String?,
    duration: Duration(
      milliseconds: ((data['durationSeconds'] as num? ?? 0) * 1000).round(),
    ),
    aid: data['aid'] as String?,
    artists: (data['artists'] as List? ?? []).cast<String>(),
    board: data['board'] as int?,
    boardV2: data['boardV2'] as int?,
    boardName: data['boardName'] as String?,
    boardNameV2: data['boardNameV2'] as String?,
    tags: (data['tags'] as List? ?? []).cast<String>(),
    playCount: data['playCount'] as int?,
    publishedAt: data['publishedAt'] is int
        ? DateTime.fromMillisecondsSinceEpoch(data['publishedAt'] as int)
        : null,
  );
}

class SourcePage<T> {
  const SourcePage(
    this.items, {
    this.total = 0,
    this.page = 1,
    this.pageSize = 30,
    this.more,
    this.nextCursor,
  });
  final List<T> items;
  final int total;
  final int page;
  final int pageSize;
  final bool? more;
  final String? nextCursor;
  bool get hasMore => more ?? total > page * pageSize;
}

enum AudioQuality { automatic, compatible, dataSaver }

class AudioTrack {
  const AudioTrack({
    required this.id,
    required this.codec,
    required this.mimeType,
    required this.bitrate,
    required this.url,
    this.alternatives = const [],
    this.sampleRate,
    this.bitDepth,
    this.channels,
  });
  final String id;
  final String codec;
  final String mimeType;
  final int bitrate;
  final String url;
  final List<String> alternatives;
  final int? sampleRate;
  final int? bitDepth;
  final int? channels;
  bool get lossless =>
      codec.toLowerCase().contains('flac') ||
      codec.toLowerCase().contains('alac');
  String get label =>
      '${lossless
          ? '无损'
          : codec.startsWith('mp4a')
          ? 'AAC'
          : codec.toUpperCase()} · ${(bitrate / 1000).round()} kbps';
}

AudioTrack selectAudioTrack(
  List<AudioTrack> tracks,
  AudioQuality quality, {
  String? formatId,
}) {
  if (tracks.isEmpty) {
    throw const SourceException('unsupported', '这个版本没有可用的独立音轨');
  }
  if (formatId != null) {
    return tracks.firstWhere(
      (track) => track.id == formatId,
      orElse: () => throw const SourceException('not-found', '指定音轨已不可用，请重新选择'),
    );
  }
  final ranked = [...tracks]..sort((a, b) => b.bitrate.compareTo(a.bitrate));
  if (quality == AudioQuality.automatic) {
    final lossless = ranked.where((track) => track.lossless);
    if (lossless.isNotEmpty) return lossless.first;
  }
  final compatible = ranked
      .where(
        (track) =>
            track.codec.startsWith('mp4a') || track.codec.contains('opus'),
      )
      .toList();
  if (compatible.isEmpty) {
    throw const SourceException('unsupported', '来源未提供兼容音轨，可以手动选择其他格式');
  }
  return quality == AudioQuality.dataSaver ? compatible.last : compatible.first;
}

class PreparedAudio {
  const PreparedAudio(
    this.entry,
    this.track, {
    required this.headers,
    this.expiresAt,
  });
  final MediaEntry entry;
  final AudioTrack track;
  final Map<String, String> headers;
  final DateTime? expiresAt;
}

class Creator {
  const Creator(
    this.id,
    this.name, {
    this.avatar,
    this.description = '',
    this.fans = 0,
    this.provider = 'bilibili',
  });
  final String id;
  final String name;
  final String? avatar;
  final String description;
  final int fans;
  final String provider;
  String get key => provider == 'bilibili' ? id : '$provider:$id';
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'avatar': avatar,
    'description': description,
    'fans': fans,
    if (provider != 'bilibili') 'provider': provider,
  };
  factory Creator.fromJson(Map<String, dynamic> value) => Creator(
    value['id'] as String,
    value['name'] as String,
    avatar: value['avatar'] as String?,
    description: value['description'] as String? ?? '',
    fans: value['fans'] as int? ?? 0,
    provider: value['provider'] as String? ?? 'bilibili',
  );
}

class SourceComment {
  const SourceComment(
    this.id,
    this.author,
    this.text, {
    this.likes = 0,
    this.children = const [],
    this.authorId,
    this.avatar,
    this.publishedAt,
    this.publishedText,
    this.replyCount = 0,
    this.pinned = false,
    this.replyCursor,
  });
  final String id;
  final String author;
  final String text;
  final int likes;
  final List<SourceComment> children;
  final String? authorId;
  final String? avatar;
  final DateTime? publishedAt;
  final String? publishedText;
  final int replyCount;
  final bool pinned;
  final String? replyCursor;
}

class VideoCollection {
  const VideoCollection({
    required this.id,
    required this.creatorId,
    required this.title,
    required this.kind,
    this.artwork,
    this.count = 0,
    this.provider = 'bilibili',
  });
  final String id;
  final String creatorId;
  final String title;
  final String kind;
  final String? artwork;
  final int count;
  final String provider;
  String get key => '$provider:$kind:$id';
}

class FavoriteFolder {
  const FavoriteFolder(this.id, this.title, this.count, {this.private = false});
  final String id;
  final String title;
  final int count;
  final bool private;
}

class FavoriteResource {
  const FavoriteResource({
    required this.aid,
    required this.title,
    this.bvid,
    this.available = true,
    this.video = true,
  });
  final String aid, title;
  final String? bvid;
  final bool available, video;
  String get identity => 'bilibili:resource:$aid';
}

class FavoriteSnapshot {
  const FavoriteSnapshot(
    this.resources, {
    required this.total,
    required this.complete,
  });
  final List<FavoriteResource> resources;
  final int total;
  final bool complete;
}

class AccountInfo {
  const AccountInfo(this.id, this.name, this.avatar);
  final String id;
  final String name;
  final String? avatar;
}

class QrChallenge {
  const QrChallenge(this.key, this.url);
  final String key;
  final String url;
}

class QrPoll {
  const QrPoll(this.status, {this.cookie});
  final String status;
  final String? cookie;
}

class CatalogueSong {
  const CatalogueSong({
    required this.id,
    required this.provider,
    required this.title,
    this.artists = const [],
    this.artwork,
    this.duration,
    this.directEntry,
    this.rank,
    this.album,
    this.sourceUrl,
  });
  final String id;
  final String provider;
  final String title;
  final List<String> artists;
  final String? artwork;
  final Duration? duration;
  final MediaEntry? directEntry;
  final int? rank;
  final String? album;
  final String? sourceUrl;
  Map<String, dynamic> toJson() => {
    'id': id,
    'provider': provider,
    'title': title,
    'artists': artists,
    if (artwork != null) 'artwork': artwork,
    if (duration != null) 'durationMs': duration!.inMilliseconds,
    if (directEntry != null) 'entry': directEntry!.toJson(),
    if (rank != null) 'rank': rank,
    if (album != null) 'album': album,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
  };
  factory CatalogueSong.fromJson(Map<String, dynamic> value) => CatalogueSong(
    id: value['id'] as String,
    provider: value['provider'] as String,
    title: value['title'] as String,
    artists: (value['artists'] as List? ?? []).cast<String>(),
    artwork: value['artwork'] as String?,
    rank: value['rank'] as int?,
    album: value['album'] as String?,
    sourceUrl: value['sourceUrl'] as String?,
    duration: value['durationMs'] is int
        ? Duration(milliseconds: value['durationMs'] as int)
        : null,
    directEntry: value['entry'] is Map
        ? MediaEntry.fromJson(Map<String, dynamic>.from(value['entry'] as Map))
        : null,
  );
}

class ChartPeriod {
  const ChartPeriod(this.id, this.number, this.publishedAt);
  final String id;
  final int number;
  final DateTime publishedAt;
  Map<String, dynamic> toJson() => {
    'id': id,
    'number': number,
    'publishedAt': publishedAt.millisecondsSinceEpoch,
  };
  factory ChartPeriod.fromJson(Map<String, dynamic> value) => ChartPeriod(
    value['id'] as String,
    value['number'] as int,
    DateTime.fromMillisecondsSinceEpoch(value['publishedAt'] as int),
  );
}

DateTime nextChartRefresh(
  DateTime now,
  DateTime? updatedAt, [
  String cadence = 'daily',
]) {
  final interval = cadence == 'weekly'
      ? const Duration(days: 7)
      : const Duration(days: 1);
  final next = updatedAt != null && !updatedAt.isAfter(now)
      ? updatedAt.add(interval)
      : now.add(interval);
  return next.isAfter(now) ? next : now.add(const Duration(hours: 1));
}

class MusicChart {
  const MusicChart({
    required this.provider,
    required this.title,
    required this.songs,
    required this.sourceUrl,
    required this.fetchedAt,
    this.artwork,
    this.updatedAt,
    this.refreshAfter,
    this.updateFrequency,
    this.period,
    this.periods = const [],
    this.partial = false,
  });
  final String provider;
  final String title;
  final List<CatalogueSong> songs;
  final String sourceUrl;
  final DateTime fetchedAt;
  final String? artwork;
  final DateTime? updatedAt;
  final DateTime? refreshAfter;
  final String? updateFrequency;
  final ChartPeriod? period;
  final List<ChartPeriod> periods;
  final bool partial;
  Map<String, dynamic> toJson() => {
    'provider': provider,
    'title': title,
    'sourceUrl': sourceUrl,
    'fetchedAt': fetchedAt.millisecondsSinceEpoch,
    if (artwork != null) 'artwork': artwork,
    if (updatedAt != null) 'updatedAt': updatedAt!.millisecondsSinceEpoch,
    if (refreshAfter != null)
      'refreshAfter': refreshAfter!.millisecondsSinceEpoch,
    if (updateFrequency != null) 'updateFrequency': updateFrequency,
    if (partial) 'partial': true,
    'songs': songs.map((song) => song.toJson()).toList(),
    if (period != null) 'period': period!.toJson(),
    'periods': periods.map((period) => period.toJson()).toList(),
  };
  factory MusicChart.fromJson(Map<String, dynamic> value) {
    if ((value['songs'] as List).length > 5000 ||
        (value['periods'] as List? ?? []).length > 300 ||
        ![
          'netease',
          'qq',
          'apple',
          'bilibili',
          'soda',
          'shazam',
          'tme',
        ].contains(value['provider'])) {
      throw const SourceException('invalid-input', '榜单缓存无效');
    }
    return MusicChart(
      provider: value['provider'] as String,
      partial: value['partial'] == true,
      title: value['title'] as String,
      sourceUrl: value['sourceUrl'] as String,
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(value['fetchedAt'] as int),
      artwork: value['artwork'] as String?,
      updatedAt: value['updatedAt'] is int
          ? DateTime.fromMillisecondsSinceEpoch(value['updatedAt'] as int)
          : null,
      refreshAfter: value['refreshAfter'] is int
          ? DateTime.fromMillisecondsSinceEpoch(value['refreshAfter'] as int)
          : null,
      updateFrequency: value['updateFrequency'] as String?,
      songs: (value['songs'] as List)
          .map(
            (raw) =>
                CatalogueSong.fromJson(Map<String, dynamic>.from(raw as Map)),
          )
          .toList(),
      period: value['period'] is Map
          ? ChartPeriod.fromJson(
              Map<String, dynamic>.from(value['period'] as Map),
            )
          : null,
      periods: (value['periods'] as List? ?? [])
          .map(
            (raw) =>
                ChartPeriod.fromJson(Map<String, dynamic>.from(raw as Map)),
          )
          .toList(),
    );
  }
}

class PublicListRef {
  const PublicListRef(this.kind, this.id, this.creatorId);
  final String kind, id, creatorId;
  String get key => '$kind:$creatorId:$id';
}

class PublicListRow {
  const PublicListRow({
    required this.ordinal,
    required this.title,
    this.ref,
    this.entry,
    this.error,
  });
  final int ordinal;
  final String title;
  final SourceRef? ref;
  final MediaEntry? entry;
  final SourceException? error;
}

class PublicListPreview {
  const PublicListPreview({
    required this.reference,
    required this.title,
    required this.rows,
    this.incomplete = false,
    this.issue,
  });
  final PublicListRef reference;
  final String title;
  final List<PublicListRow> rows;
  final bool incomplete;
  final SourceException? issue;
}

class ExternalPlaylistRef {
  const ExternalPlaylistRef(this.provider, this.id, {this.sourceUrl});
  final String provider;
  final String id;
  final String? sourceUrl;
  String get key => '$provider:$id';
  @override
  bool operator ==(Object other) =>
      other is ExternalPlaylistRef && key == other.key;
  @override
  int get hashCode => key.hashCode;
}

class CataloguePlaylistCategory {
  const CataloguePlaylistCategory({
    required this.id,
    required this.name,
    this.group,
    this.hot = false,
  });
  final String id;
  final String name;
  final String? group;
  final bool hot;
}

class CataloguePlaylistSummary {
  const CataloguePlaylistSummary({
    required this.id,
    required this.provider,
    required this.title,
    this.artwork,
    this.creator,
    this.description = '',
    this.trackCount = 0,
    this.playCount,
    this.tags = const [],
    this.sourceUrl,
    this.updatedAt,
  });
  final String id;
  final String provider;
  final String title;
  final String? artwork;
  final String? creator;
  final String description;
  final int trackCount;
  final int? playCount;
  final List<String> tags;
  final String? sourceUrl;
  final DateTime? updatedAt;
  String get key => '$provider:$id';
  ExternalPlaylistRef get ref =>
      ExternalPlaylistRef(provider, id, sourceUrl: sourceUrl);
}

class CataloguePlaylistDetail {
  const CataloguePlaylistDetail({
    required this.summary,
    required this.songs,
    this.trackIds = const [],
    this.hasMore = false,
    this.nextOffset = 0,
  });
  final CataloguePlaylistSummary summary;
  final List<CatalogueSong> songs;
  final List<String> trackIds;
  final bool hasMore;
  final int nextOffset;
}
