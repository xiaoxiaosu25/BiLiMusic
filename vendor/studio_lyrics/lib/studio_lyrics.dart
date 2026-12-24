import 'dart:convert';
import 'dart:math' as math;
import 'package:dio/dio.dart';

const maxLyricsBytes = 128 * 1024;

class LyricsException implements Exception {
  const LyricsException(this.message);
  final String message;
  @override
  String toString() => message;
}

class LyricWord {
  const LyricWord(this.startMs, this.text, {this.durationMs});
  final int startMs;
  final String text;
  final int? durationMs;
}

class LyricLine {
  const LyricLine(
    this.startMs,
    this.text, {
    this.translation,
    this.words = const [],
    this.durationMs,
  });
  final int? startMs;
  final String text;
  final String? translation;
  final List<LyricWord> words;
  final int? durationMs;
}

List<LyricLine> parseLyrics(String text, {String? translation}) {
  final stamp = RegExp(r'\[(\d{1,3}):([0-5]\d)(?:[.:](\d{1,3}))?\]');
  final wordStamp = RegExp(r'<(\d{1,3}):([0-5]\d)(?:[.:](\d{1,3}))?>');
  final yrcLine = RegExp(r'^\[(\d{1,8}),(\d{1,8})\](.*)$');
  final yrcWord = RegExp(r'\((-?\d{1,8}),(\d{1,8}),-?\d+\)');
  int milliseconds(RegExpMatch match) =>
      int.parse(match.group(1)!) * 60000 +
      int.parse(match.group(2)!) * 1000 +
      int.parse(
        (match.group(3) ?? '').padRight(3, '0').isEmpty
            ? '0'
            : (match.group(3) ?? '').padRight(3, '0'),
      );
  List<LyricLine> parse(String raw) {
    if (utf8.encode(raw).length > maxLyricsBytes) {
      throw const LyricsException('歌词文件超过 128 KiB');
    }
    final rows = raw.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));
    if (rows.length > 4000) throw const LyricsException('歌词行数过多');
    final offset =
        int.tryParse(
          RegExp(
                r'^\s*\[offset:([+-]?\d{1,6})\]\s*$',
                multiLine: true,
                caseSensitive: false,
              ).firstMatch(raw)?.group(1) ??
              '',
        ) ??
        0;
    final timed = <LyricLine>[];
    final plain = <LyricLine>[];
    var expanded = 0;
    for (final row in rows) {
      if (row.length > 8192) throw const LyricsException('单行歌词过长');
      final trimmed = row.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map && decoded['t'] is num && decoded['c'] is List) {
            final metaText = (decoded['c'] as List)
                .whereType<Map>()
                .map((item) => item['tx'])
                .whereType<String>()
                .join()
                .trim();
            if (metaText.isNotEmpty) {
              expanded += utf8.encode(metaText).length;
              if (expanded > maxLyricsBytes * 2) {
                throw const LyricsException('歌词展开后过大');
              }
              timed.add(
                LyricLine(
                  ((decoded['t'] as num).round() - offset).clamp(0, 86400000),
                  metaText,
                ),
              );
            }
            continue;
          }
        } on FormatException {
          // Not a YRC JSON metadata line; fall through to standard parsing.
        }
      }
      final yrcMatch = yrcLine.firstMatch(trimmed);
      if (yrcMatch != null) {
        final lineStart = (int.parse(yrcMatch.group(1)!) - offset).clamp(
          0,
          86400000,
        );
        final lineDuration = int.parse(yrcMatch.group(2)!);
        final yrcBody = yrcMatch.group(3)!;
        final matches = yrcWord.allMatches(yrcBody).toList();
        final words = <LyricWord>[];
        for (var index = 0; index < matches.length; index++) {
          final match = matches[index];
          final end = index + 1 < matches.length
              ? matches[index + 1].start
              : yrcBody.length;
          final wordText = yrcBody.substring(match.end, end);
          if (wordText.isEmpty) continue;
          final wordStart = (int.parse(match.group(1)!) - offset).clamp(
            0,
            86400000,
          );
          final wordDuration = int.parse(match.group(2)!);
          words.add(
            LyricWord(
              wordStart,
              wordText,
              durationMs: wordDuration > 0 ? wordDuration : null,
            ),
          );
        }
        final value = words.isNotEmpty
            ? words.map((word) => word.text).join()
            : yrcBody.trim();
        expanded += utf8.encode(value).length;
        if (expanded > maxLyricsBytes * 2) {
          throw const LyricsException('歌词展开后过大');
        }
        timed.add(
          LyricLine(
            lineStart,
            value,
            words: words,
            durationMs: lineDuration > 0 ? lineDuration : null,
          ),
        );
        if (timed.length + plain.length > 4000) {
          throw const LyricsException('歌词展开行数过多');
        }
        continue;
      }
      final times = stamp.allMatches(row).toList();
      final body = row.replaceAll(stamp, '').trim();
      if (times.isEmpty &&
          RegExp(
            r'^\[[a-z][a-z0-9_-]*:.*\]$',
            caseSensitive: false,
          ).hasMatch(body)) {
        continue;
      }
      final value = body.replaceAll(wordStamp, '');
      expanded +=
          utf8.encode(value).length * (times.isEmpty ? 1 : times.length);
      if (expanded > maxLyricsBytes * 2) throw const LyricsException('歌词展开后过大');
      final wordTimes = wordStamp.allMatches(body).toList();
      final words = <LyricWord>[];
      for (var index = 0; index < wordTimes.length; index++) {
        final match = wordTimes[index];
        final end = index + 1 < wordTimes.length
            ? wordTimes[index + 1].start
            : body.length;
        words.add(
          LyricWord(
            (milliseconds(match) - offset).clamp(0, 86400000),
            body.substring(match.end, end),
          ),
        );
      }
      if (times.isEmpty) {
        if (value.isNotEmpty) plain.add(LyricLine(null, value));
      } else {
        for (final time in times) {
          timed.add(
            LyricLine(
              (milliseconds(time) - offset).clamp(0, 86400000),
              value,
              words: words,
            ),
          );
        }
      }
      if (timed.length + plain.length > 4000) {
        throw const LyricsException('歌词展开行数过多');
      }
    }
    if (timed.isEmpty) return plain;
    timed.sort((a, b) => a.startMs!.compareTo(b.startMs!));
    final result = <LyricLine>[];
    for (final line in timed) {
      if (result.isNotEmpty && result.last.startMs == line.startMs) {
        final previous = result.removeLast();
        final unchanged =
            previous.text.split('\n').contains(line.text) || line.text.isEmpty;
        final joined = unchanged
            ? previous.text
            : '${previous.text}\n${line.text}'.trim();
        final mergedWords = unchanged
            ? (previous.words.isNotEmpty ? previous.words : line.words)
            : const <LyricWord>[];
        result.add(
          LyricLine(
            previous.startMs,
            joined,
            words: mergedWords,
            durationMs: previous.durationMs ?? line.durationMs,
          ),
        );
      } else {
        result.add(line);
      }
    }
    return result;
  }

  final lines = parse(text);
  if (translation == null || translation.trim().isEmpty) return lines;
  final translated = parse(translation);
  final timedTranslations = translated
      .where((row) => row.startMs != null)
      .toList();
  final byTime = {
    for (final line in timedTranslations) line.startMs!: line.text,
  };
  String? lookupTranslation(int? startMs) {
    if (startMs == null) return null;
    final exact = byTime[startMs];
    if (exact != null) return exact;
    if (timedTranslations.isEmpty) return null;
    var low = 0;
    var high = timedTranslations.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (timedTranslations[mid].startMs! < startMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    String? best;
    var bestDelta = 151;
    for (final candidateIndex in [low - 1, low]) {
      if (candidateIndex < 0 || candidateIndex >= timedTranslations.length) {
        continue;
      }
      final candidate = timedTranslations[candidateIndex];
      final delta = (candidate.startMs! - startMs).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = candidate.text;
      }
    }
    return best;
  }

  return [
    for (var index = 0; index < lines.length; index++)
      LyricLine(
        lines[index].startMs,
        lines[index].text,
        words: lines[index].words,
        durationMs: lines[index].durationMs,
        translation:
            lines[index].startMs == null &&
                translated.every((row) => row.startMs == null)
            ? (index < translated.length ? translated[index].text : null)
            : lookupTranslation(lines[index].startMs),
      ),
  ];
}

