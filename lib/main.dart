import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:dio/dio.dart';

import 'app_state.dart';
import 'data/credentials.dart';
import 'data/library_store.dart';
import 'platform/carplay_bridge.dart';
import 'platform/desktop.dart';
import 'platform/diagnostics_log.dart';
import 'platform/mobile_audio.dart';
import 'platform/native_window.dart';
import 'platform/windows_semantics.dart';
import 'platform/windows_smtc.dart';
import 'playback/audio_engine.dart';
import 'playback/audio_focus.dart';
import 'playback/controller.dart';
import 'playback/resolver.dart';
import 'playback/playback_source.dart';
import 'ui/app_shell.dart';
import 'ui/artwork_image.dart';
import 'ui/startup_failure.dart';
import 'validation/smoke.dart';
import 'validation/ui_check.dart';
import 'validation/library_benchmark.dart';
import 'validation/library_check.dart';
import 'validation/browse_check.dart';
import 'validation/browse_fixture.dart';
import 'validation/playback_check.dart';
import 'validation/playback_fixture.dart';
import 'validation/playback_benchmark.dart';
import 'validation/settings_check.dart';
import 'validation/settings_fixture.dart';
import 'validation/favorite_fixture.dart';
import 'validation/stability_check.dart';
import 'validation/recovery_check.dart';
import 'validation/window_capture.dart';
import 'validation/pcm_probe.dart';
import 'validation/gpu_recovery_check.dart';

