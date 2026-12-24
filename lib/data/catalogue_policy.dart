import 'dart:convert';

import 'package:studio_music_sources/studio_music_sources.dart';

import 'models.dart';

final alternateCatalogue = RegExp(
  r'\b(?:live|remix|remaster(?:ed)?|instrumental|karaoke|cover|acoustic)\b|现场|演唱会|混音|重制|伴奏|翻唱|不插电',
  caseSensitive: false,
);
final collectionCatalogue = RegExp(
  r'合集|串烧|精选集|歌单|盘点|\b(?:medley|playlist|compilation|mashup)\b',
  caseSensitive: false,
);

final _technicalPrefix = RegExp(r'^(?:【([^【】]+)】|\[([^\[\]]+)\])\s*');
final _technicalTag = RegExp(
  r'^(?:hi[- ]?res|4k|8k|1080p|2160p|无损(?:音质)?|高音质|超清|高清|官方(?:mv)?|mv|live|现场|录音室)(?:[\s·|/,-]*(?:修复|版|音质|中字|字幕))*$',
  caseSensitive: false,
);
final _descriptiveTag = RegExp(
  r'歌词|字幕|完整版|纯享版|伴奏|混剪|剪辑|\b(?:official\s+(?:music\s+)?(?:video|mv|audio)|music\s+video|lyrics?|subtitles?|audio\s+only)\b|[。！？!?；;]',
  caseSensitive: false,
);

String _cleanPart(String value) => value
    .trim()
    .replaceAll(RegExp(r'^[\s|｜·:：—–-]+|[\s|｜·:：—–-]+$'), '')
    .trim();

List<String>? _artistList(String value) {
  final artists = value
      .split(RegExp(r'\s+[&/]\s+|、|，'))
      .map(_cleanPart)
      .where((v) => v.isNotEmpty)
      .toList();
  if (artists.isEmpty || artists.length > 8) return null;
  final valid = artists.every(
    (name) =>
        name.length <= 80 &&
        !_technicalTag.hasMatch(name) &&
        !_descriptiveTag.hasMatch(name) &&
        !RegExp(
          r'[《》「」【】“”"'
          "'"
          r'‘’]|\d{3,}|https?:/',
        ).hasMatch(name),
  );
  return valid ? artists.toSet().toList() : null;
}

({List<({String? title, List<String>? artists})> patches, bool ambiguous})
parseBilibiliSongTitle(String input, [List<String> knownArtists = const []]) {
  var value = input.trim();
  for (var i = 0; i < 4; i++) {
    final prefix = _technicalPrefix.firstMatch(value);
    if (prefix == null) break;
    final tag = prefix[1] ?? prefix[2] ?? '';
    if (!_technicalTag.hasMatch(tag)) break;
    value = value.substring(prefix[0]!.length);
  }
  final quoted = RegExp(r'《([^《》]{1,200})》').allMatches(value).toList();
  if (quoted.length > 1) return (patches: const [], ambiguous: true);
  if (quoted.length == 1) {
    final match = quoted.single;
    final title = match[1]!.trim();
    final suffix = value.substring(match.end);
    final left = _cleanPart(value.substring(0, match.start));
    final right = _cleanPart(suffix);
    final rightIsTechnical = right.isNotEmpty && _technicalTag.hasMatch(right);
    final artists = knownArtists.isNotEmpty
        ? [...knownArtists]
        : (right.isEmpty || rightIsTechnical) && left.isNotEmpty
        ? _artistList(left)
        : left.isEmpty &&
              right.isNotEmpty &&
              RegExp(r'^\s*[|｜·:：—–-]').hasMatch(suffix)
        ? _artistList(right)
        : null;
    return (
      patches: title.isEmpty ? const [] : [(title: title, artists: artists)],
      ambiguous:
          (left.isNotEmpty || (right.isNotEmpty && !rightIsTechnical)) &&
          (artists == null || artists.isEmpty),
    );
  }
  final pair = value.split(RegExp(r'\s+[-–—]\s+')).map(_cleanPart).toList();
  if (pair.length != 2 ||
      pair.any((part) => part.isEmpty || part.length > 200)) {
    return (
      patches: knownArtists.isNotEmpty
          ? [
              (title: null, artists: [...knownArtists]),
            ]
          : const [],
      ambiguous: false,
    );
  }
  if (knownArtists.isNotEmpty) {
    bool matches(String part) =>
        knownArtists.any((artist) => artist == part) ||
        knownArtists.join(' / ') == part;
    if (matches(pair[0]) != matches(pair[1])) {
      return (
        patches: [
          (
            title: matches(pair[0]) ? pair[1] : pair[0],
            artists: [...knownArtists],
          ),
        ],
        ambiguous: false,
      );
    }
    return (
      patches: [
        (title: null, artists: [...knownArtists]),
      ],
      ambiguous: true,
    );
  }
  return (
    patches: [
      for (var index = 0; index < 2; index++)
        if (_artistList(pair[index]) case final artists?)
          (title: pair[1 - index], artists: artists),
    ],
    ambiguous: true,
  );
}

