import 'package:studio_music_sources/studio_music_sources.dart';

import 'lyric_script.dart';

enum SearchRule { allow, requested, manual }

const partitionLabels = {
  'original': '原创音乐',
  'mv': 'MV',
  'radio': '电台·歌单',
  'other': '音乐综合',
  'live': '音乐现场',
  'fan': '乐迷饭拍',
  'cover': '翻唱',
  'perform': '演奏',
  'vocaloid': 'VOCALOID',
  'ai': 'AI音乐',
  'tutorial': '音乐教学',
  'commentary': '乐评盘点',
  'nonmusic': '非音乐分区',
  'unknown': '分区未知',
};
const versionLabels = {
  'live': '现场／饭拍',
  'cover': '翻唱',
  'perform': '演奏／纯音乐',
  'ai': 'AI版本',
  'accompaniment': '伴奏',
  'remix': '混音／Remix',
  'compilation': '合集／串烧',
  'speed': '变速版本',
};
const versionTerms = {
  'live': ['现场', '現場', 'live', '演唱会', '演唱會', '饭拍', '飯拍'],
  'cover': ['翻唱', 'cover'],
  'perform': ['演奏', '纯音乐', 'instrumental'],
  'ai': ['AI翻唱', 'AI音乐', 'AI版', 'AI cover'],
  'accompaniment': ['伴奏', '卡拉OK', 'karaoke'],
  'remix': ['remix', '混音', 'DJ版'],
  'compilation': [
    '串烧',
    '串燒',
    '合集',
    '混剪',
    '歌单',
    '歌單',
    'medley',
    'mashup',
    'compilation',
  ],
  'speed': [
    '加速',
    '降速',
    '慢速',
    '变速',
    '變速',
    '倍速',
    'sped up',
    'speed up',
    'slowed',
    'nightcore',
  ],
};
const _legacy = {
  3: 'other',
  28: 'original',
  29: 'live',
  30: 'vocaloid',
  31: 'cover',
  54: 'other',
  59: 'perform',
  130: 'other',
  193: 'mv',
  194: 'other',
  243: 'commentary',
  244: 'tutorial',
  265: 'ai',
  266: 'fan',
  267: 'radio',
};
const _current = {
  1003: 'other',
  2016: 'original',
  2017: 'mv',
  2018: 'live',
  2019: 'fan',
  2020: 'cover',
  2021: 'perform',
  2022: 'vocaloid',
  2023: 'ai',
  2024: 'radio',
  2025: 'tutorial',
  2026: 'commentary',
  2027: 'other',
};
String searchPartition(MediaEntry entry) => entry.boardV2 != null
    ? _current[entry.boardV2] ?? 'nonmusic'
    : entry.board != null
    ? _current[entry.board] ?? _legacy[entry.board] ?? 'nonmusic'
    : 'unknown';

class SearchConfig {
  const SearchConfig({
    this.filterByDefault = true,
    this.strictMatch = true,
    this.partitions = const {
      'original': SearchRule.allow,
      'mv': SearchRule.allow,
      'radio': SearchRule.allow,
      'other': SearchRule.allow,
      'live': SearchRule.requested,
      'fan': SearchRule.requested,
      'cover': SearchRule.requested,
      'perform': SearchRule.requested,
      'vocaloid': SearchRule.requested,
      'ai': SearchRule.requested,
      'tutorial': SearchRule.manual,
      'commentary': SearchRule.manual,
      'nonmusic': SearchRule.manual,
      'unknown': SearchRule.manual,
    },
    this.versions = const {
      'live': SearchRule.requested,
      'cover': SearchRule.requested,
      'perform': SearchRule.requested,
      'ai': SearchRule.requested,
      'accompaniment': SearchRule.requested,
      'remix': SearchRule.requested,
      'compilation': SearchRule.requested,
      'speed': SearchRule.requested,
    },
    this.exclude = const ['教程', '教学', '解说', '乐评', '盘点'],
  });
  final bool filterByDefault, strictMatch;
  final Map<String, SearchRule> partitions, versions;
  final List<String> exclude;
  Map<String, dynamic> toJson() => {
    'filterByDefault': filterByDefault,
    'strictMatch': strictMatch,
    'partitions': partitions.map((key, rule) => MapEntry(key, rule.name)),
    'versions': versions.map((key, rule) => MapEntry(key, rule.name)),
    'exclude': exclude,
  };
  factory SearchConfig.fromJson(Map<String, dynamic> value) {
    final defaults = const SearchConfig();
    Map<String, SearchRule> rules(String key, Map<String, SearchRule> base) =>
        Map.unmodifiable({
          for (final entry in base.entries)
            entry.key: (value[key] as Map?)?[entry.key] is String
                ? SearchRule.values.byName(
                    (value[key] as Map)[entry.key] as String,
                  )
                : entry.value,
        });
    return SearchConfig(
      filterByDefault: value['filterByDefault'] as bool? ?? true,
      strictMatch: value['strictMatch'] as bool? ?? true,
      partitions: rules('partitions', defaults.partitions),
      versions: rules('versions', defaults.versions),
      exclude: List<String>.unmodifiable(
        value['exclude'] as List? ?? defaults.exclude,
      ),
    );
  }
}

