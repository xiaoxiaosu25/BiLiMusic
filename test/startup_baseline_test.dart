import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/playback/playback_source.dart';
import 'package:bilimusic/playback/startup_trace.dart';
import 'package:bilimusic/validation/browse_fixture.dart';
import 'package:bilimusic/validation/smoke.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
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

class _Search412Adapter extends BrowseFixtureAdapter {
  bool blocked = true;
  int searchCalls = 0;
  int activateCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) {
    if (request.uri.path.endsWith('/search/type')) {
      searchCalls++;
      if (blocked) {
        return Future.value(
          ResponseBody.fromString(
            '{"code":-412,"message":"blocked"}',
            412,
            headers: {
              'retry-after': ['30'],
            },
          ),
        );
      }
    }
    if (request.uri.path.contains('ExClimbWuzhi')) activateCalls++;
    return super.fetch(request, body, cancelFuture);
  }
}

class _BadOutput extends TestEngine {
  @override
  Future<void> open(AudioLease source) async =>
      throw const SourceException('audio-output', 'private-body');
}

class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString('{}', 404);

  @override
  void close({bool force = false}) {}
}

class _ProgressEngine extends TestEngine {
  @override
  Future<void> play() async {
    await super.play();
    Future<void>.delayed(const Duration(milliseconds: 30), () {
      position = const Duration(milliseconds: 700);
      positionEvents.add(position);
    });
  }
}

class _FakeSearchSource extends PlaybackSource {
  _FakeSearchSource({required this.failSearch})
    : super(
        http: Dio()..httpClientAdapter = _OfflineAdapter(),
      );
  final bool failSearch;
  int metadataCalls = 0;
  int prepareCalls = 0;
  SourceRef? lastPreparedRef;

  static const part1 = MediaEntry(
    ref: SourceRef('BV1TEST00001', cid: '101'),
    title: 'P1',
  );
  static const part2 = MediaEntry(
    ref: SourceRef('BV1TEST00001', cid: '201'),
    title: 'P2',
  );

  @override
  Future<SourcePage<MediaEntry>> searchVideos(
    String query, {
    int page = 1,
    int pageSize = 30,
    String order = 'totalrank',
    bool musicOnly = true,
    CancelToken? cancelToken,
  }) async {
    if (failSearch) {
      throw const SourceException(
        'restricted',
        'B站请求被临时拦截（HTTP 412）',
        code: 412,
        retryAfter: Duration(seconds: 30),
      );
    }
    return const SourcePage([
      MediaEntry(ref: SourceRef('BV1TEST00001'), title: '候选一'),
    ], total: 1);
  }

