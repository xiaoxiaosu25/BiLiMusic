import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/chart_discovery.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/main.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:bilimusic/ui/lyrics_pane.dart';
import 'package:bilimusic/ui/lyrics_settings_dialog.dart';
import 'package:bilimusic/ui/player_widgets.dart';
import 'package:bilimusic/ui/player_shortcuts.dart';
import 'package:bilimusic/ui/preferences_dialog.dart';
import 'package:bilimusic/ui/sync_dialog.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import 'test_support.dart';

class _SearchSource extends BilibiliClient {
  final pending = <String, (CancelToken, Completer<SourcePage<MediaEntry>>)>{};

  static const first = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '11'),
    title: '分 P 第一首',
    boardV2: 2017,
  );
  static const second = MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '22'),
    title: '分 P 第二首',
    boardV2: 2017,
  );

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
    pending[query] = (cancelToken!, result);
    return result.future;
  }

  @override
  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) async => const MediaEntry(
    ref: SourceRef('BV1GJ411x7h7', cid: '11'),
    title: '搜索结果合集',
    parts: [first, second],
  );
}

class _CommentsSource extends BilibiliClient {
  final reads = <(String, bool)>[];

  @override
  Future<SourcePage<SourceComment>> comments(
    MediaEntry entry, {
    int page = 1,
    bool newest = false,
    String? cursor,
    CancelToken? cancelToken,
  }) async {
    reads.add((entry.ref.id, newest));
    return SourcePage([
      SourceComment('1', '测试作者', '${entry.title}的评论'),
    ], total: 1);
  }
}

class _CreatorSource extends BilibiliClient {
  final videoRequests = <String>[];
  final collectionRequests = <String>[];

  @override
  Future<SourcePage<MediaEntry>> creatorVideos(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    videoRequests.add(mid);
    if (mid == '2') throw const SourceException('network', '暂时不可用');
    return SourcePage([
      MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: mid),
        title: '投稿 $mid',
        uploaderId: mid,
      ),
    ]);
  }

  @override
  Future<List<VideoCollection>> collections(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    collectionRequests.add(mid);
    if (mid == '2') throw const SourceException('network', '暂时不可用');
    return [
      VideoCollection(
        id: mid,
        creatorId: mid,
        title: '合集 $mid',
        kind: 'series',
      ),
    ];
  }
}

