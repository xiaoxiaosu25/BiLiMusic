import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';

import '../app/startup_options.dart';
import '../app_state.dart';
import '../platform/desktop.dart';
import 'browse_check.dart';
import 'browse_fixture.dart';
import 'favorite_fixture.dart';
import 'gpu_recovery_check.dart';
import 'library_benchmark.dart';
import 'library_check.dart';
import 'pcm_probe.dart';
import 'playback_benchmark.dart';
import 'playback_check.dart';
import 'playback_fixture.dart';
import 'recovery_check.dart';
import 'settings_check.dart';
import 'settings_fixture.dart';
import 'smoke.dart';
import 'stability_check.dart';
import 'ui_check.dart';
import 'window_capture.dart';

/// Owns the fixtures and evidence lifecycle for the selected verification.
/// It runs against the same application and native player as ordinary startup.
class StartupVerification {
  StartupVerification(this.options)
    : captureKey = options.screenshots == null ? null : GlobalKey();

  final StartupOptions options;
  final GlobalKey? captureKey;
  final _uiErrors = <String>[];
  PlaybackFixture? _playbackFixture;
  BrowseFixtureAdapter? _browseFixture;
  FavoriteFixture? favoriteFixture;
  Map<String, String>? verificationAudio;

  bool get _specializedUi =>
      options.pcmProbe ||
      options.libraryBenchmark ||
      options.libraryCheck ||
      options.browseCheck ||
      options.playbackCheck ||
      options.playbackBenchmark ||
      options.settingsCheck ||
      options.stabilityCheck ||
      options.recoveryCheck ||
      options.gpuRecoveryCheck ||
      options.gpuRecoveryReopened;

  bool get _localUiFixture =>
      options.uiCheck &&
      !_specializedUi &&
      Platform.environment['BILIMUSIC_LOCAL_UI_FIXTURE'] == '1';

  bool get loadRemoteAtStartup =>
      !_specializedUi &&
      !_localUiFixture &&
      !options.smoke &&
      !options.bilibiliSearchCheck &&
      !options.sleepExitProbe &&
      !options.closeExitProbe;

  String? get phase {
    if (options.gpuRecoveryCheck) return 'gpu-recovery-review';
    if (options.smoke || options.bilibiliSearchCheck || captureKey != null) {
      return 'validation';
    }
    return null;
  }

  void captureFlutterErrors() {
    if (!options.isolated) return;
    FlutterError.onError = (details) {
      _uiErrors.add(details.exceptionAsString());
      FlutterError.presentError(details);
    };
  }

  Future<String?> resolveReportPath(String dataDirectory) async {
    final report = options.report;
    if (!options.isolated || report == null) return null;
    final reportPath = p.normalize(p.absolute(report));
    const outside =
        'Verification report must stay within the isolated data directory';
    if (!p.isWithin(dataDirectory, reportPath)) throw ArgumentError(outside);

    final physicalData = await _resolveExistingPrefix(dataDirectory);
    final physicalReport = await _resolveExistingPrefix(reportPath);
    if (!p.isWithin(physicalData, physicalReport)) throw ArgumentError(outside);
    final first = p.split(p.relative(physicalReport, from: physicalData)).first;
    const reserved = {
      'library.sqlite',
      'library.sqlite-wal',
      'library.sqlite-shm',
      'library.sqlite-journal',
      'logs',
      'artwork-cache',
    };
    if (reserved.any((name) => p.equals(name, first)) ||
        await Directory(reportPath).exists()) {
      throw ArgumentError(
        'Verification report path conflicts with startup data',
      );
    }
    return reportPath;
  }

  Future<void> initializeFixtures(String dataDirectory) async {
    if (options.playbackCheck) {
      final fixture = _playbackFixture = PlaybackFixture();
      await fixture.initialize(
        dataDirectory,
        Platform.environment['BILIMUSIC_VERIFICATION_FFMPEG'] ?? '',
      );
    }
    if (options.browseCheck) _browseFixture = BrowseFixtureAdapter();
    if (options.libraryCheck ||
        options.browseCheck ||
        options.settingsCheck ||
        options.gpuRecoveryCheck ||
        options.gpuRecoveryReopened) {
      verificationAudio = {};
    }
    if (options.settingsCheck) favoriteFixture = FavoriteFixture();
  }

  Dio? createBrowseHttp() {
    final fixture = _browseFixture;
    return fixture == null ? null : (Dio()..httpClientAdapter = fixture);
  }

