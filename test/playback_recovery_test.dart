import 'dart:async';

import 'package:bilimusic/playback/audio_engine.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import 'test_support.dart';

class _OutputEvents extends TestEngine implements AudioFailureEvents {
  final failures = StreamController<SourceException>.broadcast(sync: true);
  @override
  Stream<SourceException> get runtimeFailures => failures.stream;

  @override
  Future<void> dispose() async {
    await failures.close();
    await super.dispose();
  }
}

void main() {
  const entry = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '17'),
    title: 'A',
  );
  final first = PlaybackItem.source(entry);
  const second = PlaybackItem(title: 'B');

  test('输出回调伴随正常进度不暂停，持续无进度时停止且不取源', () async {
    var now = Duration.zero;
    final engine = _OutputEvents();
    final resolver = TestResolver();
    final player = PlaybackController(
      engine: engine,
      resolver: resolver,
      playbackElapsed: () => now,
    );
    addTearDown(() async {
      await player.shutdown();
      player.dispose();
    });
    await player.playItems([first, second]);
    final current = player.queue.currentId;
    const failure = SourceException('audio-output', '音频设备暂时不可用');
    engine.failures.add(failure);
    engine.positionEvents.add(const Duration(milliseconds: 500));
    now += const Duration(seconds: 1);
    await Future<void>.delayed(const Duration(milliseconds: 275));
    expect(engine.isPlaying, isTrue);

    engine.failures.add(failure);
    now += const Duration(seconds: 1);
    await Future<void>.delayed(const Duration(milliseconds: 275));
    expect(engine.isPlaying, isFalse);
    expect(player.errorKind, 'audio-output');
    expect(player.queue.currentId, current);
    expect(resolver.calls, hasLength(1));
  });

  test('无错误停滞仅恢复同一项，稳定后允许下一次，单曲最多三次', () async {
    var now = Duration.zero;
    final engine = TestEngine();
    final resolver = TestResolver();
    final player = PlaybackController(
      engine: engine,
      resolver: resolver,
      playbackElapsed: () => now,
    );
    addTearDown(() async {
      await player.shutdown();
      player.dispose();
    });
    await player.playItems([first, second]);
    final queue = player.queue.items.map((item) => item.id).toList();
    player.setSleepTracks(2, SleepAction.pause);
    await player.seek(const Duration(seconds: 20));
    Future<void> tick(int seconds) async {
      now += Duration(seconds: seconds);
      await Future<void>.delayed(const Duration(milliseconds: 275));
    }

    await tick(0);
    await tick(8);
    expect(player.buffering, isTrue);
    expect(resolver.calls, hasLength(1));
    await tick(10);
    expect(resolver.calls, [null, '30280']);
    expect(resolver.exactEntries.last?.ref, entry.ref);
    expect(engine.position, const Duration(seconds: 20));
    for (var attempt = 2; attempt <= 4; attempt++) {
      for (var sample = 0; sample <= 12; sample++) {
        now += const Duration(seconds: 1);
        engine.positionEvents.add(player.position + const Duration(seconds: 1));
      }
      engine.bufferingEvents.add(true);
      await tick(18);
      expect(resolver.calls, hasLength(attempt < 4 ? attempt + 1 : 4));
    }
    expect(player.queue.items.map((item) => item.id), queue);
    expect(player.queue.currentId, queue.first);
    expect(player.sleep.remainingTracks, 2);
    expect(engine.isPlaying, isFalse);
    expect(player.canRetry, isTrue);
  });

  for (final intent in ['暂停', '切歌', '睡眠']) {
    test('恢复地址迟到时，$intent 接管且旧媒体不提交', () async {
      final engine = TestEngine();
      final resolver = TestResolver();
      final player = PlaybackController(engine: engine, resolver: resolver);
      addTearDown(() async {
        await player.shutdown();
        player.dispose();
      });
      await player.playItems([first, second]);
      final gate = resolver.gates[first.title] = Completer<AudioLease>();
      engine.errorEvents
        ..add('expired')
        ..add('duplicate');
      expect(player.preparing, isTrue);
      expect(resolver.calls, hasLength(2));
      switch (intent) {
        case '暂停':
          await player.pause();
        case '切歌':
          await player.next();
        case '睡眠':
          player.setSleepTracks(1, SleepAction.pause);
          engine.completeEvents.add(true);
      }
      gate.complete(resolver.lease(first, '30280'));
      await Future<void>.delayed(Duration.zero);
      expect(player.preparing, isFalse);
      expect(
        engine.opened,
        intent == '切歌' ? ['A:30280', 'B:30280'] : ['A:30280'],
      );
      expect(engine.isPlaying, intent == '切歌');
    });
  }
}