String _stripStudioSuffix(String value) => value
    .trim()
    .replaceFirst(
      RegExp(
        r'\s*[（(【\[](?:官方)?(?:MV|录音室版|原版|studio(?: version)?)[）)】\]]\s*$',
        caseSensitive: false,
      ),
      '',
    )
    .trim();

({String title, List<String> artists})? catalogueQuery(
  LibrarySong song, {
  List<LibraryVersion> versions = const [],
}) {
  if (['medley', 'collection'].contains(song.data['contentKind']) ||
      collectionCatalogue.hasMatch(song.sourceTitle) ||
      alternateCatalogue.hasMatch(song.sourceTitle)) {
    return null;
  }
  final inputs = [
    (title: song.sourceTitle, artists: song.sourceArtists),
    for (final version in versions.take(20))
      if (version.entry != null)
        (title: version.entry!.title, artists: version.entry!.artists),
  ];
  final queries = <({String title, List<String> artists})>[];
  for (final input in inputs) {
    if (collectionCatalogue.hasMatch(input.title) ||
        alternateCatalogue.hasMatch(input.title)) {
      continue;
    }
    final parsed = parseBilibiliSongTitle(input.title, input.artists);
    final patch = !parsed.ambiguous && parsed.patches.length == 1
        ? parsed.patches.single
        : null;
    final title = _stripStudioSuffix(patch?.title ?? input.title);
    final artists = patch?.artists ?? input.artists;
    if (title.isNotEmpty &&
        artists.isNotEmpty &&
        [title, ...artists].join(' ').length <= 200) {
      queries.add((title: title, artists: [...artists]));
    }
  }
  if (queries.isEmpty) return null;
  return queries.first;
}

const _catalogueArtistAliases = {'周杰倫': '周杰伦', '周傑倫': '周杰伦', 'jaychou': '周杰伦'};

String _catalogueArtistKey(String value) {
  final key = normalizeSongText(value);
  return _catalogueArtistAliases[key] ?? key;
}

Set<String> _artistVariants(String value) {
  final trimmed = value.trim();
  final variants = <String>{_catalogueArtistKey(trimmed)};
  final paren = RegExp(r'^(.+?)[（(]([^()（）]+)[）)]$').firstMatch(trimmed);
  if (paren != null) {
    final outer = _catalogueArtistKey(paren[1]!);
    final inner = _catalogueArtistKey(paren[2]!);
    if (outer.isNotEmpty) variants.add(outer);
    if (inner.isNotEmpty) variants.add(inner);
  }
  variants.remove('');
  return variants;
}

bool _artistsCompatible(
  List<String> candidateArtists,
  List<String> queryArtists,
) {
  if (candidateArtists.isEmpty || queryArtists.isEmpty) return false;
  final candidateKeys = candidateArtists.map(_artistVariants).toList();
  final queryKeys = queryArtists.map(_artistVariants).toList();
  bool allCovered(List<Set<String>> a, List<Set<String>> b) =>
      a.every((variants) => b.any((other) => other.any(variants.contains)));
  return candidateArtists.length == queryArtists.length &&
      allCovered(candidateKeys, queryKeys) &&
      allCovered(queryKeys, candidateKeys);
}

