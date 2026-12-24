import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/playback/playback_source.dart';
import 'package:bilimusic/playback/startup_trace.dart';
import 'package:bilimusic/validation/browse_fixture.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _Restricted extends BrowseFixtureAdapter {
  _Restricted([this.path = '/playurl', this.retryAfter]);
  final String path;
  final String? retryAfter;
  int denied = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    if (request.uri.path.endsWith(path)) {
      denied++;
      return ResponseBody.fromString(
        'private-body',
        retryAfter == null ? 412 : 429,
        headers: {
          if (retryAfter != null) 'retry-after': [retryAfter!],
        },
      );
    }
    return super.fetch(request, body, cancelFuture);
  }
}

class _BadOutput extends TestEngine {
  @override
  Future<void> open(AudioLease source) async =>
      throw const SourceException('audio-output', 'private-body');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bound = PlaybackItem.source(
    const MediaEntry(
      ref: SourceRef('BV0000000000', cid: '1'),
      title: '有何不可',
    ),
  );
  final automatic = PlaybackItem.chart(
    const CatalogueSong(
      provider: 'netease',
      id: '100',
      title: '有何不可',
      artists: ['许嵩'],
    ),
  );
  PlaybackController setup(
    BrowseFixtureAdapter adapter, {
    TestEngine? engine,
    Duration budget = const Duration(seconds: 36),
    DateTime Function()? now,
  }) {
    final db = LibraryStore.open(':memory:');
    final source = PlaybackSource(
      http: Dio()..httpClientAdapter = adapter,
      now: now,
    );
    final pc = PlaybackController(
      engine: engine ?? TestEngine(),
      startupBudget: budget,
      resolver: DevicePlaybackResolver(source, db),
    );
    addTearDown(() async {
      await pc.shutdown();
      await source.close();
      db.close();
    });
    return pc;
  }

  void checkFailure(PlaybackController pc, StartupStep step, String kind) {
    final report = pc.lastStartup!.toJson();
    expect(pc.lastStartup!.done, isTrue);
    final steps = report['steps'] as Map;
    expect(steps[step.name]['kind'], kind, reason: jsonEncode(report));
    expect(steps[step.name]['elapsedUs'], greaterThanOrEqualTo(0));
    expect(
      steps[step.name]['status'],
      kind == 'cancelled' ? 'cancelled' : 'failed',
    );
    for (final later in StartupStep.values.skip(step.index + 1)) {
      expect(steps[later.name]['status'], 'notReached');
    }
    expect(
      jsonEncode(report),
      isNot(matches(r'private-body|https?://|有何不可|BV000|cookie|w_rid')),
    );
  }

