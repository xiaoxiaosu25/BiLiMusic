import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/validation/library_benchmark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

void main() {
  test('批量添加矩阵保留原始 SQLite 次数与主 isolate 耗时', () {
    final dir = Directory.systemTemp.createTempSync('bilimusic-batch-');
    final store = LibraryStore.open('${dir.path}/library.sqlite');
    addTearDown(() {
      store.close();
      dir.deleteSync(recursive: true);
    });
    seedBenchmarkLibrary(store);
    for (final count in [0, 500, 5000]) {
      for (final known in [true, false]) {
        for (final policy in ['allow', 'skip']) {
          for (var round = 1; round <= 3; round++) {
            final target = store.createPlaylist('$count-$known-$policy-$round');
            store.db.execute(
              'INSERT INTO playlist_members SELECT ? || id, ?, song_id, pinned_version, position, added_at '
              'FROM playlist_members WHERE playlist_id = ? ORDER BY position LIMIT ?',
              [target, target, benchmarkPlaylistId, count],
            );
            final base =
                9750000 +
                count * 100 +
                round * 100 +
                (policy == 'allow' ? 0 : 50);
            final entries = List.generate(50, (i) {
              // 25 existing members (for nonempty targets) and 25 existing
              // songs outside the target where the seed permits it.
              final offset = known
                  ? 9700000 + (i < 25 ? i : 4900 + i)
                  : base + i;
              return MediaEntry(
                ref: SourceRef('BV1GJ411x7h7', cid: '$offset'),
                title: '批次 $offset',
              );
            });
            var sql = 0;
            store.db.trace = SqliteTraceCallback(
              (event) {
                if (event is SqliteTraceStatement) sql++;
                return 0;
              },
              row: false,
              profile: false,
            );
            final clock = Stopwatch()..start();
            store.addSources(
              entries,
              playlistId: target,
              duplicatePolicy: policy,
            );
            final elapsed = clock.elapsedMicroseconds;
            store.db.trace = null;
            final added = policy == 'allow' || !known || count == 0
                ? 50
                : count == 500
                ? 25
                : 0;
            final members = store.members(target);
            expect(members, hasLength(count + added));
            expect(
              members.skip(count).every((m) => m.pinnedVersionId != null),
              isTrue,
            );
            stdout.writeln(
              jsonEncode({
                'members': count,
                'known': known,
                'policy': policy,
                'round': round,
                'sql': sql,
                'elapsedUs': elapsed,
                'added': added,
              }),
            );
          }
        }
      }
    }
  });
}
