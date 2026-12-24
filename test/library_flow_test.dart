import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:bilimusic/ui/choice_dialog.dart';
import 'package:bilimusic/ui/cover_dialog.dart';
import 'package:bilimusic/ui/desktop_menu.dart';
import 'package:bilimusic/ui/queue_actions.dart';
import 'package:bilimusic/ui/versions_dialog.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:dio/dio.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _LibraryResolver implements PlaybackResolver {
  _LibraryResolver(this.store);
  final LibraryStore store;
  @override
  Future<AudioLease> resolve(
    PlaybackItem item, {
    required AudioQuality quality,
    MediaEntry? exactEntry,
    String? formatId,
    CancelToken? cancelToken,
  }) async {
    final song = item.songId == null ? null : store.song(item.songId!);
    final version = song == null
        ? null
        : store.version(
            item.explicitVersionId ??
                item.pinnedVersionId ??
                song.defaultVersionId!,
          );
    final entry = exactEntry ?? version?.entry ?? item.entry;
    return AudioLease(item: item, uri: entry!.ref.key, entry: entry);
  }
}

class _SearchSource extends BilibiliClient {
  final searches = <String, (CancelToken, Completer<SourcePage<MediaEntry>>)>{};
  final metadataRequests = <String, (CancelToken, Completer<MediaEntry>)>{};
  @override
  Future<SourcePage<MediaEntry>> searchVideos(
    String query, {
    int page = 1,
    int pageSize = 30,
    String order = 'totalrank',
    bool musicOnly = true,
    CancelToken? cancelToken,
  }) {
    final result = Completer<SourcePage<MediaEntry>>();
    searches[query] = (cancelToken!, result);
    return result.future;
  }