final _asciiTerm = RegExp(r'^[a-z ]+$', caseSensitive: false);

class _SearchTerm {
  _SearchTerm(this.label)
    : lower = label.toLowerCase(),
      initial = label.isEmpty ? '' : label[0].toLowerCase(),
      regex = _asciiTerm.hasMatch(label)
          ? RegExp(
              '(?:^|[^a-z0-9])${RegExp.escape(label).replaceAll(' ', r'[\s_-]*')}(?=\$|[^a-z0-9])',
              caseSensitive: false,
            )
          : null;

  final String label, lower, initial;
  final RegExp? regex;

  bool matches(String text, String lowerText) {
    final pattern = regex;
    if (pattern == null) return lowerText.contains(lower);
    // Most Chinese titles have no Latin version tags. Skip the boundary
    // expression when even the first letter of the tag is absent.
    return (initial == ' ' || lowerText.contains(initial)) &&
        pattern.hasMatch(text);
  }
}

final _versionMatchers = {
  for (final entry in versionTerms.entries)
    entry.key: entry.value.map(_SearchTerm.new).toList(growable: false),
};
const _impliedVersions = {
  'live': 'live',
  'fan': 'live',
  'cover': 'cover',
  'perform': 'perform',
  'ai': 'ai',
};

/// Reuse keyword and preference matching work across a batch of results.
class SearchFilter {
  SearchFilter(this.config, this.query)
    : _excluded = config.exclude.map(_SearchTerm.new).toList(growable: false) {
    final lowerQuery = query.toLowerCase();
    _requestedVersions = {
      for (final entry in _versionMatchers.entries)
        if (entry.value.any((term) => term.matches(query, lowerQuery)))
          entry.key,
    };
  }

  final SearchConfig config;
  final String query;
  final List<_SearchTerm> _excluded;
  late final Set<String> _requestedVersions;

  bool allows(MediaEntry entry) => _reasons(entry).isEmpty;
  List<String> reasons(MediaEntry entry) =>
      _reasons(entry).toSet().toList(growable: false);

  Iterable<String> _reasons(MediaEntry entry) sync* {
    final partition = searchPartition(entry);
    final rule = config.partitions[partition]!;
    final implied = _impliedVersions[partition];
    final requested = implied == null
        ? query.contains(partitionLabels[partition]!)
        : _requestedVersions.contains(implied);
    if (entry.ref.provider == 'bilibili' &&
        (rule == SearchRule.manual ||
            rule == SearchRule.requested && !requested)) {
      yield partitionLabels[partition]!;
    }
    final title = entry.title;
    final lowerTitle = title.toLowerCase();
    for (final version in _versionMatchers.entries) {
      final policy = config.versions[version.key] ?? SearchRule.requested;
      if (policy != SearchRule.allow &&
          (policy == SearchRule.manual ||
              !_requestedVersions.contains(version.key)) &&
          version.value.any((term) => term.matches(title, lowerTitle))) {
        yield versionLabels[version.key]!;
      }
    }
    for (final term in _excluded) {
      if (term.matches(title, lowerTitle)) yield '排除词：${term.label}';
    }
  }
}

List<String> searchFilterReasons(
  MediaEntry entry,
  SearchConfig config,
  String query,
) => SearchFilter(config, query).reasons(entry);

List<String> automaticMatchReasons(
  MediaEntry entry,
  SearchConfig config,
  CatalogueSong song,
) => AutomaticSelection(config, song).assess(entry).reasons;

String _foldForSongMatching(String text) {
  if (LyricScriptConverter.containsJapaneseKana(text)) return text;
  // Preserve the title equivalence used before the OpenCC table update.
  return LyricScriptConverter.convertText(
    text,
    'simplified',
    skipJapanese: false,
  ).replaceAll('著', '着');
}

