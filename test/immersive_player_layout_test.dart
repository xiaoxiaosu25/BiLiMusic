import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/actions.dart';
import 'package:bilimusic/ui/desktop_menu.dart';
import 'package:bilimusic/ui/player_widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

void main() {
  testWidgets('沉浸播放栏在 16 种组合内完整命中，菜单支持键盘与焦点恢复', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final dir = Directory.systemTemp.createTempSync('bilimusic-layout-');
    final store = LibraryStore.open('${dir.path}/library.sqlite');
    late PlaybackController playback;
    late AppState app;
    await tester.runAsync(() async {
      playback = PlaybackController(
        engine: TestEngine(),
        resolver: TestResolver(),
        library: store,
      );
      app = AppState(
        library: store,
        playback: playback,
        source: BilibiliClient(),
        catalogues: CatalogueClient(),
        lyricsClient: LyricsClient(),
        vault: IsolatedCredentialVault(),
        dataDirectory: dir.path,
      )..immersive = true;
      addTearDown(() async {
        await app.shutdown();
        app.dispose();
        playback.dispose();
        dir.deleteSync(recursive: true);
      });
      expect(
        await playback.playItems([
          const PlaybackItem(
            entry: MediaEntry(
              ref: SourceRef('BV1GJ411x7h7', cid: '17'),
              title: '沉浸布局测试',
            ),
            title: '沉浸布局测试',
            localPath: 'fixture.wav',
          ),
        ]),
        isTrue,
      );
      await playback.pause();
    });
    expect(playback.committed?.entry?.ref.cid, '17');

    var queueClicks = 0;
    tester.view.devicePixelRatio = 1;
    final issues = <String>[];
    final bar = find.byType(BottomPlayer);
    Finder inBar(Finder finder) => find.descendant(of: bar, matching: finder);
    final more = inBar(find.byType(DesktopPopupMenuButton<VoidCallback>));
    final queue = inBar(find.byTooltip('打开播放队列'));
    for (final theme in [Brightness.dark, Brightness.light]) {
      for (final scale in [1.0, 1.5]) {
        for (final width in [840, 1050, 1051, 1440]) {
          tester.view.physicalSize = Size(
            width.toDouble(),
            width == 840 ? 580 : 900,
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: theme),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => PlayingPage(
                    app: app,
                    actions: MusicActions(context, app),
                    onQueue: () => queueClicks++,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final bounds = tester.getRect(bar).inflate(.5);
          final controls = inBar(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton ||
                  widget is DesktopPopupMenuButton<VoidCallback> ||
                  widget is Slider,
            ),
          );
          for (var i = 0; i < controls.evaluate().length; i++) {
            final finder = controls.at(i);
            final rect = tester.getRect(finder);
            if (!bounds.contains(rect.topLeft) ||
                !bounds.contains(rect.bottomRight)) {
              final label = switch (tester.widget(finder)) {
                IconButton(:final tooltip) => tooltip,
                DesktopPopupMenuButton<VoidCallback>(:final tooltip) => tooltip,
                _ => '滑块',
              };
              issues.add('$width/$theme/$scale: $label $rect 超出 $bounds');
            }
          }
          if (more.hitTestable().evaluate().isEmpty ||
              queue.hitTestable().evaluate().isEmpty) {
            issues.add('$width/$theme/$scale: 队列或更多无法命中');
          } else {
            final before = queueClicks;
            await tester.tap(queue);
            expect(queueClicks, before + 1);
          }
          if (tester.takeException() case final error?) issues.add('$error');
        }
      }
    }
    expect(issues, isEmpty);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(find.bySemanticsLabel('打开播放队列'), findsWidgets);
    } finally {
      semantics.dispose();
    }
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('播放版本'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('播放版本'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('播放版本'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