  @override
  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) {
    final result = Completer<MediaEntry>();
    metadataRequests[ref.key] = (cancelToken!, result);
    return result.future;
  }

  @override
  Future<SourcePage<MediaEntry>> creatorVideos(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async => const SourcePage([]);

  @override
  Future<List<VideoCollection>> collections(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async => const [];
}

MediaEntry entry(String cid, String title, {String? artwork}) => MediaEntry(
  ref: SourceRef('BV1GJ411x7h7', cid: cid),
  title: title,
  artists: const ['SlowTune 演示'],
  duration: const Duration(seconds: 100),
  artwork: artwork,
  uploader: '音乐作者',
  uploaderId: cid,
);

Future<Uint8List> imageFixture() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 200, 200),
    ui.Paint()..color = const ui.Color(0xFFFF6F51),
  );
  canvas.drawRect(
    const ui.Rect.fromLTWH(200, 0, 200, 200),
    ui.Paint()..color = const ui.Color(0xFF315C8F),
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(400, 200);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

void main() {
  late AppState app;
  late TestEngine engine;
  late _SearchSource source;
  late String playlistId;
  late String songId;
  late String studio;
  late String live;
  late List<PlaylistMember> members;

  Future<void> open(WidgetTester tester, {int count = 3}) async {
    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final runtime = base.createTempSync('library-flow-');
    final store = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
    final song = store.saveSource(entry('11', '风从远方来'), favorite: true);
    songId = song.id;
    store.saveSource(entry('22', '风从远方来 · 现场'), targetSongId: song.id);
    studio = store.versions(song.id).first.id;
    live = store.versions(song.id).last.id;
    store.labelVersion(studio, '录音室', 'studio');
    store.labelVersion(live, '现场', 'live');
    final other = store.saveSource(entry('33', '下一首 · 无封面测试'), favorite: true);
    for (final ref in ['11', '22', '33']) {
      store.saveLyrics(
        SavedLyrics(refKey: entry(ref, '').ref.key, text: '[00:00]测试歌词'),
      );
    }
    playlistId = store.createPlaylist('晚风与散步');
    store.addMember(playlistId, song.id, pinnedVersionId: studio);
    store.addMember(playlistId, song.id);
    store.addMember(playlistId, other.id);
    for (var i = 3; i < count; i++) {
      store.addMember(playlistId, song.id);
    }
    members = store.members(playlistId);
    engine = TestEngine();
    source = _SearchSource();
    app = AppState(
      library: store,
      playback: PlaybackController(
        engine: engine,
        resolver: _LibraryResolver(store),
        library: store,
      ),
      source: source,
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
    );
    app.navigate(AppPage.playlist, playlist: playlistId);
    app.setPreference('themeMode', 'dark');
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closing = app.shutdown();
      await tester.pump();
      await closing;
      app.playback.dispose();
      app.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
  }

  testWidgets('D01 替换时废弃旧重试和满队列确认，缓存搜索重新点播使用新偏好', (tester) async {
    await open(tester);
    final pc = app.playback;
    pc.setQuality(AudioQuality.dataSaver);
    final backup = await tester.runAsync(app.library.exportBackup);
    pc.setQuality(AudioQuality.automatic);
    final original = PlaybackItem.source(entry('33', '原曲'));
    expect(await pc.playItems(List.filled(500, original)), isTrue);
    app.saveQueue();

    const result = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '11'),
      title: '风从远方来',
      boardV2: 2017,
    );
    final search = app.search(result.title, navigateToPage: false);
    final request = source.searches[result.title]!.$2;
    request.complete(const SourcePage([result]));
    await search;
    expect(app.filteredSearch.single.ref, result.ref);
    engine.failOnce = result.ref.key;
    expect(await pc.playItems([PlaybackItem.source(result)]), isFalse);
    expect(pc.canRetry, isTrue);
    expect(pc.queue.items, hasLength(500));

    final context = tester.element(
      find.byKey(const ValueKey('library-play-all')),
    );
    final choice = submitQueue(
      context,
      pc,
      app.filteredSearch,
      PlaybackItem.source,
      operation: QueueOperation.append,
    );
    await tester.pumpAndSettle();
    expect(find.text('播放队列已满'), findsOneWidget);
    final plan = await tester.runAsync(
      () => app.library.previewImport(backup!, replace: true),
    );
    // The database worker needs real time while the player's serial queue
    // runs on the widget test clock. Keep both advancing until it settles.
    var imported = false;
    final importing = app
        .importBackup(plan!)
        .whenComplete(() => imported = true);
    for (var i = 0; i < 200 && !imported; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(imported, isTrue);
    await importing;
    await tester.tap(find.byKey(const ValueKey('queue-range-confirm')));
    await tester.pumpAndSettle();
    expect(await choice, isFalse);
    expect(find.text('播放队列已变化，请重新选择范围'), findsOneWidget);
    expect(await pc.retryFailed(), isFalse);
    expect(pc.queue.items, isEmpty);
    expect(engine.active, isNull);
    expect(app.library.preference<Object?>('queue', null), isNull);

    final cached = app.search(result.title, navigateToPage: false);
    expect(source.searches[result.title]!.$2, same(request));
    await cached;
    expect(
      await submitQueue(context, pc, app.filteredSearch, PlaybackItem.source),
      isTrue,
    );
    expect(pc.queue.items.single.value.entry?.ref, result.ref);
    expect(pc.quality, AudioQuality.dataSaver);
    expect(engine.active, result.ref.key);
  });

  testWidgets('Q01 播放全部 501 项先确认，取消不改变原队列，再选范围保留固定版本', (tester) async {
    await open(tester, count: 501);
    final pc = app.playback;
    final old = PlaybackItem.source(entry('33', '原曲'));
    await pc.playItems([old, old]);
    await pc.seek(const Duration(seconds: 17));
    final ids = pc.queue.items.map((e) => e.id).toList();
    final play = find.byKey(const ValueKey('library-play-all'));
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(find.text('操作未完成，请重试'), findsNothing);
    expect(find.textContaining('501 项'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('queue-range-cancel')));
    await tester.pumpAndSettle();
    expect(pc.queue.items.map((e) => e.id), ids);
    expect(pc.queue.currentId, ids.first);
    expect(pc.position, const Duration(seconds: 17));
    expect(engine.isPlaying, isTrue);
    expect(engine.opened, hasLength(1));
    await tester.tap(play);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('queue-range-confirm')));
    await tester.pumpAndSettle();
    expect(pc.queue.items, hasLength(500));
    expect(
      pc.queue.items.map((e) => e.value.playlistMemberId),
      members.take(500).map((e) => e.id),
    );
    expect(pc.queue.items.first.value.pinnedVersionId, studio);
    expect(engine.opened, hasLength(2));
  });

  testWidgets('Q01 管理菜单追加 50 只剩 20，确认期间变动后拒绝过期选择', (tester) async {
    await open(tester, count: 50);
    final pc = app.playback;
    await pc.playItems(
      List.filled(480, PlaybackItem.source(entry('33', '原曲'))),
    );
    final id = pc.queue.currentId;
    Future<void> append() async {
      await tester.tap(find.byKey(const ValueKey('library-manage')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入队尾').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('剩余 20 项'), findsOneWidget);
    }

    await append();
    pc.moveToTail(pc.queue.items[2].id);
    final ids = pc.queue.items.map((e) => e.id).toList();
    await tester.tap(find.byKey(const ValueKey('queue-range-confirm')));
    await tester.pumpAndSettle();
    expect(pc.queue.items.map((e) => e.id), ids);
    expect(find.textContaining('队列已变化'), findsOneWidget);
    await append();
    await tester.tap(find.byKey(const ValueKey('queue-range-confirm')));
    await tester.pumpAndSettle();
    expect(pc.queue.currentId, id);
    expect(pc.queue.items, hasLength(500));
    expect(
      pc.queue.items.skip(480).map((e) => e.value.playlistMemberId),
      members.take(20).map((m) => m.id),
    );
    expect(engine.opened, hasLength(1));
  });

  testWidgets('Q01 整单播放从第 500 项跨到第 501 项并保留固定成员', (tester) async {
    await open(tester, count: 501);
    final player = app.playback;
    await tester.tap(find.byKey(const ValueKey('library-play-all')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('queue-range-start')),
      '500',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('queue-range-continuous')));
    await tester.pumpAndSettle();
    expect(player.playlistWindow?.total, 501);
    expect(player.committed?.item.playlistMemberId, members[499].id);
    expect(engine.opened, hasLength(1));
    // The active plan keeps the snapshot even if the original list changes.
    app.library.reorderMembers(
      playlistId,
      members.reversed.map((member) => member.id).toList(),
    );
    await player.next();
    expect(player.committed?.item.playlistMemberId, members[500].id);
    expect(engine.opened, hasLength(2));
  });

  testWidgets('Q01 5000 项仅读取确认的范围，队满单曲可取消或替换', (tester) async {
    await open(tester);
    final pc = app.playback;
    final context = tester.element(
      find.byKey(const ValueKey('library-play-all')),
    );
    final converted = <int>[];
    final result = submitQueue(context, pc, List.generate(5000, (i) => i), (i) {
      converted.add(i);
      return PlaybackItem.source(entry('11', '第 $i 项'));
    }, omitted: 3);
    await tester.pumpAndSettle();
    expect(find.textContaining('3 项来源不可用'), findsOneWidget);
    expect(converted, isEmpty);
    final confirm = find.byKey(const ValueKey('queue-range-confirm'));
    final input = find.byKey(const ValueKey('queue-range-start'));
    await tester.enterText(input, '4502');
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(input, '4501');
    await tester.pump();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(converted, List.generate(500, (i) => 4500 + i));
    expect(pc.queue.items, hasLength(500));
    final id = pc.queue.currentId;
    final single = PlaybackItem.source(entry('33', '新曲'));
    Future<bool> play() => submitQueue(
      context,
      pc,
      [single],
      (item) => item,
      operation: QueueOperation.play,
    );
    final cancel = play();
    await tester.pumpAndSettle();
    expect(find.text('播放队列已满'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('queue-range-cancel')));
    await tester.pumpAndSettle();
    expect(await cancel, isFalse);
    expect(pc.queue.currentId, id);
    final replace = play();
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(await replace, isTrue);
    expect(pc.queue.items.single.value, same(single));
  });

  Future<void> openVersions(WidgetTester tester, String memberId) async {
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('library-search')),
    );
    field.focusNode!.requestFocus();
    await tester.pump();
    tester
        .widget<TextButton>(find.byKey(ValueKey('library-versions-$memberId')))
        .onPressed!();
    await tester.pumpAndSettle();
  }

  testWidgets('未聚焦歌曲行首次点击更多即可加入队尾和打开版本', (tester) async {
    await open(tester);
    final row = find.byKey(ValueKey('library-row-${members[1].id}'));
    final more = find.descendant(
      of: row,
      matching: find.byType(DesktopPopupMenuButton<String>),
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入队尾'));
    await tester.pumpAndSettle();
    expect(
      app.playback.queue.items.single.value.playlistMemberId,
      members[1].id,
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放版本'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaybackVersionsDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    final trigger = tester.widget<IconButton>(
      find.descendant(of: more, matching: find.byType(IconButton)),
    );
    expect(trigger.focusNode!.hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长歌单列表的新建入口固定，Esc 逐层还原焦点', (tester) async {
    await open(tester);
    for (var index = 0; index < 30; index++) {
      app.library.createPlaylist('用于验证滚动与文字换行的歌单 $index');
    }
    final count = app.library.playlists().length;
    final row = find.byKey(ValueKey('library-row-${members[1].id}'));
    final more = find.descendant(
      of: row,
      matching: find.byType(DesktopPopupMenuButton<String>),
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入歌单'));
    await tester.pumpAndSettle();

    final chooser = find.byType(DesktopChoiceDialog);
    final create = find.byKey(const ValueKey('playlist-picker-create'));
    final footer = tester.getRect(create);
    final scrollable = find.descendant(
      of: chooser,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getRect(create), footer);

    await tester.tap(create);
    await tester.pumpAndSettle();
    final input = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '歌单名称',
    );
    expect(input, findsOneWidget);
    await tester.enterText(input, '按 Esc 不创建');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(chooser, findsOneWidget);
    expect(app.library.playlists().length, count);
    final createButton = tester.widget<TextButton>(
      find.descendant(of: create, matching: find.byType(TextButton)),
    );
    expect(createButton.focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(chooser, findsNothing);
    final trigger = tester.widget<IconButton>(
      find.descendant(of: more, matching: find.byType(IconButton)),
    );
    expect(trigger.focusNode!.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入歌单'));
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.enterText(input, '从选择弹窗新建');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(chooser, findsNothing);
    final newList = app.library.playlists().singleWhere(
      (list) => list.name == '从选择弹窗新建',
    );
    expect(app.library.members(newList.id).single.songId, songId);
  });

  testWidgets('150% 文字缩放时歌单与收藏歌曲行容纳歌手和固定版本', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    for (final page in [AppPage.playlist, AppPage.favorites]) {
      app.navigate(page, playlist: playlistId);
      await tester.pumpAndSettle();
      final track = tester.widget<TrackRow>(find.byType(TrackRow).first);
      final rowId = (track.key! as ValueKey<String>).value.substring(
        'library-row-'.length,
      );
      final height = tester.getSize(find.byKey(ValueKey(rowId))).height;
      final list = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      expect(height, greaterThan(64));
      expect(list.itemExtent, height);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('无默认版本的合法导入仍可复制首个来源并查看 UP', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      final document = jsonDecode(await app.library.exportBackup()) as Map;
      final songs = (document['library'] as Map)['songs'] as List;
      (songs.first as Map).remove('defaultVersionId');
      final preview = await app.library.previewImport(
        jsonEncode(document),
        replace: true,
      );
      expect(preview.canCommit, isTrue);
      await app.library.commitImport(preview);
    });
    app.changed();
    await tester.pumpAndSettle();
    expect(app.library.song(songId)!.defaultVersionId, isNull);
    final row = find.byKey(ValueKey('library-row-${members[1].id}'));
    final more = find.descendant(
      of: row,
      matching: find.byType(DesktopPopupMenuButton<String>),
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制来源链接'));
    await tester.pumpAndSettle();
    expect(copied, app.library.versions(songId).first.entry!.sourceUrl);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看 UP / 博主'));
    await tester.pumpAndSettle();
    expect(app.page, AppPage.creator);
    expect(app.creator!.id, '11');
    expect(tester.takeException(), isNull);
  });

  testWidgets('筛选及排序后的播放全部保留重复成员各自的固定版本', (tester) async {
    await open(tester);
    app.library.setDefaultVersion(songId, live);
    app.library.db.execute(
      'UPDATE playlist_members SET added_at = 10 WHERE id = ?',
      [members[0].id],
    );
    app.library.db.execute(
      'UPDATE playlist_members SET added_at = 20 WHERE id = ?',
      [members[1].id],
    );
    app.changed();
    await tester.enterText(find.byKey(const ValueKey('library-search')), '风');
    await tester.tap(find.byKey(const ValueKey('library-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最近加入').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('library-drag-${members.first.id}')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('library-play-all')));
    await tester.pumpAndSettle();
    expect(app.playback.queue.items.map((e) => e.value.playlistMemberId), [
      members[1].id,
      members[0].id,
    ]);
    expect(app.playback.committed!.entry!.ref.cid, '22');
    await app.playback.next();
    await tester.pumpAndSettle();
    expect(app.playback.committed!.entry!.ref.cid, '11');
    expect(app.library.song(songId)!.defaultVersionId, live);
    expect(app.library.member(members[0].id)!.pinnedVersionId, studio);
  });

  testWidgets('试听和默认设置分别生效，Esc 返回保留筛选、滚动和焦点', (tester) async {
    await open(tester, count: 60);
    await tester.enterText(find.byKey(const ValueKey('library-search')), '风');
    await tester.drag(find.byType(ReorderableListView), const Offset(0, -320));
    await tester.pumpAndSettle();
    final list = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    final offset = list.scrollController!.offset;
    expect(offset, greaterThan(200));
    final row = tester.widget<TrackRow>(find.byType(TrackRow).first);
    final rowId = (row.key! as ValueKey<String>).value.substring(
      'library-row-'.length,
    );
    await app.playback.playItems([
      app.songItem(
        app.library.song(songId)!,
        pinnedVersionId: studio,
        playlistMemberId: members[0].id,
      ),
      app.songItem(app.library.song(songId)!, playlistMemberId: members[1].id),
    ], groupTitle: '晚风与散步');
    await tester.pumpAndSettle();
    final queue = app.playback.queue;
    final queued = [...queue.items];
    await openVersions(tester, rowId);
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focus = FocusManager.instance.primaryFocus;
      expect(
        focus?.context?.findAncestorWidgetOfExactType<PlaybackVersionsDialog>(),
        isNotNull,
      );
    }
    await tester.tap(find.byKey(ValueKey('version-audition-$live')));
    await tester.pumpAndSettle();
    expect(app.playback.committed!.entry!.ref.cid, '22');
    expect(app.playback.queue, same(queue));
    expect(app.playback.queue.items, queued);
    expect(app.library.song(songId)!.defaultVersionId, studio);
    expect(app.library.member(members[0].id)!.pinnedVersionId, studio);
    await tester.ensureVisible(find.byKey(ValueKey('version-default-$live')));
    await tester.pumpAndSettle();
    final dialogList = tester.widget<ListView>(
      find.descendant(
        of: find.byType(PlaybackVersionsDialog),
        matching: find.byType(ListView),
      ),
    );
    dialogList.controller!.jumpTo(
      dialogList.controller!.position.maxScrollExtent,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('version-default-$live')));
    await tester.pumpAndSettle();
    expect(app.library.song(songId)!.defaultVersionId, live);
    expect(app.library.member(members[0].id)!.pinnedVersionId, studio);
    await tester.ensureVisible(
      find.byKey(const ValueKey('versions-search-other')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('versions-search-other')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('versions-search-input')), findsNothing);
    expect(find.byType(PlaybackVersionsDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PlaybackVersionsDialog), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('library-search')))
          .controller!
          .text,
      '风',
    );
    expect(
      tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .scrollController!
          .offset,
      closeTo(offset, 1),
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('library-search')))
          .focusNode!
          .hasFocus,
      isTrue,
    );
  });

  testWidgets('歌曲行右键和真实拖排独立操作重复成员', (tester) async {
    await open(tester);
    final firstId = members[0].id;
    final secondId = members[1].id;
    final handle = find.byKey(ValueKey('library-drag-$secondId'));
    final target = tester.getCenter(
      find.byKey(ValueKey('library-row-$firstId')),
    );
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(target);
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(app.library.members(playlistId).map((m) => m.id), [
      secondId,
      firstId,
      members[2].id,
    ]);
    expect(app.library.member(firstId)!.pinnedVersionId, studio);
    final click = await tester.startGesture(
      tester.getCenter(find.byKey(ValueKey('library-row-$secondId'))),
      kind: ui.PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await click.up();
    await tester.pumpAndSettle();
    expect(find.text('从歌单移除'), findsOneWidget);
    expect(app.playback.queue.items, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('从歌单移除'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('加入队尾'), findsOneWidget);
    await tester.tap(find.text('加入队尾'));
    await tester.pumpAndSettle();
    expect(app.playback.queue.items.single.value.playlistMemberId, secondId);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('从歌单移除'), findsOneWidget);
    await tester.tap(find.text('从歌单移除'));
    await tester.pumpAndSettle();
    expect(app.library.member(secondId), isNull);
    expect(app.library.member(firstId)!.pinnedVersionId, studio);
    expect(app.library.members(playlistId), hasLength(2));
  });

  testWidgets('试听失败恢复原曲位置与准备期间的暂停意图', (tester) async {
    await open(tester);
    await app.playback.playItems([
      app.songItem(
        app.library.song(songId)!,
        pinnedVersionId: studio,
        playlistMemberId: members[0].id,
      ),
      app.songItem(app.library.song(songId)!, playlistMemberId: members[1].id),
    ]);
    await app.playback.seek(const Duration(seconds: 17));
    await openVersions(tester, members[0].id);
    final gate = engine.gates[entry('22', '').ref.key] = Completer();
    engine.failOnce = entry('22', '').ref.key;
    await tester.tap(find.byKey(ValueKey('version-audition-$live')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('versions-play-toggle')));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(app.playback.committed!.entry!.ref.cid, '11');
    expect(app.playback.position, const Duration(seconds: 17));
    expect(engine.isPlaying, isFalse);
    expect(app.playback.queue.items, hasLength(2));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('versions-feedback'))).data,
      contains('已恢复原曲'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });

  testWidgets('试听搜索结果等待元信息期间的暂停在解析后仍生效', (tester) async {
    await open(tester);
    await app.playback.playItems([
      app.songItem(
        app.library.song(songId)!,
        pinnedVersionId: studio,
        playlistMemberId: members[0].id,
      ),
    ]);
    final queue = app.playback.queue;
    final queued = [...queue.items];
    await openVersions(tester, members[0].id);
    await tester.tap(find.byKey(const ValueKey('versions-search-other')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('versions-search-input')),
      '待解析',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    const result = MediaEntry(ref: SourceRef('BV1GJ411x7h7'), title: '待解析版本');
    source.searches['待解析']!.$2.complete(const SourcePage([result]));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '试听'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('versions-play-toggle')));
    await tester.pump();
    expect(app.playback.wantsPlaying, isFalse);
    source.metadataRequests[result.ref.key]!.$2.complete(entry('44', '新试听版本'));
    await tester.pumpAndSettle();
    expect(app.playback.committed!.entry!.ref.cid, '44');
    expect(app.playback.wantsPlaying, isFalse);
    expect(engine.isPlaying, isFalse);
    expect(app.playback.queue, same(queue));
    expect(app.playback.queue.items, queued);
    expect(tester.takeException(), isNull);
  });

  testWidgets('版本搜索取消迟到结果，Esc 逐层返回', (tester) async {
    await open(tester);
    await openVersions(tester, members[0].id);
    await tester.tap(find.byKey(const ValueKey('versions-search-other')));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('versions-search-input'));
    await tester.enterText(input, '旧关键词');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.enterText(input, '新关键词');
    expect(source.searches['旧关键词']!.$1.isCancelled, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    source.searches['新关键词']!.$2.complete(SourcePage([entry('33', '新版本结果')]));
    await tester.pumpAndSettle();
    source.searches['旧关键词']!.$2.complete(SourcePage([entry('11', '迟到旧结果')]));
    await tester.pumpAndSettle();
    expect(find.text('新版本结果'), findsOneWidget);
    expect(find.text('迟到旧结果'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('versions-search-input')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PlaybackVersionsDialog), findsNothing);
  });

  testWidgets('封面组件在实际弹窗支持鼠标、缩放、方向键和 512px 保存', (tester) async {
    await open(tester);
    final bytes = (await tester.runAsync(imageFixture))!;
    final shell = tester.element(find.byType(MusicShell));
    final done = showCoverEditor(
      shell,
      app,
      playlist: app.library.playlists().single,
      initialImage: bytes,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final editor = tester.widget<ExtendedImage>(find.byType(ExtendedImage));
    final controller = editor
        .initEditorConfigHandler!(
          tester.state(find.byType(ExtendedImage)) as ExtendedImageState,
        )!
        .controller!;
    for (var i = 0; i < 20 && controller.getCropRect() == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(
      controller.state,
      isNotNull,
      reason: 'Crop editor should be mounted',
    );
    expect(
      controller.editActionDetails?.layoutRect,
      isNotNull,
      reason: 'Crop editor should have laid out',
    );
    expect(
      (tester.state(
        find.byType(ExtendedImage),
      ) as ExtendedImageState).extendedImageInfo,
      isNotNull,
      reason: 'Crop image should have decoded',
    );
    final before = controller.getCropRect()!;
    tester.widget<Slider>(find.byKey(const ValueKey('cover-zoom'))).onChanged!(
      2,
    );
    await tester.pumpAndSettle();
    final zoomed = controller.getCropRect()!;
    expect(zoomed.width, lessThan(before.width * .6));
    final preview = find.byKey(const ValueKey('cover-crop-preview'));
    await tester.tap(preview);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(controller.getCropRect()!.left, lessThan(zoomed.left));
    final keyboardRect = controller.getCropRect()!;
    await tester.timedDrag(
      preview,
      const Offset(-60, 0),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(controller.getCropRect()!.left, greaterThan(keyboardRect.left));
    await tester.tap(find.byKey(const ValueKey('cover-save')));
    for (
      var i = 0;
      i < 50 && find.byType(CoverEditor).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(CoverEditor), findsNothing);
    await done;
    final stored = app.library.playlists().single.cover!;
    final dimensions = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(
        base64Decode(stored.split(',').last),
      );
      try {
        final bitmap = (await codec.getNextFrame()).image;
        final size = Size(bitmap.width.toDouble(), bitmap.height.toDouble());
        bitmap.dispose();
        return size;
      } finally {
        codec.dispose();
      }
    });
    expect(dimensions, const Size(512, 512));
    app.library.removeMember(members[0].id);
    expect(app.library.playlists().single.cover, stored);
  });

  testWidgets('浅色窄窗口封面取消不保存，收藏封面可恢复自动', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(840, 580);
    app.setPreference('themeMode', 'light');
    final bytes = (await tester.runAsync(imageFixture))!;
    final shell = tester.element(find.byType(MusicShell));
    final done = showCoverEditor(shell, app, initialImage: bytes);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await done;
    expect(
      app.library.preference<String?>('desktopFavoritesCover', null),
      isNull,
    );
    expect(tester.takeException(), isNull);
    app.library.setPreference(
      'desktopFavoritesCover',
      'data:image/png;base64,${base64Encode(bytes)}',
    );
    final reset = showCoverEditor(shell, app);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cover-mode-auto')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cover-save')));
    await tester.pumpAndSettle();
    await reset;
    expect(
      app.library.preference<String?>('desktopFavoritesCover', null),
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
}
