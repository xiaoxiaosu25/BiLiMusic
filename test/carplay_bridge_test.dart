import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/platform/carplay_bridge.dart';
import 'package:bilimusic/platform/media_browse_provider.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import 'test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late String dbPath;

  setUp(() {
    final runtime = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    directory = runtime.createTempSync('carplay-bridge-');
    dbPath = p.join(directory.path, 'library.sqlite');
  });

  Future<AppState> openApp({
    CredentialVault? vault,
    BilibiliClient? source,
  }) async {
    final store = LibraryStore.open(dbPath);
    final app = AppState(
      library: store,
      playback: PlaybackController(
        engine: TestEngine(),
        resolver: TestResolver(),
        library: store,
      ),
      source: source ?? BilibiliClient(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: vault ?? IsolatedCredentialVault(),
      dataDirectory: directory.path,
    );
    addTearDown(() async {
      await CarPlayBridge.detach(app);
      await app.shutdown(persistQueue: false);
      app.playback.dispose();
      app.dispose();
      directory.deleteSync(recursive: true);
    });
    await app.initialize(loadRemote: false);
    return app;
  }

  test('MediaBrowseProvider 浏览收藏、歌单、歌库与待播清单并触发播放与状态切换', () async {
    final app = await openApp();
    final first = app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '101'),
        title: '夜曲',
        artists: ['周杰伦'],
        artwork: 'https://i0.hdslb.com/bfs/archive/demo1.jpg',
        duration: Duration(seconds: 220),
      ),
      favorite: true,
    );
    final second = app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '102'),
        title: '七里香',
        artists: ['周杰伦'],
        artwork: 'https://i0.hdslb.com/bfs/archive/demo2.jpg',
        duration: Duration(seconds: 250),
      ),
      favorite: false,
    );
    final playlistId = app.library.createPlaylist('开车歌单');
    app.library.addMember(playlistId, first.id);
    app.library.addMember(playlistId, second.id);

    final provider = MediaBrowseProvider(app);
    final tabs = provider.rootTabs();
    expect(tabs.map((tab) => tab['id']), [
      'favorites',
      'playlists',
      'songs',
      'queue',
    ]);
    expect(tabs[0]['count'], 1);
    expect(tabs[1]['count'], 1);

    final favItems = await provider.loadItems(tab: 'favorites');
    expect(favItems, hasLength(1));
    expect(favItems.single.title, '夜曲');
    expect(
      favItems.single.artworkHeaders?['Referer'],
      'https://www.bilibili.com/',
    );

    final playlists = await provider.loadItems(tab: 'playlists');
    expect(playlists, hasLength(1));
    expect(playlists.single.id, playlistId);
    expect(playlists.single.subtitle, '2 首歌曲');

    final playlistTracks = await provider.loadItems(
      tab: 'playlists',
      containerId: playlistId,
    );
    expect(playlistTracks.map((item) => item.title), ['夜曲', '七里香']);

    // 从歌单第二首开始播放
    final started = await provider.play(
      tab: 'playlists',
      containerId: playlistId,
      itemId: playlistTracks[1].id,
    );
    expect(started, isTrue);
    expect(app.playback.title, '七里香');

    // 待播清单反映当前曲目并支持跳播
    final queueItems = await provider.loadItems(tab: 'queue');
    expect(queueItems, hasLength(2));
    expect(queueItems[1].isPlaying, isTrue);
    expect(await provider.play(tab: 'queue', itemId: queueItems[0].id), isTrue);
    expect(app.playback.title, '夜曲');

    // 收藏切换与播放模式循环
    expect(provider.nowPlayingState().isFavorite, isTrue);
    final unfaved = await provider.toggleCurrentFavorite();
    expect(unfaved.isFavorite, isFalse);
    expect(app.library.isFavorite(first.id), isFalse);

    expect(provider.nowPlayingState().playMode, PlayMode.sequence);
    expect(provider.cyclePlayMode().playMode, PlayMode.listLoop);
    expect(provider.cyclePlayMode().playMode, PlayMode.singleLoop);
    expect(provider.cyclePlayMode().playMode, PlayMode.shuffle);
    expect(provider.cyclePlayMode().playMode, PlayMode.sequence);
  });

  test('CarPlayBridge MethodChannel 双向协议与能力汇报完整', () async {
    final app = await openApp();
    app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '201'),
        title: '晴天',
        artists: ['周杰伦'],
        duration: Duration(seconds: 260),
      ),
      favorite: true,
    );

    const channel = MethodChannel('bilimusic/carplay_test');
    final outgoing = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      outgoing.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<Object?> callFromNative(String method, [Object? arguments]) async {
      final codec = const StandardMethodCodec();
      final encoded = codec.encodeMethodCall(MethodCall(method, arguments));
      ByteData? response;
      await messenger.handlePlatformMessage(channel.name, encoded, (data) {
        response = data;
      });
      if (response == null) return null;
      return codec.decodeEnvelope(response!);
    }

    expect(
      await CarPlayBridge.attach(app, channel: channel, forceEnable: true),
      isTrue,
    );
    expect(outgoing.map((c) => c.method), contains('notifyReady'));
    expect(app.capabilities['CarPlay'], contains('已就绪'));

    // 模拟 CarPlay 车机连接
    final initialState = await callFromNative('sceneConnected') as Map?;
    expect(initialState?['hasItem'], isFalse);
    expect(app.capabilities['CarPlay'], contains('已连接车机'));

    final items =
        await callFromNative('getItems', {'tab': 'favorites'}) as List;
    expect(items, hasLength(1));

    // 通过原生指令播放收藏夹
    final playResult =
        await callFromNative('play', {'tab': 'favorites', 'index': 0}) as Map;
    expect(playResult['ok'], isTrue);
    expect(app.playback.title, '晴天');

    // 验证队列与 NowPlaying 按钮推送
    expect(outgoing.map((c) => c.method), contains('refreshQueue'));
    expect(outgoing.map((c) => c.method), contains('updateNowPlayingControls'));

    // 切换播放模式
    final cycled = await callFromNative('cyclePlayMode') as Map;
    expect(cycled['playMode'], 'listLoop');

    // 车机断开
    await callFromNative('sceneDisconnected');
    expect(app.capabilities['CarPlay'], contains('已就绪'));
  });

  test('同队列内切歌触发 CarPlay refreshQueue 推送', () async {
    final app = await openApp();
    final first = app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '301'),
        title: '歌曲一',
        artists: ['歌手'],
        duration: Duration(seconds: 180),
      ),
      favorite: true,
    );
    final second = app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '302'),
        title: '歌曲二',
        artists: ['歌手'],
        duration: Duration(seconds: 190),
      ),
      favorite: true,
    );

    const channel = MethodChannel('bilimusic/carplay_queue_refresh_test');
    final outgoing = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      outgoing.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<Object?> callFromNative(String method, [Object? arguments]) async {
      const codec = StandardMethodCodec();
      final encoded = codec.encodeMethodCall(MethodCall(method, arguments));
      ByteData? response;
      await messenger.handlePlatformMessage(channel.name, encoded, (data) {
        response = data;
      });
      if (response == null) return null;
      return codec.decodeEnvelope(response!);
    }

    await CarPlayBridge.attach(app, channel: channel, forceEnable: true);
    await callFromNative('sceneConnected');
    await app.playback.playPlaylist(
      [
        (songId: first.id, memberId: null, pinnedVersionId: null),
        (songId: second.id, memberId: null, pinnedVersionId: null),
      ],
      title: '测试队列',
      query: '',
      sort: 'manual',
    );
    outgoing.clear();

    // Advance within the exact same queue (queueContentsRevision stays unchanged).
    await app.playback.next();
    expect(app.playback.title, '歌曲二');
    expect(outgoing.map((c) => c.method), contains('refreshQueue'));
  });

  test('CarPlay 随机播放随机选取起始曲目，空集合不篡改播放模式', () async {
    final app = await openApp();
    final emptyProvider = MediaBrowseProvider(app, random: _FixedRandom(2));
    expect(app.playback.queue.mode, PlayMode.sequence);
    expect(
      await emptyProvider.play(tab: 'favorites', index: 0, shuffle: true),
      isFalse,
    );
    expect(app.playback.queue.mode, PlayMode.sequence);

    for (var i = 0; i < 4; i++) {
      app.library.saveSource(
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '40$i'),
          title: '收藏曲 $i',
          artists: const ['歌手'],
          duration: const Duration(seconds: 200),
        ),
        favorite: true,
      );
    }

    final started = await emptyProvider.play(
      tab: 'favorites',
      index: 0,
      shuffle: true,
    );
    expect(started, isTrue);
    expect(app.playback.queue.mode, PlayMode.shuffle);
    expect(app.playback.title, isNot('收藏曲 0'));
  });

  test('车机列表中的旧曲目 ID 不会替换当前队列', () async {
    final app = await openApp();
    final removed = app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '601'),
        title: '已移除',
      ),
      favorite: true,
    );
    app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '602'),
        title: '保留',
      ),
      favorite: true,
    );
    final browse = MediaBrowseProvider(app);
    final favorite = (await browse.loadItems(tab: 'favorites'))
        .singleWhere((item) => item.title == '已移除');
    final song = (await browse.loadItems(tab: 'songs'))
        .singleWhere((item) => item.title == '已移除');
    expect(await browse.play(tab: 'favorites', itemId: favorite.id), isTrue);
    app.library.setFavorite(removed.id, false);
    final currentId = app.playback.queue.currentId;

    expect(
      await browse.play(
        tab: 'favorites',
        itemId: favorite.id,
        index: favorite.index,
      ),
      isFalse,
    );
    expect(
      await browse.play(tab: 'songs', itemId: song.id, index: song.index),
      isFalse,
    );
    expect(app.playback.queue.currentId, currentId);
    expect(app.playback.title, '已移除');
  });

  test('锁屏冷启动读取凭据失败后，车机解锁信号恢复同一会话', () async {
    final vault = _LockedVault();
    await vault.saveBilibili('fixture-session');
    final app = await openApp(vault: vault, source: _AccountSource());
    app.navigate(AppPage.settings);
    await app.initialize();
    await app.startupAccountVerification;
    expect(vault.reads, 1);
    expect(app.account, isNull);
    expect(app.accountError, contains('系统凭据存储暂时不可用'));

    const channel = MethodChannel('bilimusic/carplay_unlock_test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await CarPlayBridge.attach(app, channel: channel, forceEnable: true);

    vault.unlocked = true;
    const codec = StandardMethodCodec();
    final unlock = codec.encodeMethodCall(
      const MethodCall('protectedDataAvailable'),
    );
    await Future.wait([
      messenger.handlePlatformMessage(channel.name, unlock, (_) {}),
      app.retrySavedAccount(),
    ]);
    expect(vault.reads, 2);
    expect(app.account?.id, '42');
    expect(app.accountError, isNull);

    await messenger.handlePlatformMessage(channel.name, unlock, (_) {});
    expect(vault.reads, 2);
  });

  test('换号、退出登录和应用关闭都作废旧的账号验证', () async {
    final source = _PendingAccountSource();
    final vault = IsolatedCredentialVault();
    final app = await openApp(vault: vault, source: source);
    final oldRequest = source.nextRequest();
    final oldLogin = app.acceptCookie('fixture-old');
    final old = await oldRequest;
    final newRequest = source.nextRequest();
    final newLogin = app.acceptCookie('fixture-new');
    final current = await newRequest;
    expect(old.token?.isCancelled, isTrue);
    current.result.complete(const AccountInfo('42', '当前账号', null));
    await newLogin;
    old.result.complete(const AccountInfo('17', '旧账号', null));
    await oldLogin;
    expect(app.account?.id, '42');
    expect(await vault.readBilibili(), 'fixture-new');

    final refreshRequest = source.nextRequest();
    final refresh = app.checkAccount();
    final beforeLogout = await refreshRequest;
    await app.logout();
    expect(beforeLogout.token?.isCancelled, isTrue);
    beforeLogout.result.complete(const AccountInfo('42', '当前账号', null));
    await refresh;
    expect(app.account, isNull);
    expect(await vault.readBilibili(), isNull);

    final lastRequest = source.nextRequest();
    final lastCheck = app.checkAccount();
    final beforeClose = await lastRequest;
    await app.shutdown(persistQueue: false);
    expect(beforeClose.token?.isCancelled, isTrue);
    expect(app.accountVerifying, isFalse);
    beforeClose.result.complete(const AccountInfo('42', '当前账号', null));
    await lastCheck;
    expect(app.account, isNull);
  });

  test('关闭等待已排队的凭据写入完成', () async {
    final vault = _PendingSaveVault();
    final source = _PendingAccountSource();
    final app = await openApp(vault: vault, source: source);
    final login = app.acceptCookie('fixture-save');
    await vault.started.future;
    final logout = app.logout();
    var closed = false;
    final shutdown = app
        .shutdown(persistQueue: false)
        .then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    vault.release.complete();
    await login;
    await logout;
    await shutdown;
    expect(source.requests, 0);
    expect(await vault.readBilibili(), isNull);
  });

  test('歌曲合并后 CarPlay 仍按规范 ID 识别收藏状态并支持切换', () async {
    final app = await openApp();
    final canonical = app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '501'),
        title: '规范歌曲',
        artists: ['歌手'],
        duration: Duration(seconds: 210),
      ),
      favorite: true,
    );
    final duplicate = app.library.saveSource(
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '502'),
        title: '重复歌曲',
        artists: ['歌手'],
        duration: Duration(seconds: 210),
      ),
      favorite: false,
    );
    await app.playback.playPlaylist(
      [(songId: duplicate.id, memberId: null, pinnedVersionId: null)],
      title: '合并测试',
      query: '',
      sort: 'manual',
    );
    app.library.mergeSongs(duplicate.id, canonical.id);

    final provider = MediaBrowseProvider(app);
    expect(provider.nowPlayingState().isFavorite, isTrue);
    final favItems = await provider.loadItems(tab: 'favorites');
    expect(favItems.single.isPlaying, isTrue);

    final toggled = await provider.toggleCurrentFavorite();
    expect(toggled.isFavorite, isFalse);
    expect(app.library.isFavorite(canonical.id), isFalse);
  });
}

