import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';
import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/playlist_plan.dart';

// Shared deterministic engine and resolver for controller and UI behavior.
import 'test_support.dart';

const a = PlaybackItem(title: 'A');
const b = PlaybackItem(title: 'B');
const c = PlaybackItem(title: 'C');
Future<void> flush() => Future<void>.delayed(Duration.zero);

List<PlaylistOccurrence> playlist(int count) => List.generate(
  count,
  (index) => (
    songId: 'same-song',
    memberId: 'member-$index',
    pinnedVersionId: index.isEven ? 'studio' : 'live',
  ),
);

void main() {
  late TestEngine engine;
  late TestResolver resolver;
  late PlaybackController player;
  setUp(() {
    engine = TestEngine();
    resolver = TestResolver();
    player = PlaybackController(engine: engine, resolver: resolver);
  });
  tearDown(() async {
    await player.shutdown();
    player.dispose();
  });

  for (final count in [499, 500, 501, 5000]) {
    test('Q01 连续播放 $count 个独立成员且按需取源', () async {
      final rows = playlist(count);
      expect(
        await player.playPlaylist(
          rows,
          title: '长歌单',
          query: '',
          sort: 'manual',
        ),
        isTrue,
      );
      expect(resolver.calls, hasLength(1));
      final played = <String?>[];
      var peak = 0;
      for (var i = 0; i < count; i++) {
        played.add(player.committed!.item.playlistMemberId);
        expect(player.committed!.item.pinnedVersionId, rows[i].pinnedVersionId);
        if (player.queue.items.length > peak) peak = player.queue.items.length;
        if (i + 1 < count) await player.next();
      }
      await player.next();
      expect(played, rows.map((row) => row.memberId));
      expect(resolver.calls, hasLength(count));
      expect(peak, lessThanOrEqualTo(PlaybackController.capacity));
      stdout.writeln(
        'PLAYLIST count=$count peak=$peak resolved=${resolver.calls.length}',
      );
    });
  }

  test('Q01 跨窗上一首、插队、删除、整单循环及替换清理', () async {
    final rows = playlist(501);
    await player.playPlaylist(
      rows,
      title: '长歌单',
      query: '筛选',
      sort: 'artist',
      start: 388,
    );
    final last = player.queue.items.last;
    expect(last.value.playlistMemberId, 'member-499');
    await player.select(last.id, play: true);
    player.addItems([b, c], next: true);
    player.remove(
      player.queue.items.firstWhere((entry) => entry.value == c).id,
    );
    await player.next();
    expect(player.committed!.item, b);
    await player.next();
    expect(player.committed!.item.playlistMemberId, 'member-500');
    await player.previous();
    expect(player.committed!.item, b);
    await player.previous();
    expect(player.queue.currentId, last.id);
    await player.next();
    expect(player.committed!.item, b);
    await player.next();
    player.setMode(PlayMode.listLoop);
    await player.next();
    expect(player.committed!.item.playlistMemberId, 'member-0');
    player.setMode(PlayMode.singleLoop);
    player.setSleepTracks(2, SleepAction.pause);
    engine.completeEvents.add(true);
    await flush();
    expect(player.committed!.item.playlistMemberId, 'member-0');
    expect(player.sleep.remainingTracks, 1);
    await player.playItems([a]);
    expect(player.playlistWindow, isNull);
    expect(player.committed!.item, a);
  });

  test('Q01 随机计划重开保序，优先项在本轮只消费一次', () async {
    final rows = playlist(501);
    player.setMode(PlayMode.shuffle);
    await player.playPlaylist(
      rows,
      title: '随机歌单',
      query: '',
      sort: 'title',
      start: 499,
    );
    final current = player.queue.currentId;
    final priority = player.queue.items.firstWhere(
      (entry) => entry.id != current,
    );
    player.moveNext(priority.id);
    final savedIds = player.queue.items.map((entry) => entry.id).toSet();
    final saved = player.savePlaylistPlan(savedIds)!;
    final reopened = PlaybackController(
      engine: TestEngine(),
      resolver: TestResolver(),
    );
    addTearDown(() async {
      await reopened.shutdown();
      reopened.dispose();
    });
    reopened.queue = player.queue.copy();
    reopened.restorePlaylistPlan(saved);
    final sequence = [current];
    for (var i = 1; i < rows.length; i++) {
      await player.next();
      await reopened.next();
      expect(reopened.queue.currentId, player.queue.currentId);
      sequence.add(reopened.queue.currentId);
    }
    expect(sequence[1], priority.id);
    expect(sequence.toSet(), hasLength(rows.length));
    await reopened.next();
    expect(reopened.queue.currentId, isNot(sequence.last));
  });

  test('Q01 跨窗解析晚到不能覆盖新列表', () async {
    await player.playPlaylist(
      playlist(501),
      title: '长歌单',
      query: '',
      sort: 'manual',
      start: 388,
    );
    final last = player.queue.items.last;
    await player.select(last.id, play: true);
    final gate = resolver.gates['已移除的歌曲'] = Completer<AudioLease>();
    final pending = player.next();
    expect(player.queue.currentId, last.id);
    expect(await player.playItems([a]), isTrue);
    gate.complete(resolver.lease(last.value));
    await pending;
    expect(player.queue.items.single.value, a);
    expect(player.playlistWindow, isNull);
  });
  test('Q01 控制器直接超限保留队列并报告明确容量', () async {
    await player.playItems([a]);
    await expectLater(
      player.playItems(List.filled(501, b)),
      throwsA(
        predicate<Object>((e) {
          return readableError(e).contains('500');
        }),
      ),
    );
    expect(player.queue.items.single.value, a);
    expect(engine.opened, ['A:30280']);
  });

  test('Q01 空列表、499、500、满队列复用和候选容量都在提交前检查', () async {
    expect(await player.playItems([]), isFalse);
    await player.playItems([a]);
    final gate = resolver.gates['B'] = Completer<AudioLease>();
    final pending = player.playItems(List.filled(499, b));
    expect(player.appendCapacity, 1);
    expect(
      () => player.addItems([c, c], next: true),
      throwsA(predicate<Object>((e) => readableError(e).contains('1 项'))),
    );
    expect(player.queue.items, hasLength(1));
    player.addItems([c], next: true);
    gate.complete(resolver.lease(b));
    expect(await pending, isTrue);
    expect(player.queue.items, hasLength(500));
    expect(player.queue.items.map((e) => e.id).toSet(), hasLength(500));
    final priority = player.queue.next();
    expect(await player.playOne(c), isTrue);
    expect(player.queue.currentId, priority);
    expect(player.canPlayOne(a), isFalse);
    expect(player.appendCapacity, 0);
    expect(
      () => player.addItems([a]),
      throwsA(predicate<Object>((e) => readableError(e).contains('0 项'))),
    );
    expect(player.queue.items, hasLength(500));
  });

  test('P01 A 完播不能抢走正在解析的 C', () async {
    await player.playItems([a, b, c]);
    final id = player.queue.items.last.id;
    final gate = resolver.gates['C'] = Completer<AudioLease>();
    final pending = player.select(id, play: true);
    player.setSleepTracks(2, SleepAction.pause);
    engine.completeEvents
      ..add(true)
      ..add(true);
    await flush();
    gate.complete(resolver.lease(c));
    expect(await pending, isTrue);
    expect(player.queue.currentId, id);
    expect(engine.opened, ['A:30280', 'C:30280']);
    expect(player.sleep.remainingTracks, 1);
    expect(engine.isPlaying, isTrue);
  });

  test('P03 首次打开未提交就取消，释放没有前曲可恢复的媒体', () async {
    final opening = engine.gates['A:30280'] = Completer<void>();
    final first = player.playItems([a]);
    await flush();
    expect(engine.active, 'A:30280');
    player.cancelPreparation();
    opening.complete();
    expect(await first, isFalse);
    await flush();
    expect(player.queue.items, isEmpty);
    expect(player.committed, isNull);
    expect(engine.active, isNull);
    expect(engine.isPlaying, isFalse);
  });

  test('P03 首次启动时改点 B，B 失败也不能继续播放未提交的 A', () async {
    final pending = resolver.gates['B'] = Completer<AudioLease>();
    Future<bool>? replacement;
    final events = engine.playingEvents.stream.listen((playing) {
      if (playing) replacement ??= player.playItems([b]);
    });
    addTearDown(events.cancel);
    expect(await player.playItems([a]), isFalse);
    pending.completeError(StateError('network'));
    expect(await replacement!, isFalse);
    expect(player.queue.items, isEmpty);
    expect(player.committed, isNull);
    expect(engine.isPlaying, isFalse);
    expect(engine.active, isNull);
    expect(player.canRetry, isTrue);
  });

  test('P03 删除取源中的 B 后只需一次点击恢复暂停的 A', () async {
    await player.playItems([a, b, c]);
    await player.pause();
    final gate = resolver.gates['B'] = Completer<AudioLease>();
    final id = player.queue.items[1].id;
    final pending = player.select(id, play: true);
    player.remove(id);
    gate.complete(resolver.lease(b));
    expect(await pending, isFalse);
    expect(player.wantsPlaying, isFalse);
    expect(engine.isPlaying, isFalse);
    await player.toggle();
    expect(player.playing, isTrue);
    expect(engine.isPlaying, isTrue);
    expect(engine.opened, ['A:30280']);
  });

  for (final mode in PlayMode.values) {
    test('P01 $mode 取消选择或取源失败后只接续一次', () async {
      await player.playItems([a, b, c]);
      player.setMode(mode);
      if (mode == PlayMode.shuffle) player.addItems([b], next: true);
      final expected = player.queue.next(natural: true);
      final gate = resolver.gates['C'] = Completer<AudioLease>();
      final pending = player.select(player.queue.items.last.id, play: true);
      engine.completeEvents
        ..add(true)
        ..add(true);
      if (mode == PlayMode.listLoop) {
        player.cancelPreparation();
        gate.complete(resolver.lease(c));
      } else {
        gate.completeError(StateError('network'));
      }
      expect(await pending, isFalse);
      await flush();
      expect(player.queue.currentId, expected);
      expect(engine.opened, hasLength(2));
      expect(engine.isPlaying, isTrue);
    });
  }

  test('P01 试听尚未完成又点 D，睡眠到期后静音提交 D', () async {
    const d = PlaybackItem(title: 'D');
    await player.playItems([a, b, c, d]);
    player.setSleepTracks(1, SleepAction.pause);
    final gate = resolver.gates['C'] = Completer<AudioLease>();
    final pending = player.audition(c);
    final newest = player.select(player.queue.items.last.id, play: true);
    engine.completeEvents.add(true);
    gate.complete(resolver.lease(c));
    expect(await pending, isFalse);
    expect(await newest, isTrue);
    expect(player.sleep.active, isFalse);
    expect(engine.opened, ['A:30280', 'D:30280']);
    expect(engine.isPlaying, isFalse);
    expect(player.wantsPlaying, isFalse);
  });

  test('P01 完播后暂停并取消不接续，刷新原轨遇完播正常接续', () async {
    await player.playItems([a, b, c]);
    final gate = resolver.gates['C'] = Completer<AudioLease>();
    final pending = player.audition(c);
    engine.completeEvents.add(true);
    await player.pause();
    player.cancelPreparation();
    gate.complete(resolver.lease(c));
    expect(await pending, isFalse);
    await flush();
    expect(engine.opened, ['A:30280']);
    expect(engine.isPlaying, isFalse);
    await player.resume();
    final refresh = resolver.gates['A'] = Completer<AudioLease>();
    final refreshing = player.refreshCurrent();
    engine.completeEvents.add(true);
    refresh.complete(resolver.lease(a));
    expect(await refreshing, isFalse);
    await flush();
    expect(engine.opened, ['A:30280', 'B:30280']);
  });

  test('P02 新列表重试复用起点、重复成员与固定版本，删除失败项使重试失效', () async {
    const fixed = PlaybackItem(
      title: 'B',
      playlistMemberId: 'second',
      pinnedVersionId: 'fixed',
    );
    await player.playItems([a]);
    engine.failOnce = 'B:30280';
    expect(await player.playItems([b, fixed, c], start: 1), isFalse);
    expect(player.queue.current!.value, a);
    final retry = player.retryFailed();
    expect(await player.retryFailed(), isFalse);
    expect(await retry, isTrue);
    expect(player.queue.items.map((e) => e.value), [b, fixed, c]);
    expect(player.queue.current!.value, same(fixed));
    engine.failOnce = 'C:30280';
    await player.next();
    player.remove(player.queue.items.last.id);
    expect(player.canRetry, isFalse);
    expect(await player.retryFailed(), isFalse);
    expect(player.queue.items, hasLength(2));
  });

  test('P02 试听和换音轨重试保留返回点、格式和暂停位置', () async {
    await player.playItems([a, b]);
    final original = player.queue.currentId;
    engine.failOnce = 'C:30280';
    expect(await player.audition(c), isFalse);
    expect(await player.retryFailed(), isTrue);
    await player.seek(const Duration(seconds: 12));
    await player.pause();
    engine.failOnce = 'C:30216';
    expect(await player.applyTrack('30216'), isFalse);
    expect(engine.active, 'C:30280');
    expect(await player.retryFailed(), isTrue);
    expect(engine.active, 'C:30216');
    expect(engine.position, const Duration(seconds: 12));
    expect(engine.isPlaying, isFalse);
    expect(player.auditioning, isTrue);
    expect(player.queue.currentId, original);
    expect(player.queue.current!.value, a);
  });

  for (final paused in [false, true]) {
    for (final rollback in [false, true]) {
      test('P03 删除 B，暂停 $paused，回滚 $rollback', () async {
        await player.playItems([a, b, c]);
        if (paused) await player.pause();
        if (rollback) engine.failOnce = 'B:30280';
        final gate = engine.gates[rollback ? 'A:30280' : 'B:30280'] =
            Completer<void>();
        final id = player.queue.items[1].id;
        final pending = player.select(id, play: true);
        await flush();
        expect(engine.active, rollback ? 'A:30280' : 'B:30280');
        player.remove(id);
        gate.complete();
        expect(await pending, isFalse);
        await flush();
        expect(engine.active, 'A:30280');
        expect(player.queue.current!.value, a);
        expect(player.wantsPlaying, !paused);
        expect(player.playing, !paused);
        expect(engine.isPlaying, !paused);
        expect(player.canRetry, isFalse);
      });
    }
  }

  for (final path in ['whole-chart', 'next']) {
    test('跳过不可用榜单项时保留等待期间的最新暂停意图：$path', () async {
      const unavailable = CatalogueSong(
        id: 'missing',
        provider: 'netease',
        title: '待定',
      );
      final gate = Completer<AudioLease>();
      resolver.gates['待定'] = gate;
      if (path == 'next') {
        await player.playItems([a, PlaybackItem.chart(unavailable), b]);
      }
      final selection = path == 'next'
          ? player.next()
          : player.playItems([PlaybackItem.chart(unavailable), b]);
      await flush();
      await player.pause();
      gate.completeError(const SourceException('not-found', '单曲失效'));
      await selection;
      expect(player.committed!.item.title, 'B');
      expect(player.wantsPlaying, false);
      expect(engine.isPlaying, false);
      expect(player.skippedItems.single.kind, 'not-found');
    });
  }

  test('原位试听保留重复成员身份、固定版本、分组和下一首优先项', () async {
    const member = PlaybackItem(
      title: 'A',
      songId: 'song',
      pinnedVersionId: 'studio',
      playlistMemberId: 'member-1',
    );
    const duplicate = PlaybackItem(
      title: 'A',
      songId: 'song',
      playlistMemberId: 'member-2',
    );
    await player.playItems([member, duplicate], groupTitle: '夜航');
    player.addItems([c], next: true);
    final queue = player.queue;
    final entries = [...queue.items];
    final id = queue.currentId;
    final next = queue.next();
    expect(await player.audition(b), isTrue);
    expect(player.queue, same(queue));
    expect(player.queue.items, entries);
    expect(player.queue.currentId, id);
    expect(player.queue.current!.value, same(member));
    expect(player.queue.current!.value.pinnedVersionId, 'studio');
    expect(player.queue.current!.groupTitle, '夜航');
    expect(player.queue.next(), next);
    expect(player.auditioning, isTrue);
    await player.next();
    expect(player.title, 'C');
    expect(player.auditioning, isFalse);
  });

  test('首次试听等待元信息时可暂停，确切选择及追加队列都保留', () async {
    final metadata = Completer<PlaybackItem?>();
    final pending = player.audition(a, prepareItem: (_) => metadata.future);
    expect(player.preparing, isTrue);
    expect(player.wantsPlaying, isTrue);
    await player.pause();
    player.addItems([c], next: true);
    metadata.complete(b);
    expect(await pending, isTrue);
    expect(player.queue.current!.value, same(b));
    expect(player.queue.items.map((entry) => entry.value), [b, c]);
    expect(player.queue.next(), player.queue.items.last.id);
    expect(player.title, 'B');
    expect(player.wantsPlaying, isFalse);
    expect(engine.isPlaying, isFalse);
  });

  test('暂停中的成功试听从零播放新版本，原队列成员和固定版本不变', () async {
    const member = PlaybackItem(
      title: 'A',
      songId: 'song',
      pinnedVersionId: 'fixed',
      playlistMemberId: 'member',
    );
    await player.playItems([member, b]);
    await player.pause();
    await player.seek(const Duration(seconds: 8));
    final current = player.queue.currentId;
    expect(await player.audition(c), isTrue);
    expect(player.position, Duration.zero);
    expect(player.wantsPlaying, isTrue);
    expect(engine.isPlaying, isTrue);
    expect(player.queue.currentId, current);
    expect(player.queue.current!.value, same(member));
    expect(player.committed!.item, same(c));
    expect(player.auditioning, isTrue);
  });

  test('停止会取消试听元信息准备，迟到结果不重新打开音频', () async {
    await player.playItems([a]);
    final metadata = Completer<PlaybackItem?>();
    late CancelToken token;
    final pending = player.audition(
      b,
      prepareItem: (value) {
        token = value;
        return metadata.future;
      },
    );
    await player.stop();
    expect(token.isCancelled, isTrue);
    metadata.complete(b);
    expect(await pending, isFalse);
    expect(engine.active, isNull);
    expect(engine.opened, ['A:30280']);
    expect(player.wantsPlaying, isFalse);
  });

  test('新播放选择使迟到试听元信息失效', () async {
    await player.playItems([a]);
    final metadata = Completer<PlaybackItem?>();
    final pending = player.audition(b, prepareItem: (_) => metadata.future);
    expect(await player.playItems([c]), isTrue);
    metadata.complete(b);
    expect(await pending, isFalse);
    expect(player.title, 'C');
    expect(engine.opened, ['A:30280', 'C:30280']);
  });

  test('取消分 P 选择保留原曲位置并执行期间最新继续意图', () async {
    await player.playItems([a]);
    await player.seek(const Duration(seconds: 17));
    await player.pause();
    final metadata = Completer<PlaybackItem?>();
    final pending = player.audition(b, prepareItem: (_) => metadata.future);
    await player.resume();
    metadata.complete(null);
    expect(await pending, isFalse);
    expect(player.title, 'A');
    expect(player.position, const Duration(seconds: 17));
    expect(engine.opened, ['A:30280']);
    expect(engine.isPlaying, isTrue);
    expect(player.wantsPlaying, isTrue);
    expect(player.error, isNull);
    expect(player.preparing, isFalse);
  });

  test('试听元信息准备的取消令牌在原生打开期间仍能恢复原曲', () async {
    await player.playItems([a]);
    await player.seek(const Duration(seconds: 17));
    await player.pause();
    final opened = engine.gates['B:30280'] = Completer<void>();
    late CancelToken token;
    final pending = player.audition(
      b,
      prepareItem: (value) async {
        token = value;
        return b;
      },
    );
    await flush();
    expect(engine.active, 'B:30280');
    token.cancel();
    opened.complete();
    expect(await pending, isFalse);
    expect(engine.opened, ['A:30280', 'B:30280', 'A:30280']);
    expect(engine.active, 'A:30280');
    expect(player.position, const Duration(seconds: 17));
    expect(engine.isPlaying, isFalse);
    expect(player.wantsPlaying, isFalse);
    expect(player.error, isNull);
  });

  test('定位保留请求位置，播放越过定位点后才采用原生音频包时间', () async {
    await player.playItems([a, b]);
    await player.pause();
    await player.seek(const Duration(seconds: 13));
    engine.positionEvents.add(const Duration(milliseconds: 12800));
    await flush();
    expect(player.position, const Duration(seconds: 13));
    await player.resume();
    engine.positionEvents.add(const Duration(milliseconds: 12950));
    await flush();
    expect(player.position, const Duration(seconds: 13));
    engine.positionEvents.add(const Duration(milliseconds: 13050));
    await flush();
    expect(player.position, const Duration(milliseconds: 13050));
    await player.seek(const Duration(seconds: 8));
    engine.positionEvents.add(const Duration(milliseconds: 7800));
    await flush();
    expect(player.position, const Duration(seconds: 8));
    await player.next();
    engine.positionEvents.add(const Duration(milliseconds: 20));
    await flush();
    expect(player.position, const Duration(milliseconds: 20));
  });

  test('暂停后向后定位忽略旧位置和目标之前的音频包', () async {
    await player.playItems([a]);
    await player.seek(const Duration(seconds: 13));
    await player.pause();
    await player.seek(const Duration(seconds: 8));
    for (final value in [
      const Duration(seconds: 13),
      const Duration(seconds: 8),
      const Duration(milliseconds: 7802),
    ]) {
      engine.positionEvents.add(value);
      await flush();
      expect(player.position, const Duration(seconds: 8));
    }
    await player.resume();
    engine.positionEvents.add(const Duration(milliseconds: 8050));
    await flush();
    expect(player.position, const Duration(milliseconds: 8050));
  });

  test('快速连续试听只提交最后一次，迟到来源不会替换队列项', () async {
    await player.playItems([a, c]);
    final original = player.queue.current!.value;
    final gate = resolver.gates['B'] = Completer();
    final earlier = player.audition(b);
    expect(await player.audition(c), isTrue);
    gate.complete(resolver.lease(b));
    expect(await earlier, isFalse);
    expect(engine.opened, ['A:30280', 'C:30280']);
    expect(player.queue.current!.value, same(original));
    expect(player.title, 'C');
  });

  test('连续试听全部失败时恢复原位置与试听前暂停意图', () async {
    await player.playItems([a, c]);
    await player.seek(const Duration(seconds: 17));
    await player.pause();
    final gate = engine.gates['B:30280'] = Completer();
    final first = player.audition(b);
    await flush();
    engine.positionEvents.add(Duration.zero);
    final failed = resolver.gates['C'] = Completer();
    final latest = player.audition(c);
    failed.completeError(StateError('source unavailable'));
    expect(await latest, isFalse);
    gate.complete();
    expect(await first, isFalse);
    expect(player.title, 'A');
    expect(player.position, const Duration(seconds: 17));
    expect(engine.position, const Duration(seconds: 17));
    expect(engine.active, 'A:30280');
    expect(engine.isPlaying, isFalse);
    expect(player.wantsPlaying, isFalse);
    expect(player.queue.items.map((item) => item.value), [a, c]);
  });

  test('试听解码失败恢复时采用最新播放意图', () async {
    await player.playItems([a]);
    await player.seek(const Duration(seconds: 23));
    await player.pause();
    engine.failOnce = 'B:30280';
    final restore = engine.gates['A:30280'] = Completer();
    final pending = player.audition(b);
    await flush();
    await player.resume();
    restore.complete();
    expect(await pending, isFalse);
    expect(engine.active, 'A:30280');
    expect(player.position, const Duration(seconds: 23));
    expect(player.wantsPlaying, isTrue);
    expect(engine.isPlaying, isTrue);
  });

  test('试听解码失败恢复时采用最新暂停意图', () async {
    await player.playItems([a]);
    await player.seek(const Duration(seconds: 23));
    engine.failOnce = 'B:30280';
    final restore = engine.gates['A:30280'] = Completer();
    final pending = player.audition(b);
    await flush();
    await player.pause();
    restore.complete();
    expect(await pending, isFalse);
    expect(engine.active, 'A:30280');
    expect(player.position, const Duration(seconds: 23));
    expect(player.wantsPlaying, isFalse);
    expect(engine.isPlaying, isFalse);
  });

  test('试听音源刷新仍使用试听版本，队列设置继续保留', () async {
    const alternate = PlaybackItem(
      title: 'B',
      entry: MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '22'),
        title: 'B',
      ),
    );
    await player.playItems([a, c]);
    await player.audition(alternate);
    await player.applyTrack('30216');
    engine.errorEvents.add('expired');
    await flush();
    expect(player.committed!.entry!.ref, alternate.entry!.ref);
    expect(player.queue.current!.value, a);
    expect(player.auditioning, isTrue);
    expect(resolver.exactEntries.last, alternate.entry);
    expect(resolver.calls.last, '30216');
  });

  test('迟到准备不会抢回新选择，队列仅在成功后替换', () async {
    await player.playItems([a]);
    final previous = player.queue.currentId;
    final gate = resolver.gates['B'] = Completer();
    final delayed = player.playItems([b]);
    expect(player.queue.currentId, previous);
    expect(player.title, 'A');
    await player.playItems([c]);
    gate.complete(resolver.lease(b));
    expect(await delayed, isFalse);
    expect(player.title, 'C');
    expect(engine.opened, ['A:30280', 'C:30280']);
  });

  test('移除当前项清除已提交标题，剩余队列可以继续播放', () async {
    await player.playItems([a, b]);
    player.remove(player.queue.currentId!);
    await flush();
    expect(player.committed, isNull);
    expect(player.duration, Duration.zero);
    expect(player.wantsPlaying, isFalse);
    await player.resume();
    expect(player.title, 'B');
    expect(engine.isPlaying, isTrue);
  });

  test('准备中暂停的意图在完成打开后仍然生效', () async {
    await player.playItems([a]);
    final gate = resolver.gates['B'] = Completer();
    final pending = player.playItems([b]);
    await player.pause();
    gate.complete(resolver.lease(b));
    expect(await pending, isTrue);
    expect(player.title, 'B');
    expect(player.wantsPlaying, isFalse);
    expect(engine.isPlaying, isFalse);
  });

  test('准备期间的入队、更改顺序和移除保留到新队列', () async {
    await player.playItems([a]);
    final gate = resolver.gates['B'] = Completer();
    final pending = player.playItems([a, b, a], start: 1);
    player.addItems([c]);
    player.addItems([const PlaybackItem(title: 'D')], next: true);
    final added = player.queue.items.firstWhere((item) => item.value == c);
    player.move(added.id, player.queue.currentIndex + 1, next: true);
    final removed = player.queue.items.firstWhere(
      (item) => item.value.title == 'D',
    );
    player.remove(removed.id);
    player.addItems([const PlaybackItem(title: 'E')]);
    player.setMode(PlayMode.shuffle);
    player.setGroupShuffle(false);
    gate.complete(resolver.lease(b));

    expect(await pending, isTrue);
    expect(player.queue.items.map((item) => item.value.title), [
      'A',
      'B',
      'C',
      'A',
      'E',
    ]);
    expect(player.queue.next(), added.id);
    expect(player.queue.mode, PlayMode.shuffle);
    expect(player.queue.groupShuffle, isFalse);
  });

  test('新播放取源失败时，新增曲目仍保留在原队列', () async {
    await player.playItems([a]);
    final gate = resolver.gates['B'] = Completer();
    final pending = player.playItems([b]);
    player.addItems([c], next: true);
    gate.completeError(StateError('unavailable'));

    expect(await pending, isFalse);
    expect(player.queue.items.map((item) => item.value), [a, c]);
    expect(player.queue.next(), player.queue.items.last.id);
  });

  test('解码失败恢复已提交来源、位置与暂停状态', () async {
    await player.playItems([a]);
    await player.seek(const Duration(seconds: 17));
    await player.pause();
    engine.failOnce = 'B:30280';
    expect(await player.playItems([b]), isFalse);
    expect(player.title, 'A');
    expect(engine.active, 'A:30280');
    expect(engine.position, const Duration(seconds: 17));
    expect(engine.isPlaying, isFalse);
    expect(player.error, isNotNull);
  });

  test('原生打开期间停止不会在迟到完成后恢复播放', () async {
    await player.playItems([a]);
    final gate = engine.gates['B:30280'] = Completer();
    final pending = player.playItems([b]);
    await flush();
    final stop = player.stop();
    gate.complete();
    expect(await pending, isFalse);
    await stop;
    expect(engine.active, isNull);
    expect(engine.isPlaying, isFalse);
    expect(player.wantsPlaying, isFalse);
  });

  test('打开期间的新选择串行完成，取消项不会提交', () async {
    await player.playItems([a]);
    final gate = engine.gates['B:30280'] = Completer();
    final pending = player.playItems([b]);
    await flush();
    final newest = player.playItems([c]);
    gate.complete();
    expect(await pending, isFalse);
    expect(await newest, isTrue);
    expect(player.title, 'C');
    expect(engine.active, 'C:30280');
  });

  test('自然完播计曲数，手动下一首不消耗睡眠曲数', () async {
    await player.playItems([a, b, c]);
    player.setSleepTracks(1, SleepAction.pause);
    await player.next();
    expect(player.sleep.remainingTracks, 1);
    engine.completeEvents.add(true);
    await flush();
    expect(player.sleep.active, isFalse);
    expect(player.title, 'B');
    expect(engine.isPlaying, isFalse);
  });

  test('末曲重播归零，再次自然完播会接续并计入睡眠', () async {
    await player.playItems([a]);
    await player.seek(const Duration(milliseconds: 99990));
    engine.completeEvents.add(true);
    await flush();
    expect(player.wantsPlaying, isFalse);

    player.addItems([b]);
    await player.resume();
    expect(engine.position, Duration.zero);
    player.setSleepTracks(2, SleepAction.pause);
    engine.completeEvents.add(true);
    await flush();
    expect(player.title, 'B');
    expect(player.sleep.remainingTracks, 1);
  });

  test('中断只刷新一次且保留确切音轨，不隐式换格式', () async {
    const entry = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '17'),
      title: 'A',
    );
    resolver.gates['A'] = Completer<AudioLease>()
      ..complete(resolver.lease(a, null, entry));
    await player.playItems([a]);
    resolver.gates.remove('A');
    expect(await player.applyTrack('30216'), isTrue);
    engine.errorEvents.add('expired');
    await flush();
    expect(resolver.calls, [null, '30216', '30216']);
    expect(resolver.exactEntries, [null, entry, entry]);
    expect(player.queue.current?.value, a);
    engine.errorEvents.add('expired again');
    await flush();
    expect(resolver.calls, hasLength(3));
    expect(player.wantsPlaying, isFalse);
    expect(player.error, isNotNull);
  });

  test('断点续播开启时按位置阈值记录与恢复播放位置', () async {
    await player.playItems([a, b]);
    await player.seek(const Duration(seconds: 25));
    await player.next();
    expect(player.title, 'B');
    expect(engine.position, Duration.zero);

    // 切回 A，25 秒 >= 默认阈值 10 秒，应从 25 秒续播。
    await player.select(player.queue.items.first.id, play: true);
    expect(player.title, 'A');
    expect(player.position, const Duration(seconds: 25));
    expect(engine.position, const Duration(seconds: 25));

    // 将阈值调高至 30 秒，25 秒低于阈值，应从头播放。
    player.setResumePlaybackThresholdSeconds(30);
    await player.next();
    await player.select(player.queue.items.first.id, play: true);
    expect(player.position, Duration.zero);
    expect(engine.position, Duration.zero);

    // 将阈值调为 0 秒，任意非零位置都可续播。
    player.setResumePlaybackThresholdSeconds(0);
    await player.next();
    await player.seek(const Duration(seconds: 2));
    await player.select(player.queue.items.first.id, play: true);
    await player.next();
    expect(player.title, 'B');
    expect(player.position, const Duration(seconds: 2));
    expect(engine.position, const Duration(seconds: 2));
  });

  test('关闭断点续播时不续播且不记录新进度', () async {
    player.setResumePlaybackEnabled(false);
    await player.playItems([a, b]);
    await player.seek(const Duration(seconds: 35));
    await player.next();
    await player.select(player.queue.items.first.id, play: true);
    expect(player.position, Duration.zero);
    expect(engine.position, Duration.zero);
    expect(player.resumePositionCount, 0);

    // 重新开启后也不会恢复关闭期间播过的旧进度。
    player.setResumePlaybackEnabled(true);
    await player.next();
    await player.select(player.queue.items.first.id, play: true);
    expect(player.position, Duration.zero);
    expect(engine.position, Duration.zero);
  });

  test('自然完播或接近结尾时清除断点并从头开始', () async {
    await player.playItems([a, b]);
    await player.seek(const Duration(seconds: 40));
    await player.next();
    await player.select(player.queue.items.first.id, play: true);
    expect(player.position, const Duration(seconds: 40));

    // 自然完播 A 后清除 A 的断点。
    engine.completeEvents.add(true);
    await flush();
    expect(player.title, 'B');
    await player.select(player.queue.items.first.id, play: true);
    expect(player.position, Duration.zero);
    expect(engine.position, Duration.zero);

    // 接近结尾（总长 100 秒，定位至 98 秒，剩余 <= 3 秒）不保留断点。
    await player.seek(const Duration(seconds: 98));
    await player.next();
    await player.select(player.queue.items.first.id, play: true);
    expect(player.position, Duration.zero);
    expect(engine.position, Duration.zero);
  });

  const resumeEntryA = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '101'),
    title: 'A',
    duration: Duration(seconds: 100),
  );
  const resumeEntryB = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '102'),
    title: 'B',
    duration: Duration(seconds: 100),
  );
  final resumeA = PlaybackItem.source(resumeEntryA);
  final resumeB = PlaybackItem.source(resumeEntryB);

  void restoreQueue() {
    player.queue.replace([
      QueueEntry(id: 'restored-a', value: resumeA),
      QueueEntry(id: 'restored-b', value: resumeB),
    ]);
    player.queue.currentId = 'restored-a';
    player.restoreCurrentResumePreview();
  }

  test('停止后切换曲目保留原曲的断点', () async {
    await player.playItems([resumeA, resumeB]);
    final aId = player.queue.items.first.id;
    final bId = player.queue.items.last.id;
    await player.seek(const Duration(seconds: 42));
    await player.stop();
    expect(player.resumePositionCount, 1);

    await player.select(bId, play: true);
    await player.select(aId, play: true);
    expect(player.committed!.entry!.ref, resumeEntryA.ref);
    expect(player.position, const Duration(seconds: 42));
    expect(engine.position, const Duration(seconds: 42));
  });

  for (final selection in ['catalogue', 'source']) {
    test('不同确切来源分别恢复断点，完播不清除其他来源：$selection', () async {
      final item = selection == 'source'
          ? resumeA
          : PlaybackItem.chart(
              const CatalogueSong(
                id: 'resume-chart',
                provider: 'netease',
                title: '榜单歌曲',
                duration: Duration(seconds: 100),
              ),
            );
      void resolveTo(MediaEntry entry) {
        resolver.gates[item.title] = Completer<AudioLease>()
          ..complete(resolver.lease(item, null, entry));
      }

      resolveTo(resumeEntryA);
      await player.playItems([item, c]);
      final id = player.queue.items.first.id;
      await player.seek(const Duration(seconds: 42));
      await player.next();

      resolveTo(resumeEntryB);
      await player.select(id, play: true);
      expect(player.committed!.entry!.ref, resumeEntryB.ref);
      expect(engine.position, Duration.zero);
      await player.seek(const Duration(seconds: 17));
      await player.next();
      await player.select(id, play: true);
      expect(engine.position, const Duration(seconds: 17));

      engine.completeEvents.add(true);
      await flush();
      expect(player.title, 'C');
      resolveTo(resumeEntryA);
      await player.select(id, play: true);
      expect(player.committed!.entry!.ref, resumeEntryA.ref);
      expect(engine.position, const Duration(seconds: 42));
    });
  }

  for (final enabled in [true, false]) {
    test('首次播放采用手动定位并保留设置变化前的请求：续播 $enabled', () async {
      player.setResumePlaybackEnabled(enabled);
      restoreQueue();
      await player.seek(const Duration(seconds: 5));
      player.setResumePlaybackThresholdSeconds(60);
      expect(player.position, const Duration(seconds: 5));
      await player.resume();
      expect(engine.position, const Duration(seconds: 5));

      await player.next();
      expect(engine.position, Duration.zero);
      await player.select('restored-a', play: true);
      expect(engine.position, Duration.zero);
    });
  }

  test('首次播放的手动定位可归零或接近曲末', () async {
    await player.playItems([resumeA, resumeB]);
    await player.seek(const Duration(seconds: 42));
    await player.clear();
    restoreQueue();
    expect(player.position, const Duration(seconds: 42));
    await player.seek(Duration.zero);
    await player.resume();
    expect(engine.position, Duration.zero);

    await player.clear();
    restoreQueue();
    await player.seek(const Duration(seconds: 98));
    await player.resume();
    expect(engine.position, const Duration(seconds: 98));
  });

  test('首次打开失败后重试保留手动位置', () async {
    player.setResumePlaybackEnabled(false);
    restoreQueue();
    await player.seek(const Duration(seconds: 5));
    engine.failOnce = 'A:30280';
    await player.resume();
    expect(player.hasActiveAudio, isFalse);
    expect(player.error, isNotNull);
    expect(player.position, const Duration(seconds: 5));

    await player.resume();
    expect(engine.position, const Duration(seconds: 5));
  });

  test('迟到的首次打开不恢复已成功切走曲目的手动位置', () async {
    restoreQueue();
    await player.seek(const Duration(seconds: 5));
    final gate = resolver.gates['A'] = Completer<AudioLease>();
    final opening = player.resume();
    await flush();
    await player.select('restored-b', play: true);
    gate.complete(resolver.lease(resumeA));
    await opening;
    expect(player.title, 'B');
    expect(engine.position, Duration.zero);

    await player.select('restored-a', play: true);
    expect(engine.position, Duration.zero);
  });

  test('首次播放前定位到曲末按手动接续处理，不消耗睡眠曲数', () async {
    restoreQueue();
    player.setSleepTracks(2, SleepAction.pause);
    await player.seek(const Duration(seconds: 100));
    await player.resume();
    await flush();
    expect(player.title, 'B');
    expect(player.sleep.remainingTracks, 2);
    expect(engine.isPlaying, isTrue);
  });

  test('重启恢复队列时还原断点预览并从断点续播，关闭时归零', () async {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final dir = root.createTempSync('resume-playback-').path;
    final dbPath = p.join(dir, 'library.sqlite3');
    const entryA = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '101'),
      title: '长音频 A',
      duration: Duration(seconds: 100),
    );
    const entryB = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '102'),
      title: '曲目 B',
      duration: Duration(seconds: 100),
    );

    Future<({AppState app, TestEngine engine})> openApp() async {
      final store = LibraryStore.open(dbPath);
      final testEngine = TestEngine();
      final controller = PlaybackController(
        engine: testEngine,
        resolver: TestResolver(),
        library: store,
      );
      final app = AppState(
        library: store,
        playback: controller,
        source: BilibiliClient(),
        catalogues: CatalogueClient(),
        lyricsClient: LyricsClient(),
        vault: IsolatedCredentialVault(),
        dataDirectory: dir,
      );
      await app.initialize(loadRemote: false);
      return (app: app, engine: testEngine);
    }

    final firstRun = await openApp();
    await firstRun.app.playback.playItems([
      PlaybackItem.source(entryA),
      PlaybackItem.source(entryB),
    ]);
    await firstRun.app.playback.seek(const Duration(seconds: 42));
    firstRun.app.saveQueue();
    await firstRun.app.shutdown();
    firstRun.app.playback.dispose();
    firstRun.app.dispose();

    // 再次打开：自动恢复断点预览，点击播放从 42 秒继续。
    final secondRun = await openApp();
    expect(secondRun.app.playback.position, const Duration(seconds: 42));
    expect(secondRun.app.playback.duration, const Duration(seconds: 100));
    await secondRun.app.playback.resume();
    expect(secondRun.engine.position, const Duration(seconds: 42));
    expect(secondRun.app.playback.position, const Duration(seconds: 42));

    // 关闭断点续播并保存，第三次打开应归零并从头播放。
    secondRun.app.setPreference('resumePlaybackEnabled', false);
    secondRun.app.saveQueue();
    await secondRun.app.shutdown();
    secondRun.app.playback.dispose();
    secondRun.app.dispose();

    final thirdRun = await openApp();
    expect(thirdRun.app.resumePlaybackEnabled, isFalse);
    expect(thirdRun.app.playback.position, Duration.zero);
    await thirdRun.app.playback.resume();
    expect(thirdRun.engine.position, Duration.zero);
    thirdRun.app.clearResumePositions();
    expect(thirdRun.app.playback.resumePositionCount, 0);
    await thirdRun.app.shutdown();
    thirdRun.app.playback.dispose();
    thirdRun.app.dispose();
  });

  test('播放进度持续推进时自动清除残留的 buffering 状态', () async {
    await player.playItems([a]);
    expect(player.playing, isTrue);
    engine.bufferingEvents.add(true);
    await flush();
    expect(player.buffering, isTrue);

    engine.positionEvents.add(const Duration(milliseconds: 500));
    await flush();
    expect(player.buffering, isFalse);
  });

  test('长歌单切随机模式后下一首不重播当前曲目', () async {
    final rows = playlist(5);
    expect(
      await player.playPlaylist(
        rows,
        title: '随机切歌单',
        query: '',
        sort: 'manual',
        start: 2,
      ),
      isTrue,
    );
    final initialMember = player.committed!.item.playlistMemberId;
    expect(initialMember, 'member-2');

    player.setMode(PlayMode.shuffle);
    await player.next();
    expect(player.committed!.item.playlistMemberId, isNot(initialMember));
  });

  test('长歌单随机模式遇到不可用曲目后不重复重试且可正常回绕新一轮', () async {
    final failedMember = 'member-1';
    final attempts = <String?>[];
    final failingResolver = _MemberFailingResolver(
      failingMembers: {failedMember},
      onResolve: attempts.add,
    );
    final customPlayer = PlaybackController(
      engine: TestEngine(),
      resolver: failingResolver,
    );
    addTearDown(() async {
      await customPlayer.shutdown();
      customPlayer.dispose();
    });

    customPlayer.setMode(PlayMode.shuffle);
    expect(
      await customPlayer.playPlaylist(
        playlist(5),
        title: '含不可用曲目的随机歌单',
        query: '',
        sort: 'manual',
        start: 0,
      ),
      isTrue,
    );
    final seenInFirstRound = <String?>{
      customPlayer.committed!.item.playlistMemberId,
    };
    // 4 playable songs total: 3 more next() steps should finish round 1.
    for (var i = 0; i < 3; i++) {
      await customPlayer.next();
      seenInFirstRound.add(customPlayer.committed!.item.playlistMemberId);
    }
    expect(seenInFirstRound, hasLength(4));
    expect(seenInFirstRound, isNot(contains(failedMember)));
    // The unavailable member should only have been attempted at most once during round 1.
    expect(
      attempts.where((member) => member == failedMember).length,
      lessThanOrEqualTo(1),
    );

    // One more next() must wrap into round 2 instead of stopping permanently.
    final lastOfRound1 = customPlayer.committed!.item.playlistMemberId;
    await customPlayer.next();
    expect(customPlayer.playing, isTrue);
    expect(customPlayer.committed!.item.playlistMemberId, isNot(failedMember));
    expect(customPlayer.committed!.item.playlistMemberId, isNot(lastOfRound1));
  });

  test('长歌单在起始曲目之前连续按上一首持续前退不乒乓死循环', () async {
    expect(
      await player.playPlaylist(
        playlist(501),
        title: '历史前退歌单',
        query: '',
        sort: 'manual',
        start: 400,
      ),
      isTrue,
    );
    expect(player.committed!.item.playlistMemberId, 'member-400');

    await player.previous();
    expect(player.committed!.item.playlistMemberId, 'member-399');
    await player.previous();
    expect(player.committed!.item.playlistMemberId, 'member-398');
    await player.previous();
    expect(player.committed!.item.playlistMemberId, 'member-397');

    // Pressing next walks back forward cleanly through the backed-out history.
    await player.next();
    expect(player.committed!.item.playlistMemberId, 'member-398');
  });

  test('新长歌单打开期间插队且首曲失败时不丢失插队项且不卡死下一首', () async {
    final firstGate = Completer<void>();
    final gatedResolver = _MemberFailingResolver(
      failingMembers: const {'member-0'},
      memberGates: {'member-0': firstGate},
    );
    final customPlayer = PlaybackController(
      engine: TestEngine(),
      resolver: gatedResolver,
    );
    addTearDown(() async {
      await customPlayer.shutdown();
      customPlayer.dispose();
    });

    final opening = customPlayer.playPlaylist(
      playlist(5),
      title: '首曲失败歌单',
      query: '',
      sort: 'manual',
      start: 0,
    );
    await flush();
    customPlayer.addItems([const PlaybackItem(title: '插队曲 X')], next: true);
    firstGate.complete();
    expect(await opening, isTrue);

    // Either X played directly via priority or is queued next without stalling.
    final playedTitles = <String>[customPlayer.title];
    await customPlayer.next();
    playedTitles.add(customPlayer.title);
    expect(playedTitles, contains('插队曲 X'));
    expect(customPlayer.playing, isTrue);
  });
}

class _MemberFailingResolver extends TestResolver {
  _MemberFailingResolver({
    this.failingMembers = const {},
    this.memberGates = const {},
    this.onResolve,
  });

  final Set<String> failingMembers;
  final Map<String, Completer<void>> memberGates;
  final void Function(String? memberId)? onResolve;

  @override
  Future<AudioLease> resolve(
    PlaybackItem item, {
    required AudioQuality quality,
    MediaEntry? exactEntry,
    String? formatId,
    CancelToken? cancelToken,
  }) async {
    final memberId = item.playlistMemberId;
    onResolve?.call(memberId);
    if (memberId != null && memberGates.containsKey(memberId)) {
      await memberGates[memberId]!.future;
    }
    if (memberId != null && failingMembers.contains(memberId)) {
      throw const SourceException('not-found', '曲目已失效');
    }
    return super.resolve(
      item,
      quality: quality,
      exactEntry: exactEntry,
      formatId: formatId,
      cancelToken: cancelToken,
    );
  }
}
