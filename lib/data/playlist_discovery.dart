import 'dart:math';

import 'package:studio_music_sources/studio_music_sources.dart';

import 'discovery_draw.dart';

String formatPlaylistOrigin(
  String provider, {
  String mode = 'recommend',
  String? categoryName,
  bool fromSearch = false,
  bool fromShare = false,
}) {
  final platform = switch (provider) {
    'netease' => '网易云',
    'qq' => 'QQ 音乐',
    'apple' => 'Apple',
    _ => provider,
  };
  if (fromShare) return '$platform · 分享链接';
  if (fromSearch) return '$platform · 搜索';
  final cat = categoryName?.trim() ?? '';
  final hasCategory = cat.isNotEmpty && cat != '全部' && cat != '10000000';
  final suffix = switch (mode) {
    'highquality' => hasCategory ? '$cat精品' : '精品歌单',
    'hot' => hasCategory ? '$cat热门' : '热门歌单',
    'new' => hasCategory ? '$cat最新' : '最新歌单',
    _ => hasCategory ? '$cat推荐' : '官方推荐',
  };
  return '$platform · $suffix';
}

int qualityTierForMode(String mode, {bool fromSearch = false, bool fromShare = false}) {
  if (fromShare) return 2;
  if (fromSearch) return 0;
  return switch (mode) {
    'highquality' => 3,
    'recommend' => 2,
    'hot' => 1,
    _ => 0,
  };
}

class CachedExternalPlaylist {
  const CachedExternalPlaylist({
    required this.summary,
    required this.origin,
    this.quality = 0,
    this.bookmarked = false,
    required this.fetchedAt,
    this.lastOpenedAt,
  });

  final CataloguePlaylistSummary summary;
  final String origin;
  final int quality;
  final bool bookmarked;
  final DateTime fetchedAt;
  final DateTime? lastOpenedAt;

  String get key => summary.key;
  String get provider => summary.provider;
  String get id => summary.id;
  ExternalPlaylistRef get ref => summary.ref;

  CachedExternalPlaylist copyWith({
    CataloguePlaylistSummary? summary,
    String? origin,
    int? quality,
    bool? bookmarked,
    DateTime? fetchedAt,
    DateTime? lastOpenedAt,
  }) => CachedExternalPlaylist(
    summary: summary ?? this.summary,
    origin: origin ?? this.origin,
    quality: quality ?? this.quality,
    bookmarked: bookmarked ?? this.bookmarked,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
  );

  Map<String, dynamic> toDataJson() => {
    'id': summary.id,
    'provider': summary.provider,
    'title': summary.title,
    if (summary.artwork != null) 'artwork': summary.artwork,
    if (summary.creator != null) 'creator': summary.creator,
    if (summary.description.isNotEmpty) 'description': summary.description,
    'trackCount': summary.trackCount,
    if (summary.playCount != null) 'playCount': summary.playCount,
    if (summary.tags.isNotEmpty) 'tags': summary.tags,
    if (summary.sourceUrl != null) 'sourceUrl': summary.sourceUrl,
    if (summary.updatedAt != null)
      'updatedAt': summary.updatedAt!.millisecondsSinceEpoch,
  };

  factory CachedExternalPlaylist.fromRow(
    Map<String, Object?> row,
    Map<String, dynamic> data,
  ) {
    final playCount = row['play_count'] as int? ?? 0;
    final opened = row['last_opened_at'] as int? ?? 0;
    return CachedExternalPlaylist(
      summary: CataloguePlaylistSummary(
        id: row['playlist_id'] as String,
        provider: row['provider'] as String,
        title: row['title'] as String,
        artwork: data['artwork'] as String?,
        creator: (row['creator'] as String).isEmpty
            ? null
            : row['creator'] as String,
        description: data['description'] as String? ?? '',
        trackCount: row['track_count'] as int? ?? 0,
        playCount: playCount > 0 ? playCount : null,
        tags: (data['tags'] as List? ?? const []).whereType<String>().toList(),
        sourceUrl: data['sourceUrl'] as String?,
        updatedAt: data['updatedAt'] is int
            ? DateTime.fromMillisecondsSinceEpoch(data['updatedAt'] as int)
            : null,
      ),
      origin: row['origin'] as String,
      quality: row['quality'] as int? ?? 0,
      bookmarked: (row['bookmarked'] as int? ?? 0) != 0,
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(
        row['fetched_at'] as int? ?? 0,
      ),
      lastOpenedAt: opened > 0
          ? DateTime.fromMillisecondsSinceEpoch(opened)
          : null,
    );
  }
}