void main() {
  late AppState app;
  late TestEngine engine;
  void createApp({BilibiliClient? source}) {
    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final runtime = base.createTempSync('ui-');
    final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
    engine = TestEngine();
    final playback = PlaybackController(
      engine: engine,
      resolver: TestResolver(),
      library: library,
    );
    app = AppState(
      library: library,
      playback: playback,
      source: source ?? BilibiliClient(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
    );
    app.chartPicks = [
      ChartPick(
        const CatalogueSong(
          provider: 'netease',
          id: '1',
          title: '测试榜单',
          artists: ['测试歌手'],
        ),
        const [(title: '网易云热歌榜', rank: 1)],
      ),
    ];
    library.saveChartDraw(app.chartPicks, DateTime.now());
  }

  void disposeAfter(WidgetTester tester) {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closing = app.shutdown();
      await tester.pump();
      await closing;
      app.playback.dispose();
      app.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
  }

  testWidgets('无扫描码的 Windows J/L 定位保留暂停，输入框与弹窗抑制全局键', (tester) async {
    createApp();
    final pageFocus = FocusNode();
    final editorFocus = FocusNode();
    addTearDown(() {
      pageFocus.dispose();
      editorFocus.dispose();
    });
    disposeAfter(tester);
    final routes = PlaybackRouteObserver();
    app.page = AppPage.player;
    await app.playback.playItems([
      PlaybackItem.source(
        const MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '1'),
          title: '键盘回归',
        ),
      ),
    ]);
    await app.playback.pause();
    await app.playback.seek(const Duration(seconds: 20));
    final queueId = app.playback.queue.currentId;
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [routes],
        home: PlaybackKeyboardScope(
          app: app,
          routes: routes,
          child: Scaffold(
            body: Focus(
              focusNode: pageFocus,
              child: TextField(focusNode: editorFocus),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    pageFocus.requestFocus();
    await tester.pump();
    expect(pageFocus.hasPrimaryFocus, isTrue);
    // Feed Windows virtual keys directly, including the absent scan code.
    Future<void> nativeKey(int virtualKey, {int scanCode = 0}) async {
      for (final type in ['keydown', 'keyup']) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.keyEvent.name,
          SystemChannels.keyEvent.codec.encodeMessage({
            'keymap': 'windows',
            'type': type,
            'keyCode': virtualKey,
            'scanCode': scanCode,
            'characterCodePoint': virtualKey == 0x20 ? 0x20 : virtualKey + 0x20,
            'modifiers': 0,
          }),
          null,
        );
      }
    }

    await nativeKey(0x4c);
    await tester.pump();
    expect(app.playback.position, const Duration(seconds: 30));
    await nativeKey(0x4a);
    await tester.pump();
    expect(app.playback.position, const Duration(seconds: 20));
    await nativeKey(0x4a, scanCode: 0x20);
    await tester.pump();
    expect(app.playback.position, const Duration(seconds: 20));
    editorFocus.requestFocus();
    await tester.pump();
    await nativeKey(0x4c);
    await tester.pump();
    expect(app.playback.position, const Duration(seconds: 20));
    final context = tester.element(find.byType(PlaybackKeyboardScope));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: Text('暂停播放的弹窗')),
      ),
    );
    await tester.pumpAndSettle();
    await nativeKey(0x4c);
    await nativeKey(0x20);
    await tester.pump();
    expect(app.playback.position, const Duration(seconds: 20));
    expect(app.playback.wantsPlaying, isFalse);
    expect(app.playback.queue.currentId, queueId);
    expect(engine.opened, ['键盘回归:30280']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 隐藏窗口和离开播放页释放频谱采样', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    const channel = MethodChannel('bilimusic/native_window');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'pcm_read') {
            return {
              'hresult': 0,
              'running': true,
              'sequence': calls.length,
              'frames': 4096,
              'sampleRate': 48000,
              'samples': List<double>.filled(4096, .01),
            };
          }
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    app.page = AppPage.player;
    app.setPreference('artworkStyle', 'wave');
    await app.playback.playItems([
      PlaybackItem.source(
        const MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '1'),
          title: '采样生命周期验证',
        ),
      ),
    ]);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.pcm.active, isTrue);
    expect(calls.where((call) => call == 'pcm_start'), hasLength(1));
    app.windowVisible = false;
    app.changed();
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.pcm.active, isFalse);
    app.windowVisible = true;
    app.changed();
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.pcm.active, isTrue);
    app.navigate(AppPage.discover);
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.pcm.active, isFalse);
    expect(calls.where((call) => call == 'pcm_start'), hasLength(2));
    expect(calls.where((call) => call == 'pcm_stop'), hasLength(2));
    expect(tester.takeException(), isNull);
  });

  test('隔离验证参数必须显式提供资料目录与报告', () {
    expect(
      () => StartupOptions.parse([
        '--pcm-probe',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
      ]),
      throwsArgumentError,
    );
    expect(
      StartupOptions.parse([
        '--pcm-probe',
        '--ui-check',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
        '--screenshots=D:/tmp/screenshots',
      ]).isolated,
      isTrue,
    );
    expect(
      () => StartupOptions.parse([
        '--pcm-probe',
        '--ui-check',
        '--smoke',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
        '--screenshots=D:/tmp/screenshots',
      ]),
      throwsArgumentError,
    );
    expect(
      () => StartupOptions.parse(['--close-exit-probe']),
      throwsArgumentError,
    );
    expect(
      StartupOptions.parse([
        '--close-exit-probe',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
        '--verification-audio-output=null',
      ]).isolated,
      isTrue,
    );
    expect(() => StartupOptions.parse(['--smoke']), throwsArgumentError);
    expect(() => StartupOptions.parse(['--ui-check']), throwsArgumentError);
    expect(
      () => StartupOptions.parse(['--verification-audio-output=null']),
      throwsArgumentError,
    );
    expect(
      () => StartupOptions.parse([
        '--smoke',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
        '--verification-audio-output=wasapi',
      ]),
      throwsArgumentError,
    );
    expect(
      StartupOptions.parse([
        '--smoke',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
        '--verification-audio-output=null',
      ]).verificationAudioOutput,
      'null',
    );
    expect(
      StartupOptions.parse([
        '--smoke',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
      ]).isolated,
      isTrue,
    );
    final searchCheck = StartupOptions.parse([
      '--bilibili-search-check',
      '--data-dir=D:/tmp',
      '--report=D:/tmp/report.json',
      '--verification-audio-output=null',
    ]);
    expect(searchCheck.isolated, isTrue);
    expect(searchCheck.bilibiliSearchCheck, isTrue);
    expect(searchCheck.verificationAudioOutput, 'null');
    for (final invalid in [
      ['--bilibili-search-check'],
      ['--bilibili-search-check', '--data-dir=D:/tmp'],
      ['--bilibili-search-check', '--report=D:/tmp/report.json'],
      [
        '--bilibili-search-check',
        '--smoke',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
      ],
      [
        '--bilibili-search-check',
        '--ui-check',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
      ],
      [
        '--bilibili-search-check',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
        '--screenshots=D:/tmp/shots',
      ],
      [
        '--bilibili-search-check',
        '--data-dir=D:/tmp',
        '--report=D:/tmp/report.json',
        '--credential-scope=review-search-123456',
      ],
    ]) {
      expect(() => StartupOptions.parse(invalid), throwsArgumentError);
    }
  });

  test('真人账号复验须显式资料目录和独立凭据命名空间，自动验证仍使用内存凭据', () {
    const scope = '--credential-scope=review-batch5-20261122';
    expect(() => StartupOptions.parse([scope]), throwsArgumentError);
    expect(
      () => StartupOptions.parse([
        '--data-dir=D:/tmp',
        '--credential-scope=production',
      ]),
      throwsArgumentError,
    );
    expect(
      () => StartupOptions.parse(['--ui-check', '--data-dir=D:/tmp', scope]),
      throwsArgumentError,
    );
    final review = StartupOptions.parse(['--data-dir=D:/tmp', scope]);
    expect(review.credentialScope, 'review-batch5-20261122');
    expect(review.isolated, isFalse);
    expect(StartupOptions.parse([]).credentialScope, isNull);
  });

  test('作者导航在加载失败及前进后退时保持作者与资源一致', () async {
    final source = _CreatorSource();
    createApp(source: source);
    addTearDown(() async {
      await app.shutdown();
      app.playback.dispose();
      app.dispose();
    });

    app.navigate(AppPage.creator, author: const Creator('1', '甲'));
    await Future<void>.delayed(Duration.zero);
    expect(app.creatorVideos.data?.items.single.title, '投稿 1');
    expect(app.creatorCollections.data?.single.title, '合集 1');

    app.navigate(AppPage.creator, author: const Creator('2', '乙'));
    expect(app.creatorVideos.data, isNull);
    expect(app.creatorCollections.data, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(app.creatorVideos.error, '暂时不可用');
    expect(app.creatorVideos.data, isNull);

    app.back();
    expect(app.creator?.id, '1');
    await Future<void>.delayed(Duration.zero);
    expect(app.creatorVideos.data?.items.single.title, '投稿 1');
    expect(app.creatorCollections.data?.single.title, '合集 1');
    app.forward();
    expect(app.creator?.id, '2');
    expect(app.creatorVideos.data, isNull);
    expect(app.creatorCollections.data, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(source.videoRequests, ['1', '2']);
    expect(source.collectionRequests, ['1', '2']);
  });

  testWidgets('发现页查看全部可直接加载关注投稿', (tester) async {
    final source = _CreatorSource();
    createApp(source: source);
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    app.library.setFollow(const Creator('42', '已关注的作者'), true);
    await app.initialize(loadRemote: false);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();

    expect(source.videoRequests, isEmpty);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();

    expect(app.page, AppPage.follows);
    expect(source.videoRequests, ['42']);
    expect(find.text('投稿 42'), findsOneWidget);
  });

  testWidgets('桌面导航能创建真实歌单，队列操作控制唯一播放器', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1360, 900);
    await app.initialize(loadRemote: false);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    expect(find.text('发现音乐'), findsNothing);
    expect(find.text('榜单精选'), findsOneWidget);
    expect(find.text('测试榜单'), findsOneWidget);
    expect(find.text('Flutter Demo'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('new-playlist')));
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(input, '深夜听歌');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(app.library.playlists().single.name, '深夜听歌');
    expect(app.page, AppPage.playlist);
    await app.playback.playItems(const [
      PlaybackItem(title: 'A'),
      PlaybackItem(title: 'B'),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(engine.active, startsWith('A:'));
    expect(find.byType(BottomPlayer), findsOneWidget);
    await tester.tap(find.byTooltip('打开播放队列'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('播放队列'), findsOneWidget);
    expect(find.text('2 首音乐'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.tooltip == '关闭播放队列' &&
            widget.isSelected == true,
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('暂停播放').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(engine.isPlaying, isFalse);
    await tester.tap(find.text('清空队列并停止'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(app.playback.queue.items, isEmpty);
    expect(app.playback.committed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面侧栏标记具体歌单，窄窗品牌和队列可用', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    await app.initialize(loadRemote: false);
    final playlist = app.library.createPlaylist('夜间歌单');
    app.navigate(AppPage.playlist, playlist: playlist);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();

    final sidebar = find.byKey(const ValueKey('desktop-sidebar'));
    bool selected(String title) {
      final label = find.descendant(of: sidebar, matching: find.text(title));
      final semantics = find.ancestor(
        of: label,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected != null,
        ),
      );
      return tester.widget<Semantics>(semantics.first).properties.selected!;
    }

    expect(selected('夜间歌单'), isTrue);
    expect(selected('歌单'), isFalse);
    expect(selected('我的收藏'), isFalse);

    for (final width in [1050.0, 1051.0, 840.0]) {
      tester.view.physicalSize = Size(width, width == 840 ? 580 : 900);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sidebar, matching: find.text('夜间歌单')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('new-playlist')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('打开播放队列'));
      await tester.pumpAndSettle();
      expect(find.text('播放队列'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-docked-queue')),
        width > 1050 ? findsOneWidget : findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('播放队列'), findsNothing);
    }

    final brand = find.byKey(const ValueKey('desktop-brand'));
    final emptyPlaylistAction = find.text('去搜索音乐');
    await tester.ensureVisible(emptyPlaylistAction);
    await tester.pumpAndSettle();
    expect(emptyPlaylistAction.hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: brand, matching: find.text('BiLiMusic')),
      findsNothing,
    );
    expect(
      find.descendant(of: brand, matching: find.byType(Icon)),
      findsOneWidget,
    );
    await tester.tap(brand);
    await tester.pumpAndSettle();
    expect(app.page, AppPage.discover);
    expect(selected('发现'), isTrue);
  });

  testWidgets('播放岛的滑杆显示预览、拖动和键盘反馈，切歌取消旧定位', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    final player = app.playback;
    await player.playItems(const [
      PlaybackItem(title: '第一首'),
      PlaybackItem(title: '第二首'),
    ]);
    await player.pause();
    await player.setVolume(.4);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();

    final bottom = find.byType(BottomPlayer);
    final sliders = find.descendant(of: bottom, matching: find.byType(Slider));
    final seek = sliders.first;
    final volume = sliders.last;
    final seekPreview = find.byKey(const ValueKey('seek-preview'));
    final volumePreview = find.byKey(const ValueKey('volume-preview'));
    Offset trackPoint(Finder finder, double fraction) {
      final rect = tester.getRect(finder);
      return Offset(
        rect.left + 6 + (rect.width - 12) * fraction,
        rect.center.dy,
      );
    }

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    MouseCursor? cursor() =>
        tester.binding.mouseTracker.debugDeviceActiveCursor(1);
    final nowPlaying = find.byTooltip('打开正在播放');
    final title = find.descendant(of: nowPlaying, matching: find.text('第一首'));
    final colors = Theme.of(tester.element(title)).colorScheme;
    expect(tester.widget<Text>(title).style?.color, colors.onSurface);
    await mouse.addPointer(location: tester.getCenter(nowPlaying));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(title).style?.color, colors.secondary);
    final entry = tester.widget<TextButton>(
      find.descendant(of: nowPlaying, matching: find.byType(TextButton)),
    );
    expect(
      entry.style?.backgroundColor?.resolve({WidgetState.hovered}),
      isNull,
    );
    expect(
      entry.style?.overlayColor?.resolve({WidgetState.hovered}),
      Colors.transparent,
    );

    await mouse.moveTo(trackPoint(seek, .5));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.click);
    expect(tester.widget<Text>(seekPreview).data, '00:50');
    expect(
      tester.getRect(seekPreview).bottom,
      lessThan(tester.getRect(bottom).top),
    );
    expect(engine.position, Duration.zero);

    await mouse.moveTo(trackPoint(seek, 0));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.grab);
    await mouse.down(trackPoint(seek, 0));
    await mouse.moveTo(trackPoint(seek, .65));
    await tester.pumpAndSettle();
    expect(cursor(), SystemMouseCursors.grabbing);
    expect(tester.widget<Text>(seekPreview).data, '01:05');
    expect(engine.position, Duration.zero);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(engine.position, const Duration(seconds: 65));

    await mouse.moveTo(trackPoint(volume, .75));
    await tester.pump();
    expect(seekPreview, findsNothing);
    expect(tester.widget<Text>(volumePreview).data, '75%');
    expect(player.volume, .4);
    await mouse.down(trackPoint(volume, .75));
    await mouse.moveTo(trackPoint(volume, .6));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(volumePreview).data, '60%');
    await mouse.up();
    await tester.pumpAndSettle();
    expect(player.volume, closeTo(.6, .01));
    tester.widget<Slider>(volume).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(player.volume, greaterThan(.6));
    expect(find.byKey(const ValueKey('playback-slider-focus')), findsOneWidget);

    await mouse.moveTo(trackPoint(seek, .65));
    await mouse.down(trackPoint(seek, .65));
    await mouse.moveTo(trackPoint(seek, .85));
    await tester.pumpAndSettle();
    expect(engine.position, const Duration(seconds: 65));
    await player.select(player.queue.items.last.id, play: false);
    await tester.pumpAndSettle();
    await mouse.up();
    await tester.pumpAndSettle();
    expect(player.title, '第二首');
    expect(engine.position, Duration.zero);

    await player.clear();
    await tester.pumpAndSettle();
    await mouse.moveTo(trackPoint(seek, .5));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.basic);
    expect(seekPreview, findsNothing);
    expect(tester.widget<Slider>(seek).onChanged, isNull);
    await mouse.removePointer();
  });

  for (final (layout, size, platform) in [
    ('wide', const Size(1440, 900), TargetPlatform.windows),
    ('narrow', const Size(840, 580), TargetPlatform.windows),
    ('mobile', const Size(390, 844), TargetPlatform.android),
  ]) {
    testWidgets('$layout 播放栏、队列与完整播放页共用播放状态', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      createApp();
      disposeAfter(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      app.setPreference('themeMode', 'dark');
      app.setPreference('artworkStyle', 'square');
      const cover =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
      const tracks = [
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '1'),
          title: '播放布局夹具',
          artists: ['测试歌手'],
          artwork: cover,
        ),
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '2'),
          title: '第二首布局夹具',
        ),
      ];
      app.saveLyrics(
        tracks.first.ref.key,
        '[00:00]布局对照\n[00:24]播放进度和歌词同步\n[00:48]下一行',
        provider: '测试夹具',
      );
      final player = app.playback;
      expect(
        await player.playItems(tracks.map(PlaybackItem.source).toList()),
        isTrue,
      );
      await player.pause();
      await player.seek(const Duration(seconds: 32));
      final selectedId = player.queue.currentId;
      final captureKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MusicApp(app: app),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> capture(String view) async {
        final path = Platform.environment['BILIMUSIC_PLAYER_SCREENSHOTS'];
        if (path == null) return;
        final boundary =
            captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final directory = Directory(path)..createSync(recursive: true);
            File(p.join(directory.path, '$layout-$view.png'))
                .writeAsBytesSync(data.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
        expect(tester.takeException(), isNull);
        expect(File(p.join(path, '$layout-$view.png')).existsSync(), isTrue);
      }

      final bar = find.byType(BottomPlayer);
      Finder inBar(Finder matching) =>
          find.descendant(of: bar, matching: matching);
      final isMobile = platform == TargetPlatform.android;
      final openPlayer = inBar(find.byTooltip('打开正在播放'));
      final queue = inBar(find.byTooltip(isMobile ? '播放队列' : '打开播放队列'));
      await capture('bar');
      await tester.tap(queue);
      await tester.pumpAndSettle();
      expect(find.byType(QueuePane), findsOneWidget);
      await capture('queue');
      await tester.tap(find.byTooltip('关闭队列').hitTestable().last);
      await tester.pumpAndSettle();
      expect(find.byType(QueuePane).hitTestable(), findsNothing);

      if (isMobile) {
        await tester.drag(openPlayer, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(player.title, tracks.last.title);
        await tester.drag(openPlayer, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(player.queue.currentId, selectedId);
        await player.pause();
        await player.seek(const Duration(seconds: 32));
        await tester.pumpAndSettle();
      }
      await tester.tap(openPlayer);
      await tester.pumpAndSettle();
      expect(find.byType(PlayingPage), findsOneWidget);
      await capture('playing');
      if (isMobile) {
        await tester.drag(find.byType(PageView).last, const Offset(-320, 0));
        await tester.pumpAndSettle();
        expect(find.byType(LyricsPane), findsWidgets);
        await capture('lyrics');
        await tester.drag(find.byType(PageView).last, const Offset(320, 0));
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey('playing-source-context')),
          const Offset(0, 220),
        );
      } else {
        final lyric = find.byTooltip('沉浸歌词').hitTestable().last;
        await tester.tap(lyric);
        await tester.pumpAndSettle();
        expect(find.byType(LyricsPane), findsWidgets);
        await capture('lyrics');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('返回浏览').hitTestable().last);
      }
      await tester.pumpAndSettle();
      expect(find.byType(PlayingPage), findsNothing);
      expect(openPlayer.hitTestable(), findsOneWidget);
      expect(player.queue.currentId, selectedId);
      expect(player.position, const Duration(seconds: 32));
    });
  }

  testWidgets('窄窗播放岛整段可打开搜索，并可从更多菜单收藏', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(840, 580);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择一首音乐，开始聆听'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-search-input')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    final track = _SearchSource.first;
    app.saveLyrics(track.ref.key, '[00:00]测试歌词', provider: '测试夹具');
    await app.playback.playItems([PlaybackItem.source(track)]);
    await app.playback.pause();
    await tester.pumpAndSettle();
    final bottom = find.byType(BottomPlayer);
    for (final label in ['上一首', '下一首', '静音', '打开播放队列', '更多播放选项']) {
      final button = find.descendant(
        of: bottom,
        matching: find.byTooltip(label),
      );
      expect(tester.getSize(button), const Size.square(36));
    }
    expect(
      find.descendant(of: bottom, matching: find.byTooltip('收藏歌曲')),
      findsNothing,
    );
    await tester.tap(find.byTooltip('更多播放选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏歌曲'));
    await tester.pumpAndSettle();
    expect(app.library.isSourceFavorite(track.ref), isTrue);
  });

  testWidgets('播放岛和正在播放页可打开原视频评论，切歌后更新', (tester) async {
    final source = _CommentsSource();
    createApp(source: source);
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(840, 580);
    const first = _SearchSource.first;
    const nextPart = _SearchSource.second;
    const second = MediaEntry(
      ref: SourceRef('BV1k3411f7mX', cid: '1'),
      title: '下一首评论测试',
    );
    for (final entry in [first, nextPart, second]) {
      app.saveLyrics(entry.ref.key, '[00:00]测试歌词', provider: '测试夹具');
    }
    await app.playback.playItems([
      for (final entry in [first, nextPart, second]) PlaybackItem.source(entry),
    ]);
    await app.playback.pause();
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('查看评论'));
    await tester.pumpAndSettle();
    expect(find.text('${first.title}的评论'), findsOneWidget);
    expect(source.reads, [(first.ref.id, false)]);

    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(source.reads, [(first.ref.id, false), (first.ref.id, true)]);
    await app.playback.next();
    await app.playback.pause();
    await tester.pumpAndSettle();
    expect(app.playback.committed?.entry?.ref, nextPart.ref);
    expect(find.text('${first.title}的评论'), findsOneWidget);
    expect(source.reads, [(first.ref.id, false), (first.ref.id, true)]);

    await app.playback.next();
    await app.playback.pause();
    await tester.pumpAndSettle();
    expect(find.text('${first.title}的评论'), findsNothing);
    expect(find.text('${second.title}的评论'), findsOneWidget);
    expect(source.reads.last, (second.ref.id, false));
    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(source.reads.last, (second.ref.id, true));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    app.navigate(AppPage.player);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('查看评论'));
    await tester.pumpAndSettle();
    expect(find.text('${second.title}的评论'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏导航与放大文字布局可用，资料对话框可关闭', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    await app.initialize(loadRemote: false);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('音乐库').last);
    await tester.pumpAndSettle();
    expect(app.page, AppPage.library);
    await tester.tap(find.text('我的关注'));
    await tester.pumpAndSettle();
    expect(app.page, AppPage.follows);
    expect(find.text('关注喜欢的音乐作者'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(app.page, AppPage.library);
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    expect(app.page, AppPage.settings);
    final dataSection = find.byKey(const ValueKey('settings-tab-local-data'));
    await tester.ensureVisible(dataSection);
    await tester.pumpAndSettle();
    await tester.tap(dataSection);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('歌单 JSON 导入与导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('歌单 JSON 导入与导出'));
    await tester.pumpAndSettle();
    expect(find.text('导出备份文件'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await tester.pumpAndSettle();
    expect(find.text('导出备份文件'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面搜索恢复输入、结果位置和入口焦点，迟到结果不覆盖新查询', (tester) async {
    final source = _SearchSource();
    createApp(source: source);
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    final trigger = find.byKey(const ValueKey('global-search'));
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('desktop-search-input'));
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);

    await tester.enterText(input, '旧查询');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.enterText(input, '新查询');
    expect(source.pending['旧查询']!.$1.isCancelled, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    source.pending['新查询']!.$2.complete(
      SourcePage(
        List.generate(
          24,
          (index) => MediaEntry(
            ref: SourceRef('BV${index.toString().padLeft(10, '0')}'),
            title: '新结果 $index',
            boardV2: 2017,
          ),
        ),
      ),
    );
    source.pending['旧查询']!.$2.complete(const SourcePage([_SearchSource.first]));
    await tester.pumpAndSettle();
    expect(app.videos.data!.items.first.title, '新结果 0');
    expect(app.page, AppPage.discover);
    final results = find.byKey(const ValueKey('desktop-search-results'));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: results, matching: find.byType(Scrollable)).first,
        )
        .position;
    position.jumpTo(490);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(tester.widget<OutlinedButton>(trigger).focusNode!.hasFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('快捷指令'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '新查询');
    expect(
      tester
          .state<ScrollableState>(
            find
                .descendant(of: results, matching: find.byType(Scrollable))
                .first,
          )
          .position
          .pixels,
      490,
    );
    tester.view.physicalSize = const Size(840, 580);
    await tester.pumpAndSettle();
    expect(input, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab 聚焦用户卡片关注按钮后，回车关注并保留搜索弹窗', (tester) async {
    createApp(source: _CreatorSource());
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    app.userSearch = true;
    app.query = '作者';
    app.users.data = const SourcePage([Creator('9', '作者')], total: 1);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();
    bool followFocused() {
      final button = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<FilledButton>();
      return button?.child is Text &&
          (button!.child as Text).data == '关注到 BiLiMusic';
    }

    for (var step = 0; step < 30 && !followFocused(); step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(followFocused(), true);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.library.follows().single.id, '9');
    expect(find.widgetWithText(FilledButton, '已关注'), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-search-input')), findsOneWidget);
    expect(app.page, AppPage.discover);
    expect(app.creator, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('150% 文字缩放下两行用户简介和操作栏均在卡片内', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    app.userSearch = true;
    app.query = '作者';
    app.users.data = SourcePage([
      Creator(
        '9',
        '有两行简介的作者',
        description: List.filled(12, '这里是作者的音乐简介和作品介绍。').join(),
      ),
    ], total: 1);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();
    final follow = find.widgetWithText(FilledButton, '关注到 BiLiMusic');
    await tester.ensureVisible(follow);
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('search-user-9'));
    expect(
      tester.getRect(follow).bottom,
      lessThan(tester.getRect(card).bottom),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('键盘选择视频后可点播确切 P2，歌词定位和返回保持同一播放链', (tester) async {
    final source = _SearchSource();
    createApp(source: source);
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    app.saveLyrics(
      _SearchSource.second.ref.key,
      [
        '[00:00]第一句',
        '[00:08]第二句',
        for (var second = 20; second < 60; second += 2)
          '[00:$second]歌词 $second',
      ].join('\n'),
      provider: '测试夹具',
    );
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search')));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('desktop-search-input'));
    await tester.enterText(input, '合集');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    source.pending['合集']!.$2.complete(
      const SourcePage([
        MediaEntry(
          ref: SourceRef('BV1GJ411x7h7'),
          title: '搜索结果合集',
          boardV2: 2017,
        ),
      ]),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final result = find.byKey(const ValueKey('search-video-BV1GJ411x7h7'));
    expect(tester.widget<TrackRow>(result).keyboardTarget, isTrue);
    expect(tester.widget<TrackRow>(result).selected, isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('播放 P2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.playback.committed!.entry!.ref, _SearchSource.second.ref);
    expect(tester.widget<TrackRow>(result).selected, isTrue);
    expect(tester.widget<TrackRow>(result).playing, isTrue);
    var stateUpdates = 0;
    app.playback.addListener(() => stateUpdates++);
    engine.positionEvents.add(const Duration(seconds: 1));
    await tester.pump();
    expect(stateUpdates, 0);
    await tester.tap(find.byTooltip('沉浸歌词').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('第二句'), findsOneWidget);
    await tester.tap(find.text('第二句'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.position, const Duration(seconds: 8));
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(LyricsPane)),
        scrollDelta: const Offset(0, 420),
      ),
    );
    await tester.pump();
    expect(find.text('回到当前句'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('回到当前句'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(tester.widget<TextField>(input).controller!.text, '合集');
    expect(engine.opened, ['分 P 第二首:30280']);
    expect(engine.isPlaying, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面独立播放页关闭队列抽屉时保留播放页不退出', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    await app.playback.playItems([
      const PlaybackItem(
        title: '独立播放页测试曲目',
        entry: MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '11'),
          title: '独立播放页测试曲目',
        ),
      ),
    ]);
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开正在播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PlayingPage), findsOneWidget);

    await tester.tap(find.byTooltip('播放队列').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('播放队列'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭队列').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('播放队列'), findsNothing);
    expect(find.byType(PlayingPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词首尾句、快速定位及字号变化后都保持居中', (tester) async {
    createApp();
    disposeAfter(tester);
    const entry = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '50'),
      title: '歌词居中',
    );
    const firstLine = '首句带有翻译';
    const lastLine = '末句一段很长的歌词用于验证歌词换行时仍然能保持居中';
    app.saveLyrics(
      entry.ref.key,
      [
        '[00:00]$firstLine',
        for (var second = 1; second < 59; second++)
          '[00:${second.toString().padLeft(2, '0')}]歌词 $second',
        '[00:59]$lastLine',
      ].join('\n'),
      translation: '[00:00]第一句的翻译\n[00:59]末句的翻译',
    );
    await app.playback.playItems([PlaybackItem.source(entry)]);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Center(
            child: SizedBox(
              width: 480,
              height: 340,
              child: LyricsPane(app: app, onChoose: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    void expectCentered(String line, {String? translation}) {
      final pane = tester.getCenter(find.byType(LyricsPane));
      if (translation == null) {
        expect(tester.getCenter(find.text(line)).dy, closeTo(pane.dy, 1));
      } else {
        final mainRect = tester.getRect(find.text(line));
        final transRect = tester.getRect(find.text(translation));
        expect((mainRect.top + transRect.bottom) / 2, closeTo(pane.dy, 1));
      }
    }

    expectCentered(firstLine, translation: '第一句的翻译');
    engine.positionEvents.add(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    engine.positionEvents.add(Duration.zero);
    await tester.pumpAndSettle();
    expectCentered(firstLine, translation: '第一句的翻译');

    for (final second in [58, 14, 59]) {
      engine.positionEvents.add(Duration(seconds: second));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expectCentered(lastLine, translation: '末句的翻译');

    app.previewFontSize(40);
    app.setPreference('showTranslation', false);
    await tester.pumpAndSettle();
    expectCentered(lastLine);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面端同步改进：歌词预览排版、同步引导、搜索偏好与播放岛菜单状态', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    createApp();
    disposeAfter(tester);
    const entry = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '60'),
      title: '桌面回归曲目',
    );
    app.saveLyrics(
      entry.ref.key,
      '[00:00]第一句歌词\n[00:10]第二句歌词',
      translation: '[00:00]First line translation',
    );
    await app.playback.playItems([PlaybackItem.source(entry)]);
    await app.playback.setRate(1.25);
    app.playback.setSleepTracks(2, SleepAction.pause);

    await tester.pumpWidget(MusicApp(app: app));
    await tester.pumpAndSettle();

    // 播放岛：激活倍速与实心睡眠图标、更多菜单包含加入歌单与分 P 入口
    expect(find.byTooltip('播放倍速 · 1.25×'), findsOneWidget);
    expect(find.byIcon(PhosphorIconsFill.moon), findsOneWidget);
    await tester.tap(find.byTooltip('更多播放选项'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(PopupMenuItem<VoidCallback>),
        matching: find.text('加入歌单'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(PopupMenuItem<VoidCallback>),
        matching: find.text('分 P 与来源详情'),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // 设置页：歌词分段显示桌面左对齐实时预览，首句时第二句排在首句下方
    app.navigate(AppPage.settings);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-tab-desktop-lyrics')));
    await tester.pumpAndSettle();
    expect(find.byType(LyricsStylePreviewCard), findsOneWidget);
    final firstText = tester.widget<Text>(
      find.byKey(const ValueKey('lyrics-preview-main')),
    );
    expect(firstText.textAlign, TextAlign.left);
    expect(firstText.style?.fontWeight, FontWeight.w800);
    expect(
      tester.getTopLeft(find.text('第二句歌词')).dy,
      greaterThan(tester.getTopLeft(find.text('第一句歌词')).dy),
    );

    // 收藏夹关联弹窗：桌面端显示状态徽章与横向三步引导卡片
    final shellContext = tester.element(find.byType(MusicShell));
    unawaited(showSyncDialog(shellContext, app));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sync-mobile-status')), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-mobile-steps')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // 搜索与自动选歌弹窗：排除词计数与优先结果空态提示
    unawaited(showBrowsePreferences(shellContext, app));
    await tester.pumpAndSettle();
    final prefScroll = find.descendant(
      of: find.byType(BrowsePreferencesDialog),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('暂无手动指定'),
      200,
      scrollable: prefScroll.first,
    );
    await tester.pumpAndSettle();
    final excludeField = tester.widget<TextField>(
      find.byKey(const ValueKey('search-exclude')),
    );
    expect(excludeField.decoration?.labelText, contains('/100）'));
    await tester.enterText(
      find.byKey(const ValueKey('search-exclude')),
      '翻唱\n鬼畜',
    );
    await tester.pumpAndSettle();
    expect(find.text('搜索排除词（每行一个 · 2/100）'), findsOneWidget);
    expect(find.text('暂无手动指定'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('封面页背景无缝铺满、经典黑胶标签与旋转及音波动效在减弱动画和静音采样下正常工作', (tester) async {
    createApp();
    disposeAfter(tester);
    tester.view.physicalSize = const Size(1360, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    });

    const channel = MethodChannel('bilimusic/native_window');
    var emitNonZero = false;
    var readSeq = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'pcm_read') {
            readSeq++;
            return {
              'hresult': 0,
              'running': true,
              'sequence': readSeq,
              'frames': 4096,
              'sampleRate': 48000,
              'samples': List<double>.filled(4096, emitNonZero ? 0.15 : 0.0),
            };
          }
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    const tinyPng =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
    app.page = AppPage.player;
    app.setPreference('artworkStyle', 'record');
    await app.playback.playItems([
      PlaybackItem.source(
        const MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '1'),
          title: '黑胶与流体背景验证',
          artwork: tinyPng,
        ),
      ),
    ]);

    // 即使系统启用减弱动画，封面页黑胶旋转、音波动效与流体背景仍由应用内设置独立控制
    await tester.pumpWidget(MusicApp(app: app));
    await tester.pump(const Duration(milliseconds: 100));

    // 1. 唱片样式始终展示原版红黑黑胶复古标牌，不被歌曲封面覆盖
    expect(find.text('BILIMUSIC'), findsOneWidget);
    expect(find.text('SIDE A        33⅓ RPM'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('playing-artwork-style-chip')),
      findsOneWidget,
    );

    // 2. 播放时黑胶盘面确实在旋转（旋转矩阵随时间变化）
    Transform? findDiscRotation() {
      final vinylLabel = find.text('BILIMUSIC');
      final transforms = find
          .ancestor(of: vinylLabel, matching: find.byType(Transform))
          .evaluate()
          .map((e) => e.widget as Transform)
          .where(
            (t) =>
                t.transform.storage[0] != 1.0 || t.transform.storage[1] != 0.0,
          )
          .toList();
      return transforms.isEmpty ? null : transforms.first;
    }

    await tester.pump(const Duration(milliseconds: 400));
    final firstRotation = findDiscRotation();
    expect(firstRotation, isNotNull);
    final angleBefore = firstRotation!.transform.storage[1];
    await tester.pump(const Duration(milliseconds: 600));
    final secondRotation = findDiscRotation();
    expect(secondRotation, isNotNull);
    expect(
      secondRotation!.transform.storage[1],
      isNot(closeTo(angleBefore, 1e-4)),
    );

    // 3. 简洁静态背景下背景图依然铺满整屏（不缩成 347x347 小方块）
    final bgSwitcher = find.descendant(
      of: find.byType(PlayingPage),
      matching: find.byType(AnimatedSwitcher),
    );
    expect(tester.getSize(bgSwitcher.first), const Size(1360, 900));

    // 4. 切换到音波样式：WASAPI 静音帧时 hasRecentSignal 为 false（平滑走律动兜底），
    //    收到有效非零音频采样后 hasRecentSignal 变为 true
    await tester.tap(find.byKey(const ValueKey('playing-artwork-style-chip')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.currentArtworkStyle, 'square');
    expect(app.artworkStyle, 'record');
    app.setPreference('artworkStyle', 'wave');
    await tester.pump(const Duration(milliseconds: 120));
    expect(app.pcm.active, isTrue);
    expect(app.pcm.hasRecentSignal, isFalse);

    emitNonZero = true;
    await tester.pump(const Duration(milliseconds: 120));
    expect(app.pcm.hasRecentSignal, isTrue);

    app.navigate(AppPage.discover);
    await tester.pumpAndSettle();
    expect(find.byType(PlayingPage), findsNothing);
    expect(app.pcm.active, isFalse);
    expect(app.playback.playing, isTrue);
    final readsAfterClose = readSeq;
    await tester.pump(const Duration(seconds: 1));
    expect(readSeq, readsAfterClose);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });
}
