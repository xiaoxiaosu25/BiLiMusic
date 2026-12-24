import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:studio_lyrics/studio_lyrics.dart';

/// Pure-Dart Chinese Simplified/Traditional converter backed by lossless
/// OpenCC dictionary tables (`assets/lyrics/t2s.tsv.gz` and `s2t.tsv.gz`).
class LyricScriptConverter {
  LyricScriptConverter._();

  static const _t2sAsset = 'assets/lyrics/t2s.tsv.gz';
  static const _s2tAsset = 'assets/lyrics/s2t.tsv.gz';

  static final RegExp _japaneseKana = RegExp(r'[ぁ-ゖァ-ヺㇰ-ㇿ]');

  static bool containsJapaneseKana(String text) => _japaneseKana.hasMatch(text);

  static _ScriptTable? _t2s;
  static _ScriptTable? _s2t;
  static Future<void>? _t2sLoading;
  static Future<void>? _s2tLoading;

  static bool isLoaded(String script) => switch (script) {
    'simplified' => _t2s != null,
    'traditional' => _s2t != null,
    _ => true,
  };

  static Future<void> ensureLoaded(String script) {
    return switch (script) {
      'simplified' =>
        _t2s != null ? Future<void>.value() : (_t2sLoading ??= _load(script)),
      'traditional' =>
        _s2t != null ? Future<void>.value() : (_s2tLoading ??= _load(script)),
      _ => Future<void>.value(),
    };
  }

  static Future<void> _load(String script) async {
    final asset = script == 'simplified' ? _t2sAsset : _s2tAsset;
    try {
      final data = await rootBundle.load(asset);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final table = _ScriptTable.fromGzipBytes(bytes);
      if (script == 'simplified') {
        _t2s = table;
      } else {
        _s2t = table;
      }
    } catch (error) {
      if (script == 'simplified') {
        _t2sLoading = null;
      } else {
        _s2tLoading = null;
      }
      debugPrint('Failed to load lyrics script table ($script): $error');
    }
  }

  static _ScriptTable? _tableFor(String script) => switch (script) {
    'simplified' => _t2s,
    'traditional' => _s2t,
    _ => null,
  };

  /// Converts a single text string according to [script]
  /// (`original`, `simplified`, or `traditional`).
  ///
  /// Lines containing Japanese kana are preserved unchanged when
  /// [skipJapanese] is true so Japanese kanji (e.g. 夢, 桜, 駅) are not altered.
  static String convertText(
    String text,
    String script, {
    bool skipJapanese = true,
  }) {
    if (text.isEmpty || script == 'original') return text;
    if (skipJapanese && containsJapaneseKana(text)) return text;
    final table = _tableFor(script);
    if (table == null) return text;
    return table.convert(text);
  }

  /// Converts all lines (main text, word-synced spans, and translations).
  ///
  /// Preserves the invariant `line.text.endsWith(line.words.map((w) => w.text).join())`
  /// so karaoke word highlighting stays intact after conversion.
  static List<LyricLine> convertLines(List<LyricLine> lines, String script) {
    if (lines.isEmpty || script == 'original') return lines;
    final table = _tableFor(script);
    if (table == null) return lines;
    return [for (final line in lines) _convertLine(line, table)];
  }

