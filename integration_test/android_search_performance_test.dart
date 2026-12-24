import 'dart:async';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../test/test_support.dart';

class _OfflineSearchSource extends BilibiliClient {
  final requests =
      <(String, int, CancelToken, Completer<SourcePage<MediaEntry>>)>[];

  @override
  Future<SourcePage<MediaEntry>> searchVideos(
    String query, {
    int page = 1,
    int pageSize = 30,
    String order = 'totalrank',
    bool musicOnly = true,
    CancelToken? cancelToken,
  }) {
    final pending = Completer<SourcePage<MediaEntry>>();
    requests.add((query, page, cancelToken!, pending));
    return pending.future;
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition,
  String why, {
  Duration timeout = const Duration(seconds: 12),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(condition(), isTrue, reason: why);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android 真实软键盘、取消位置与搜索分页离线回归', (tester) async {
    expect(Platform.isAndroid, isTrue);
    final support = await getApplicationSupportDirectory();
    final sandbox = await support.createTemp('search-perf-');
    final store = LibraryStore.open(p.join(sandbox.path, 'library.sqlite'));
    final source = _OfflineSearchSource();
    final playback = PlaybackController(
      engine: TestEngine(),
      resolver: TestResolver(),
      library: store,
    );
    final app = AppState(
      library: store,
      playback: playback,
      source: source,
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: sandbox.path,
    );
    try {
      const song = MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '1'),
        title: '离线回归曲目',
        boardV2: 2017,
      );
      app.query = '旧关键词';
      app.videos.data = const SourcePage([song], total: 1);
      playback.addItems([PlaybackItem.source(song)]);

      await tester.pumpWidget(MusicApp(app: app));
      await _waitFor(
        tester,
        () => binding.lifecycleState == AppLifecycleState.resumed,
        'Android 验证应用没有取得前台焦点',
        timeout: const Duration(seconds: 30),
      );
      await _waitFor(
        tester,
        () => find
            .byKey(const ValueKey('global-search'))
            .hitTestable()
            .evaluate()
            .isNotEmpty,
        '首页搜索入口没有出现',
      );
      await tester.tap(find.byKey(const ValueKey('global-search')));
      final input = find.byKey(const ValueKey('desktop-search-input'));
      await _waitFor(
        tester,
        () => input.hitTestable().evaluate().isNotEmpty,
        '搜索输入框没有出现',
      );
      await tester.pumpAndSettle();
      // Cold emulator startup can attach the FlutterView before Android
      // starts serving it to the IME. Retry the normal focus/show path.
      final imeDeadline = DateTime.now().add(const Duration(seconds: 25));
      while (tester.view.viewInsets.bottom == 0 &&
          DateTime.now().isBefore(imeDeadline)) {
        await tester.tap(input);
        await tester.pump();
        await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
        await tester.pump(const Duration(milliseconds: 450));
      }
      final keyboardInset = tester.view.viewInsets.bottom;
      expect(
        keyboardInset,
        greaterThan(0),
        reason: '模拟器未报告 Android IME 真实 insets，确认已启用虚拟键盘并领取窗口焦点。',
      );
      final footer = find.byKey(const ValueKey('search-mobile-player'));
      await tester.pump();
      expect(footer, findsNothing);

      // Reproduce the IME editing event without registering a mock keyboard.
      final editor = tester.state<EditableTextState>(
        find.descendant(of: input, matching: find.byType(EditableText)),
      );
      editor.updateEditingValue(
        const TextEditingValue(
          text: '新关键词',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await tester.pump();
      expect(source.requests, isEmpty);
      final tabs = find.byKey(const ValueKey('search-type-tabs'));
      final submit = find.byKey(const ValueKey('mobile-search-submit'));
      await tester.tap(submit);
      await _waitFor(
        tester,
        () => app.videos.busy && tester.view.viewInsets.bottom == 0,
        '提交后搜索没有进入加载态或键盘没有收起',
      );
      expect(source.requests.single.$1, '新关键词');
      expect(source.requests.single.$2, 1);
      expect(find.byTooltip('取消搜索'), findsOneWidget);
      expect(footer, findsOneWidget);
      final busyTabs = tester.getRect(tabs);
      final busySubmit = tester.getRect(submit);
      await tester.tap(submit);
      await tester.pump();
      expect(source.requests.single.$3.isCancelled, isTrue);
      expect(tester.getRect(tabs), busyTabs);
      expect(tester.getRect(submit), busySubmit);
      source.requests.single.$4.complete(const SourcePage([song]));
      await tester.pump();
      expect(app.videos.data, isNull, reason: '取消的过期响应不得回填');

      await tester.tap(submit);
      await tester.pump();
      const excluded = MediaEntry(
        ref: SourceRef('BV1GJ411x7h8', cid: '2'),
        title: '离线现场',
        boardV2: 2018,
      );
      source.requests.last.$4.complete(
        const SourcePage(
          [excluded],
          page: 1,
          pageSize: 1,
          total: 2,
          more: true,
        ),
      );
      final more = find.text('加载更多');
      await _waitFor(
        tester,
        () => more.hitTestable().evaluate().isNotEmpty,
        '筛完为空时缺少加载更多',
      );
      await tester.tap(more);
      await tester.pump();
      expect(source.requests.last.$1, '新关键词');
      expect(source.requests.last.$2, 2);
      source.requests.last.$4.complete(
        const SourcePage([song], page: 2, pageSize: 1, total: 2, more: false),
      );
      await _waitFor(
        tester,
        () => find.text(song.title).evaluate().isNotEmpty,
        '第二页没有显示曲目',
      );
      expect(tester.takeException(), isNull);
      binding.reportData = {
        'keyboardInsetPhysicalPx': keyboardInset,
        'screenWidthDp':
            tester.view.physicalSize.width / tester.view.devicePixelRatio,
        'searchRequests': [
          for (final request in source.requests) [request.$1, request.$2],
        ],
        'canceledResponseIgnored': true,
        'headerGeometryUnchanged': true,
      };
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await app.shutdown(persistQueue: false);
      playback.dispose();
      app.dispose();
      await sandbox.delete(recursive: true);
    }
  });
}
