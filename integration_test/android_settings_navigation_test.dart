import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/ui/app_shell.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../test/test_support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android 原生渲染：设置分类、即时反馈、规则键盘和欢迎页持久化', (tester) async {
    expect(Platform.isAndroid, isTrue);
    final support = await getApplicationSupportDirectory();
    final sandbox = await support.createTemp('settings-navigation-');
    final dbPath = p.join(sandbox.path, 'library.sqlite');
    final store = LibraryStore.open(dbPath);
    final playback = PlaybackController(
      engine: TestEngine(),
      resolver: TestResolver(),
      library: store,
    );
    final app = AppState(
      library: store,
      playback: playback,
      source: BilibiliClient(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: sandbox.path,
    );
    const takeScreenshots = bool.fromEnvironment(
      'BILIMUSIC_DRIVER_SCREENSHOTS',
    );
    var surfaceConverted = false;
    final capturedScreenshots = <String>[];
    Finder keyed(String key) => find.byKey(ValueKey(key));

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> capture(String name) async {
      if (!takeScreenshots) return;
      if (!surfaceConverted) {
        await binding.convertFlutterSurfaceToImage();
        surfaceConverted = true;
      }
      await tester.pumpAndSettle();
      await binding.takeScreenshot(name);
      capturedScreenshots.add(name);
    }

    Future<void> openCategory(String id) async {
      await tap(keyed('settings-tab-$id'));
      expect(keyed('settings-subpage-$id'), findsOneWidget);
    }

    Future<void> backToIndex() async {
      await tap(find.byTooltip('返回'));
      expect(keyed('settings-account-card'), findsOneWidget);
    }

    try {
      await app.initialize(loadRemote: false);
      await tester.pumpWidget(MusicApp(app: app));
      await tester.pumpAndSettle();
      await tap(find.text('设置').last);
      expect(app.page, AppPage.settings);
      expect(keyed('settings-account-card'), findsOneWidget);
      expect(find.text('扫码登录'), findsOneWidget);
      final media = MediaQuery.of(
        tester.element(keyed('settings-account-card')),
      );
      const groups = [
        'bilibili',
        'playback',
        'desktop-lyrics',
        'appearance',
        'welcome',
        'local-data',
        'about',
      ];
      final layoutAccount = tester
          .getTopLeft(keyed('settings-account-card'))
          .dy;
      var priorY = layoutAccount;
      for (final group in groups) {
        final y = tester.getTopLeft(keyed('settings-tab-$group')).dy;
        expect(y, greaterThan(priorY), reason: group);
        priorY = y;
      }
      expect(keyed('settings-resume-playback'), findsNothing);
      await capture('settings-01-index');

      await openCategory('playback');
      await tap(keyed('settings-resume-threshold-30'));
      expect(playback.resumePlaybackThresholdSeconds, 30);
      await backToIndex();
      expect(find.text('自动 · 续播 30 秒'), findsOneWidget);

      await openCategory('bilibili');
      expect(find.text('管理收藏夹关联'), findsOneWidget);
      await capture('settings-02-bilibili');
      final rules = keyed('settings-tab-search');
      await tester.scrollUntilVisible(
        rules,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(rules);
      expect(keyed('mobile-preferences-page'), findsOneWidget);
      final exclude = keyed('search-exclude-input');
      await tester.scrollUntilVisible(
        exclude,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      final deadline = DateTime.now().add(const Duration(seconds: 25));
      while (tester.view.viewInsets.bottom == 0 &&
          DateTime.now().isBefore(deadline)) {
        await tester.tap(exclude);
        await tester.pump();
        await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
        await tester.pump(const Duration(milliseconds: 450));
      }
      final keyboardPixels = tester.view.viewInsets.bottom;
      expect(keyboardPixels, greaterThan(0), reason: 'Android 软键盘未实际打开');
      expect(tester.takeException(), isNull);
      FocusManager.instance.primaryFocus?.unfocus();
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      await tester.pumpAndSettle();
      await tap(find.byTooltip('返回'));
      expect(keyed('settings-subpage-bilibili'), findsOneWidget);
      await backToIndex();

      await openCategory('welcome');
      await tap(keyed('welcome-plain'));
      expect(app.welcome.background, 'builtin');
      await capture('settings-03-welcome-preview');
      await backToIndex();
      expect(app.welcome.background, 'builtin');
      await openCategory('welcome');
      await tap(keyed('welcome-plain'));
      await tap(keyed('welcome-save'));
      await backToIndex();
      expect(
        find.descendant(
          of: keyed('settings-tab-welcome'),
          matching: find.text('纯色'),
        ),
        findsOneWidget,
      );
      final reopened = LibraryStore.open(dbPath);
      try {
        expect(reopened.preference<Map>('welcome', {})['background'], 'plain');
      } finally {
        reopened.close();
      }
      expect(app.startupWelcome.background, 'builtin');
      expect(tester.takeException(), isNull);

      binding.reportData = {
        ...?binding.reportData,
        'platform': 'android',
        'phase': 'settings-navigation',
        'capturedScreenshots': capturedScreenshots,
        'viewportDp': [media.size.width, media.size.height],
        'textScaleAt14': media.textScaler.scale(14) / 14,
        'keyboardPixels': keyboardPixels,
        'categories': groups,
        'resumeSummaryUpdated': true,
        'welcomeDiscardAndPersist': true,
        'verifiedThroughMusicApp': true,
        'isolatedCredentials': true,
      };
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await app.shutdown();
      playback.dispose();
      app.dispose();
      if (await sandbox.exists()) await sandbox.delete(recursive: true);
    }
  });
}