class _LockedVault extends IsolatedCredentialVault {
  var reads = 0;
  var unlocked = false;

  @override
  Future<String?> readBilibili() async {
    reads++;
    if (!unlocked) throw StateError('Protected data unavailable');
    return super.readBilibili();
  }
}

class _AccountSource extends BilibiliClient {
  @override
  Future<AccountInfo?> account({CancelToken? cancelToken}) async =>
      const AccountInfo('42', '车机账号', null);
}

typedef _AccountRequest = ({
  CancelToken? token,
  Completer<AccountInfo?> result,
});

class _PendingAccountSource extends BilibiliClient {
  var requests = 0;
  var _next = Completer<_AccountRequest>();

  Future<_AccountRequest> nextRequest() => _next.future;

  @override
  Future<AccountInfo?> account({CancelToken? cancelToken}) {
    requests++;
    final result = Completer<AccountInfo?>();
    final next = _next;
    _next = Completer<_AccountRequest>();
    next.complete((token: cancelToken, result: result));
    return result.future;
  }
}

class _PendingSaveVault extends IsolatedCredentialVault {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> saveBilibili(String value) async {
    started.complete();
    await release.future;
    await super.saveBilibili(value);
  }
}

class _FixedRandom implements Random {
  _FixedRandom(this.value);
  final int value;

  @override
  bool nextBool() => value.isOdd;

  @override
  double nextDouble() => 0.5;

  @override
  int nextInt(int max) => value % max;
}
