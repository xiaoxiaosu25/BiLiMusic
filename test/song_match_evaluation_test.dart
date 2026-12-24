import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/data/search_policy.dart';
import 'package:bilimusic/data/lyric_script.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

List<MediaEntry> rank(List<MediaEntry> entries, CatalogueSong song) =>
    AutomaticSelection(const SearchConfig(), song).rank(entries);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('榜单严格匹配接受简繁标题中的「着」和「著」', () async {
    await LyricScriptConverter.ensureLoaded('simplified');
    expect(LyricScriptConverter.isLoaded('simplified'), isTrue);
    const artists = ['测试歌手'];
    List<MediaEntry> rankTitles(String requested, String title) => rank(
      [
        MediaEntry(
          ref: const SourceRef('BV0000000010', cid: '1'),
          title: title,
          artists: artists,
          boardV2: 2017,
        ),
      ],
      CatalogueSong(
        id: 's',
        provider: 'fixture',
        title: requested,
        artists: artists,
      ),
    );
    expect(rankTitles('爱着你', '愛著你').single.title, '愛著你');
    expect(rankTitles('愛著你', '爱着你').single.title, '爱着你');
    expect(rankTitles('著しい', '着しい'), isEmpty);
  });

  test('S02 标题核对、明确版本、可播放分 P 和用户顺序', () async {
    await LyricScriptConverter.ensureLoaded('simplified');
    AutomaticSelection target(String name) => AutomaticSelection(
      const SearchConfig(),
      CatalogueSong(
        id: 's',
        provider: 'fixture',
        title: name,
        artists: const ['周杰伦'],
      ),
    );
    MediaEntry part(
      String id,
      String title, {
      List<MediaEntry> parts = const [],
    }) => MediaEntry(
      ref: SourceRef('BV0000000010', cid: id),
      title: title,
      boardV2: 2017,
      parts: parts,
    );
    final original = target('夜曲');
    final first = part('1', '夜曲 现场');
    final second = part('2', '夜曲');
    final parent = part('1', '周杰倫夜曲');
    final video = part('1', '现场', parts: [first, second]);
    expect(original.choosePart(video, parent).ref.cid, '2');
    expect(target('夜曲 (Live)').choosePart(video, parent).ref.cid, '1');
    expect(
      () => original.choosePart(
        part('1', '夜曲', parts: [second, part('3', '夜曲')]),
        parent,
      ),
      throwsA(
        isA<SourceException>().having((e) => e.kind, 'kind', 'needs-selection'),
      ),
    );
    final raw = [
      part('4', '周杰倫夜曲加速版'),
      part('5', 'Jay Chou - 夜曲'),
      part('6', '周杰伦 夜曲 官方MV'),
      part('7', '周杰伦夜曲续篇'),
    ];
    expect(original.rank(raw).map((e) => e.ref.cid), ['6', '5']);
    expect(target('夜曲 (加速版)').rank(raw).single.ref.cid, '4');
    final speed = [
      part('7', '周杰伦 夜曲 慢速版'),
      part('8', '周杰伦 夜曲 Sped Up'),
      part('9', '周杰伦 夜曲 变速版'),
    ];
    expect(target('夜曲 (加速版)').rank(speed).single.ref.cid, '8');
    expect(target('夜曲 (Slowed)').rank(speed).single.ref.cid, '7');
    expect(raw.map((e) => e.ref.cid), ['4', '5', '6', '7']);
    expect(
      original
          .rank([part('11', '周杰伦 夜曲'), part('12', '周杰伦 夜曲')])
          .map((e) => e.ref.cid),
      ['11', '12'],
    );
  });
  test('S02 固定来源页按标注来源分组重放，手动顺序不变', () async {
    await LyricScriptConverter.ensureLoaded('simplified');
    expect(LyricScriptConverter.isLoaded('simplified'), isTrue);
    final input = File('test/fixtures/song_match.jsonl')
        .readAsLinesSync()
        .map((line) => jsonDecode(line) as Map)
        .toList();
    final rows = <Map<String, dynamic>>[];
    final records = <String>{};
    for (final data in input) {
      final id = data['id'] as String;
      expect(records.add(id), isTrue);
      final label = data['label'];
      expect(['constructed', 'human', 'pending'], contains(label));
      final song = CatalogueSong(
        id: id,
        provider: 'fixture',
        title: data['title'],
        artists: List<String>.from(data['artists']),
        duration: data['seconds'] == null
            ? null
            : Duration(seconds: data['seconds']),
      );
      final choices = (data['items'] as List).cast<Map>();
      final raw = List<MediaEntry>.unmodifiable(
        choices.map(
          (row) => MediaEntry(
            ref: SourceRef(row['bv'], cid: row['cid']),
            title: row['title'],
            boardV2: row['board'],
            artists: List<String>.from(row['artists'] ?? []),
            duration: Duration(seconds: row['seconds'] ?? 0),
          ),
        ),
      );
      String key(MediaEntry e) => '${e.ref.bvid}/${e.ref.cid}';
      final accepted = (data['accepted'] as List).cast<String>().toSet();
      expect(raw.map(key).toSet(), containsAll(accepted));
      expect(raw.map(key).toSet().length, raw.length);
      final filter = SearchFilter(
        const SearchConfig(),
        [...song.artists, song.title].join(' '),
      );
      final visible = raw.where(filter.allows).map(key).toList();
      final ranked = rank(raw, song).map(key).toList();
      expect(raw.map(key), choices.map((e) => "${e['bv']}/${e['cid']}"));
      final picked = ranked.firstOrNull;
      rows.add({
        'id': id,
        'label': label,
        'accepted': accepted.toList(),
        'visible': visible,
        'ranked': ranked,
        'picked': picked,
        'allowSkip': data['allowSkip'],
      });
    }
    for (final label in ['constructed', 'human', 'pending']) {
      final sample = rows.where((r) => r['label'] == label).toList();
      if (label == 'pending' || sample.isEmpty) {
        stdout.writeln('S02 $label n=${sample.length}');
        continue;
      }
      int count(bool Function(Map r) predicate) =>
          sample.where(predicate).length;
      bool valid(Map r) => r['accepted'].isNotEmpty;
      bool hit(Map r) => r['accepted'].contains(r['picked']);
      bool top(Map r, String field) =>
          (r[field] as List).take(3).any((id) => r['accepted'].contains(id));
      final result = {
        'n': sample.length,
        'answerable': count(valid),
        'visibleTop3': count((r) => top(r, 'visible')),
        'top3': count((r) => top(r, 'ranked')),
        'correct': count(hit),
        'wrong': count((r) => r['picked'] != null && !hit(r)),
        'skipped': count((r) => r['picked'] == null),
        'unwantedSkip': count(
          (r) => r['picked'] == null && r['allowSkip'] != true,
        ),
        'noneWrong': count((r) => !valid(r) && r['picked'] != null),
      };
      stdout.writeln('S02 $label ${jsonEncode(result)}');
      if (label == 'constructed') {
        expect(sample.length, greaterThanOrEqualTo(100));
        expect(result['correct'], greaterThanOrEqualTo(76));
        expect(result['wrong'], lessThanOrEqualTo(2));
        expect(result['unwantedSkip'], lessThanOrEqualTo(3));
        expect(result['noneWrong'], 0);
        for (final r in sample.take(4)) {
          expect(hit(r), isTrue, reason: '审查反例 ${r['id']}');
        }
      }
    }
    final file = Platform.environment['BILIMUSIC_MATCH_OUTPUT'];
    if (file != null) {
      File(file)
          .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(rows));
    }
  });
}