class PlaylistHarvestSeed {
  const PlaylistHarvestSeed({
    required this.id,
    required this.provider,
    required this.mode,
    this.category = '',
    this.categoryName = '',
    this.maxPages = 4,
  });
  final String id;
  final String provider;
  final String mode;
  final String category;
  final String categoryName;
  final int maxPages;

  String get originLabel => formatPlaylistOrigin(
    provider,
    mode: mode,
    categoryName: categoryName.isEmpty ? category : categoryName,
  );

  int get quality => qualityTierForMode(mode);
}

const playlistHarvestSeeds = <PlaylistHarvestSeed>[
  PlaylistHarvestSeed(
    id: 'netease:recommend',
    provider: 'netease',
    mode: 'recommend',
    maxPages: 1,
  ),
  PlaylistHarvestSeed(
    id: 'qq:recommend',
    provider: 'qq',
    mode: 'recommend',
    maxPages: 5,
  ),
  PlaylistHarvestSeed(
    id: 'netease:highquality',
    provider: 'netease',
    mode: 'highquality',
    maxPages: 6,
  ),
  PlaylistHarvestSeed(
    id: 'qq:hot',
    provider: 'qq',
    mode: 'hot',
    maxPages: 5,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hot',
    provider: 'netease',
    mode: 'hot',
    maxPages: 5,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hq:华语',
    provider: 'netease',
    mode: 'highquality',
    category: '华语',
    categoryName: '华语',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'qq:hot:流行',
    provider: 'qq',
    mode: 'hot',
    category: '6',
    categoryName: '流行',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hq:欧美',
    provider: 'netease',
    mode: 'highquality',
    category: '欧美',
    categoryName: '欧美',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hq:日语',
    provider: 'netease',
    mode: 'highquality',
    category: '日语',
    categoryName: '日语',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'qq:hot:轻音乐',
    provider: 'qq',
    mode: 'hot',
    category: '15',
    categoryName: '轻音乐',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hq:轻音乐',
    provider: 'netease',
    mode: 'highquality',
    category: '轻音乐',
    categoryName: '轻音乐',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hq:民谣',
    provider: 'netease',
    mode: 'highquality',
    category: '民谣',
    categoryName: '民谣',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'qq:new',
    provider: 'qq',
    mode: 'new',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hq:电子',
    provider: 'netease',
    mode: 'highquality',
    category: '电子',
    categoryName: '电子',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hot:夜晚',
    provider: 'netease',
    mode: 'hot',
    category: '夜晚',
    categoryName: '夜晚',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'qq:hot:粤语',
    provider: 'qq',
    mode: 'hot',
    category: '166',
    categoryName: '粤语',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'netease:hq:摇滚',
    provider: 'netease',
    mode: 'highquality',
    category: '摇滚',
    categoryName: '摇滚',
    maxPages: 4,
  ),
  PlaylistHarvestSeed(
    id: 'qq:hot:欧美',
    provider: 'qq',
    mode: 'hot',
    category: '167',
    categoryName: '欧美',
    maxPages: 4,
  ),
];

List<CachedExternalPlaylist> drawExternalPlaylists(
  Iterable<CachedExternalPlaylist> candidates,
  Map<String, DiscoveryDrawHistory> history, {
  required Random random,
  required DateTime now,
  int count = 24,
}) {
  return drawDiscoveryBatch<CachedExternalPlaylist>(
    candidates,
    history,
    keyOf: (item) => item.key,
    uniqueKeyOf: (item) => item.summary.title.trim().toLowerCase(),
    random: random,
    now: now,
    count: count,
  );
}
