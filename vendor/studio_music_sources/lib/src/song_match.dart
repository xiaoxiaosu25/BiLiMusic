import 'contracts.dart';

final _punctuation = RegExp(r'[^\p{L}\p{N}]', unicode: true);
String normalizeSongText(String value) =>
    value.toLowerCase().replaceAll(_punctuation, '');

final _excerpt = RegExp(
  r'仿作|模仿|片段|预告|试听版|(?:^|[^a-z])(?:teaser|snippet|preview|style)(?=$|[^a-z])',
  caseSensitive: false,
);
final _artistBreak = RegExp(
  r'\s*[,，、/&＋+]\s*|\s+(?:feat\.?|ft\.?|x|and)\s+',
  caseSensitive: false,
);
final _asciiAlnum = RegExp('[a-z0-9]');
final _style = RegExp(r'\bstyle\b', caseSensitive: false);
final _otherExcerpt = RegExp(
  r'仿作|模仿|片段|预告|试听版|\b(teaser|snippet|preview)\b',
  caseSensitive: false,
);
// Neutral descriptors may surround a work title. The host decides which
// recording versions are permitted. Do not accept arbitrary leftover words.
final _descriptor = RegExp(
  r'丨|hires|高保真|(?:在)?(?:百万(?:豪装|级)?)?录音棚(?:播放|试听|大声听)|'
  r'officialmusicvideo|officialvideo|officialaudio|officialmv|musicvideo|lyricvideo|official|lyrics?|audio|video|visualizer|hd|hq|4k|1080p|mv|ost|fullversion|feat|ft|version|'
  r'现场版?|演唱会|饭拍|live|cover|翻唱|加速版?|降速版?|慢速版?|变速版?|spedup|slowed|nightcore|remix|混音|伴奏|演奏|纯音乐|instrumental|合集|串烧|'
  r'官方|高清|超清|原版|完整版|无损|音质|歌词版?|中英字幕|双语字幕|字幕|高音质|录音室版|音频版?|单曲|原唱|高品质|修复版',
);
final _versionSuffix = RegExp(
  r'\s*[(（\[【]\s*(live|cover|remix|sped up|slowed|现场版?|翻唱|加速版?|慢速版?)\s*[)）\]】]\s*$',
  caseSensitive: false,
);

/// Script conversion and known alternate artist spellings are supplied by
/// the consumer. Stored identifiers and user preference keys are unaffected.
class SongIdentity {
  SongIdentity(
    String title, {
    List<String> artists = const [],
    this.duration,
    String Function(String)? fold,
    Map<String, List<String>> aliases = const {},
  }) : _fold = fold ?? _unchanged {
    final converted = _fold(title).trim();
    final base = converted.replaceFirst(_versionSuffix, '');
    work = normalizeSongText(base.isEmpty ? converted : base);
    _explicitExcerpt = _otherExcerpt.hasMatch(converted);
    _styleInTitle = _style.hasMatch(converted);
    _credits = [
      for (final artist
          in artists
              .expand((a) => a.split(_artistBreak))
              .map(_fold)
              .map(normalizeSongText)
              .where((a) => a.isNotEmpty)
              .toSet())
        ({
            artist,
            ...?aliases[artist]?.map(_fold).map(normalizeSongText),
          }.where((s) => s.isNotEmpty).toList()
          ..sort((a, b) => b.length.compareTo(a.length))),
    ]..sort((a, b) => b.first.length.compareTo(a.first.length));
  }
  static String _unchanged(String text) => text;
  final String Function(String) _fold;
  final Duration? duration;
  late final String work;
  late final bool _explicitExcerpt, _styleInTitle;
  final _patterns = <String, RegExp>{};
  late final List<List<String>> _credits;

  ({List<String> reasons, bool exact, int credited}) evaluate(
    MediaEntry entry,
  ) {
    final reasons = <String>[];
    final original = _fold(entry.title).toLowerCase();
    final supplied = entry.artists
        .expand((a) => a.split(_artistBreak))
        .map(_fold)
        .map(normalizeSongText)
        .toSet();
    // Keep spaces around Latin names so "Ann" cannot match "Joanne".
    var text = original.replaceAll(_punctuation, ' ').trim();
    var credited = 0;
    for (final alternatives in _credits) {
      var found = alternatives.any(supplied.contains);
      for (final artist in alternatives) {
        if (artist == work && normalizeSongText(text) == work) continue;
        final pattern = _patterns.putIfAbsent(
          artist,
          () => RegExp(
            '${_asciiAlnum.hasMatch(artist[0]) ? r'(?<![a-z0-9])' : ''}'
            '${artist.split('').map(RegExp.escape).join(r'\s*')}'
            '${_asciiAlnum.hasMatch(artist[artist.length - 1]) ? r'(?![a-z0-9])' : ''}',
          ),
        );
        final match = pattern.firstMatch(text);
        if (match == null) continue;
        text = text.replaceRange(match.start, match.end, ' ');
        found = true;
        break;
      }
      if (found) credited++;
    }
    if (credited != _credits.length) reasons.add('歌手证据不全');
    final short = work.runes.length <= 3;
    if (short && _credits.isEmpty) reasons.add('短歌名缺少歌手信息');
    final compact = normalizeSongText(text);
    final index = work.isEmpty ? -1 : compact.indexOf(work);
    if (index < 0) {
      reasons.add('歌名不符');
    } else {
      final prefix = compact.substring(0, index);
      final suffix = compact.substring(index + work.length);
      if (prefix.replaceAll(_descriptor, '').isNotEmpty ||
          suffix.replaceAll(_descriptor, '').isNotEmpty) {
        reasons.add(short ? '短歌名边界不符' : '歌名含额外词');
      }
    }
    final target = duration;
    if (target != null &&
        target > Duration.zero &&
        entry.duration > Duration.zero &&
        (entry.duration - target).abs() > const Duration(seconds: 20)) {
      reasons.add('时长不符');
    }
    // Only the occurrence that belongs to the requested title is exempt.
    final residual = _styleInTitle
        ? original.replaceFirst(_style, ' ')
        : original;
    if (!_explicitExcerpt && _excerpt.hasMatch(residual)) reasons.add('仿作或片段');
    return (reasons: reasons, exact: work == compact, credited: credited);
  }
}

List<String> songIdentityReasons(
  MediaEntry entry,
  String title, {
  List<String> artists = const [],
  Duration? duration,
  String Function(String)? fold,
  Map<String, List<String>> aliases = const {},
}) => SongIdentity(
  title,
  artists: artists,
  duration: duration,
  fold: fold,
  aliases: aliases,
).evaluate(entry).reasons;