  static LyricLine _convertLine(LyricLine line, _ScriptTable table) {
    final skipMain = containsJapaneseKana(line.text);
    final convertedTranslation =
        line.translation == null ||
            line.translation!.isEmpty ||
            containsJapaneseKana(line.translation!)
        ? line.translation
        : table.convert(line.translation!);

    if (skipMain) {
      if (convertedTranslation == line.translation) return line;
      return LyricLine(
        line.startMs,
        line.text,
        translation: convertedTranslation,
        words: line.words,
        durationMs: line.durationMs,
      );
    }

    if (line.words.isEmpty) {
      final convertedText = table.convert(line.text);
      if (convertedText == line.text &&
          convertedTranslation == line.translation) {
        return line;
      }
      return LyricLine(
        line.startMs,
        convertedText,
        translation: convertedTranslation,
        durationMs: line.durationMs,
      );
    }

    final joined = line.words.map((w) => w.text).join();
    if (!line.text.endsWith(joined)) {
      return LyricLine(
        line.startMs,
        table.convert(line.text),
        translation: convertedTranslation,
        durationMs: line.durationMs,
        words: [
          for (final w in line.words)
            LyricWord(
              w.startMs,
              table.convert(w.text),
              durationMs: w.durationMs,
            ),
        ],
      );
    }

    final prefixLen = line.text.length - joined.length;
    final prefix = prefixLen > 0
        ? table.convert(line.text.substring(0, prefixLen))
        : '';
    // Convert the joined word string as a whole so multi-character phrases
    // split across adjacent LyricWord spans convert accurately, then re-slice
    // back into the original word spans by Unicode code-point count so BMP <->
    // supplementary-plane mappings never split UTF-16 surrogate pairs.
    final convertedJoined = table.convert(joined);
    final joinedRuneCount = joined.runes.length;
    final convertedRunes = convertedJoined.runes.toList(growable: false);
    final List<LyricWord> convertedWords;
    if (convertedRunes.length == joinedRuneCount) {
      var cursor = 0;
      convertedWords = [
        for (final w in line.words)
          LyricWord(
            w.startMs,
            String.fromCharCodes(
              convertedRunes.sublist(cursor, cursor += w.text.runes.length),
            ),
            durationMs: w.durationMs,
          ),
      ];
    } else {
      convertedWords = [
        for (final w in line.words)
          LyricWord(w.startMs, table.convert(w.text), durationMs: w.durationMs),
      ];
    }
    final rebuiltText = prefix + convertedWords.map((w) => w.text).join();
    return LyricLine(
      line.startMs,
      rebuiltText,
      translation: convertedTranslation,
      words: convertedWords,
      durationMs: line.durationMs,
    );
  }

  @visibleForTesting
  static void resetForTest() {
    _t2s = null;
    _s2t = null;
    _t2sLoading = null;
    _s2tLoading = null;
  }
}

class _ScriptTable {
  _ScriptTable({
    required this.chars,
    required this.phrases,
    required this.maxPhraseLen,
  });

  final Map<int, String> chars;
  final Map<String, String> phrases;
  final int maxPhraseLen;

  factory _ScriptTable.fromGzipBytes(Uint8List bytes) {
    final decoded = utf8.decode(gzip.decode(bytes));
    final chars = <int, String>{};
    final phrases = <String, String>{};
    var maxLen = 1;
    for (final line in LineSplitter.split(decoded)) {
      if (line.isEmpty) continue;
      final tab = line.indexOf('\t');
      if (tab <= 0 || tab + 1 >= line.length) continue;
      final src = line.substring(0, tab);
      final dst = line.substring(tab + 1);
      if (src.length == 1) {
        chars[src.codeUnitAt(0)] = dst;
      } else {
        phrases[src] = dst;
        if (src.length > maxLen) maxLen = src.length;
      }
    }
    return _ScriptTable(chars: chars, phrases: phrases, maxPhraseLen: maxLen);
  }

  String convert(String input) {
    final n = input.length;
    if (n == 0) return input;
    final out = StringBuffer();
    var i = 0;
    var changed = false;
    while (i < n) {
      String? matched;
      var matchedLen = 0;
      if (maxPhraseLen > 1 && i + 1 < n) {
        final maxEnd = (i + maxPhraseLen) < n ? (i + maxPhraseLen) : n;
        for (var end = maxEnd; end > i + 1; end--) {
          final sub = input.substring(i, end);
          final hit = phrases[sub];
          if (hit != null) {
            matched = hit;
            matchedLen = end - i;
            break;
          }
        }
      }
      if (matched != null) {
        out.write(matched);
        if (matched != input.substring(i, i + matchedLen)) changed = true;
        i += matchedLen;
      } else {
        final unit = input.codeUnitAt(i);
        final hit = chars[unit];
        if (hit != null) {
          out.write(hit);
          changed = true;
        } else {
          out.writeCharCode(unit);
        }
        i++;
      }
    }
    return changed ? out.toString() : input;
  }
}