CatalogueSong? clearCatalogueMatch(
  ({String title, List<String> artists}) query,
  List<CatalogueSong> candidates,
) {
  final exact = candidates
      .where(
        (candidate) =>
            candidate.provider == 'netease' &&
            !alternateCatalogue.hasMatch(
              '${candidate.title} ${candidate.album ?? ''}',
            ) &&
            normalizeSongText(candidate.title) ==
                normalizeSongText(query.title) &&
            _artistsCompatible(candidate.artists, query.artists),
      )
      .toList();
  return exact.length == 1 ? exact.single : null;
}

List<({String title, List<String> artists})> playbackCoverQueries(
  String rawTitle,
  List<String> rawArtists, {
  String? uploader,
}) {
  if (collectionCatalogue.hasMatch(rawTitle) ||
      alternateCatalogue.hasMatch(rawTitle)) {
    return const [];
  }
  final results = <({String title, List<String> artists})>[];
  final seen = <String>{};
  void add(String title, List<String> artists) {
    final cleanedTitle = _stripStudioSuffix(title);
    final cleanedArtists = artists
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList();
    if (cleanedTitle.isEmpty ||
        [cleanedTitle, ...cleanedArtists].join(' ').length > 200) {
      return;
    }
    final key = jsonEncode([cleanedTitle, cleanedArtists]);
    if (seen.add(key)) {
      results.add((title: cleanedTitle, artists: cleanedArtists));
    }
  }

  final parsedWithArtists = parseBilibiliSongTitle(rawTitle, rawArtists);
  for (final patch in parsedWithArtists.patches) {
    if (patch.title != null && patch.title!.trim().isNotEmpty) {
      add(patch.title!, patch.artists ?? rawArtists);
    }
  }
  if (rawArtists.isNotEmpty) {
    add(rawTitle, rawArtists);
  }
  if (rawArtists.isEmpty ||
      (uploader != null &&
          rawArtists.length == 1 &&
          _catalogueArtistKey(rawArtists.single) ==
              _catalogueArtistKey(uploader))) {
    final parsedWithoutUploader = parseBilibiliSongTitle(rawTitle);
    for (final patch in parsedWithoutUploader.patches) {
      if (patch.title != null &&
          patch.title!.trim().isNotEmpty &&
          patch.artists != null &&
          patch.artists!.isNotEmpty) {
        add(patch.title!, patch.artists!);
      }
    }
    final plain = _stripStudioSuffix(
      parsedWithoutUploader.patches.isEmpty
          ? rawTitle
          : (parsedWithoutUploader.patches.first.title ?? rawTitle),
    );
    if (plain.isNotEmpty &&
        plain.length <= 40 &&
        !_descriptiveTag.hasMatch(plain) &&
        !plain.contains(' - ')) {
      add(plain, const []);
    }
  }
  return results;
}

CatalogueSong? pickPlaybackCoverMatch(
  ({String title, List<String> artists}) query,
  List<CatalogueSong> candidates,
) {
  final targetTitle = normalizeSongText(_stripStudioSuffix(query.title));
  if (targetTitle.isEmpty) return null;
  final matching = candidates.where((candidate) {
    if (candidate.provider != 'netease' ||
        candidate.artwork == null ||
        candidate.artwork!.isEmpty) {
      return false;
    }
    if (alternateCatalogue.hasMatch(
      '${candidate.title} ${candidate.album ?? ''}',
    )) {
      return false;
    }
    if (normalizeSongText(_stripStudioSuffix(candidate.title)) != targetTitle) {
      return false;
    }
    if (query.artists.isNotEmpty) {
      return _artistsCompatible(candidate.artists, query.artists);
    }
    return candidate.artists.isNotEmpty;
  }).toList();
  if (matching.isEmpty) return null;
  if (query.artists.isEmpty) {
    final firstArtists = matching.first.artists;
    final singleArtistGroup = matching.every(
      (candidate) => _artistsCompatible(candidate.artists, firstArtists),
    );
    if (!singleArtistGroup) return null;
  }
  for (final candidate in matching) {
    if (candidate.album != null && candidate.album!.isNotEmpty) {
      return candidate;
    }
  }
  return matching.first;
}

