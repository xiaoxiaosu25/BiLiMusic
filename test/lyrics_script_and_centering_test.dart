import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/lyric_script.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/data/settings.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/lyrics_pane.dart';
import 'package:bilimusic/ui/lyrics_settings_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

void main() {
  group('LyricScriptConverter', () {
    testWidgets('loads OpenCC tables and converts t2s / s2t accurately', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await LyricScriptConverter.ensureLoaded('simplified');
        await LyricScriptConverter.ensureLoaded('traditional');
      });

      expect(
        LyricScriptConverter.convertText('夜裡聽見溫柔的歌聲，夢裡花落知多少', 'simplified'),
        '夜里听见温柔的歌声，梦里花落知多少',
      );
      expect(
        LyricScriptConverter.convertText('头发、发现、以后、皇后、吃面条', 'traditional'),
        '頭髮、發現、以後、皇后、吃麵條',
      );
      expect(
        LyricScriptConverter.convertText('夜裡聽見溫柔的歌聲', 'original'),
        '夜裡聽見溫柔的歌聲',
      );
    });

    testWidgets(
      'skips Japanese lines with kana while still converting Chinese translations',
      (tester) async {
        await tester.runAsync(
          () => LyricScriptConverter.ensureLoaded('simplified'),
        );
        final lines = [
          const LyricLine(1000, '夢の中で桜を見る', translation: '在夢裡看見櫻花'),
        ];
        final converted = LyricScriptConverter.convertLines(
          lines,
          'simplified',
        );
        expect(converted.single.text, '夢の中で桜を見る');
        expect(converted.single.translation, '在梦里看见樱花');
      },
    );

    testWidgets('preserves word-synced spans invariant across conversion', (
      tester,
    ) async {
      await tester.runAsync(
        () => LyricScriptConverter.ensureLoaded('simplified'),
      );
      final parsed = parseLyrics(
        '[00:05.00]<00:05.00>溫<00:05.40>柔<00:05.80>歌<00:06.20>聲',
      );
      final converted = LyricScriptConverter.convertLines(parsed, 'simplified');
      final line = converted.single;
      expect(line.text, '温柔歌声');
      expect(line.words.map((w) => w.text).join(), '温柔歌声');
      expect(line.text.endsWith(line.words.map((w) => w.text).join()), isTrue);
    });

    testWidgets(
      'converts Chinese lines containing middle dot ・ or prolonged mark ー',
      (tester) async {
        await tester.runAsync(
          () => LyricScriptConverter.ensureLoaded('simplified'),
        );
        expect(
          LyricScriptConverter.convertText('周杰倫・方文山 作品', 'simplified'),
          '周杰伦・方文山 作品',
        );
        expect(
          LyricScriptConverter.convertText('愛・無赦ー測試', 'simplified'),
          '爱・无赦ー测试',
        );
      },
    );

    testWidgets(
      'preserves surrogate pairs when BMP and non-BMP chars swap lengths on a word-synced line',
      (tester) async {
        await tester.runAsync(
          () => LyricScriptConverter.ensureLoaded('traditional'),
        );
        final line = LyricLine(
          1000,
          '㓆𠆲',
          words: const [LyricWord(1000, '㓆'), LyricWord(1500, '𠆲')],
        );
        final converted = LyricScriptConverter.convertLines([
          line,
        ], 'traditional').single;
        expect(converted.words[0].text, '𠗣');
        expect(converted.words[1].text, '儣');
        expect(converted.text, '𠗣儣');
        expect(
          converted.text.endsWith(converted.words.map((w) => w.text).join()),
          isTrue,
        );
      },
    );
  });

  group('LyricsPane centering and script switching', () {
    testWidgets('大高度视口下当前播放句（含翻译）严格垂直居中，无偏上且无模糊滤镜', (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      await tester.runAsync(
        () => LyricScriptConverter.ensureLoaded('simplified'),
      );

      final base = Directory(
        Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
            Directory.systemTemp.path,
      )..createSync(recursive: true);
      final runtime = base.createTempSync('lyrics-');
      final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
      final engine = TestEngine();
      final playback = PlaybackController(
        engine: engine,
        resolver: TestResolver(),
        library: library,
      );
      final app = AppState(
        library: library,
        playback: playback,
        source: BilibiliClient(),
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
        app.playback.dispose();
        app.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        if (runtime.existsSync()) runtime.deleteSync(recursive: true);
      });

      const entry = MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '77'),
        title: '居中验证曲目',
      );
      app.saveLyrics(
        entry.ref.key,
        [
          '[00:00]第一句歌詞',
          for (var i = 1; i < 20; i++)
            '[00:${i.toString().padLeft(2, '0')}]第 $i 句歌詞內容',
          '[00:20]末句歌詞內容',
        ].join('\n'),
        translation: '[00:00]第一句翻譯\n[00:10]第十句翻譯\n[00:20]末句翻譯',
      );
      await app.playback.playItems([PlaybackItem.source(entry)]);

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Center(
              child: SizedBox(
                width: 520,
                height: 640,
                child: LyricsPane(app: app, onChoose: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 纯净模式不再挂 ImageFiltered 模糊层
      expect(find.byType(ImageFiltered), findsNothing);

      final paneCenter = tester.getCenter(find.byType(LyricsPane));

      // 第 0 句含翻译：整体（原文 + 翻译）的中心落在视口正中 50%
      final firstMainRect = tester.getRect(find.text('第一句歌詞'));
      final firstTransRect = tester.getRect(find.text('第一句翻譯'));
      final firstCombinedCenterY =
          (firstMainRect.top + firstTransRect.bottom) / 2;
      expect(firstCombinedCenterY, closeTo(paneCenter.dy, 2));

      // 切到中间句（含翻译）仍严格居中
      engine.positionEvents.add(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      final midMainRect = tester.getRect(find.text('第 10 句歌詞內容'));
      final midTransRect = tester.getRect(find.text('第十句翻譯'));
      final midCombinedCenterY = (midMainRect.top + midTransRect.bottom) / 2;
      expect(midCombinedCenterY, closeTo(paneCenter.dy, 2));

      // 切到无翻译句同样严格居中
      engine.positionEvents.add(const Duration(seconds: 12));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.text('第 12 句歌詞內容')).dy,
        closeTo(paneCenter.dy, 2),
      );

      // 切换简繁模式：默认原样 -> 简体 -> 原样无损还原
      expect(app.lyricsScript, 'original');
      expect(find.text('第 12 句歌詞內容'), findsOneWidget);

      app.setPreference('lyricsScript', 'simplified');
      await tester.pumpAndSettle();
      expect(find.text('第 12 句歌词内容'), findsOneWidget);

      app.setPreference('lyricsScript', 'original');
      await tester.pumpAndSettle();
      expect(find.text('第 12 句歌詞內容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('播放/暂停、TickerMode切换、换句动画、倍速外推与字素簇渲染均无异常', (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;

      final base = Directory(
        Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
            Directory.systemTemp.path,
      )..createSync(recursive: true);
      final runtime = base.createTempSync('lyrics-clock-');
      final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
      final engine = TestEngine();
      final playback = PlaybackController(
        engine: engine,
        resolver: TestResolver(),
        library: library,
      );
      final app = AppState(
        library: library,
        playback: playback,
        source: BilibiliClient(),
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
        app.playback.dispose();
        app.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        if (runtime.existsSync()) runtime.deleteSync(recursive: true);
      });

      const entry = MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '88'),
        title: '逐字与动画验证',
      );
      app.saveLyrics(
        entry.ref.key,
        '[00:05.00]<00:05.00>café <00:05.60>溫柔 <00:06.20>👨‍👩‍👧‍👦\n'
        '[00:10.00]<00:10.00>第二<00:10.50>句歌<00:11.00>詞',
      );
      await app.playback.playItems([PlaybackItem.source(entry)]);
      engine.positionEvents.add(const Duration(milliseconds: 5200));

      final tickerEnabled = ValueNotifier<bool>(true);
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: ValueListenableBuilder<bool>(
              valueListenable: tickerEnabled,
              builder: (context, enabled, _) => TickerMode(
                enabled: enabled,
                child: SizedBox(
                  width: 520,
                  height: 640,
                  child: LyricsPane(app: app, onChoose: () {}),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);

      // 逐字扫描期间包含组合重音的单词与 ZWJ Emoji 应保持完整分段，不被拆成孤立 rune
      final tokens = debugKaraokeTokensForLine(
        app.lyricLines.first,
        app.lyricLines[1].startMs,
        karaokeMode: app.lyricsKaraokeMode,
      );
      expect(tokens, contains('café '));
      expect(tokens, contains('👨‍👩‍👧‍👦'));

      double activeSweepProgress() {
        for (final widget in tester.widgetList<CustomPaint>(
          find.byType(CustomPaint),
        )) {
          final value = debugKaraokeSweepProgress(widget);
          if (value != null) return value;
        }
        return -1;
      }

      // 播放/暂停与 TickerMode 切换不应触发 build-phase setState 错误
      await app.playback.pause();
      await tester.pump();
      expect(tester.takeException(), isNull);

      await app.playback.resume();
      await tester.pump();
      expect(tester.takeException(), isNull);

      tickerEnabled.value = false;
      await tester.pump();
      expect(tester.takeException(), isNull);

      tickerEnabled.value = true;
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 卡顿超过 260ms 停止外推后扫色进度不得回跳，且 0.5x 倍速外推更慢
      engine.positionEvents.add(const Duration(milliseconds: 5000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      final progressBeforeCap = activeSweepProgress();
      await tester.pump(const Duration(milliseconds: 160));
      final progressAfterCap = activeSweepProgress();
      expect(progressBeforeCap, greaterThan(0.05));
      expect(progressAfterCap, greaterThanOrEqualTo(progressBeforeCap));
      expect(tester.takeException(), isNull);

      await app.playback.setRate(0.5);
      engine.positionEvents.add(const Duration(milliseconds: 5001));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      final progressHalfRate = activeSweepProgress();
      expect(progressHalfRate, lessThan(progressBeforeCap));
      expect(tester.takeException(), isNull);

      // 逐字模式、配色风格与动效层次自由切换均平滑生效且无异常
      app.setPreference('lyricsHighlightStyle', 'accent');
      app.setPreference('lyricsMotionStyle', 'calm');
      await tester.pump();
      expect(tester.takeException(), isNull);

      app.setPreference('lyricsKaraokeMode', 'off');
      await tester.pump();
      expect(activeSweepProgress(), -1);
      expect(tester.takeException(), isNull);

      app.setPreference('lyricsKaraokeMode', 'smart');
      app.setPreference('lyricsHighlightStyle', 'glow');
      app.setPreference('lyricsMotionStyle', 'fluid');
      await tester.pump();
      expect(activeSweepProgress(), greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);

      // 切换激活行时 AnimatedScale 状态应保留并真正执行缩放动画（中途 scale < 1.0）
      await app.playback.setRate(1.0);
      await tester.pumpAndSettle();
      final beforeScales = tester
          .stateList<ImplicitlyAnimatedWidgetState<AnimatedScale>>(
            find.byType(AnimatedScale),
          )
          .toList();
      engine.positionEvents.add(const Duration(seconds: 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final afterScales = tester
          .stateList<ImplicitlyAnimatedWidgetState<AnimatedScale>>(
            find.byType(AnimatedScale),
          )
          .toList();
      expect(afterScales.length, beforeScales.length);
      for (var i = 0; i < beforeScales.length; i++) {
        expect(identical(afterScales[i], beforeScales[i]), isTrue);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('无歌词时切换简繁仍会加载词表更新预览卡，且 reloadSettings 立即刷新当前歌词', (
      tester,
    ) async {
      LyricScriptConverter.resetForTest();
      final base = Directory(
        Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
            Directory.systemTemp.path,
      )..createSync(recursive: true);
      final runtime = base.createTempSync('lyrics-script-preview-');
      final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
      final engine = TestEngine();
      final playback = PlaybackController(
        engine: engine,
        resolver: TestResolver(),
        library: library,
      );
      final app = AppState(
        library: library,
        playback: playback,
        source: BilibiliClient(),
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
        app.playback.dispose();
        app.dispose();
        if (runtime.existsSync()) runtime.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: ListenableBuilder(
              listenable: Listenable.merge([app, app.lyricsView]),
              builder: (context, _) => LyricsStylePreviewCard(app: app),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('在熟悉的旋律里再次相遇'), findsOneWidget);

      await tester.runAsync(() async {
        app.setPreference('lyricsScript', 'traditional');
        for (
          var i = 0;
          i < 100 && !LyricScriptConverter.isLoaded('traditional');
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      expect(LyricScriptConverter.isLoaded('traditional'), isTrue);
      expect(find.text('实时效果预览 · 繁体'), findsOneWidget);
      expect(find.text('在熟悉的旋律裡再次相遇'), findsOneWidget);

      // 模拟备份导入修改数据库中的 lyricsScript 后调用 reloadSettings，当前已显示歌词应立即切换
      const entry = MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '99'),
        title: '备份刷新验证',
      );
      app.setPreference('lyricsScript', 'original');
      app.saveLyrics(entry.ref.key, '[00:00]夜裡聽見溫柔的歌聲');
      await app.playback.playItems([PlaybackItem.source(entry)]);
      expect(app.lyricLines.single.text, '夜裡聽見溫柔的歌聲');

      await tester.runAsync(() async {
        library.setPreference('lyricsScript', 'simplified');
        app.reloadSettings();
        for (
          var i = 0;
          i < 100 && !LyricScriptConverter.isLoaded('simplified');
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      expect(app.lyricsScript, 'simplified');
      expect(app.lyricLines.single.text, '夜里听见温柔的歌声');
      expect(tester.takeException(), isNull);
    });

    testWidgets('自由配置校验、普通LRC智能扫色边界与灵动/克制大小层次差异生效', (tester) async {
      // 合法与非法配置值校验
      for (final mode in ['smart', 'exact', 'off']) {
        expect(
          () => validatePreference('lyricsKaraokeMode', mode),
          returnsNormally,
        );
      }
      expect(
        () => validatePreference('lyricsKaraokeMode', 'invalid'),
        throwsA(isA<LibraryException>()),
      );
      for (final style in ['glow', 'accent']) {
        expect(
          () => validatePreference('lyricsHighlightStyle', style),
          returnsNormally,
        );
      }
      expect(
        () => validatePreference('lyricsHighlightStyle', 'rainbow'),
        throwsA(isA<LibraryException>()),
      );
      for (final motion in ['fluid', 'calm']) {
        expect(
          () => validatePreference('lyricsMotionStyle', motion),
          returnsNormally,
        );
      }
      expect(
        () => validatePreference('lyricsMotionStyle', 'turbo'),
        throwsA(isA<LibraryException>()),
      );

      // 普通逐行 LRC：smart 自动分字扫色，exact 与 off 不启用估算扫色
      const plainTimedLine = LyricLine(1000, '夜色轻轻落在旧唱片上');
      expect(
        debugKaraokeTokensForLine(plainTimedLine, 5000, karaokeMode: 'smart'),
        isNotEmpty,
      );
      expect(
        debugKaraokeTokensForLine(plainTimedLine, 5000, karaokeMode: 'exact'),
        isEmpty,
      );
      expect(
        debugKaraokeTokensForLine(plainTimedLine, 5000, karaokeMode: 'off'),
        isEmpty,
      );

      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      final base = Directory(
        Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
            Directory.systemTemp.path,
      )..createSync(recursive: true);
      final runtime = base.createTempSync('lyrics-motion-style-');
      final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
      final engine = TestEngine();
      final playback = PlaybackController(
        engine: engine,
        resolver: TestResolver(),
        library: library,
      );
      final app = AppState(
        library: library,
        playback: playback,
        source: BilibiliClient(),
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
        app.playback.dispose();
        app.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        if (runtime.existsSync()) runtime.deleteSync(recursive: true);
      });

      const entry = MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '101'),
        title: '层次比例验证',
      );
      app.saveLyrics(
        entry.ref.key,
        '[00:00]第一句歌词\n[00:05]第二句歌词\n[00:10]第三句歌词\n[00:15]第四句歌词',
      );
      await app.playback.playItems([PlaybackItem.source(entry)]);
      engine.positionEvents.add(const Duration(seconds: 5));

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: SizedBox(
              width: 520,
              height: 640,
              child: LyricsPane(app: app, onChoose: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      double scaleForText(String text) {
        final scaleWidget = tester.widget<AnimatedScale>(
          find
              .ancestor(
                of: find.text(text),
                matching: find.byType(AnimatedScale),
              )
              .first,
        );
        return scaleWidget.scale;
      }

      // 默认灵动模式：当前句 1.0，下一句明显更小（<= 0.80），远句进一步缩小
      expect(scaleForText('第二句歌词'), 1.0);
      expect(scaleForText('第三句歌词'), lessThanOrEqualTo(0.80));
      expect(scaleForText('第四句歌词'), lessThan(scaleForText('第三句歌词')));

      // 切换柔和克制模式：非当前句比例更温润（>= 0.84）
      app.setPreference('lyricsMotionStyle', 'calm');
      await tester.pumpAndSettle();
      expect(scaleForText('第二句歌词'), 1.0);
      expect(scaleForText('第三句歌词'), greaterThanOrEqualTo(0.84));
      expect(tester.takeException(), isNull);
    });

    testWidgets('预览支持组合表情，精确扫色保留长音时长和从右到左的字词顺序', (tester) async {
      final base = Directory(
        Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
            Directory.systemTemp.path,
      )..createSync(recursive: true);
      final runtime = base.createTempSync('lyrics-exact-sweep-');
      final library = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
      final engine = TestEngine();
      final app = AppState(
        library: library,
        playback: PlaybackController(
          engine: engine,
          resolver: TestResolver(),
          library: library,
        ),
        source: BilibiliClient(),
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
        app.playback.dispose();
        app.dispose();
        runtime.deleteSync(recursive: true);
      });

      const entry = MediaEntry(
        ref: SourceRef('BV1GJ411x7h7', cid: '123'),
        title: '精确扫色',
        duration: Duration(seconds: 100),
      );
      app.setPreference('lyricsKaraokeMode', 'exact');
      app.saveLyrics(
        entry.ref.key,
        '[0,6000](0,6000,0)啊\n[8000,1000](8000,1000,0)哈',
      );
      expect(await app.playback.playItems([PlaybackItem.source(entry)]), isTrue);
      await app.playback.pause();
      engine.positionEvents.add(const Duration(seconds: 4));
      expect(app.lyricLines.first.words.single.durationMs, 6000);
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: LyricsPane(app: app, onChoose: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      double sweepProgress() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map(debugKaraokeSweepProgress)
          .whereType<double>()
          .single;
      expect(sweepProgress(), closeTo(2 / 3, 0.01));

      app.saveLyrics(entry.ref.key, '[0,2000](0,1000,0)אבג (1000,1000,0)דהו');
      engine.positionEvents.add(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(sweepProgress(), allOf(greaterThan(0), lessThan(0.5)));

      const emoji = '👨‍👩‍👧‍👦';
      app.saveLyrics(entry.ref.key, '[00:00]$emoji');
      await tester.pumpWidget(
        MaterialApp(
          home: Material(child: LyricsStylePreviewCard(app: app)),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text(emoji), findsOneWidget);
    });

    testWidgets('网易云 YRC 真逐字解析、durationMs 保留、简繁转换与精确扫色模式联动', (tester) async {
      await tester.runAsync(
        () => LyricScriptConverter.ensureLoaded('simplified'),
      );
      final parsed = parseLyrics(
        '[5000,1800](5000,400,0)溫(5400,400,0)柔(6000,800,0)歌聲',
        translation: '[00:05.05]Gentle voice',
      );
      expect(parsed.single.durationMs, 1800);
      expect(parsed.single.words.length, 3);
      expect(parsed.single.words[0].durationMs, 400);
      expect(parsed.single.translation, 'Gentle voice');

      final converted = LyricScriptConverter.convertLines(parsed, 'simplified');
      expect(converted.single.text, '温柔歌声');
      expect(converted.single.durationMs, 1800);
      expect(converted.single.words[0].durationMs, 400);
      expect(converted.single.words[2].durationMs, 800);

      // 即使处于仅真逐字（exact）模式，YRC 逐字行也会完整分段启用精准扫色
      final exactTokens = debugKaraokeTokensForLine(
        converted.single,
        10000,
        karaokeMode: 'exact',
      );
      expect(exactTokens, ['温', '柔', '歌', '声']);
    });
  });
}
