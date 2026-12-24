import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/data/maintenance_models.dart';
import 'package:bilimusic/data/settings.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/actions.dart';
import 'package:bilimusic/ui/backup_dialog.dart';
import 'package:bilimusic/ui/dialogs.dart' show MusicDialog;
import 'package:bilimusic/ui/maintenance_page.dart';
import 'package:bilimusic/ui/player_widgets.dart';
import 'package:bilimusic/ui/settings_page.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:bilimusic/ui/welcome_settings.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:bilimusic/validation/favorite_fixture.dart';
import 'package:bilimusic/validation/library_benchmark.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

void main() {
  late AppState app;
  late TestEngine engine;
  Future<void> create(
    WidgetTester tester,
    Widget Function(BuildContext) body, {
    Size size = const Size(1440, 900),
    AppPage? initialPage,
    TargetPlatform platform = TargetPlatform.windows,
    BilibiliClient? source,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final directory = root.createTempSync('batch5-ui-').path;
    final library = LibraryStore.open(p.join(directory, 'library.sqlite3'));
    engine = TestEngine();
    app = AppState(
      library: library,
      playback: PlaybackController(
        engine: engine,
        resolver: TestResolver(),
        library: library,
      ),
      source: source ?? BilibiliClient(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: directory,
    );
    if (initialPage != null) app.page = initialPage;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closing = app.shutdown();
      await tester.pump();
      await closing;
      app.playback.dispose();
      app.dispose();
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: app,
        builder: (_, _) => MaterialApp(
          theme: musicTheme(
            app.palette,
            app.themeMode == 'dark' ? Brightness.dark : Brightness.light,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Padding(
                padding: const EdgeInsets.all(24),
                child: body(context),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openBackup(WidgetTester tester) async {
    await create(
      tester,
      (context) => TextButton(
        onPressed: () => showBackupDialog(context, app),
        child: const Text('打开备份'),
      ),
    );
  }

  Future<void> waitFor(WidgetTester tester, String label) async {
    for (var i = 0; i < 200 && find.text(label).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(find.text(label), findsOneWidget);
  }

  testWidgets('D01 点击替换后立即应用音质且未退出重开无旧队列', (tester) async {
    await openBackup(tester);
    final pc = app.playback;
    pc.setQuality(AudioQuality.dataSaver);
    final text = await tester.runAsync(() => app.library.exportBackup());
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _BackupPicker(text!);
    addTearDown(() => FilePickerPlatform.instance = previous);
    pc.setQuality(AudioQuality.automatic);
    await pc.playItems([
      for (final name in ['A', 'B', 'C']) PlaybackItem(title: name),
    ]);
    app.saveQueue();
    await tester.tap(find.text('打开备份'));
    await tester.pumpAndSettle();
    await tap(tester, 'backup-mode-replace');
    await tester.tap(find.byKey(const ValueKey('backup-choose-file')));
    await tester.pump();
    await waitFor(tester, '已识别完整资料备份');
    await tap(tester, 'backup-commit');
    await tester.tap(find.text('替换资料'));
    await tester.pump();
    await waitFor(tester, '资料已成功导入');
    final reopened = LibraryStore.open(app.library.filePath);
    try {
      final queue = reopened.preference<Map<String, dynamic>?>('queue', null);
      expect(
        [
          reopened.preference('quality', ''),
          pc.quality.name,
          (queue?['items'] as List?)?.length ?? 0,
          pc.queue.items.length,
        ],
        ['dataSaver', 'dataSaver', 0, 0],
      );
    } finally {
      reopened.close();
    }
    await pc.playOne(const PlaybackItem(title: 'after'));
    expect(
      (pc.resolver as TestResolver).qualities.last,
      AudioQuality.dataSaver,
    );
  });

  testWidgets('L01 五千首库弹窗重建和替换预览计时', (tester) async {
    await openBackup(tester);
    final text = await tester.runAsync(() => app.library.exportBackup());
    seedBenchmarkLibrary(app.library);
    final build = <int>[], start = <int>[], total = <int>[];
    await tester.tap(find.text('打开备份'));
    await tester.pumpAndSettle();
    expect(find.textContaining('5000 首歌曲'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byType(CheckboxListTile));
      final watch = Stopwatch()..start();
      await tester.pump();
      build.add(watch.elapsedMicroseconds);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        watch.reset();
        final future = app.library.previewImport(text!, replace: true);
        start.add(watch.elapsedMicroseconds);
        final plan = await future;
        total.add(watch.elapsedMicroseconds);
        expect(plan.before['songs'], 5000);
        expect(plan.before['entries'], 5000);
      });
    }
    debugPrint('L01 us build=$build sync=$start total=$total');
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('设置分段的键盘焦点与已选明暗模式独立', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
    );
    app.setPreference('themeMode', 'system');
    await tester.pumpAndSettle();
    await tap(tester, 'settings-tab-appearance');

    final system = find.byKey(const ValueKey('settings-theme-system'));
    final light = find.byKey(const ValueKey('settings-theme-light'));
    final systemLabel = find.descendant(
      of: system,
      matching: find.text('跟随系统'),
    );
    final lightLabel = find.descendant(of: light, matching: find.text('白天'));
    Focus.of(tester.element(systemLabel)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(lightLabel)).hasPrimaryFocus, isTrue);
    expect(app.themeMode, 'system');

    final focusColor = Theme.of(tester.element(light)).colorScheme.secondary;
    expect(
      find.descendant(
        of: light,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              ((widget.decoration as BoxDecoration).border as Border?)
                      ?.top
                      .color ==
                  focusColor,
        ),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.themeMode, 'light');
  });

  test('Windows 主题的文字角色继承拉丁字体和中韩系统字体', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final brightness in Brightness.values) {
      final theme = musicTheme('paper', brightness).textTheme;
      for (final style in [
        theme.headlineMedium,
        theme.titleLarge,
        theme.titleMedium,
        theme.bodyLarge,
        theme.bodyMedium,
        theme.bodySmall,
        theme.labelLarge,
      ]) {
        expect(style?.fontFamily, musicFontFamily);
        expect(style?.fontFamilyFallback, ['Microsoft YaHei', 'Malgun Gothic']);
      }
    }
  });

  testWidgets('独立启动欢迎页在深浅色和窄窗继承主题字形且没有缺省下划线', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    for (final brightness in [Brightness.dark, Brightness.light]) {
      for (final size in [const Size(1440, 900), const Size(840, 580)]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: musicTheme('paper', brightness),
            home: const WelcomeScene(settings: WelcomeSettings()),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        for (final text in ['BiLiMusic', '发现音乐，收藏喜欢的版本。', '正在准备你的音乐…']) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(text),
          );
          expect(
            paragraph.text.style?.decoration?.contains(
                  TextDecoration.underline,
                ) ??
                false,
            false,
          );
          expect(paragraph.text.style?.fontFamily, musicFontFamily);
        }
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('普通播放页按正在试听的确切来源显示B站，原队列仍保留', (tester) async {
    await create(
      tester,
      (context) => PlayingPage(
        app: app,
        actions: MusicActions(context, app),
        onQueue: () {},
      ),
    );
    final original = PlaybackItem.source(FavoriteFixture.entry(1));
    await app.playback.playItems([original]);
    final auditioned = FavoriteFixture.entry(2);
    await app.playback.audition(PlaybackItem.source(auditioned));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('来源 · B站'), findsOneWidget);
    expect(app.playback.queue.current!.value, same(original));
    expect(app.playback.committed!.entry!.ref, auditioned.ref);
  });

  testWidgets('歌词和音质设置只通知相关区域，播放队列和导航连续', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
    );
    await app.playback.playItems([
      PlaybackItem.source(FavoriteFixture.entry(1)),
      PlaybackItem.source(FavoriteFixture.entry(2)),
    ]);
    await tester.pumpAndSettle();
    final id = app.playback.queue.currentId,
        queue = app.playback.queue.items.toList();
    var global = 0, lyrics = 0, settings = 0;
    app.addListener(() => global++);
    app.lyricsView.addListener(() => lyrics++);
    app.settingsView.addListener(() => settings++);
    app.setPreference('lyricsFontSize', 32.0);
    app.setPreference('quality', 'dataSaver');
    await tester.pumpAndSettle();
    expect(global, 0);
    expect(lyrics, 1);
    expect(settings, 2);
    expect(app.playback.queue.currentId, id);
    expect(app.playback.queue.items, queue);
    expect(engine.isPlaying, true);
  });
  testWidgets('Windows七组设置在浅色和窄窗可切换且无异常', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
      size: const Size(840, 580),
    );
    for (final section in [
      'bilibili',
      'discovery',
      'playback',
      'desktop-lyrics',
      'appearance',
      'welcome',
      'local-data',
      'about',
    ]) {
      await tap(tester, 'settings-tab-$section');
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets('欢迎页取消和恢复默认只改预览，保存后下次启动生效', (tester) async {
    await create(
      tester,
      (_) => SingleChildScrollView(child: WelcomeEditor(app: app)),
    );
    await tap(tester, 'welcome-plain');
    expect(app.welcome.background, 'builtin');
    await tap(tester, 'welcome-cancel');
    expect(
      tester
          .widget<MusicSegmentedTabItem>(
            find.byKey(const ValueKey('welcome-builtin')),
          )
          .selected,
      true,
    );
    await tap(tester, 'welcome-plain');
    await tap(tester, 'welcome-save');
    expect(app.welcome.background, 'plain');
    expect(app.startupWelcome.background, 'builtin');
    await tap(tester, 'welcome-reset');
    expect(app.welcome.background, 'plain');
    await tap(tester, 'welcome-save');
    expect(app.welcome.toJson(), const WelcomeSettings().toJson());
  });

  testWidgets('欢迎页导出使用旧版可读的版本 1 格式和现用品牌文件名', (tester) async {
    final previous = FilePickerPlatform.instance;
    final picker = _WelcomeExportPicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    await create(
      tester,
      (_) => SingleChildScrollView(child: WelcomeEditor(app: app)),
    );
    final backup = find.text('备份与恢复欢迎页');
    await tester.ensureVisible(backup);
    await tester.tap(backup);
    await tester.pumpAndSettle();
    final export = find.text('导出欢迎页');
    await tester.ensureVisible(export);
    await tester.tap(export);
    await tester.pumpAndSettle();

    expect(picker.name, 'bilimusic-welcome.json');
    expect(picker.payload, {
      'format': 'bibimusic-welcome',
      'version': 1,
      'welcome': app.welcome.toJson(includeImage: false),
    });
  });
  testWidgets('桌面设置恢复当前分区，独立欢迎页保留跨分区和缩窗前的草稿', (tester) async {
    await create(
      tester,
      (context) => app.page == AppPage.settings
          ? SettingsPage(app: app, actions: MusicActions(context, app))
          : const SizedBox.shrink(),
      initialPage: AppPage.settings,
    );
    await tap(tester, 'settings-tab-playback');
    app.navigate(AppPage.favorites);
    await tester.pumpAndSettle();
    app.navigate(AppPage.settings);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-resume-playback')),
      findsOneWidget,
    );

    await tap(tester, 'settings-tab-welcome');
    expect(find.byType(WelcomeEditor), findsOneWidget);
    await tap(tester, 'welcome-plain');
    expect(app.welcome.background, 'builtin');
    await tap(tester, 'settings-tab-appearance');
    expect(find.byType(WelcomeEditor), findsNothing);
    tester.view.physicalSize = const Size(840, 580);
    await tester.pumpAndSettle();
    await tap(tester, 'settings-tab-welcome');
    expect(
      tester
          .widget<MusicSegmentedTabItem>(
            find.byKey(const ValueKey('welcome-plain')),
          )
          .selected,
      isTrue,
    );
    await tap(tester, 'welcome-cancel');
    expect(
      tester
          .widget<MusicSegmentedTabItem>(
            find.byKey(const ValueKey('welcome-builtin')),
          )
          .selected,
      isTrue,
    );
    final expanded = find.byKey(
      const PageStorageKey('welcome-backup-expanded'),
    );
    await tester.ensureVisible(expanded);
    await tester.pumpAndSettle();
    await tester.tap(find.text('备份与恢复欢迎页'));
    await tester.pumpAndSettle();
    expect(find.text('导入欢迎页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('统一设置入口可直接切换默认音质与搜索即时开关', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
    );
    await tap(tester, 'settings-tab-playback');
    await tap(tester, 'settings-quality-dataSaver');
    expect(app.playback.quality, AudioQuality.dataSaver);

    await tap(tester, 'settings-tab-bilibili');
    final initialFilter = app.searchConfig.filterByDefault;
    await tap(tester, 'settings-search-filter-default');
    expect(app.searchConfig.filterByDefault, !initialFilter);

    final initialStrict = app.searchConfig.strictMatch;
    await tap(tester, 'settings-search-strict-match');
    expect(app.searchConfig.strictMatch, !initialStrict);
    expect(tester.takeException(), isNull);
  });
  testWidgets('资料预览按确切来源识别直接点播的当前队列，取消保留资料', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
    );
    final entry = FavoriteFixture.entry(1);
    final song = app.library.saveSource(entry, favorite: true);
    await app.playback.playItems([PlaybackItem.source(entry)]);
    await tester.pumpAndSettle();
    final current = app.playback.queue.currentId;
    final review = reviewMaintenance(
      tester.element(find.byType(SettingsPage)),
      app,
      MaintenanceAction(
        'delete-version',
        songId: song.id,
        versionId: app.library.versionForRef(entry.ref)!.id,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('当前队列有 1 个相关条目'), findsOneWidget);
    await tap(tester, 'maintenance-preview-cancel');
    expect(await review, false);
    expect(app.playback.queue.currentId, current);
    expect(app.library.versionForRef(entry.ref), isNotNull);
  });
  testWidgets('欢迎页保存失败保留草稿、播放和原设置，重读入口可恢复', (tester) async {
    await create(
      tester,
      (_) => SingleChildScrollView(child: WelcomeEditor(app: app)),
    );
    await app.playback.playItems([
      PlaybackItem.source(FavoriteFixture.entry(1)),
    ]);
    final id = app.playback.queue.currentId;
    await tap(tester, 'welcome-plain');
    app.library.db.execute('PRAGMA query_only=ON');
    await tap(tester, 'welcome-save');
    expect(app.welcome.background, 'builtin');
    expect(
      tester
          .widget<MusicSegmentedTabItem>(
            find.byKey(const ValueKey('welcome-plain')),
          )
          .selected,
      true,
    );
    expect(find.text('重读当前设置'), findsOneWidget);
    expect(app.playback.queue.currentId, id);
    expect(engine.isPlaying, true);
    app.library.db.execute('PRAGMA query_only=OFF');
    await tester.ensureVisible(find.text('重读当前设置'));
    await tester.tap(find.text('重读当前设置'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MusicSegmentedTabItem>(
            find.byKey(const ValueKey('welcome-builtin')),
          )
          .selected,
      true,
    );
  });
  testWidgets('欢迎图真实缩小与重编码有界，错误和超限图片拒绝', (tester) async {
    await create(tester, (_) => const SizedBox.shrink());
    await expectLater(
      prepareWelcomeImage(Uint8List(12 * 1024 * 1024 + 1)),
      throwsA(isA<LibraryException>()),
    );
    await expectLater(
      prepareWelcomeImage(Uint8List.fromList([1, 2, 3])),
      throwsA(isA<LibraryException>()),
    );
    final processed = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 3000, 20),
        ui.Paint()..color = const ui.Color(0xff365c7e),
      );
      final picture = recorder.endRecording(),
          image = await picture.toImage(3000, 20);
      final raw = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return prepareWelcomeImage(raw!.buffer.asUint8List());
    });
    final width = await tester.runAsync(() async {
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        base64Decode(processed!.split(',').last),
      );
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      descriptor.dispose();
      buffer.dispose();
      return width;
    });
    expect(width, 2560);
  });

  test('主题统一设置圆角列表项、折叠面板、标签与细无轨滚动条', () {
    for (final brightness in Brightness.values) {
      final theme = musicTheme('paper', brightness);
      final listShape = theme.listTileTheme.shape as RoundedRectangleBorder?;
      expect(listShape?.borderRadius, BorderRadius.circular(10));
      expect(
        theme.listTileTheme.selectedTileColor,
        theme.colorScheme.secondaryContainer,
      );
      expect(theme.listTileTheme.selectedColor, theme.colorScheme.secondary);
      expect(
        theme.listTileTheme.contentPadding,
        const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      );

      final expansionShape =
          theme.expansionTileTheme.shape as RoundedRectangleBorder?;
      final collapsedShape =
          theme.expansionTileTheme.collapsedShape as RoundedRectangleBorder?;
      expect(expansionShape?.borderRadius, BorderRadius.circular(12));
      expect(collapsedShape?.borderRadius, BorderRadius.circular(12));
      expect(theme.expansionTileTheme.clipBehavior, Clip.antiAlias);
      expect(
        theme.expansionTileTheme.tilePadding,
        const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      );

      expect(theme.chipTheme.shape, const StadiumBorder());
      expect(theme.chipTheme.showCheckmark, isFalse);
      expect(
        theme.checkboxTheme.side?.color,
        theme.colorScheme.onSurfaceVariant,
      );

      expect(theme.scrollbarTheme.radius, const Radius.circular(999));
      expect(theme.scrollbarTheme.trackVisibility?.resolve({}), isFalse);
      expect(theme.scrollbarTheme.trackColor?.resolve({}), Colors.transparent);
      expect(
        theme.scrollbarTheme.trackBorderColor?.resolve({}),
        Colors.transparent,
      );
      expect(theme.scrollbarTheme.thickness?.resolve({}), 4.0);
      expect(
        theme.scrollbarTheme.thickness?.resolve({WidgetState.hovered}),
        6.0,
      );
      expect(musicTheme('paper', brightness), theme);
    }
  });

  testWidgets('设置页列表项继承主题留白而非贴合零边距', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
    );
    await tap(tester, 'settings-tab-bilibili');
    expect(find.byType(ListTile), findsWidgets);
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
      expect(tile.contentPadding, isNull);
    }
    await tap(tester, 'settings-tab-desktop-lyrics');
    for (final tile in tester.widgetList<SwitchListTile>(
      find.byType(SwitchListTile),
    )) {
      expect(tile.contentPadding, isNull);
    }
  });

  testWidgets('播放设置可开启关闭断点续播、调整位置阈值并清除已保存进度', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
    );
    await tap(tester, 'settings-tab-playback');
    expect(app.resumePlaybackEnabled, isTrue);
    expect(app.resumePlaybackThresholdSeconds, 10);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('settings-resume-threshold-value')),
          )
          .data,
      '10 秒',
    );

    // 点击快捷预设 60 秒并微调 ±1 秒。
    await tap(tester, 'settings-resume-threshold-60');
    expect(app.resumePlaybackThresholdSeconds, 60);
    expect(app.playback.resumePlaybackThresholdSeconds, 60);
    await tap(tester, 'settings-resume-threshold-inc');
    expect(app.resumePlaybackThresholdSeconds, 61);
    expect(app.playback.resumePlaybackThresholdSeconds, 61);
    await tap(tester, 'settings-resume-threshold-dec');
    expect(app.resumePlaybackThresholdSeconds, 60);

    // 播放并记录一条进度，再一键清除。
    await app.playback.playItems([
      PlaybackItem.source(
        const MediaEntry(
          ref: SourceRef('BV1GJ411x7h7', cid: '701'),
          title: '断点测试曲',
          duration: Duration(seconds: 120),
        ),
      ),
    ]);
    await app.playback.seek(const Duration(seconds: 35));
    await app.playback.pause();
    await tester.pumpAndSettle();
    expect(app.playback.resumePositionCount, 1);
    expect(find.text('已记录 1 首曲目的播放进度'), findsOneWidget);
    await tap(tester, 'settings-resume-clear');
    expect(app.playback.resumePositionCount, 0);
    expect(find.text('当前没有已保存的曲目播放进度'), findsOneWidget);

    // 关闭断点续播后禁用阈值调整。
    await tap(tester, 'settings-resume-playback');
    expect(app.resumePlaybackEnabled, isFalse);
    expect(app.playback.resumePlaybackEnabled, isFalse);
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('settings-resume-threshold')),
    );
    expect(slider.onChanged, isNull);
  });

  testWidgets('320px 与放大文字下导入模式栏可滚动选择且无溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await create(
      tester,
      (context) => TextButton(
        onPressed: () => showBackupDialog(context, app),
        child: const Text('打开备份'),
      ),
      size: const Size(320, 800),
    );
    await tester.tap(find.text('打开备份'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final replace = find.byKey(const ValueKey('backup-mode-replace'));
    await tester.ensureVisible(replace);
    await tester.pumpAndSettle();
    await tester.tap(replace);
    await tester.pumpAndSettle();
    expect(tester.widget<MusicSegmentedTabItem>(replace).selected, isTrue);
    expect(tester.takeException(), isNull);

    await tap(tester, 'backup-mode-append');
    expect(
      tester
          .widget<MusicSegmentedTabItem>(
            find.byKey(const ValueKey('backup-mode-append')),
          )
          .selected,
      isTrue,
    );
    await tap(tester, 'backup-close');
    expect(find.byKey(const ValueKey('backup-mode-append')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android 平板仍使用一级索引；二级设置可见保存失败并能重试', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
      size: const Size(900, 1024),
      platform: TargetPlatform.android,
    );
    expect(
      find.byKey(const PageStorageKey('settings-mobile-list')),
      findsOneWidget,
    );
    await tap(tester, 'settings-tab-playback');
    final page = find.byKey(const ValueKey('settings-subpage-playback'));
    final notice = find.descendant(
      of: page,
      matching: find.byType(ResourceNotice),
    );
    expect(page, findsOneWidget);
    app.library.db.execute('PRAGMA query_only=ON');
    try {
      await tap(tester, 'settings-resume-playback');
      expect(app.resumePlaybackEnabled, isTrue);
      expect(notice, findsOneWidget);
    } finally {
      app.library.db.execute('PRAGMA query_only=OFF');
    }
    await tap(tester, 'settings-resume-playback');
    expect(app.resumePlaybackEnabled, isFalse);
    expect(notice, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp 大字体账号卡区分账号，刷新失败保留登录，取消切换不退出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final source = _SettingsAccountSource();
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
      size: const Size(320, 800),
      platform: TargetPlatform.android,
      source: source,
    );
    final card = find.byKey(const ValueKey('settings-account-card'));
    expect(
      find.descendant(of: card, matching: find.text('扫码登录')),
      findsOneWidget,
    );
    app.library.saveSyncLink('current', {'accountId': '42'});
    app.library.saveSyncLink('old', {'accountId': '54'});
    app.account = const AccountInfo('42', '一个很长的B站测试昵称', null);
    app.changed();
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: card, matching: find.text('UID 42 · 已关联 1 个收藏夹')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('管理账号')),
      findsOneWidget,
    );

    await tap(tester, 'settings-account-card');
    source.accountFailure = const SourceException('network', '测试网络无法连接');
    await tap(tester, 'account-refresh');
    expect(app.account?.id, '42');
    final accountDialog = find.ancestor(
      of: find.byKey(const ValueKey('account-refresh')),
      matching: find.byType(MusicDialog),
    );
    expect(
      find.descendant(of: accountDialog, matching: find.text('测试网络无法连接')),
      findsOneWidget,
    );

    source.accountFailure = null;
    await tap(tester, 'account-refresh');
    expect(app.account?.name, '刷新后的测试昵称');
    await tap(tester, 'account-switch');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(app.account?.id, '42');
    expect(source.qrReads, 0);

    await tap(tester, 'account-switch');
    await tester.tap(find.text('退出并扫码'));
    await tester.pumpAndSettle();
    expect(app.account, isNull);
    expect(source.qrReads, 1);
    expect(app.library.syncLinks(), hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('移动端紧凑屏幕可调整断点续播开关与位置阈值且无溢出', (tester) async {
    await create(
      tester,
      (context) => SettingsPage(app: app, actions: MusicActions(context, app)),
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    expect(
      find.byKey(const ValueKey('settings-resume-playback')),
      findsNothing,
    );
    await tap(tester, 'settings-tab-playback');
    expect(
      find.byKey(const ValueKey('settings-subpage-playback')),
      findsOneWidget,
    );
    await tap(tester, 'settings-resume-threshold-30');
    expect(app.resumePlaybackThresholdSeconds, 30);
    expect(app.playback.resumePlaybackThresholdSeconds, 30);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('自动 · 续播 30 秒'), findsOneWidget);
    await tap(tester, 'settings-tab-playback');
    await tap(tester, 'settings-resume-playback');
    expect(app.resumePlaybackEnabled, isFalse);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('自动 · 关闭续播'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('移动端修改默认音质后首页摘要即时更新，且从本地资料子页跳走不触发已释放通知器异常', (tester) async {
    await create(
      tester,
      (context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) => app.page == AppPage.settings
            ? SettingsPage(app: app, actions: MusicActions(context, app))
            : const Center(child: Text('已离开设置页')),
      ),
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      initialPage: AppPage.settings,
    );

    await tap(tester, 'settings-tab-playback');
    await tap(tester, 'settings-quality-dataSaver');
    expect(app.playback.quality, AudioQuality.dataSaver);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('省流量 · 续播 10 秒'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings-tab-local-data')),
      200,
    );
    await tap(tester, 'settings-tab-local-data');
    expect(
      find.byKey(const ValueKey('settings-subpage-local-data')),
      findsOneWidget,
    );
    await tester.tap(find.text('歌曲资料整理与失效检查'));
    await tester.pumpAndSettle();
    expect(app.page, AppPage.songs);
    expect(find.text('已离开设置页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _SettingsAccountSource extends BilibiliClient {
  Object? accountFailure;
  int qrReads = 0;

  @override
  Future<AccountInfo?> account({CancelToken? cancelToken}) async {
    if (accountFailure case final failure?) throw failure;
    return const AccountInfo('42', '刷新后的测试昵称', null);
  }

  @override
  Future<QrChallenge> beginQr({CancelToken? cancelToken}) async {
    qrReads++;
    return const QrChallenge('settings-fixture', 'https://example.invalid/qr');
  }

  @override
  Future<QrPoll> pollQr(String key, {CancelToken? cancelToken}) async =>
      const QrPoll('waiting');
}

final class _BackupFile extends PlatformFile {
  _BackupFile(this.data);
  final Uint8List data;
  @override
  String get name => 'fixture.json';
  @override
  int lengthSync() => data.length;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BackupPicker extends FilePickerPlatform {
  _BackupPicker(this.text);
  final String text;
  @override
  Future<PlatformFile?> pickFile({
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
  }) async {
    final data = utf8.encode(text);
    return _BackupFile(data);
  }
}

class _WelcomeExportPicker extends FilePickerPlatform {
  String? name;
  Object? payload;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    name = fileName;
    payload = jsonDecode(utf8.decode(bytes));
    return null;
  }
}
