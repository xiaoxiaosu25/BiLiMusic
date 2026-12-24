import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/ui/choice_dialog.dart';
import 'package:bilimusic/ui/comments_dialog.dart';
import 'package:bilimusic/ui/dialog_focus.dart';
import 'package:bilimusic/ui/dialogs.dart';
import 'package:bilimusic/ui/lyrics_settings_dialog.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _CommentsSource extends BilibiliClient {
  @override
  Future<SourcePage<SourceComment>> comments(
    MediaEntry entry, {
    int page = 1,
    bool newest = false,
    String? cursor,
    CancelToken? cancelToken,
  }) async => SourcePage(
    const [SourceComment('1', '测试用户', '横竖屏切换测试评论')],
    total: 200,
    page: page,
    pageSize: 20,
  );
}

void main() {
  testWidgets('评论抽屉在横竖屏切换时跟随安全区域宽度且无溢出', (tester) async {
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewPadding();
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);

    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final runtime = base.createTempSync('dialog-focus-');
    final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
    final playback = PlaybackController(
      engine: TestEngine(),
      resolver: TestResolver(),
      library: library,
    );
    final app = AppState(
      library: library,
      playback: playback,
      source: _CommentsSource(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closing = app.shutdown();
      await tester.pump();
      await closing;
      playback.dispose();
      app.dispose();
    });

    late BuildContext opener;
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              opener = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    final closing = showReadOnlyComments(
      opener,
      app,
      const MediaEntry(
        ref: SourceRef('BV1GJ411x7h8', cid: '201'),
        title: '测试歌曲',
      ),
    );
    await tester.pumpAndSettle();
    final comments = find.byType(CommentsDialog);
    final dialog = find.byType(MusicDialog);
    final state = tester.state(comments);
    expect(
      ModalRoute.of(tester.element(comments)),
      isA<ModalBottomSheetRoute<dynamic>>(),
    );
    expect(tester.getSize(dialog).width, closeTo(390, 0.1));
    expect(tester.takeException(), isNull, reason: '竖屏打开');

    tester.view.physicalSize = const Size(844, 390);
    tester.view.padding = const FakeViewPadding(
      left: 44,
      right: 44,
      bottom: 24,
    );
    tester.view.viewPadding = const FakeViewPadding(
      left: 44,
      right: 44,
      bottom: 24,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '旋转到横屏');
    expect(find.byType(Dialog), findsNothing);
    expect(tester.getRect(dialog).left, closeTo(44, 0.1));
    expect(tester.getRect(dialog).right, closeTo(800, 0.1));
    expect(tester.state(comments), same(state));
    expect(find.text('横竖屏切换测试评论'), findsOneWidget);
    expect(find.byKey(const ValueKey('comments-pagination')), findsOneWidget);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '旋转回竖屏');
    expect(tester.getSize(dialog).width, closeTo(390, 0.1));
    expect(tester.state(comments), same(state));
    expect(find.text('横竖屏切换测试评论'), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await closing;
    expect(comments, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('移动端抽屉支持旋转保持样式、焦点返回、禁止拖动关闭与安全销毁输入控制器', (tester) async {
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewPadding();
      tester.view.resetViewInsets();
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 16);

    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final runtime = base.createTempSync('dialog-focus-extra-');
    final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
    final playback = PlaybackController(
      engine: TestEngine(),
      resolver: TestResolver(),
      library: library,
    );
    final app = AppState(
      library: library,
      playback: playback,
      source: _CommentsSource(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
    );
    final triggerFocus = FocusNode();
    addTearDown(() async {
      triggerFocus.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      final closing = app.shutdown();
      await tester.pump();
      await closing;
      playback.dispose();
      app.dispose();
    });

    late BuildContext opener;
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              opener = context;
              return Center(
                child: FilledButton(
                  focusNode: triggerFocus,
                  onPressed: () {},
                  child: const Text('触发按钮'),
                ),
              );
            },
          ),
        ),
      ),
    );
    triggerFocus.requestFocus();
    await tester.pump();
    expect(triggerFocus.hasFocus, isTrue);

    // 1. DesktopChoiceDialog: returnFocus + 竖转横保持抽屉布局不嵌套 AlertDialog + 禁用拖动
    final choiceFuture = showMusicSheetOrDialog<String>(
      opener,
      (_) => const DesktopChoiceDialog(
        title: '选择歌单',
        emptyLabel: '暂无歌单',
        options: [DesktopChoiceOption(value: 'p1', label: '歌单甲')],
      ),
      barrierDismissible: false,
      returnFocus: true,
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.drag(find.text('选择歌单'), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(
      find.text('选择歌单'),
      findsOneWidget,
      reason: 'barrierDismissible=false 不应下拉关闭',
    );

    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing, reason: '横屏仍保持底部抽屉');
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('歌单甲'));
    await tester.pumpAndSettle();
    expect(await choiceFuture, 'p1');
    expect(triggerFocus.hasFocus, isTrue, reason: '窄屏抽屉关闭后应恢复焦点');

    // 2. 悬浮歌词设置抽屉在矮横屏弹起软键盘时无溢出，且关闭动画期间不触发控制器已释放异常
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    final settingsFuture = showLyricsSettings(opener, app, floating: true);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(844, 400);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '矮横屏加软键盘不溢出');

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull, reason: '退场动画中途控制器仍有效');
    await tester.pumpAndSettle();
    await settingsFuture;
    expect(tester.takeException(), isNull);
  });
}