  PlaybackFixtureSource? get playbackSource => _playbackFixture?.source;

  LyricsClient? createLyricsFixture() {
    if (_playbackFixture case final fixture?) return fixture.lyrics;
    if (options.settingsCheck ||
        options.stabilityCheck ||
        options.gpuRecoveryCheck ||
        options.gpuRecoveryReopened) {
      return SettingsFixtureLyrics();
    }
    return null;
  }

  Future<void> captureWelcome() async {
    if (!options.settingsCheck) return;
    final directory = Directory(p.absolute(options.screenshots!));
    await directory.create(recursive: true);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    await File(p.join(directory.path, 'welcome-first-start.png'))
        .writeAsBytes(await captureWindow(captureKey!));
  }

  Future<void> prepareUi(AppState app) async {
    if (options.uiCheck && !_specializedUi) await prepareUiCheck(app);
  }

  Future<void> run(
    AppState app,
    DesktopIntegration? desktop,
    String? reportPath,
  ) async {
    if (options.sleepExitProbe) {
      await runSleepExitProbe(app, desktop!, reportPath!, _uiErrors);
      return;
    }
    if (options.closeExitProbe) {
      await runCloseExitProbe(app, desktop!, reportPath!, _uiErrors);
      return;
    }
    if (options.gpuRecoveryCheck) {
      await runGpuRecoveryReview(
        app,
        captureKey!,
        p.absolute(options.screenshots!),
        verificationAudio!,
      );
      return;
    }
    if (!options.smoke && !options.bilibiliSearchCheck && captureKey == null) {
      return;
    }

    final report = await _runReport(app, desktop);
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
    await dispose();
    await File(reportPath!).writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      flush: true,
    );
    exit(report['success'] == true ? 0 : 1);
  }

  Future<Map<String, Object?>> _runReport(
    AppState app,
    DesktopIntegration? desktop,
  ) {
    final key = captureKey;
    final directory = options.screenshots == null
        ? null
        : p.absolute(options.screenshots!);
    if (options.gpuRecoveryReopened) {
      return runGpuRecoveryReopened(
        app,
        key!,
        directory!,
        verificationAudio!,
        _uiErrors,
      );
    }
    if (options.settingsCheck) {
      return runSettingsUiEvidence(
        app,
        desktop!,
        key!,
        directory!,
        favoriteFixture!,
        verificationAudio!,
        _uiErrors,
      );
    }
    if (options.stabilityCheck) {
      return runStabilityEvidence(app, desktop!, key!, directory!, _uiErrors);
    }
    if (options.recoveryCheck) {
      return runRecoveryEvidence(app, key!, directory!, _uiErrors);
    }
    if (options.playbackCheck) {
      return runPlaybackUiEvidence(
        app,
        desktop!,
        key!,
        directory!,
        _playbackFixture!,
        _uiErrors,
      );
    }
    if (options.playbackBenchmark) {
      return runPlaybackBenchmark(
        app,
        key!,
        directory!,
        options.benchmarkLabel,
        _uiErrors,
      );
    }
    if (options.browseCheck) {
      return runBrowseUiEvidence(
        app,
        key!,
        directory!,
        verificationAudio!,
        _browseFixture!,
        _uiErrors,
      );
    }
    if (options.libraryCheck) {
      return runLibraryUiEvidence(
        app,
        key!,
        directory!,
        verificationAudio!,
        _uiErrors,
      );
    }
    if (options.libraryBenchmark) {
      return runLibraryBenchmark(
        app,
        key!,
        directory!,
        options.benchmarkLabel,
        _uiErrors,
      );
    }
    if (options.pcmProbe) {
      return runPcmProbe(
        app,
        captureKey: key,
        directory: options.screenshots,
        uiErrors: _uiErrors,
      );
    }
    if (options.bilibiliSearchCheck) {
      return runBilibiliSearchCheck(app, _uiErrors);
    }
    if (options.smoke) return runNativeSmoke(app, desktop, _uiErrors);
    return runUiEvidence(
      app,
      desktop,
      key!,
      directory!,
      _uiErrors,
      localFixture: _localUiFixture,
    );
  }

  Future<void> dispose() async {
    await _playbackFixture?.dispose();
  }
}

Future<String> _resolveExistingPrefix(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type != FileSystemEntityType.notFound) {
    return File(path).resolveSymbolicLinks();
  }
  final parent = p.dirname(path);
  if (parent == path) return path;
  return p.join(await _resolveExistingPrefix(parent), p.basename(path));
}
