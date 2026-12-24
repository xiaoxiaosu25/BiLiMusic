import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/artwork_cache.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/platform/desktop.dart';
import 'package:bilimusic/platform/desktop_media.dart';
import 'package:bilimusic/platform/mobile_audio.dart';
import 'package:bilimusic/platform/native_window.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

const _png1 =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

Future<void> until(bool Function() condition) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Playback state did not reach the expected value');
}

class _DesktopMedia implements DesktopMediaController {
  final events = StreamController<DesktopMediaButton>.broadcast();
  final titles = <String>[];
  final states = <DesktopMediaStatus>[];
  Completer<void>? timelineGate;
  int timelineUpdates = 0;

  @override
  Stream<DesktopMediaButton> get buttons => events.stream;

  @override
  Future<void> updateMetadata({
    required String title,
    required String artist,
    String? artwork,
  }) async => titles.add(title);

  @override
  Future<void> setStatus(DesktopMediaStatus status) async => states.add(status);

  @override
  Future<void> updateTimeline({
    required int positionMs,
    required int endTimeMs,
  }) async {
    timelineUpdates++;
    await timelineGate?.future;
  }

  @override
  Future<void> dispose() => events.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late String path;

  setUp(() {
    final runtime = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    directory = runtime.createTempSync('background-playback-');
    path = p.join(directory.path, 'library.sqlite');
  });