  @override
  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) async {
    metadataCalls++;
    return const MediaEntry(
      ref: SourceRef('BV1TEST00001'),
      title: '多P测试',
      parts: [part1, part2],
    );
  }

  @override
  Future<PreparedAudio> prepare(
    SourceRef ref, {
    AudioQuality quality = AudioQuality.automatic,
    String? formatId,
    CancelToken? cancelToken,
    bool checkPrefix = false,
  }) async {
    prepareCalls++;
    lastPreparedRef = ref;
    return PreparedAudio(
      ref.cid == '201' ? part2 : part1,
      const AudioTrack(
        id: '30280',
        codec: 'mp4a.40.2',
        mimeType: 'audio/mp4',
        bitrate: 128000,
        url: 'https://cdn.invalid/audio.m4s',
      ),
      headers: const {},
    );
  }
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

  test('非启动区搜索 412 立即进入冷却：首败仅 1 次请求、不重放激活，冷却期零出网且到期恢复', () async {
    var now = DateTime.utc(2026, 1, 1, 12);
    final adapter = _Search412Adapter();
    final source = PlaybackSource(
      http: Dio()..httpClientAdapter = adapter,
      now: () => now,
    );
    addTearDown(source.close);

    await expectLater(
      source.searchVideos('许嵩'),
      throwsA(
        isA<SourceException>()
            .having((e) => e.kind, 'kind', 'restricted')
            .having((e) => e.code, 'code', 412),
      ),
    );
    expect(source.restriction, isNotNull, reason: '搜索 412 后必须建立冷却');
    expect(source.restriction!.retryAfter, const Duration(seconds: 30));
    expect(adapter.searchCalls, 1, reason: '首次 412 不得重放搜索请求');
    expect(adapter.activateCalls, 0, reason: '冷却已生效时不得请求激活接口');

    final requestsDuringCooldown = adapter.requests.length;
    now = now.add(const Duration(seconds: 29));
    for (final call in <Future<Object?> Function()>[
      () => source.searchVideos('许嵩'),
      () => source.metadata(const SourceRef('BV0000000000'), fresh: true),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<SourceException>()
              .having((e) => e.kind, 'kind', 'restricted')
              .having((e) => e.code, 'code', 412),
        ),
      );
    }
    expect(adapter.requests.length, requestsDuringCooldown);
    expect(adapter.searchCalls, 1);
    expect(adapter.activateCalls, 0);

    now = now.add(const Duration(seconds: 1));
    adapter.blocked = false;
    expect(source.restriction, isNull);
    final page = await source.searchVideos('许嵩');
    expect(page.items, isNotEmpty);
    expect(adapter.searchCalls, 2);
  });

  for (final failSearch in [false, true]) {
    test('搜索点播隔离验证 runBilibiliSearchCheck（failSearch=$failSearch）', () async {
      final dir = await Directory.systemTemp.createTemp(
        'bili-search-check-test-',
      );
      final library = LibraryStore.open(':memory:');
      final source = _FakeSearchSource(failSearch: failSearch);
      final initialInterceptors = source.http.interceptors.length;
      final playback = PlaybackController(
        engine: _ProgressEngine(),
        resolver: DevicePlaybackResolver(source, library),
        library: library,
      );
      final app = AppState(
        library: library,
        playback: playback,
        source: source,
        catalogues: CatalogueClient(
          http: Dio()..httpClientAdapter = _OfflineAdapter(),
        ),
        lyricsClient: LyricsClient(
          http: Dio()..httpClientAdapter = _OfflineAdapter(),
        ),
        vault: IsolatedCredentialVault(),
        dataDirectory: dir.path,
      );
      addTearDown(() async {
        await app.shutdown(persistQueue: false);
        app.dispose();
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      await app.initialize(loadRemote: false);
      app.finishStartup();

      final report = await runBilibiliSearchCheck(app, const []);
      final steps = report['steps'] as Map<String, dynamic>;
      expect(source.http.interceptors.length, initialInterceptors);
      expect(jsonEncode(report), isNot(contains('https://')));
      if (failSearch) {
        expect(report['success'], isFalse);
        expect(report['failureStep'], 'search');
        expect(steps['search']['status'], 'failed');
        expect(steps['search']['error']['kind'], 'restricted');
        expect(steps['search']['error']['code'], 412);
        expect(steps['metadata']['status'], 'notReached');
        expect(steps['play']['status'], 'notReached');
        expect(source.metadataCalls, 0);
        expect(source.prepareCalls, 0);
        expect(report['audible'], isFalse);
      } else {
        expect(report['failureStep'], isNull, reason: jsonEncode(report));
        expect(report['success'], isTrue, reason: jsonEncode(report));
        expect(steps['search']['status'], 'passed');
        expect(steps['metadata']['status'], 'passed');
        expect(steps['metadata']['chosenCid'], '201');
        expect(steps['play']['status'], 'passed');
        expect(source.metadataCalls, 1);
        expect(source.prepareCalls, 1);
        expect(source.lastPreparedRef!.cid, '201');
        expect(report['audible'], isTrue);
        expect(report['decodedAudio'], isTrue);
        expect(report['positionMs'], greaterThanOrEqualTo(500));
        expect(report['selection']['exactPartCommitted'], isTrue);
      }
    });
  }
}
