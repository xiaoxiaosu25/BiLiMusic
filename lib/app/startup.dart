import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/artwork_cache.dart';
import '../data/credentials.dart';
import '../data/library_store.dart';
import '../platform/carplay_bridge.dart';
import '../platform/desktop.dart';
import '../platform/diagnostics_log.dart';
import '../platform/mobile_audio.dart';
import '../platform/native_window.dart';
import '../platform/windows_semantics.dart';
import '../platform/windows_smtc.dart';
import '../playback/audio_engine.dart';
import '../playback/audio_focus.dart';
import '../playback/controller.dart';
import '../playback/playback_source.dart';
import '../playback/resolver.dart';
import '../ui/app_shell.dart';
import '../ui/artwork_image.dart' show configureArtworkImageCache;
import '../ui/startup_failure.dart';
import '../validation/startup_verification.dart';
import 'startup_options.dart';

Future<void> startClient(List<String> args) async {
  final startupClock = Stopwatch()..start();
  if (HttpOverrides.current == null) {
    HttpOverrides.global = AppArtworkHttpOverrides();
  }
  if (Platform.isWindows) {
    WindowsClientBinding();
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  configureArtworkImageCache(
    desktop: Platform.isWindows || Platform.isMacOS || Platform.isLinux,
  );
  await launchClient(args, startupClock: startupClock);
}

Future<void> _writeLauncherStartup(String? path, String status) async {
  if (path == null) return;
  try {
    await File(path).writeAsString(status, flush: true);
  } on FileSystemException {
    // The launcher can be closed while the client is initializing.
  }
}

Future<void> launchClient(List<String> args, {Stopwatch? startupClock}) async {
  final clock = startupClock ?? (Stopwatch()..start());
  var options = const StartupOptions();
  AppState? app;
  StartupVerification? verification;
  DesktopIntegration? desktop;
  LibraryStore? ownedLibrary;
  PlaybackController? ownedPlayback;
  BilibiliClient? ownedSource;
  CatalogueClient? ownedCatalogues;
  LyricsClient? ownedLyrics;
  String? dataDirectory;
  String? verifiedReport;
  var phase = 'arguments';
  try {
    options = StartupOptions.parse(args);
    final checks = verification = StartupVerification(options);
    checks.captureFlutterErrors();
    phase = 'data-directory';
    dataDirectory = options.dataDirectory == null
        ? p.join((await getApplicationSupportDirectory()).path, 'BiLiMusic')
        : p.normalize(p.absolute(options.dataDirectory!));
    if (options.isolated) {
      ArtworkDiskCache.useVerificationDirectory(dataDirectory);
    }
    verifiedReport = await checks.resolveReportPath(dataDirectory);
    await Directory(dataDirectory).create(recursive: true);
    if (options.isolated &&
        Platform.isWindows &&
        Platform.environment['BILIMUSIC_SEMANTICS_TRACE'] == '1') {
      (WidgetsBinding.instance as WindowsClientBinding).semanticsTracePath = p
          .join(dataDirectory, 'semantics.jsonl');
    }
    if (Platform.isWindows) {
      phase = 'instance-lock';
      final started = Stopwatch()..start();
      while (!await NativeWindow.claimInstance(
        dataDirectory,
        wait: options.restartWait,
      )) {
        if (!options.restartWait) {
          await _writeLauncherStartup(options.launcherStartupFile, 'existing');
          await NativeWindow.destroy();
          return;
        }
        if (started.elapsed > const Duration(seconds: 20)) {
          throw const FileSystemException(
            'The previous instance is still closing',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    phase = 'library-open';
    MediaKit.ensureInitialized();
    final library = ownedLibrary = LibraryStore.open(
      p.join(dataDirectory, 'library.sqlite'),
    );
    await checks.initializeFixtures(dataDirectory);
    final source = ownedSource =
        checks.playbackSource ??
        PlaybackSource(http: checks.createBrowseHttp());
    phase = 'player-create';
    AudioFocusClient? mobileFocus;
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        mobileFocus = await MobileAudioBridge.prepareFocus();
      } catch (_) {}
    }
    final playback = ownedPlayback = PlaybackController(
      onStartup: DiagnosticsLog(dataDirectory).startup,
      engine: NativeAudioEngine(
        diagnostics: options.libraryCheck || options.browseCheck,
        verificationNullOutput: options.verificationAudioOutput == 'null',
      ),
      resolver: DevicePlaybackResolver(
        source,
        library,
        verificationAudio: checks.verificationAudio,
      ),
      library: library,
      focus: mobileFocus,
    );
    app = AppState(
      library: library,
      playback: playback,
      source: source,
      starting: !options.isolated || options.settingsCheck,
      catalogues: ownedCatalogues = CatalogueClient(
        http: checks.createBrowseHttp(),
      ),
      lyricsClient: ownedLyrics =
          checks.createLyricsFixture() ?? LyricsClient(),
      favoriteRemote: checks.favoriteFixture,
      vault: options.isolated
          ? IsolatedCredentialVault()
          : SystemCredentialVault(reviewScope: options.credentialScope),
      dataDirectory: dataDirectory,
    );
    if (Platform.isWindows) {
      desktop = DesktopIntegration(
        app,
        mediaFactory: WindowsSmtcController.create,
      );
      desktop.bindWindowEvents();
    }
    phase = 'desktop-initialize';
    final music = MusicApp(app: app, desktop: desktop);
    final captureKey = checks.captureKey;
    runApp(
      captureKey == null
          ? music
          : RepaintBoundary(key: captureKey, child: music),
    );
    if (Platform.isIOS) {
      // Headless CarPlay cold starts (e.g. while the iPhone screen is locked)
      // launch FlutterEngine without an attached UIWindowScene / vsync, so
      // awaiting endOfFrame unconditionally would block audio & CarPlay startup.
      if (WidgetsBinding.instance.platformDispatcher.views.isNotEmpty) {
        await WidgetsBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 500),
          onTimeout: () {},
        );
      }
    } else {
      await WidgetsBinding.instance.endOfFrame;
    }
    final firstFrameMs = clock.elapsedMilliseconds;
    await desktop?.initialize(
      launcherStopFile: options.launcherStopFile,
      verificationWidth: options.screenshots == null ? null : 1440,
    );
    if (Platform.isAndroid || Platform.isIOS) {
      final mobileMediaReady = await MobileAudioBridge.attach(playback);
      app.reportCapability(
        '音频焦点',
        mobileFocus == null ? '初始化未成功，来电暂停和耳机断开保护可能不可用' : '已连接系统音频会话',
      );
      app.reportCapability(
        '系统媒体控制',
        mobileMediaReady ? '已连接系统媒体会话 · 支持后台播放与锁屏控制' : '初始化未成功，应用内播放仍可使用',
      );
    }
    await checks.captureWelcome();
    phase = 'restore-settings';
    await app.initialize(loadRemote: checks.loadRemoteAtStartup);
    app.finishStartup();
    if (Platform.isIOS) {
      await CarPlayBridge.attach(app);
    }
    final localReadyMs = clock.elapsedMilliseconds;
    final accountFinishedAt = app.startupAccountVerification?.then(
      (_) => clock.elapsedMilliseconds,
    );
    if (!options.isolated) app.favoriteSync.startMonitoring();
    app.reportCapability('播放引擎', 'media_kit · 本设备原生音频');
    app.reportCapability('资料库', '本机 SQLite · 文件导入导出');
    final startupLog = DiagnosticsLog(dataDirectory);
    await startupLog.write(
      'startup-first-frame',
      startupElapsedMs: firstFrameMs,
    );
    await startupLog.write('startup-ready', startupElapsedMs: localReadyMs);
    if (accountFinishedAt case final verification?) {
      unawaited(
        verification.then<void>((elapsed) async {
          await startupLog.write(
            'startup-account-check-ended',
            startupElapsedMs: elapsed,
          );
        }),
      );
    }
    await _writeLauncherStartup(options.launcherStartupFile, 'ready');
    await checks.prepareUi(app);
    phase = checks.phase ?? phase;
    await checks.run(app, desktop, verifiedReport);
  } catch (failure) {
    // Detach database-backed views before releasing owned resources. Startup
    // can fail after the first frame, while a layout callback is still pending.
    try {
      await desktop?.beforeExit?.call().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      await desktop?.dispose();
    } catch (_) {}
    if (app != null) {
      await CarPlayBridge.detach(app);
    }
    if (ownedPlayback != null) {
      MobileAudioBridge.detach(ownedPlayback);
    }
    if (app != null) {
      try {
        await app.shutdown(persistQueue: false);
      } catch (_) {}
    } else {
      try {
        await ownedPlayback?.shutdown();
      } catch (_) {}
      try {
        await ownedSource?.close();
      } catch (_) {}
      ownedCatalogues?.dispose();
      ownedLyrics?.dispose();
      ownedLibrary?.close();
    }
    try {
      await verification?.dispose();
    } catch (_) {}
    final logWritten =
        dataDirectory != null &&
        await DiagnosticsLog(dataDirectory)
            .write('startup-failed:$phase', failure: failure);
    await _writeLauncherStartup(options.launcherStartupFile, 'failed:$phase');
    if (options.isolated) {
      if (verifiedReport == null) {
        stderr.writeln(DiagnosticsLog.failureFacts(failure));
      } else {
        await File(verifiedReport).writeAsString(
          jsonEncode({
            'success': false,
            'platform': Platform.operatingSystem,
            'phase': 'verification',
            'startupPhase': phase,
            'failure': DiagnosticsLog.failureFacts(failure),
          }),
          flush: true,
        );
      }
      exit(1);
    }
    if (Platform.isWindows) {
      NativeWindow.channel.setMethodCallHandler((call) async {
        if (call.method == 'close_request') await NativeWindow.destroy();
      });
      await NativeWindow.configureMain();
    }
    runApp(
      StartupFailureApp(
        key: UniqueKey(),
        directory: dataDirectory,
        logWritten: logWritten,
        reason: phase == 'arguments'
            ? '启动参数无效，请检查启动方式。'
            : phase == 'instance-lock'
            ? '无法取得资料目录的使用权。请检查权限及上一个实例是否已退出。'
            : phase == 'library-open'
            ? '歌库未能打开。请检查资料目录权限和歌库版本。'
            : '初始化未完成，已关闭本次打开的资源。',
        retry: () => launchClient(args),
      ),
    );
    final failedApp = app;
    if (failedApp != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        failedApp.playback.dispose();
        failedApp.dispose();
      });
    }
  }
}