class StartupOptions {
  const StartupOptions({
    this.dataDirectory,
    this.credentialScope,
    this.launcherStopFile,
    this.launcherStartupFile,
    this.report,
    this.screenshots,
    this.smoke = false,
    this.pcmProbe = false,
    this.uiCheck = false,
    this.libraryBenchmark = false,
    this.libraryCheck = false,
    this.browseCheck = false,
    this.playbackCheck = false,
    this.playbackBenchmark = false,
    this.settingsCheck = false,
    this.stabilityCheck = false,
    this.recoveryCheck = false,
    this.gpuRecoveryCheck = false,
    this.gpuRecoveryReopened = false,
    this.sleepExitProbe = false,
    this.closeExitProbe = false,
    this.restartWait = false,
    this.verificationAudioOutput,
    this.benchmarkLabel = 'after',
  });
  final String? dataDirectory;
  final String? credentialScope;
  final String? launcherStopFile;
  final String? launcherStartupFile;
  final String? report;
  final String? screenshots;
  final bool smoke;
  final bool pcmProbe;
  final bool uiCheck;
  final bool libraryBenchmark;
  final bool libraryCheck;
  final bool browseCheck;
  final bool playbackCheck;
  final bool playbackBenchmark;
  final bool settingsCheck, stabilityCheck, recoveryCheck;
  final bool gpuRecoveryCheck, gpuRecoveryReopened;
  final bool sleepExitProbe;
  final bool closeExitProbe;
  final bool restartWait;
  final String? verificationAudioOutput;
  final String benchmarkLabel;
  bool get isolated =>
      smoke ||
      pcmProbe ||
      uiCheck ||
      libraryBenchmark ||
      libraryCheck ||
      browseCheck ||
      playbackCheck ||
      playbackBenchmark ||
      settingsCheck ||
      stabilityCheck ||
      recoveryCheck ||
      gpuRecoveryCheck ||
      gpuRecoveryReopened ||
      sleepExitProbe ||
      closeExitProbe;
  factory StartupOptions.parse(List<String> args) {
    String? value(String prefix) => args
        .where((arg) => arg.startsWith(prefix))
        .map((arg) => arg.substring(prefix.length))
        .firstOrNull;
    final result = StartupOptions(
      dataDirectory: value('--data-dir='),
      credentialScope: value('--credential-scope='),
      launcherStopFile: value('--launcher-stop-file='),
      launcherStartupFile: value('--launcher-startup-file='),
      report: value('--report='),
      screenshots: value('--screenshots='),
      smoke: args.contains('--smoke'),
      pcmProbe: args.contains('--pcm-probe'),
      uiCheck: args.contains('--ui-check'),
      libraryBenchmark: args.contains('--library-benchmark'),
      libraryCheck: args.contains('--library-check'),
      browseCheck: args.contains('--browse-check'),
      playbackCheck: args.contains('--playback-check'),
      playbackBenchmark: args.contains('--playback-benchmark'),
      settingsCheck: args.contains('--settings-check'),
      stabilityCheck: args.contains('--stability-check'),
      recoveryCheck: args.contains('--recovery-check'),
      gpuRecoveryCheck: args.contains('--gpu-recovery-check'),
      gpuRecoveryReopened: args.contains('--gpu-recovery-reopened'),
      sleepExitProbe: args.contains('--sleep-exit-probe'),
      closeExitProbe: args.contains('--close-exit-probe'),
      restartWait: args.contains('--restart-wait'),
      verificationAudioOutput: value('--verification-audio-output='),
      benchmarkLabel: value('--benchmark-label=') ?? 'after',
    );
    if (result.verificationAudioOutput != null &&
        (!result.isolated || result.verificationAudioOutput != 'null')) {
      throw ArgumentError(
        'Null audio output is only available for isolated verification',
      );
    }
    if (result.pcmProbe && result.verificationAudioOutput != null) {
      throw ArgumentError(
        'PCM verification requires a real WASAPI render endpoint',
      );
    }
    if (result.credentialScope != null &&
        (result.isolated ||
            result.dataDirectory == null ||
            !RegExp(r'^review-[a-z0-9-]{6,64}$')
                .hasMatch(result.credentialScope!))) {
      throw ArgumentError(
        'A review credential scope requires an explicit data directory and ordinary manual startup',
      );
    }
    if (result.isolated &&
        (result.dataDirectory == null || result.dataDirectory!.isEmpty)) {
      throw ArgumentError(
        'Verification requires --data-dir with an isolated directory',
      );
    }
    if (result.smoke && (result.report == null || result.report!.isEmpty)) {
      throw ArgumentError('Smoke requires --report');
    }
    if (result.pcmProbe &&
        (result.report == null ||
            result.smoke == result.uiCheck ||
            result.uiCheck && result.screenshots == null ||
            result.settingsCheck ||
            result.stabilityCheck ||
            result.recoveryCheck ||
            result.gpuRecoveryCheck ||
            result.gpuRecoveryReopened ||
            result.libraryCheck ||
            result.libraryBenchmark ||
            result.browseCheck ||
            result.playbackCheck ||
            result.playbackBenchmark ||
            result.sleepExitProbe ||
            result.closeExitProbe)) {
      throw ArgumentError(
        'PCM requires its own isolated smoke or visual check and report',
      );
    }
    final fifthModes = [
      result.settingsCheck,
      result.stabilityCheck,
      result.recoveryCheck,
      result.gpuRecoveryCheck,
      result.gpuRecoveryReopened,
    ].where((v) => v).length;
    if (fifthModes > 0 &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            fifthModes != 1 ||
            result.smoke ||
            result.libraryCheck ||
            result.browseCheck ||
            result.playbackCheck ||
            result.playbackBenchmark ||
            result.libraryBenchmark ||
            result.sleepExitProbe ||
            result.closeExitProbe)) {
      throw ArgumentError(
        'Fifth-batch verification requires its own isolated --ui-check, --screenshots and --report',
      );
    }
    if ((result.playbackCheck || result.playbackBenchmark) &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            result.smoke ||
            result.browseCheck ||
            result.libraryCheck ||
            result.libraryBenchmark ||
            result.playbackCheck && result.playbackBenchmark)) {
      throw ArgumentError(
        'Playback verification requires isolated --ui-check, --screenshots and --report; choose one mode',
      );
    }
    if ((result.sleepExitProbe || result.closeExitProbe) &&
        (result.report == null ||
            result.smoke ||
            result.uiCheck ||
            result.sleepExitProbe && result.closeExitProbe)) {
      throw ArgumentError(
        'Exit probes require an isolated report and their own process',
      );
    }
    if ((result.libraryCheck || result.libraryBenchmark) &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            result.libraryCheck && result.libraryBenchmark)) {
      throw ArgumentError(
        'Library verification requires --ui-check, --screenshots and --report; choose one mode',
      );
    }
    if (result.browseCheck &&
        (!result.uiCheck ||
            result.screenshots == null ||
            result.report == null ||
            result.libraryCheck ||
            result.libraryBenchmark ||
            result.smoke)) {
      throw ArgumentError(
        'Browse verification requires isolated --ui-check, --screenshots and --report',
      );
    }
    if (result.libraryBenchmark &&
        !RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(result.benchmarkLabel)) {
      throw ArgumentError('Invalid benchmark label');
    }
    if (result.screenshots != null &&
        (!result.uiCheck ||
            result.smoke ||
            result.screenshots!.isEmpty ||
            result.report == null ||
            result.report!.isEmpty)) {
      throw ArgumentError('Screenshots require --ui-check and --report');
    }
    return result;
  }
}

