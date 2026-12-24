import 'dart:async';

import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/audio_engine.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/playback_source.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/validation/browse_fixture.dart';
import 'package:dio/dio.dart';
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

class _RuntimeRestrictionEngine extends TestEngine
    implements AudioFailureEvents {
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

  for (final (kind, code, retryAfter) in [
    ('restricted', 412, null),
    ('rate-limited', 429, Duration(seconds: 30)),
  ]) {
    test('运行时 $kind（$code）冷却期不误报网络、不出网、不播坏流，到期后原位重取恢复', () async {
      var now = DateTime.utc(2026, 1, 1, 12);
      final adapter = BrowseFixtureAdapter();
      final source = PlaybackSource(
        http: Dio()..httpClientAdapter = adapter,
        now: () => now,
      );
      final db = LibraryStore.open(':memory:');
      final engine = _RuntimeRestrictionEngine();
      final pc = PlaybackController(
        engine: engine,
        resolver: DevicePlaybackResolver(source, db),
      );
      addTearDown(() async {
        await pc.shutdown();
        await source.close();
        db.close();
      });

      final first = PlaybackItem.source(
        const MediaEntry(
          ref: SourceRef('BV0000000000', cid: '1'),
          title: '第一首',
        ),
      );
      final next = PlaybackItem.source(
        const MediaEntry(
          ref: SourceRef('BV0000000001', cid: '11'),
          title: '第二首',
        ),
      );
      expect(await pc.playItems([first, next]), isTrue);
      final currentId = pc.queue.currentId;
      engine.positionEvents.add(const Duration(seconds: 18));
      expect(engine.isPlaying, isTrue);
      final openedBefore = engine.opened.length;

      engine.failures.add(
        SourceException(
          kind,
          '来源暂时限制请求，请稍后重试',
          code: code,
          retryAfter: retryAfter,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(pc.errorKind, kind);
      expect(pc.error, isNotNull);
      expect(engine.isPlaying, isFalse);
      expect(pc.wantsPlaying, isFalse);
      expect(pc.queue.currentId, currentId);
      expect(pc.queue.items, hasLength(2));

      final requestsBeforeCooldown = adapter.requests.length;
      await pc.resume();
      expect(pc.errorKind, kind, reason: '冷却期手动继续不能清除受限错误');
      expect(pc.error, isNotNull);
      expect(engine.isPlaying, isFalse, reason: '冷却期不能对已拒绝的坏流调用 play');
      expect(engine.opened.length, openedBefore);
      expect(await pc.retryFailed(), isFalse);

      await expectLater(
        source.metadata(const SourceRef('BV0000000000', cid: '1'), fresh: true),
        throwsA(isA<SourceException>().having((e) => e.kind, 'kind', kind)),
      );
      await expectLater(
        source.searchVideos('许嵩'),
        throwsA(isA<SourceException>().having((e) => e.kind, 'kind', kind)),
      );
      expect(
        adapter.requests.length,
        requestsBeforeCooldown,
        reason: '冷却期内外部元信息刷新与搜索都不应产生真实网络请求',
      );

      final cooldown = retryAfter ?? const Duration(seconds: 60);
      now = now.add(cooldown - const Duration(seconds: 1));
      await pc.resume();
      expect(engine.isPlaying, isFalse, reason: '冷却到期前仍不能恢复');
      expect(pc.errorKind, kind);
      expect(adapter.requests.length, requestsBeforeCooldown);

      now = now.add(const Duration(seconds: 1));
      await pc.resume();
      expect(pc.error, isNull, reason: pc.error);
      expect(pc.errorKind, isNull);
      expect(pc.wantsPlaying, isTrue);
      expect(engine.isPlaying, isTrue);
      expect(pc.queue.currentId, currentId, reason: '恢复必须停留在原曲而不是跳过');
      expect(pc.queue.items, hasLength(2));
      expect(pc.position, const Duration(seconds: 18));
      expect(
        engine.opened.length,
        greaterThan(openedBefore),
        reason: '恢复必须重新获取地址并打开新流',
      );
      expect(adapter.requests.length, greaterThan(requestsBeforeCooldown));
      expect(source.restriction, isNull);
      engine.positionEvents.add(const Duration(seconds: 19));
      await Future<void>.delayed(Duration.zero);
      expect(pc.lastStartup?.done, isTrue);
    });
  }

  test('B站冷却期间本地文件解码失败恢复不被在线冷却拦截且不出网', () async {
    var now = DateTime.utc(2026, 1, 1, 12);
    final adapter = BrowseFixtureAdapter();
    final source = PlaybackSource(
      http: Dio()..httpClientAdapter = adapter,
      now: () => now,
    );
    final db = LibraryStore.open(':memory:');
    final engine = _RuntimeRestrictionEngine();
    final pc = PlaybackController(
      engine: engine,
      resolver: DevicePlaybackResolver(source, db),
    );
    addTearDown(() async {
      await pc.shutdown();
      await source.close();
      db.close();
    });

    const local = PlaybackItem(
      title: '本地音频',
      localPath: r'D:\fixture\local.wav',
    );
    expect(await pc.playItems([local]), isTrue);
    engine.positionEvents.add(const Duration(seconds: 5));
    source.backOff(
      const SourceException('restricted', '来源暂时限制请求，请稍后重试', code: 412),
    );
    expect(source.restriction, isNotNull);

    engine.failures.add(const SourceException('decode', '本地音频解码失败'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(engine.isPlaying, isFalse);
    expect(pc.errorKind, 'decode');

    final requestsBefore = adapter.requests.length;
    await pc.resume();
    expect(pc.error, isNull, reason: pc.error);
    expect(pc.errorKind, isNull);
    expect(engine.isPlaying, isTrue, reason: 'B站冷却不能拦截本地音频恢复');
    expect(engine.opened, hasLength(2));
    expect(pc.position, const Duration(seconds: 5));
    expect(adapter.requests.length, requestsBefore);
    engine.positionEvents.add(const Duration(seconds: 6));
    await Future<void>.delayed(Duration.zero);
  });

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
