import 'dart:math';

import 'package:studio_music_sources/studio_music_sources.dart';

import 'discovery_draw.dart';
import 'search_policy.dart';

const chartChoices = <String, Map<String, String>>{
  'netease': {'hot': '热歌榜', 'new': '新歌榜', 'rising': '飙升榜'},
  'qq': {'hot': '热歌榜'},
  'apple': {'hot': '中国大陆', 'global': '全球'},
  'tme': {'hot': '由你榜'},
  'soda': {'hot': '热歌榜', 'new': '新歌榜'},
  'shazam': {'hot': '全球'},
};

typedef ChartAppearance = ({String title, int rank});

class ChartPick {
  ChartPick(this.song, Iterable<ChartAppearance> appearances)
    : appearances = List.unmodifiable(appearances);

  final CatalogueSong song;
  final List<ChartAppearance> appearances;
  String get titleKey {
    final normalized = normalizeSongText(song.title);
    return normalized.isEmpty ? song.title.trim().toLowerCase() : normalized;
  }

  String get key {
    if (song.artists.every((artist) => artist.trim().isEmpty)) {
      return '$titleKey|${song.provider}:${song.id}';
    }
    return preferredKey(song.title, song.artists);
  }

  Map<String, dynamic> toJson() => {
    'song': song.toJson(),
    'appearances': [
      for (final entry in appearances)
        {'title': entry.title, 'rank': entry.rank},
    ],
  };

  factory ChartPick.fromJson(Map<String, dynamic> json) => ChartPick(
    CatalogueSong.fromJson(Map<String, dynamic>.from(json['song'] as Map)),
    (json['appearances'] as List).map(
      (raw) => (title: raw['title'] as String, rank: raw['rank'] as int),
    ),
  );
}

List<ChartPick> drawFromCharts(
  Iterable<MusicChart> charts,
  Map<String, DiscoveryDrawHistory> history, {
  required Random random,
  required DateTime now,
  int count = 12,
}) {
  final candidates = <String, ChartPick>{};
  for (final chart in charts) {
    for (final (index, song) in chart.songs.indexed) {
      final appearance = (title: chart.title, rank: song.rank ?? index + 1);
      final pick = ChartPick(song, [appearance]);
      if (pick.titleKey.isEmpty) continue;
      final existing = candidates[pick.key];
      candidates[pick.key] = existing == null
          ? pick
          : ChartPick(existing.song.artwork == null ? song : existing.song, {
              ...existing.appearances,
              appearance,
            });
    }
  }

  return drawDiscoveryBatch(
    candidates.values,
    history,
    keyOf: (pick) => pick.key,
    uniqueKeyOf: (pick) => pick.titleKey,
    random: random,
    now: now,
    count: count,
  );
}