  for (final fault in {
    '/type': StartupStep.search,
    '/view': StartupStep.metadata,
    '/playurl': StartupStep.tracks,
    '.m4s': StartupStep.prefix,
  }.entries) {
    test('N01 ${fault.value.name} 拦截即停，脱敏记录保留 HTTP 412', () async {
      final adapter = _Restricted(fault.key);
      final pc = setup(adapter);
      expect(
        await pc.playItems([
          fault.value == StartupStep.search ? automatic : bound,
        ]),
        isFalse,
      );
      checkFailure(pc, fault.value, 'restricted');
      expect(
        (pc.lastStartup!.toJson()['steps'] as Map)[fault.value.name]['http'],
        412,
      );
      expect(adapter.denied, 1);
      expect((pc.engine as TestEngine).opened, isEmpty);
    });
  }
  test('N01 选择、无可靠候选、指定音轨消失、输出失败可区分', () async {
    final pc = setup(BrowseFixtureAdapter());
    expect(await pc.playItems([const PlaybackItem(title: 'missing')]), isFalse);
    checkFailure(pc, StartupStep.selection, 'not-found');
    expect(
      await pc.playItems([
        PlaybackItem.chart(
          const CatalogueSong(
            id: '123',
            provider: 'netease',
            title: '有何不可',
            artists: ['错误歌手'],
          ),
        ),
      ]),
      isFalse,
    );
    checkFailure(pc, StartupStep.match, 'needs-selection');
    expect(await pc.playItems([bound]), isTrue);
    final id = pc.queue.currentId;
    expect(await pc.applyTrack('9999'), isFalse);
    checkFailure(pc, StartupStep.address, 'not-found');
    expect(pc.queue.currentId, id);
    final bad = setup(BrowseFixtureAdapter(), engine: _BadOutput());
    expect(await bad.playItems([bound]), isFalse);
    checkFailure(bad, StartupStep.open, 'audio-output');
  });
  test('N01 总时限撤销取源，忽略迟到结果，重试保持原队列', () async {
    final resolver = TestResolver();
    final engine = TestEngine();
    final pc = PlaybackController(
      engine: engine,
      resolver: resolver,
      startupBudget: const Duration(milliseconds: 80),
    );
    addTearDown(pc.shutdown);
    const second = PlaybackItem(title: 'B');
    await pc.playItems([bound, second]);
    final ids = pc.queue.items.map((e) => e.id).toList();
    engine.positionEvents.add(const Duration(seconds: 12));
    final gate = resolver.gates['B'] = Completer<AudioLease>();
    expect(await pc.select(ids.last), isFalse);
    expect(pc.preparing, isFalse);
    checkFailure(pc, StartupStep.selection, 'timeout');
    expect(pc.position.inSeconds, 12);
    expect(pc.queue.currentId, ids.first);
    resolver.gates.clear();
    expect(await pc.retryFailed(), isTrue);
    gate.complete(resolver.lease(second, 'late'));
    await Future<void>.delayed(Duration.zero);
    expect(engine.active, 'B:30280');
    expect(pc.queue.items.map((e) => e.id), ids);
    engine.positionEvents.add(Duration.zero);
    expect(pc.lastStartup!.done, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    checkFailure(pc, StartupStep.progress, 'timeout');
    expect(pc.canRetry, isTrue);
  });
  test('N01 取消后旧请求和旧进度不能写入新首播，暂停不报超时', () async {
    final pc = setup(BrowseFixtureAdapter());
    final load = pc.playItems([automatic]);
    final old = pc.lastStartup!;
    pc.cancelPreparation();
    expect(await load, isFalse);
    checkFailure(pc, StartupStep.search, 'cancelled');
    expect(await pc.playItems([bound]), isTrue);
    expect(pc.lastStartup!.id, isNot(old.id));
    await pc.pause();
    expect(pc.lastStartup!.done, isTrue);
    expect(
      pc.lastStartup!.toJson().containsKey('firstPositivePositionMs'),
      isFalse,
    );
  });
  test('N01 自动搜索缓存命中，过期和换号重读', () async {
    var now = DateTime(2026);
    final pc = setup(BrowseFixtureAdapter(), now: () => now);
    final source = (pc.resolver as DevicePlaybackResolver).source;
    Future<void> verify(String expected) async {
      expect(await pc.playItems([automatic]), isTrue);
      (pc.engine as TestEngine).positionEvents.add(
        const Duration(milliseconds: 10),
      );
      final report = pc.lastStartup!.toJson();
      expect((report['steps'] as Map)['search']['cache'], expected);
      expect(report['prefixBytes'], 4096);
      expect(report['firstPositivePositionMs'], isNotNull);
    }

    await verify('miss');
    await verify('hit');
    now = now.add(const Duration(minutes: 1));
    await verify('miss');
    source.setAccountCookie('');
    await verify('miss');
  });

  test('N01 相同模拟来源与引擎，末次进度至新曲首个正进度', () async {
    final adapter = BrowseFixtureAdapter();
    final pc = setup(adapter);
    final engine = pc.engine as TestEngine;
    expect(await pc.playItems([bound]), isTrue);
    for (final item in [bound, automatic]) {
      final samples = <int>[];
      final start = adapter.requests.length;
      for (var i = 0; i < 12; i++) {
        engine.positionEvents.add(const Duration(seconds: 2));
        final clock = Stopwatch()..start();
        expect(await pc.playItems([item]), isTrue, reason: pc.error);
        engine.positionEvents.add(const Duration(milliseconds: 80));
        expect(pc.position.inMilliseconds, 80);
        samples.add(clock.elapsedMicroseconds);
      }
      debugPrint(
        'GAP auto=${item.catalogue != null} requests=${adapter.requests.length - start} us=$samples',
      );
    }
  });
  test('N01 429 尊重超过五分钟的秒数和 HTTP 日期，非法日期回退到默认冷却', () async {
    final start = DateTime.utc(2026, 1, 1);
    for (final (header, seconds) in [
      ('900', 900),
      (HttpDate.format(start.add(const Duration(minutes: 20))), 1200),
      ('bad-date', 60),
    ]) {
      var now = start;
      final adapter = _Restricted('/view', header);
      final pc = setup(adapter, now: () => now);
      expect(await pc.playItems([bound]), isFalse);
      checkFailure(pc, StartupStep.metadata, 'rate-limited');
      now = start.add(Duration(seconds: seconds - 1));
      expect(await pc.retryFailed(), isFalse);
      expect(adapter.denied, 1);
      now = start.add(Duration(seconds: seconds));
      expect(await pc.retryFailed(), isFalse);
      expect(adapter.denied, 2);
    }
  });
  test('N01 playurl 受限后不再请求相同地址，立即重试不出网', () async {
    final adapter = _Restricted();
    final pc = setup(adapter);
    expect(await pc.playItems([bound]), isFalse);
    expect(pc.errorKind, 'restricted');
    expect(await pc.retryFailed(), isFalse);
    debugPrint('RESTRICTED calls=${adapter.denied}');
    expect(adapter.denied, 1);
  });
}
