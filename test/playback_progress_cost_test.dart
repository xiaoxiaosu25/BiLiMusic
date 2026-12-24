import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

void main() {
  test('一分钟等量的进度回调记录 SQLite 和同步开销', () async {
    final dir = Directory.systemTemp.createTempSync('bilimusic-progress-');
    final store = LibraryStore.open('${dir.path}/library.sqlite');
    final engine = TestEngine();
    final resolver = TestResolver();
    const entry = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '17'),
      title: '进度夹具',
      duration: Duration(seconds: 100),
    );
    final song = store.saveSource(entry);
    final item = PlaybackItem(title: song.title, songId: song.id);
    resolver.gates[item.title] = Completer<AudioLease>()
      ..complete(resolver.lease(item, null, entry));
    final player = PlaybackController(
      library: store,
      engine: engine,
      resolver: resolver,
    );
    addTearDown(() async {
      await player.shutdown();
      player.dispose();
      store.close();
      dir.deleteSync(recursive: true);
    });
    player.setResumePlaybackEnabled(true);
    expect(await player.playItems([item]), isTrue);
    var reads = 0;
    var writes = 0;
    store.db.trace = SqliteTraceCallback(
      (event) {
        if (event is SqliteTraceStatement) {
          if (event.sql?.startsWith('SELECT') == true) reads++;
          if (event.sql?.startsWith('INSERT INTO preferences') == true) {
            writes++;
          }
        }
        return 0;
      },
      row: false,
      profile: false,
    );
    final times = <int>[];
    for (var tick = 1; tick <= 600; tick++) {
      final stopwatch = Stopwatch()..start();
      engine.positionEvents.add(Duration(milliseconds: tick * 100));
      times.add(stopwatch.elapsedMicroseconds);
    }
    store.db.trace = null;
    expect(player.position, const Duration(minutes: 1));
    expect(writes, 12);
    stdout.writeln(
      jsonEncode({'reads': reads, 'writes': writes, 'callbackUs': times}),
    );
  });
}