class OrganizationCandidate {
  OrganizationCandidate(
    this.id,
    Map<String, dynamic> patch,
    List<String> evidence,
  ) : _patch = jsonEncode(patch),
      evidence = List.unmodifiable(evidence);
  final String id;
  final String _patch;
  Map<String, dynamic> get patch =>
      Map<String, dynamic>.from(jsonDecode(_patch) as Map);
  final List<String> evidence;
}

class OrganizationPreview {
  OrganizationPreview(
    this.songId,
    this.revision,
    List<OrganizationCandidate> candidates,
    List<String> warnings,
  ) : candidates = List.unmodifiable(candidates),
      warnings = List.unmodifiable(warnings),
      expiresAt = DateTime.now().millisecondsSinceEpoch + 300000;
  final String songId;
  final int revision, expiresAt;
  final List<OrganizationCandidate> candidates;
  final List<String> warnings;
}

OrganizationPreview organizationPreview(
  LibrarySong song,
  List<LibraryVersion> versions,
  int revision,
) {
  final candidates = <OrganizationCandidate>[];
  final warnings = <String>[];
  final identities = <String>{};
  void add(Map<String, dynamic> proposed, List<String> evidence) {
    final patch = <String, dynamic>{};
    for (final field in ['title', 'artists']) {
      if (song.fieldProtected(field) || !proposed.containsKey(field)) continue;
      final old = field == 'title' ? song.sourceTitle : song.sourceArtists;
      if (jsonEncode(old) != jsonEncode(proposed[field])) {
        patch[field] = proposed[field];
      }
    }
    if (patch.isNotEmpty && identities.add(jsonEncode(patch))) {
      candidates.add(
        OrganizationCandidate(
          'suggestion-${candidates.length + 1}',
          patch,
          evidence,
        ),
      );
    }
  }

  if (['medley', 'collection'].contains(song.contentKind)) {
    warnings.add('这首资料已标为合集或串烧，请保留独立身份并手动核对。');
  } else {
    final catalog = song.displayCatalogue;
    if (catalog != null) {
      add(
        {'title': catalog.title, 'artists': catalog.artists},
        [
          '网易云目录 ${catalog.id}：${catalog.title} · ${catalog.artists.join(' / ')}${catalog.album == null ? '' : ' · ${catalog.album}'}',
        ],
      );
    }
    for (final version in versions.take(20)) {
      final entry = version.entry;
      if (entry == null) continue;
      if (collectionCatalogue.hasMatch(entry.title)) {
        warnings.add('部分来源标题包含合集或串烧信息，已跳过提取；不会拆分或合并歌曲。');
        continue;
      }
      final parsed = parseBilibiliSongTitle(entry.title, entry.artists);
      if (parsed.ambiguous) {
        warnings.add('来源标题分隔可能有歧义，请核对歌名和演唱者后采用。');
      }
      for (final patch in parsed.patches) {
        add(
          {
            if (patch.title != null) 'title': patch.title,
            if (patch.artists != null && patch.artists!.isNotEmpty)
              'artists': patch.artists,
          },
          [
            patch.title != null
                ? '来源标题提取：${entry.title}'
                : '来源歌手资料：${patch.artists!.join(' / ')}',
            '确切来源：${entry.ref.key}',
          ],
        );
      }
    }
  }
  if (song.fieldProtected('title') || song.fieldProtected('artists')) {
    warnings.add('人工保护字段不进入建议。');
  }
  return OrganizationPreview(
    song.id,
    revision,
    candidates,
    warnings.toSet().toList(),
  );
}