Future<void> main(List<String> args) async {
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
  final uiErrors = <String>[];
  AppState? app;
  PlaybackFixture? playbackFixture;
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
    if (options.isolated) {
      FlutterError.onError = (details) {
        uiErrors.add(details.exceptionAsString());
        FlutterError.presentError(details);
      };
    }
    phase = 'data-directory';
    dataDirectory = options.dataDirectory == null
        ? p.join((await getApplicationSupportDirectory()).path, 'BiLiMusic')
        : p.normalize(p.absolute(options.dataDirectory!));
    if (options.isolated) {
      ArtworkDiskCache.useVerificationDirectory(dataDirectory);
    }
    if (options.isolated && options.report != null) {
      final reportPath = p.normalize(p.absolute(options.report!));
      if (!p.isWithin(dataDirectory, reportPath)) {
        throw ArgumentError(
          'Verification report must stay within the isolated data directory',
        );
      }
      verifiedReport = reportPath;
    }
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
    if (options.playbackCheck) {
      playbackFixture = PlaybackFixture();
      await playbackFixture.initialize(
        dataDirectory,
        Platform.environment['BILIMUSIC_VERIFICATION_FFMPEG'] ?? '',
      );
    }
    final browseFixture = options.browseCheck ? BrowseFixtureAdapter() : null;
    final source = ownedSource =
        playbackFixture?.source ??
        PlaybackSource(
          http: browseFixture == null
              ? null
              : (Dio()..httpClientAdapter = browseFixture),
        );
    final verificationAudio =
        options.libraryCheck ||
            options.browseCheck ||
            options.settingsCheck ||
            options.gpuRecoveryCheck ||
            options.gpuRecoveryReopened
        ? <String, String>{}
        : null;
    final favoriteFixture = options.settingsCheck ? FavoriteFixture() : null;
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
        verificationAudio: verificationAudio,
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
        http: browseFixture == null
            ? null
            : (Dio()..httpClientAdapter = browseFixture),
      ),
      lyricsClient: ownedLyrics =
          playbackFixture?.lyrics ??
          (options.settingsCheck ||
                  options.stabilityCheck ||
                  options.gpuRecoveryCheck ||
                  options.gpuRecoveryReopened
              ? SettingsFixtureLyrics()
              : LyricsClient()),
      favoriteRemote: favoriteFixture,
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
    final captureKey = options.screenshots == null ? null : GlobalKey();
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
    if (options.settingsCheck) {
      final screenshotDirectory = Directory(p.absolute(options.screenshots!));
      await screenshotDirectory.create(recursive: true);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      await File(p.join(screenshotDirectory.path, 'welcome-first-start.png'))
          .writeAsBytes(await captureWindow(captureKey!));
    }
    phase = 'restore-settings';
    await app.initialize(
      loadRemote:
          !options.smoke &&
          !options.pcmProbe &&
          !options.libraryBenchmark &&
          !options.libraryCheck &&
          !options.browseCheck &&
          !options.playbackCheck &&
          !options.playbackBenchmark &&
          !options.settingsCheck &&
          !options.stabilityCheck &&
          !options.recoveryCheck &&
          !options.gpuRecoveryCheck &&
          !options.gpuRecoveryReopened &&
          !options.sleepExitProbe &&
          !options.closeExitProbe,
    );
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
    if (options.uiCheck &&
        !options.pcmProbe &&
        !options.libraryBenchmark &&
        !options.libraryCheck &&
        !options.browseCheck &&
        !options.playbackCheck &&
        !options.playbackBenchmark &&
        !options.settingsCheck &&
        !options.stabilityCheck &&
        !options.recoveryCheck &&
        !options.gpuRecoveryCheck &&
        !options.gpuRecoveryReopened) {
      await prepareUiCheck(app);
    }
    if (options.sleepExitProbe) {
      await runSleepExitProbe(app, desktop!, verifiedReport!, uiErrors);
      return;
    }
    if (options.closeExitProbe) {
      await runCloseExitProbe(app, desktop!, verifiedReport!, uiErrors);
      return;
    }
    if (options.gpuRecoveryCheck) {
      phase = 'gpu-recovery-review';
      await runGpuRecoveryReview(
        app,
        captureKey!,
        p.absolute(options.screenshots!),
        verificationAudio!,
      );
      return;
    }
    if (options.smoke || captureKey != null) {
      phase = 'validation';
      final report = options.gpuRecoveryReopened
          ? await runGpuRecoveryReopened(
              app,
              captureKey!,
              p.absolute(options.screenshots!),
              verificationAudio!,
              uiErrors,
            )
          : options.settingsCheck
          ? await runSettingsUiEvidence(
              app,
              desktop!,
              captureKey!,
              p.absolute(options.screenshots!),
              favoriteFixture!,
              verificationAudio!,
              uiErrors,
            )
          : options.stabilityCheck
          ? await runStabilityEvidence(
              app,
              desktop!,
              captureKey!,
              p.absolute(options.screenshots!),
              uiErrors,
            )
          : options.recoveryCheck
          ? await runRecoveryEvidence(
              app,
              captureKey!,
              p.absolute(options.screenshots!),
              uiErrors,
            )
          : options.playbackCheck
          ? await runPlaybackUiEvidence(
              app,
              desktop!,
              captureKey!,
              p.absolute(options.screenshots!),
              playbackFixture!,
              uiErrors,
            )
          : options.playbackBenchmark
          ? await runPlaybackBenchmark(
              app,
              captureKey!,
              p.absolute(options.screenshots!),
              options.benchmarkLabel,
              uiErrors,
            )
          : options.browseCheck
          ? await runBrowseUiEvidence(
              app,
              captureKey!,
              p.absolute(options.screenshots!),
              verificationAudio!,
              browseFixture!,
              uiErrors,
            )
          : options.libraryCheck
          ? await runLibraryUiEvidence(
              app,
              captureKey!,
              p.absolute(options.screenshots!),
              verificationAudio!,
              uiErrors,
            )
          : options.libraryBenchmark
          ? await runLibraryBenchmark(
              app,
              captureKey!,
              p.absolute(options.screenshots!),
              options.benchmarkLabel,
              uiErrors,
            )
          : options.pcmProbe
          ? await runPcmProbe(
              app,
              captureKey: captureKey,
              directory: options.screenshots,
              uiErrors: uiErrors,
            )
          : options.smoke
          ? await runNativeSmoke(app, desktop, uiErrors)
          : await runUiEvidence(
              app,
              desktop,
              captureKey!,
              p.absolute(options.screenshots!),
              uiErrors,
            );
      report['audioOutput'] = options.verificationAudioOutput ?? 'auto';
      if (options.playbackCheck &&
          Platform.environment['BILIMUSIC_VERIFICATION_REVIEW'] == '1') {
        await holdPlaybackInputReview(app, desktop!, report);
      }
      if (desktop != null) {
        desktop.exiting = true;
        await desktop.beforeExit?.call();
        await desktop.dispose();
      }
      await app.shutdown();
      await playbackFixture?.dispose();
      await File(verifiedReport!).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
        flush: true,
      );
      exit(report['success'] == true ? 0 : 1);
    }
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
      await playbackFixture?.dispose();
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