int activeLyricLine(List<LyricLine> lines, Duration position, int offsetMs) {
  if (lines.isEmpty || lines.first.startMs == null) return -1;
  final time = position.inMilliseconds - offsetMs;
  var low = 0;
  var high = lines.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (lines[middle].startMs! <= time) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low - 1;
}

/// Real enhanced-LRC / YRC word times, or the actual line interval for plain LRC.
/// Static text has no inferred clock. Used by native long-line presentation.
double lyricLineProgress(
  LyricLine line,
  Duration position,
  int offsetMs,
  int? endMs,
) {
  final start = line.startMs;
  if (start == null) return 0;
  final resolvedEnd =
      endMs ??
      (line.durationMs != null && line.durationMs! > 0
          ? start + line.durationMs!
          : null);
  if (resolvedEnd == null || resolvedEnd <= start) return 0;
  final time = position.inMilliseconds - offsetMs;
  if (time <= start) return 0;
  if (time >= resolvedEnd) return 1;
  if (line.words.isEmpty) {
    final effectiveEnd = line.durationMs != null && line.durationMs! > 0
        ? math.min(resolvedEnd, start + line.durationMs!)
        : resolvedEnd;
    if (effectiveEnd <= start) return 1;
    return ((time - start) / (effectiveEnd - start)).clamp(0.0, 1.0);
  }
  final words = line.words;
  final total = words.fold<int>(0, (sum, word) => sum + word.text.runes.length);
  if (total == 0) return 0;
  var passed = 0.0;
  for (var i = 0; i < words.length; i++) {
    final word = words[i];
    final next = i + 1 < words.length ? words[i + 1].startMs : resolvedEnd;
    final wordEnd = word.durationMs != null && word.durationMs! > 0
        ? math.min(next, word.startMs + word.durationMs!)
        : next;
    final length = word.text.runes.length;
    if (time >= wordEnd) {
      passed += length;
    } else if (time >= word.startMs && wordEnd > word.startMs) {
      passed +=
          length *
          ((time - word.startMs) / (wordEnd - word.startMs)).clamp(0.0, 1.0);
      break;
    } else {
      break;
    }
  }
  return (passed / total).clamp(0.0, 1.0);
}