/// This is deliberately separate from the user's ordered search page.
class AutomaticSelection {
  AutomaticSelection(this.config, this.song)
    : _filter = SearchFilter(config, _foldForSongMatching(song.title)),
      _identity = SongIdentity(
        song.title,
        artists: song.artists,
        duration: song.duration,
        fold: _foldForSongMatching,
        aliases: const {
          '周杰伦': ['Jay Chou'],
          'jaychou': ['周杰伦'],
          '邓紫棋': ['G.E.M.', 'G.E.M.邓紫棋'],
          'gem邓紫棋': ['邓紫棋', 'G.E.M.'],
          '林俊杰': ['JJ Lin'],
          'jjlin': ['林俊杰'],
        },
      );
  final CatalogueSong song;
  final SearchConfig config;
  final SearchFilter _filter;
  final SongIdentity _identity;
  static final _official = RegExp(r'官方|\bofficial\b', caseSensitive: false);
  static final _recording = RegExp(r'录音棚|音响播放|外放|试听|修复版|重制版');
  static final _faster = RegExp(r'加速|\b(?:spee?d[\s_-]*up|nightcore)\b');
  static final _slower = RegExp(r'慢速|降速|\bslowed\b');
  static (bool, bool) _speed(String lower) =>
      (_faster.hasMatch(lower), _slower.hasMatch(lower));
  late final _requestedSpeed = _speed(_filter.query.toLowerCase());

  ({List<String> reasons, int score}) assess(MediaEntry entry) {
    final title = _foldForSongMatching(entry.title);
    final lower = title.toLowerCase();
    final identity = _identity.evaluate(entry);
    final reasons = _filter.reasons(entry).toList();
    if (config.strictMatch) reasons.addAll(identity.reasons);
    final partition = searchPartition(entry);
    final versions = {
      ?_impliedVersions[partition],
      for (final item in _versionMatchers.entries)
        if (item.value.any((term) => term.matches(title, lower))) item.key,
    };
    final requested = _filter._requestedVersions;
    if (!versions.containsAll(requested)) reasons.add('缺少指定版本');
    if (requested.contains('speed') &&
        _requestedSpeed != (false, false) &&
        _speed(lower) != _requestedSpeed) {
      reasons.add('变速方向不符');
    }
    // Sorting rewards positive evidence. Ties keep the original source order.
    var score = identity.credited * 10 + (identity.exact ? 12 : 0);
    if (identity.reasons.isNotEmpty) score -= 50;
    if (_official.hasMatch(title)) score += 16;
    if (_recording.hasMatch(title)) score -= 18;
    if (partition == 'mv' || partition == 'original') score += 6;
    if (entry.ref.exact) score += 2;
    score -= versions.difference(requested).length * 24;
    final duration = song.duration;
    if (duration != null &&
        duration > Duration.zero &&
        entry.duration > Duration.zero) {
      final delta = (entry.duration - duration).abs().inSeconds;
      score += 16 - delta.clamp(0, 32);
    }
    return (reasons: reasons, score: score);
  }

  List<MediaEntry> rank(List<MediaEntry> page) {
    final eligible = <({MediaEntry entry, int score, int index})>[];
    final seen = <String>{};
    for (final (index, entry) in page.indexed) {
      final result = assess(entry);
      if (result.reasons.isEmpty && seen.add(entry.ref.key)) {
        eligible.add((entry: entry, score: result.score, index: index));
      }
    }
    eligible.sort(
      (a, b) => a.score == b.score
          ? a.index.compareTo(b.index)
          : b.score.compareTo(a.score),
    );
    return eligible.map((value) => value.entry).toList(growable: false);
  }

  /// A search result identifies a video, not necessarily its intended part.
  /// Only use artist evidence from an already matched parent for bare labels.
  MediaEntry choosePart(MediaEntry video, MediaEntry parent) {
    if (video.parts.length <= 1) return video;
    final parts = <MediaEntry>[];
    for (final part in video.parts) {
      if (!part.ref.exact || part.ref.bvid != video.ref.bvid) continue;
      parts.add(
        MediaEntry(
          ref: part.ref,
          title: part.title,
          artists: part.artists.isNotEmpty
              ? part.artists
              : parent.artists.isNotEmpty
              ? parent.artists
              : song.artists,
          duration: part.duration,
          board: parent.board,
          boardV2: parent.boardV2,
        ),
      );
    }
    final ranked = rank(parts);
    if (ranked.isEmpty ||
        ranked.length > 1 &&
            assess(ranked[0]).score == assess(ranked[1]).score) {
      throw const SourceException('needs-selection', '无法确定歌曲对应的分 P，请手动选择版本');
    }
    return video.selectPart(ranked.first.ref.cid!);
  }
}

String preferredKey(String title, List<String> artists) =>
    '${normalizeSongText(title)}|${(artists.map(normalizeSongText).toSet().toList()..sort()).join('/')}';

Iterable<String> preferredMatchKeys(String title, List<String> artists) => {
  preferredKey(title, artists),
  preferredKey([...artists, title].join(' '), artists),
  preferredKey([...artists, title].join(' '), []),
  preferredKey([title, ...artists].join(' '), artists),
  preferredKey([title, ...artists].join(' '), []),
  preferredKey(title, []),
};
