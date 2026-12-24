import 'dart:async';

import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import 'test_support.dart';

const first = MediaEntry(
  ref: SourceRef('BV1GJ411x7h7', cid: '1'),
  title: 'A',
);
const second = MediaEntry(
  ref: SourceRef('BV1GJ411x7h7', cid: '2'),
  title: 'B',
);
const third = MediaEntry(
  ref: SourceRef('BV1GJ411x7h7', cid: '3'),
  title: 'C',
);
Future<void> flush() => Future<void>.delayed(Duration.zero);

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

  test('单首优先复用当前重复项，新分 P 插在当前项后，原历史与下一首保留', () async {
    await player.playItems([
      PlaybackItem.source(first),
      PlaybackItem.source(second),
      PlaybackItem.source(first),
    ]);
    final original = player.queue.items.map((item) => item.id).toList();
    await player.select(original.last, play: true);
    player.addItems([const PlaybackItem(title: '显式下一首')], next: true);
    final priority = player.queue.next();
    expect(await player.playOne(PlaybackItem.source(first)), isTrue);
    expect(player.queue.currentId, original.last);
    expect(player.queue.items.length, 4);
    expect(await player.playOne(PlaybackItem.source(third)), isTrue);
    expect(player.queue.items.map((item) => item.value.title), [
      'A',
      'B',
      'A',
      'C',
      '显式下一首',
    ]);
    expect(player.queue.previous(), original.last);
    expect(player.queue.next(), priority);
    player.remove(original.first);
    expect(
      player.queue.items
          .where((item) => item.value.entry?.ref == first.ref)
          .length,
      1,
    );
  });
  test('失败单首点播保留原队列实例、实际位置与优先项', () async {
    await player.playItems([
      PlaybackItem.source(first),
      PlaybackItem.source(second),
    ]);
    final queue = player.queue;
    await player.seek(const Duration(seconds: 17));
    resolver.gates['C'] = Completer<AudioLease>()
      ..completeError(const SourceException('audio-check', '前段失败'));
    expect(await player.playOne(PlaybackItem.source(third)), isFalse);
    expect(identical(player.queue, queue), isTrue);
    expect(player.position, const Duration(seconds: 17));
    expect(engine.opened, ['A:30280']);
  });
  test('换轨准备中继续推进及定位，以提交时进度和最新暂停意图打开同一 BV/cid', () async {
    final item = PlaybackItem.source(first);
    await player.playItems([item, PlaybackItem.source(second)]);
    final id = player.queue.currentId;
    await player.seek(const Duration(seconds: 17));
    final gate = resolver.gates['A'] = Completer<AudioLease>();
    final pending = player.applyTrack('30216');
    engine.positionEvents.add(const Duration(seconds: 19));
    await player.seek(const Duration(seconds: 23));
    await player.pause();
    gate.complete(resolver.lease(item, '30216', first));
    expect(await pending, isTrue);
    expect(player.queue.currentId, id);
    expect(player.committed!.entry!.ref, first.ref);
    expect(player.position, const Duration(seconds: 23));
    expect(player.wantsPlaying, isFalse);
  });
  test('快速连续换轨只提交最后候选，迟到候选不重开原生声音', () async {
    final item = PlaybackItem.source(first);
    await player.playItems([item]);
    final old = resolver.gates['A'] = Completer<AudioLease>();
    final pending = player.applyTrack('30216');
    final newest = resolver.gates['A'] = Completer<AudioLease>();
    final chosen = player.applyTrack('30232');
    await player.pause();
    newest.complete(resolver.lease(item, '30232', first));
    expect(await chosen, isTrue);
    old.complete(resolver.lease(item, '30216', first));
    expect(await pending, isFalse);
    expect(engine.opened, ['A:30280', 'A:30232']);
    expect(player.committed!.track!.id, '30232');
    expect(engine.isPlaying, isFalse);
  });
  test('取消准备执行等待期间的最新继续意图，保留原音轨及位置', () async {
    final item = PlaybackItem.source(first);
    await player.playItems([item]);
    await player.pause();
    await player.seek(const Duration(seconds: 17));
    final gate = resolver.gates['A'] = Completer<AudioLease>();
    final pending = player.applyTrack('30216');
    await player.resume();
    player.cancelPreparation();
    await flush();
    expect(engine.isPlaying, isTrue);
    expect(player.position, const Duration(seconds: 17));
    gate.complete(resolver.lease(item, '30216', first));
    expect(await pending, isFalse);
    expect(engine.opened, ['A:30280']);
  });
  test('默认偏好不打断当前音轨，在途当曲偏好独立于后续默认修改', () async {
    final item = PlaybackItem.source(first);
    await player.playItems([item]);
    final active = engine.active;
    player.setQuality(AudioQuality.dataSaver);
    expect(engine.active, active);
    expect(player.committed!.quality, AudioQuality.automatic);
    final gate = resolver.gates['A'] = Completer<AudioLease>();
    final pending = player.applyQuality(AudioQuality.compatible);
    player.setQuality(AudioQuality.automatic);
    gate.complete(resolver.lease(item, '30216', first));
    expect(await pending, isTrue);
    expect(resolver.qualities.last, AudioQuality.compatible);
    expect(player.committed!.quality, AudioQuality.compatible);
    expect(player.quality, AudioQuality.automatic);
  });
  test('拖到末尾只接续，不消耗自然睡眠；播完当前曲跟随手动切歌', () async {
    await player.playItems([
      PlaybackItem.source(first),
      PlaybackItem.source(second),
      PlaybackItem.source(third),
    ]);
    player.setSleepCurrent(SleepAction.pause);
    await player.seek(const Duration(seconds: 100));
    await flush();
    expect(player.title, 'B');
    expect(player.sleep.remainingTracks, 1);
    await player.next();
    expect(player.title, 'C');
    expect(player.sleep.remainingTracks, 1);
    engine.completeEvents.add(true);
    await flush();
    expect(player.sleep.active, isFalse);
    expect(engine.isPlaying, isFalse);
    expect(player.title, 'C');
  });
  test('设备错误导致回滚无法打开时，继续播放恢复原试听音轨和位置', () async {
    await player.playItems([PlaybackItem.source(first)]);
    final slot = player.queue.currentId;
    await player.audition(PlaybackItem.source(second));
    await player.applyTrack('30216');
    await player.pause();
    await player.seek(const Duration(seconds: 17));
    final device = engine.gates['B:30216'] = Completer<void>();
    final refreshing = player.refreshCurrent();
    await flush();
    device.completeError(const SourceException('audio-output', '输出端点不可用'));
    expect(await refreshing, isFalse);
    expect(player.errorKind, 'audio-output');
    expect(player.hasActiveAudio, isFalse);
    expect(player.queue.currentId, slot);
    expect(player.position, const Duration(seconds: 17));
    expect(player.wantsPlaying, isFalse);

    engine.gates.remove('B:30216');
    await player.resume();
    expect(player.queue.currentId, slot);
    expect(player.committed!.entry!.ref, second.ref);
    expect(player.committed!.track!.id, '30216');
    expect(engine.position, const Duration(seconds: 17));
    expect(player.auditioning, isTrue);
    expect(engine.isPlaying, isTrue);
  });
  test('睡眠退出先停止原生声音并保留队列，再调用宿主退出', () async {
    await player.playItems([
      PlaybackItem.source(first),
      PlaybackItem.source(second),
    ]);
    var exits = 0;
    player.onSleepExit = () async {
      expect(engine.active, isNull);
      expect(player.queue.items.length, 2);
      exits++;
    };
    player.setSleepTracks(1, SleepAction.close);
    engine.completeEvents.add(true);
    await flush();
    await flush();
    expect(exits, 1);
    expect(player.position, Duration.zero);
    expect(player.sleepActionPending, isFalse);
    expect(player.sleepError, isNull);
  });
  test('试听后的地址刷新保留试听确切来源、队列项及选择快照', () async {
    await player.playItems([
      PlaybackItem.source(first),
      PlaybackItem.source(third),
    ]);
    final id = player.queue.currentId;
    await player.audition(PlaybackItem.source(second));
    await player.applyTrack('30216');
    await player.seek(const Duration(seconds: 17));
    await player.pause();
    expect(await player.refreshCurrent(), isTrue);
    expect(player.queue.currentId, id);
    expect(player.queue.current!.value.entry!.ref, first.ref);
    expect(player.committed!.entry!.ref, second.ref);
    expect(player.committed!.track!.id, '30216');
    expect(player.position, const Duration(seconds: 17));
    expect(player.wantsPlaying, isFalse);
    expect(player.auditioning, isTrue);
  });
  test('恢复到期的试听地址保持确切音轨与位置，并执行等待期间的最新暂停意图', () async {
    await player.playItems([
      PlaybackItem.source(first),
      PlaybackItem.source(third),
    ]);
    final queue = player.queue;
    final id = queue.currentId;
    final item = PlaybackItem.source(second);
    final source = resolver.lease(item, '30216', second);
    resolver.gates['B'] = Completer<AudioLease>()
      ..complete(
        AudioLease(
          item: source.item,
          uri: source.uri,
          entry: source.entry,
          track: source.track,
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
        ),
      );
    await player.audition(item);
    await player.applyTrack('30216');
    await player.pause();
    await player.seek(const Duration(seconds: 17));
    player.setQuality(AudioQuality.dataSaver);
    final gate = resolver.gates['B'] = Completer<AudioLease>();
    final resuming = player.resume();
    expect(player.preparing, isTrue);
    await player.pause();
    gate.complete(source);
    await resuming;
    expect(identical(player.queue, queue), isTrue);
    expect(player.queue.currentId, id);
    expect(player.queue.current!.value.entry!.ref, first.ref);
    expect(resolver.exactEntries.last!.ref, second.ref);
    expect(resolver.calls.last, '30216');
    expect(resolver.qualities.last, AudioQuality.automatic);
    expect(player.committed!.entry!.ref, second.ref);
    expect(player.committed!.selectedFormatId, '30216');
    expect(player.position, const Duration(seconds: 17));
    expect(player.auditioning, isTrue);
    expect(player.wantsPlaying, isFalse);
    expect(engine.isPlaying, isFalse);
  });
  test('到期地址刷新失败保留已提交音轨、队列、位置及最新继续意图，显示来源原因', () async {
    final item = PlaybackItem.source(first);
    final source = resolver.lease(item, '30280', first);
    resolver.gates['A'] = Completer<AudioLease>()
      ..complete(
        AudioLease(
          item: source.item,
          uri: source.uri,
          entry: source.entry,
          track: source.track,
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
        ),
      );
    await player.playItems([item, PlaybackItem.source(third)]);
    await player.pause();
    await player.seek(const Duration(seconds: 17));
    final queue = player.queue;
    final committed = player.committed;
    resolver.gates['A'] = Completer<AudioLease>()
      ..completeError(const SourceException('network', '来源读取超时，请重试'));
    await player.resume();
    expect(identical(player.queue, queue), isTrue);
    expect(identical(player.committed, committed), isTrue);
    expect(engine.opened, ['A:30280']);
    expect(player.position, const Duration(seconds: 17));
    expect(player.wantsPlaying, isTrue);
    expect(engine.isPlaying, isTrue);
    expect(player.errorKind, 'network');
    expect(player.error, '来源读取超时，请重试');
  });
  test('已到末尾且地址到期的恢复重新取得同一音轨，从开头播放', () async {
    final item = PlaybackItem.source(first);
    final source = resolver.lease(item, '30280', first);
    resolver.gates['A'] = Completer<AudioLease>()
      ..complete(
        AudioLease(
          item: source.item,
          uri: source.uri,
          entry: source.entry,
          track: source.track,
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
        ),
      );
    await player.playItems([item]);
    final id = player.queue.currentId;
    await player.pause();
    await player.seek(const Duration(seconds: 100));
    resolver.gates.remove('A');
    await player.resume();
    expect(player.queue.currentId, id);
    expect(player.committed!.entry!.ref, first.ref);
    expect(player.committed!.track!.id, '30280');
    expect(player.position, Duration.zero);
    expect(engine.position, Duration.zero);
    expect(engine.isPlaying, isTrue);
  });
}