class LyricQuery {
  const LyricQuery(this.title, {this.artist = '', this.durationSeconds});
  final String title;
  final String artist;
  final double? durationSeconds;
}

LyricQuery lyricQuery(
  String title, {
  List<String> artists = const [],
  double? durationSeconds,
}) {
  final clean = title
      .replaceAll(
        RegExp(
          r'【[^】]*(?:hi[- ]?res|无损|音质|4k|1080|录音棚)[^】]*】',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  final quotes = RegExp(r'《([^《》]+)》').allMatches(clean).toList();
  if (quotes.length == 1) {
    final match = quotes.first;
    final prefix = clean
        .substring(0, match.start)
        .replaceAll(RegExp(r'^[\s|｜·:：-]+|[\s|｜·:：-]+$'), '')
        .replaceAll('【', '')
        .replaceAll('】', '')
        .trim();
    final inferredPrefix =
        prefix.length >= 2 &&
            prefix.length <= 24 &&
            !RegExp(r'翻唱|精选|合集|演唱|歌曲|音乐|完整版|歌词|现场').hasMatch(prefix)
        ? prefix
        : '';
    final suffix = clean.substring(match.end);
    var inferredSuffix = '';
    if (artists.isEmpty &&
        inferredPrefix.isEmpty &&
        prefix.replaceAll(RegExp(r'[\s|｜:：—–-]'), '').isEmpty &&
        !RegExp(r'翻唱|\bcover\b|原唱', caseSensitive: false).hasMatch(clean)) {
      final candidate = suffix
          .replaceFirst(RegExp(r'^[\s|｜:：—–-]+'), '')
          .split(RegExp(r'[|｜:：—–]|\s+-\s+'))
          .first
          .replaceAll(
            RegExp(
              r'\s*[（(](?:live|现场|remix|混音)[）)]\s*$',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
      if (RegExp(
            r"^[\p{L}\p{M}][\p{L}\p{M}.'’· -]{1,47}$",
            unicode: true,
          ).hasMatch(candidate) &&
          !RegExp(
            r'精选|合集|串烧|演唱|演奏|歌曲|音乐|完整版|歌词|现场|伴奏|音质|录音棚|试听|百万|无损|版本|女声|男声|女版|男版|弹唱|官方|\b(?:live|remix|instrumental|karaoke|mv)\b',
            caseSensitive: false,
          ).hasMatch(candidate)) {
        inferredSuffix = candidate;
      }
    }
    final live =
        RegExp(r'\blive\b|现场', caseSensitive: false).hasMatch(suffix) &&
        !RegExp(r'\blive\b|现场', caseSensitive: false).hasMatch(match.group(1)!);
    final remix =
        !live &&
        RegExp(r'\bremix\b|混音', caseSensitive: false).hasMatch(suffix) &&
        !RegExp(
          r'\bremix\b|混音',
          caseSensitive: false,
        ).hasMatch(match.group(1)!);
    final suffixTag = live
        ? ' (Live)'
        : remix
        ? ' (Remix)'
        : '';
    return LyricQuery(
      '${match.group(1)!.trim()}$suffixTag',
      artist: artists.isNotEmpty
          ? artists.join(' / ')
          : (inferredPrefix.isNotEmpty ? inferredPrefix : inferredSuffix),
      durationSeconds: durationSeconds,
    );
  }
  final stripped = clean
      .replaceAll(
        RegExp(
          r'\s*[（(【\[](?:官方)?(?:完整版|纯享版|歌词版|高音质|无损|原版|studio(?: version)?|official\s+(?:music\s+)?(?:video|mv|audio)|mv)[）)】\]]\s*',
          caseSensitive: false,
        ),
        ' ',
      )
      .trim();
  if (artists.isNotEmpty) {
    final pair = stripped
        .split(RegExp(r'\s+[-–—]\s+'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    if (pair.length == 2) {
      final knownKeys = artists.map(normalizeLyricArtist).toSet();
      final joinedKey = normalizeLyricArtist(artists.join(' '));
      bool matchesArtist(String part) {
        final key = normalizeLyricArtist(part);
        if (key.isEmpty) return false;
        if (key == joinedKey || knownKeys.contains(key)) return true;
        final parts = part
            .split(RegExp(r'\s*[/、&]\s*'))
            .map(normalizeLyricArtist)
            .where((v) => v.isNotEmpty)
            .toList();
        return parts.isNotEmpty && parts.every(knownKeys.contains);
      }

      final leftArtist = matchesArtist(pair[0]);
      final rightArtist = matchesArtist(pair[1]);
      if (leftArtist != rightArtist) {
        return LyricQuery(
          leftArtist ? pair[1] : pair[0],
          artist: artists.join(' / '),
          durationSeconds: durationSeconds,
        );
      }
    }
  }
  return LyricQuery(
    stripped.isEmpty ? clean : stripped,
    artist: artists.join(' / '),
    durationSeconds: durationSeconds,
  );
}

class LyricCandidate {
  const LyricCandidate({
    required this.id,
    required this.provider,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSeconds,
    this.syncedText,
    this.plainText,
    this.translation,
    this.syncedHint,
    this.instrumental = false,
  });
  final String id;
  final String provider;
  final String title;
  final String artist;
  final String album;
  final double? durationSeconds;
  final String? syncedText;
  final String? plainText;
  final String? translation;
  final bool? syncedHint;
  final bool instrumental;
  bool get synced => syncedText?.trim().isNotEmpty ?? false;
  bool? get knownSynced => (syncedText?.trim().isNotEmpty ?? false)
      ? true
      : (plainText?.trim().isNotEmpty ?? false)
      ? false
      : syncedHint;
  String get body => synced ? syncedText! : plainText ?? '';
}

const _artistAliases = {'周杰倫': '周杰伦', '周傑倫': '周杰伦', 'jaychou': '周杰伦'};

String _normalized(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

String normalizeLyricArtist(String value) {
  final key = _normalized(value);
  return _artistAliases[key] ?? key;
}

String _artistsSignature(String artistText) {
  final parts =
      artistText
          .split(RegExp(r'\s*[/、&]\s*'))
          .map(normalizeLyricArtist)
          .where((v) => v.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  return parts.join('/');
}

String _version(String title) =>
    RegExp(r'live|现场', caseSensitive: false).hasMatch(title)
    ? 'live'
    : RegExp(r'remix|混音', caseSensitive: false).hasMatch(title)
    ? 'remix'
    : RegExp(r'伴奏|instrumental|karaoke', caseSensitive: false).hasMatch(title)
    ? 'instrumental'
    : 'studio';

double lyricCandidateScore(LyricCandidate candidate, LyricQuery query) {
  final titleMatch = _normalized(candidate.title) == _normalized(query.title)
      ? 100.0
      : 0.0;
  final queryArtist = normalizeLyricArtist(query.artist);
  final singers = candidate.artist
      .split(RegExp(r'\s*[/、&]\s*'))
      .map(normalizeLyricArtist)
      .where((v) => v.isNotEmpty)
      .toList();
  final artistMatch =
      queryArtist.isNotEmpty && singers.any((singer) => singer == queryArtist)
      ? 60.0
      : 0.0;
  final syncedBonus = candidate.synced || candidate.syncedHint == true
      ? 5.0
      : 0.0;
  final delta =
      query.durationSeconds != null && candidate.durationSeconds != null
      ? (candidate.durationSeconds! - query.durationSeconds!).abs().clamp(
          0.0,
          30.0,
        )
      : 0.0;
  return titleMatch + artistMatch + syncedBonus - delta;
}

int _providerPriority(String provider) => switch (provider) {
  '网易云' => 0,
  'netease' => 0,
  'LRCLIB' => 1,
  'lrclib' => 1,
  _ => 2,
};

List<LyricCandidate> automaticLyricCandidates(
  List<LyricCandidate> candidates,
  LyricQuery query,
) {
  final artists = query.artist
      .split(RegExp(r'\s*[/、&]\s*'))
      .map(normalizeLyricArtist)
      .where((value) => value.isNotEmpty)
      .toList();
  final result = candidates.where((candidate) {
    if (_normalized(candidate.title) != _normalized(query.title) ||
        _version(candidate.title) != _version(query.title)) {
      return false;
    }
    final delta =
        candidate.durationSeconds != null && query.durationSeconds != null
        ? (candidate.durationSeconds! - query.durationSeconds!).abs()
        : null;
    if (delta != null && delta > 12) return false;
    final singers = candidate.artist
        .split(RegExp(r'\s*[/、&]\s*'))
        .map(normalizeLyricArtist)
        .toList();
    return artists.isNotEmpty
        ? artists.every(singers.contains)
        : delta != null && delta <= 5;
  }).toList();
  result.sort((a, b) {
    final syncCompare = (b.synced || b.syncedHint == true ? 1 : 0).compareTo(
      a.synced || a.syncedHint == true ? 1 : 0,
    );
    if (syncCompare != 0) return syncCompare;
    if (query.durationSeconds != null) {
      final da = a.durationSeconds == null
          ? 1000.0
          : (a.durationSeconds! - query.durationSeconds!).abs();
      final db = b.durationSeconds == null
          ? 1000.0
          : (b.durationSeconds! - query.durationSeconds!).abs();
      final durationCompare = da.compareTo(db);
      if (durationCompare != 0) return durationCompare;
    }
    return _providerPriority(
      a.provider,
    ).compareTo(_providerPriority(b.provider));
  });
  return result;
}

bool isAmbiguousAutomaticMatch(
  List<LyricCandidate> matches,
  LyricQuery query, {
  bool hasProviderIssue = false,
}) {
  if (matches.isEmpty) return false;
  if (query.artist.trim().isEmpty) {
    if (hasProviderIssue) return true;
    final artistKeys = matches
        .map((row) => _artistsSignature(row.artist))
        .where((key) => key.isNotEmpty)
        .toSet();
    if (artistKeys.length > 1) return true;
  }
  if (query.durationSeconds == null) {
    final albums = matches
        .map((row) => row.album.trim().toLowerCase())
        .where((album) => album.isNotEmpty)
        .toSet();
    final durations = matches
        .map((row) => row.durationSeconds)
        .whereType<double>()
        .toList();
    if (albums.length > 1) return true;
    if (durations.length > 1) {
      final minD = durations.reduce((a, b) => a < b ? a : b);
      final maxD = durations.reduce((a, b) => a > b ? a : b);
      if (maxD - minD > 12) return true;
    }
  }
  return false;
}

class LyricSearchResult {
  const LyricSearchResult(this.candidates, this.errors);
  final List<LyricCandidate> candidates;
  final Map<String, String> errors;
}

class LyricsClient {
  LyricsClient({Dio? http, DateTime Function()? now})
    : http =
          http ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 12),
            ),
          ),
      now = now ?? DateTime.now;
  final Dio http;
  final DateTime Function() now;
  final _documentCache = <String, ({LyricCandidate value, DateTime until})>{};
  static const _neteaseUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36';
  void dispose() {
    _documentCache.clear();
    http.close(force: true);
  }

  List<LyricCandidate> _sorted(List<LyricCandidate> items, LyricQuery query) {
    final list = [...items];
    list.sort((a, b) {
      final scoreCompare = lyricCandidateScore(
        b,
        query,
      ).compareTo(lyricCandidateScore(a, query));
      if (scoreCompare != 0) return scoreCompare;
      return _providerPriority(
        a.provider,
      ).compareTo(_providerPriority(b.provider));
    });
    return List.unmodifiable(list.take(40));
  }

  Future<LyricSearchResult> search(
    LyricQuery query, {
    CancelToken? cancelToken,
    void Function(LyricSearchResult)? onResults,
  }) async {
    final errors = <String, String>{};
    final available = <LyricCandidate>[];
    Future<List<LyricCandidate>> safe(
      String provider,
      Future<List<LyricCandidate>> Function() task,
    ) async {
      try {
        final found = await task();
        if (cancelToken?.isCancelled != true) {
          available.addAll(found);
          onResults?.call(
            LyricSearchResult(
              _sorted(available, query),
              Map.unmodifiable(errors),
            ),
          );
        }
        return found;
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) rethrow;
        errors[provider] = '$provider 暂时无法读取';
      } catch (_) {
        errors[provider] = '$provider 暂时无法读取';
      }
      if (cancelToken?.isCancelled != true) {
        onResults?.call(
          LyricSearchResult(
            _sorted(available, query),
            Map.unmodifiable(errors),
          ),
        );
      }
      return [];
    }

    final values = await Future.wait([
      safe('LRCLIB', () => _lrclib(query, cancelToken)),
      safe('网易云', () => _netease(query, cancelToken)),
    ]);
    return LyricSearchResult(
      _sorted(values.expand((value) => value).toList(), query),
      errors,
    );
  }

  static const _maxResponseBytes = 4 * 1024 * 1024;

  dynamic _decodeJsonBody(Object? body, String errorMessage) {
    if (body is String) {
      if (body.length > _maxResponseBytes ||
          utf8.encode(body).length > _maxResponseBytes) {
        throw LyricsException(errorMessage);
      }
      try {
        return jsonDecode(body);
      } on FormatException {
        throw LyricsException(errorMessage);
      }
    }
    return body;
  }

  Future<List<LyricCandidate>> _lrclib(
    LyricQuery query,
    CancelToken? token,
  ) async {
    Future<List<dynamic>> fetch(Map<String, dynamic> params) async {
      final response = await http.get<dynamic>(
        'https://lrclib.net/api/search',
        queryParameters: params,
        options: Options(
          headers: {'User-Agent': 'BiLiMusic/0.1.0 (native lyrics client)'},
          responseType: ResponseType.plain,
        ),
        cancelToken: token,
      );
      final data = _decodeJsonBody(response.data, 'LRCLIB 返回格式异常');
      if (data is! List) throw const LyricsException('LRCLIB 返回格式异常');
      return data;
    }

    var data = await fetch({
      'track_name': query.title,
      if (query.artist.trim().isNotEmpty) 'artist_name': query.artist.trim(),
    });
    if (data.isEmpty &&
        query.title.trim().isNotEmpty &&
        query.artist.trim().isNotEmpty) {
      data = await fetch({'q': '${query.title} ${query.artist}'.trim()});
    }
    return data
        .take(20)
        .map((raw) {
          final row = Map<String, dynamic>.from(raw as Map);
          final synced = row['syncedLyrics'] as String?;
          final plain = row['plainLyrics'] as String?;
          return LyricCandidate(
            id: '${row['id']}',
            provider: 'LRCLIB',
            title: row['trackName'] as String? ?? '',
            artist: row['artistName'] as String? ?? '',
            album: row['albumName'] as String? ?? '',
            durationSeconds: (row['duration'] as num?)?.toDouble(),
            syncedText: synced,
            plainText: plain,
            syncedHint: synced?.trim().isNotEmpty == true,
            instrumental: row['instrumental'] == true,
          );
        })
        .where((c) => c.title.trim().isNotEmpty)
        .toList();
  }

  Future<List<LyricCandidate>> _netease(
    LyricQuery query,
    CancelToken? token,
  ) async {
    final response = await http.get<dynamic>(
      'https://music.163.com/api/search/get/web',
      queryParameters: {
        's': '${query.title} ${query.artist}'.trim(),
        'type': 1,
        'offset': 0,
        'limit': 20,
      },
      options: Options(
        headers: {
          'User-Agent': _neteaseUserAgent,
          'Referer': 'https://music.163.com/',
        },
        responseType: ResponseType.plain,
      ),
      cancelToken: token,
    );
    final decoded = _decodeJsonBody(response.data, '网易云读取失败');
    if (decoded is! Map) throw const LyricsException('网易云读取失败');
    final data = Map<String, dynamic>.from(decoded);
    if (data['code'] != 200) throw const LyricsException('网易云读取失败');
    final result = Map<String, dynamic>.from(data['result'] as Map? ?? {});
    return (result['songs'] as List? ?? [])
        .take(20)
        .map((raw) {
          final row = Map<String, dynamic>.from(raw as Map);
          final artists = (row['artists'] as List? ?? [])
              .map((value) => (value as Map)['name'])
              .whereType<String>()
              .join(' / ');
          return LyricCandidate(
            id: '${row['id']}',
            provider: '网易云',
            title: row['name'] as String? ?? '',
            artist: artists,
            album: (row['album'] as Map?)?['name'] as String? ?? '',
            durationSeconds: (row['duration'] as num?)?.toDouble() == null
                ? null
                : (row['duration'] as num).toDouble() / 1000,
          );
        })
        .where((c) => c.title.trim().isNotEmpty)
        .toList();
  }

  Future<LyricCandidate> load(
    LyricCandidate candidate, {
    CancelToken? cancelToken,
  }) async {
    if (candidate.provider != '网易云') return candidate;
    final cacheKey = '${candidate.provider}:${candidate.id}';
    final cached = _documentCache[cacheKey];
    if (cached != null && now().isBefore(cached.until)) {
      return LyricCandidate(
        id: cached.value.id,
        provider: cached.value.provider,
        title: candidate.title.isNotEmpty
            ? candidate.title
            : cached.value.title,
        artist: candidate.artist.isNotEmpty
            ? candidate.artist
            : cached.value.artist,
        album: candidate.album.isNotEmpty
            ? candidate.album
            : cached.value.album,
        durationSeconds:
            candidate.durationSeconds ?? cached.value.durationSeconds,
        syncedText: cached.value.syncedText,
        plainText: cached.value.plainText,
        translation: cached.value.translation,
        syncedHint: cached.value.syncedHint,
        instrumental: cached.value.instrumental,
      );
    }
    final requestOptions = Options(
      headers: {
        'User-Agent': _neteaseUserAgent,
        'Referer': 'https://music.163.com/',
      },
      responseType: ResponseType.plain,
    );
    Response<dynamic> response;
    try {
      response = await http.get<dynamic>(
        'https://music.163.com/api/song/lyric/v1',
        queryParameters: {
          'id': candidate.id,
          'cp': false,
          'tv': 0,
          'lv': 0,
          'rv': 0,
          'kv': 0,
          'yv': 0,
          'ytv': 0,
          'yrv': 0,
        },
        options: requestOptions,
        cancelToken: tokenOrNull(cancelToken),
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      if (error.response?.statusCode != 404) rethrow;
      response = await http.get<dynamic>(
        'https://music.163.com/api/song/lyric',
        queryParameters: {'id': candidate.id, 'lv': -1, 'kv': -1, 'tv': -1},
        options: requestOptions,
        cancelToken: tokenOrNull(cancelToken),
      );
    }
    final decoded = _decodeJsonBody(response.data, '歌词正文读取失败');
    if (decoded is! Map) throw const LyricsException('歌词正文读取失败');
    final data = Map<String, dynamic>.from(decoded);
    if (data['code'] != 200) throw const LyricsException('歌词正文读取失败');
    final instrumental = data['nolyric'] == true;
    final lrcBody = (data['lrc'] as Map?)?['lyric'] as String? ?? '';
    final yrcBody = (data['yrc'] as Map?)?['lyric'] as String? ?? '';
    final tlyric = (data['tlyric'] as Map?)?['lyric'] as String?;
    final ytlrc = (data['ytlrc'] as Map?)?['lyric'] as String?;
    if (instrumental) {
      final result = LyricCandidate(
        id: candidate.id,
        provider: candidate.provider,
        title: candidate.title,
        artist: candidate.artist,
        album: candidate.album,
        durationSeconds: candidate.durationSeconds,
        instrumental: true,
      );
      _cacheDocument(cacheKey, result);
      return result;
    }
    String body = lrcBody;
    String? translation = tlyric;
    List<LyricLine>? lines;
    if (yrcBody.trim().isNotEmpty &&
        utf8.encode(yrcBody).length <= maxLyricsBytes) {
      final preferredTranslation = ytlrc != null && ytlrc.trim().isNotEmpty
          ? ytlrc
          : tlyric;
      try {
        final parsedYrc = parseLyrics(
          yrcBody,
          translation: preferredTranslation,
        );
        if (parsedYrc.any(
          (line) => line.text.trim().isNotEmpty && line.words.isNotEmpty,
        )) {
          body = yrcBody;
          translation = preferredTranslation;
          lines = parsedYrc;
        }
      } on LyricsException {
        // Fall back safely to standard LRC when YRC exceeds limits or is malformed.
      }
    }
    if (lines == null) {
      if (body.trim().isEmpty) throw const LyricsException('这个候选暂无歌词正文');
      lines = parseLyrics(body, translation: translation);
    }
    if (lines.every((line) => line.text.trim().isEmpty)) {
      throw const LyricsException('这个候选暂无歌词正文');
    }
    final hasSynced = lines.any((line) => line.startMs != null);
    final result = LyricCandidate(
      id: candidate.id,
      provider: candidate.provider,
      title: candidate.title,
      artist: candidate.artist,
      album: candidate.album,
      durationSeconds: candidate.durationSeconds,
      syncedText: hasSynced ? body : null,
      plainText: hasSynced ? null : body,
      translation: translation,
      syncedHint: hasSynced,
    );
    _cacheDocument(cacheKey, result);
    return result;
  }

  void _cacheDocument(String key, LyricCandidate value) {
    _documentCache.remove(key);
    _documentCache[key] = (
      value: value,
      until: now().add(const Duration(hours: 24)),
    );
    while (_documentCache.length > 128) {
      _documentCache.remove(_documentCache.keys.first);
    }
  }

  CancelToken? tokenOrNull(CancelToken? token) => token;
}