  Future<AppState> open({bool initialize = true}) async {
    final store = LibraryStore.open(path);
    final app = AppState(
      library: store,
      playback: PlaybackController(
        engine: TestEngine(),
        resolver: TestResolver(),
        library: store,
      ),
      source: BilibiliClient(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: directory.path,
    );
    addTearDown(() async {
      await app.shutdown(persistQueue: false);
      app.playback.dispose();
      app.dispose();
    });
    if (initialize) await app.initialize(loadRemote: false);
    return app;
  }

  test('U04 本地资料读完前收到隐藏事件，媒体会话仍能恢复保存的队列', () async {
    final first = await open();
    final player = first.playback;
    expect(await player.playItems([const PlaybackItem(title: '原队列')]), isTrue);
    final id = player.queue.currentId;
    final reopened = await open(initialize: false);
    final media = BiLiAudioHandler()..bind(reopened.playback);
    addTearDown(() => media.unbind(reopened.playback));
    reopened.checkpointQueue();
    await reopened.initialize(loadRemote: false);
    expect(reopened.playback.queue.currentId, id);
    expect(media.queue.value.single.id, id);
    expect(media.mediaItem.value?.id, id);
    expect(media.playbackState.value.playing, isFalse);
  });

  test('Q01 U04 未退出时跨窗切歌和断点已落盘，替换后计划不复活', () async {
    final app = await open();
    const entry = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '11'),
      title: '歌单歌曲',
      duration: Duration(seconds: 100),
    );
    final song = app.library.saveSource(entry);
    final version = song.defaultVersionId!;
    final backup = await app.library.exportBackup();
    final player = app.playback;
    expect(
      await player.playPlaylist(
        List.generate(
          501,
          (i) => (
            songId: song.id,
            memberId: 'member-$i',
            pinnedVersionId: version,
          ),
        ),
        title: '隔离歌单',
        query: '歌曲',
        sort: 'title',
        start: 388,
      ),
      isTrue,
    );
    final former = player.queue.items.last.id;
    expect(await player.select(former, play: true), isTrue);
    await player.next();
    final current = player.queue.currentId!;
    expect(player.committed!.item.playlistMemberId, 'member-500');
    await player.seek(const Duration(seconds: 42));
    await player.pause();

    // Read the same isolated SQLite database before the source process saves
    // on exit. The reopened controller must remain paused until explicitly used.
    final reopened = await open();
    expect(reopened.playback.queue.currentId, current);
    expect(reopened.playback.playlistWindow?.total, 501);
    expect(reopened.playback.position, const Duration(seconds: 42));
    expect(reopened.playback.wantsPlaying, isFalse);
    await reopened.playback.resume();
    expect(reopened.playback.position, const Duration(seconds: 42));
    await reopened.playback.seek(Duration.zero);
    await reopened.playback.previous();
    expect(reopened.playback.queue.currentId, former);

    // An older window's valid-looking snapshot cannot overwrite a replacement.
    final preview = await reopened.library.previewImport(backup, replace: true);
    await reopened.importBackup(preview);
    player.addItems([const PlaybackItem(title: '陈旧窗口')]);
    app.saveQueue();
    final afterReplace = await open();
    expect(afterReplace.playback.queue.items, isEmpty);
    expect(afterReplace.playback.playlistWindow, isNull);
    expect(afterReplace.library.song(song.id), isNotNull);
  });

  test('U04 系统更新在途时保留最后一次切歌和暂停', () async {
    final app = await open();
    final media = _DesktopMedia();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final tray = <Map>[];
    messenger.setMockMethodCallHandler(NativeWindow.channel, (call) async {
      if (call.method == 'tray_update') tray.add(call.arguments as Map);
      return true;
    });
    final desktop = DesktopIntegration(app, mediaFactory: () async => media);
    addTearDown(() async {
      media.timelineGate?.complete();
      await desktop.dispose();
      messenger.setMockMethodCallHandler(NativeWindow.channel, null);
    });
    await desktop.initialize();
    final player = app.playback;
    expect(
      await player.playItems([
        const PlaybackItem(title: 'A'),
        const PlaybackItem(title: 'B'),
      ]),
      isTrue,
    );
    await until(() => media.states.lastOrNull == DesktopMediaStatus.playing);
    final timelines = media.timelineUpdates;
    final gate = media.timelineGate = Completer<void>();
    await player.seek(const Duration(seconds: 5));
    await until(() => media.timelineUpdates > timelines);
    media.events.add(DesktopMediaButton.next);
    await until(() => player.title == 'B' && !player.preparing);
    media.events.add(DesktopMediaButton.pause);
    await until(() => !player.wantsPlaying);
    expect(media.titles.last, 'A');
    media.timelineGate = null;
    gate.complete();
    await until(
      () =>
          media.titles.lastOrNull == 'B' &&
          media.states.lastOrNull == DesktopMediaStatus.paused,
    );
    expect(tray.last['playing'], isFalse);
    expect(tray.last['title'], 'BiLiMusic · B');
    expect(media.titles.where((title) => title == 'B'), hasLength(1));
  }, skip: !Platform.isWindows);

  test('iOS 本地封面缓存模式在时长更新时不回退 https 且响应 data:image 变更', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      ArtworkDiskCache.useVerificationDirectory(directory.path);
      const png2 =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final pngBytes = base64Decode(_png1.split(',').last);
      server.listen((request) async {
        if (request.uri.path == '/cover.png') {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(pngBytes);
        } else {
          request.response.headers.contentType = ContentType.html;
          request.response.write('<html><body>403 error page</body></html>');
        }
        await request.response.close();
      });

      final htmlUrl = 'http://127.0.0.1:${server.port}/portal.html';
      expect(await ArtworkDiskCache.ensureCachedFilePath(htmlUrl), isNull);
      expect(await ArtworkDiskCache.cachedFilePath(htmlUrl), isNull);

      final coverUrl = 'http://127.0.0.1:${server.port}/cover.png';
      final app = await open();
      final engine = app.playback.engine as TestEngine;
      final handler = BiLiAudioHandler(useLocalArtworkCache: true)
        ..bind(app.playback);
      addTearDown(() => handler.unbind(app.playback));

      final published = <Uri?>[];
      final sub = handler.mediaItem.listen((item) {
        if (item != null) published.add(item.artUri);
      });
      addTearDown(sub.cancel);

      expect(
        await app.playback.playItems([
          PlaybackItem(title: '远程封面曲', artwork: coverUrl),
        ]),
        isTrue,
      );
      await until(() => handler.mediaItem.value?.artUri?.scheme == 'file');
      final cachedUri = handler.mediaItem.value!.artUri!;
      // Never publish raw http/https artUri in local-cache (iOS) mode.
      expect(
        published.where(
          (uri) => uri?.scheme == 'http' || uri?.scheme == 'https',
        ),
        isEmpty,
      );

      // Duration refinement must keep the cached file:// URI without flicker.
      published.clear();
      engine.durationEvents.add(const Duration(seconds: 245));
      await until(
        () => handler.mediaItem.value?.duration == const Duration(seconds: 245),
      );
      expect(handler.mediaItem.value?.artUri, cachedUri);
      expect(published, everyElement(cachedUri));

      // Embedded data:image/ artwork changes must also trigger a new cached file:// URI.
      expect(
        await app.playback.playItems([
          const PlaybackItem(title: '内嵌封面', artwork: _png1),
        ]),
        isTrue,
      );
      await until(
        () =>
            handler.mediaItem.value?.title == '内嵌封面' &&
            handler.mediaItem.value?.artUri?.scheme == 'file',
      );
      final embeddedUri1 = handler.mediaItem.value!.artUri!;

      expect(
        await app.playback.playItems([
          const PlaybackItem(title: '内嵌封面', artwork: png2),
        ]),
        isTrue,
      );
      await until(
        () =>
            handler.mediaItem.value?.artUri?.scheme == 'file' &&
            handler.mediaItem.value?.artUri != embeddedUri1,
      );
    }, AppArtworkHttpOverrides());
  });

  test('迟到的远程封面不替换新曲封面，同目录的缓存请求共享下载', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      ArtworkDiskCache.useVerificationDirectory(directory.path);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final received = Completer<void>();
      final release = Completer<void>();
      final pngBytes = base64Decode(_png1.split(',').last);
      var requests = 0;
      server.listen((request) async {
        requests++;
        if (!received.isCompleted) received.complete();
        await release.future;
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(pngBytes);
        await request.response.close();
      });
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        await server.close(force: true);
      });

      final url = 'http://127.0.0.1:${server.port}/slow.png';
      final player = (await open()).playback;
      final handler = BiLiAudioHandler(useLocalArtworkCache: true)
        ..bind(player);
      addTearDown(() => handler.unbind(player));
      expect(
        await player.playItems([PlaybackItem(title: '旧曲', artwork: url)]),
        isTrue,
      );
      await received.future.timeout(const Duration(seconds: 2));
      final pending = ArtworkDiskCache.ensureCachedFilePath(url);
      expect(
        await player.playItems([
          const PlaybackItem(title: '新曲', artwork: _png1),
        ]),
        isTrue,
      );
      await until(() => handler.mediaItem.value?.artUri?.scheme == 'file');
      final current = handler.mediaItem.value!;
      expect(current.title, '新曲');

      // A pending download must stay with its original disk cache scope.
      ArtworkDiskCache.useVerificationDirectory(
        p.join(directory.path, 'other-run'),
      );
      release.complete();
      final downloaded = await pending.timeout(const Duration(seconds: 2));
      expect(downloaded, isNotNull);
      expect(
        p.isWithin(p.join(directory.path, 'artwork-cache'), downloaded!),
        isTrue,
      );
      expect(await ArtworkDiskCache.cachedFilePath(url), isNull);
      expect(requests, 1);
      expect(handler.mediaItem.value?.artUri, current.artUri);
      expect(handler.mediaItem.value?.title, '新曲');
    }, AppArtworkHttpOverrides());
  });

  test('Windows 退出时前置回调抛异常仍会完成清理并销毁窗口', () async {
    final app = await open();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var destroyed = false;
    messenger.setMockMethodCallHandler(NativeWindow.channel, (call) async {
      if (call.method == 'destroy') destroyed = true;
      return true;
    });
    final desktop = DesktopIntegration(app);
    desktop.beforeExit = () async => throw StateError('disk full');
    addTearDown(() async {
      await desktop.dispose();
      messenger.setMockMethodCallHandler(NativeWindow.channel, null);
    });

    await desktop.exitApplication();
    expect(destroyed, isTrue);
    expect(app.closed, isTrue);
  });
}
