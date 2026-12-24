import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:studio_lyrics/studio_lyrics.dart';

import '../app_state.dart';
import '../data/artwork_url.dart';
import 'desktop_media.dart';
import 'native_window.dart';
import 'diagnostics_log.dart';

/// The native lyrics window consumes only display data from the main engine.
class DesktopIntegration {
  DesktopIntegration(this.app, {this.mediaFactory});
  final AppState app;
  final DesktopMediaFactory? mediaFactory;
  Future<void> Function()? beforeExit;
  bool trayReady = false;
  bool exiting = false;
  String? systemMediaError;
  DesktopMediaController? _smtc;
  StreamSubscription<DesktopMediaButton>? _buttons;
  Timer? _systemTimer;
  Timer? _lyricsTimer;
  Timer? _launcherTimer;
  Future<void>? _exitFuture;
  Future<void>? _systemUpdate;
  bool _systemDirty = false;
  Future<void>? _lyricsUpdate;
  String? _lastLyrics;
  ({String title, String artist, String? artwork})? _lastMetadata;
  ({String title, bool playing, bool floating, bool locked})? _lastTray;
  ({int media, int position, int end})? _lastTimeline;
  DesktopMediaStatus? get systemMediaStatus => _lastStatus;
  String? get systemMediaTitle => _lastMetadata?.title;
  int? get systemMediaRevision => _lastTimeline?.media;
  DesktopMediaStatus? _lastStatus;

  void bindWindowEvents() {
    NativeWindow.channel.setMethodCallHandler((call) async {
      if (call.method == 'close_request') {
        await requestClose();
      } else if (call.method == 'tray_action') {
        await _action(call.arguments as String);
      } else if (call.method == 'window_visible') {
        app.windowVisible = call.arguments == true;
        if (!app.windowVisible && !exiting) app.checkpointQueue();
        app.changed();
      } else if (call.method == 'prepare_restart') {
        return await prepareRestart();
      }
      return null;
    });
  }

  Future<void> initialize({
    String? launcherStopFile,
    double? verificationWidth,
  }) async {
    if (!Platform.isWindows) {
      app.reportCapability('桌面集成', '此平台尚待单独验收');
      return;
    }
    await NativeWindow.configureMain(width: verificationWidth ?? 1360);
    app.playback.onSleepExit = exitApplication;
    bindWindowEvents();
    try {
      await NativeWindow.createTray();
      trayReady = true;
      app.reportCapability('托盘', '已连接 Windows 通知区域');
    } catch (_) {
      app.reportCapability('托盘', '暂时不可用，关闭窗口将退出');
    }
    final createMedia = mediaFactory;
    if (createMedia != null) {
      try {
        final controller = await createMedia();
        if (exiting) {
          await controller.dispose();
          return;
        }
        _smtc = controller;
        _buttons = controller.buttons.listen((button) {
          unawaited(dispatchMediaButton(button));
        });
        app.reportCapability('系统媒体控制', '已连接 Windows SMTC');
      } catch (failure) {
        systemMediaError = failure.toString();
        app.reportCapability('系统媒体控制', '初始化未成功，应用内播放仍可使用');
      }
    }
    app.reportCapability('悬浮歌词', '独立显示窗口，可拖动、锁定与从托盘解锁');
    app.floatingLyrics = app.library.preference('floatingLyricsEnabled', false);
    app.addListener(_stateChanged);
    app.playback.addListener(_stateChanged);
    app.playback.progress.addListener(_progressChanged);
    app.lyricsView.addListener(_queueLyricsUpdate);
    _systemTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _syncSystem(),
    );
    _stateChanged();
    if (launcherStopFile != null) {
      final stopFile = File(launcherStopFile);
      _launcherTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (!exiting && stopFile.existsSync()) unawaited(_action('exit'));
      });
    }
  }

  void _stateChanged() {
    if (exiting) return;
    _syncSystem();
    _queueLyricsUpdate();
  }

  void _progressChanged() {
    if (!exiting && app.floatingLyrics) _queueLyricsUpdate();
  }

  void _queueLyricsUpdate() {
    _lyricsTimer ??= Timer(const Duration(milliseconds: 120), () {
      _lyricsTimer = null;
      unawaited(_syncLyrics());
    });
  }

  void _syncSystem() {
    if (exiting) return;
    _systemDirty = true;
    _systemUpdate ??= _publishSystem().whenComplete(() => _systemUpdate = null);
  }

  Future<void> _publishSystem() async {
    while (_systemDirty && !exiting) {
      _systemDirty = false;
      await _updateSystem();
    }
  }

  Future<void> _updateSystem() async {
    final player = app.playback;
    final status = player.preparing
        ? DesktopMediaStatus.changing
        : player.playing && player.wantsPlaying
        ? DesktopMediaStatus.playing
        : player.queue.currentId == null ||
              !player.hasActiveAudio && player.committed != null
        ? DesktopMediaStatus.stopped
        : DesktopMediaStatus.paused;
    final tray = (
      title: player.queue.currentId == null
          ? 'BiLiMusic'
          : 'BiLiMusic · ${player.title}',
      playing: player.wantsPlaying,
      floating: app.floatingLyrics,
      locked: app.floatingLocked,
    );
    final metadata = (
      title: player.title,
      artist: player.artists.join(' / '),
      artwork: sizedArtworkUrl(player.artwork, pixelSize: 600),
    );
    final end = player.duration.inMilliseconds;
    final timeline = (
      media: player.mediaRevision,
      position: player.position.inMilliseconds.clamp(0, end),
      end: end,
    );
    if (trayReady && tray != _lastTray) {
      try {
        await NativeWindow.updateTray(
          title: tray.title,
          playing: tray.playing,
          floating: tray.floating,
          locked: tray.locked,
        );
        _lastTray = tray;
      } catch (_) {
        trayReady = false;
        app.reportCapability('托盘', '连接已中断，关闭窗口将退出');
      }
    }
    final smtc = _smtc;
    if (smtc == null || exiting) return;
    try {
      if (metadata != _lastMetadata) {
        await smtc.updateMetadata(
          title: metadata.title,
          artist: metadata.artist,
          artwork: metadata.artwork,
        );
        _lastMetadata = metadata;
      }
      if (status != _lastStatus) {
        await smtc.setStatus(status);
        _lastStatus = status;
      }
      if (timeline != _lastTimeline) {
        await smtc.updateTimeline(
          positionMs: timeline.position,
          endTimeMs: timeline.end,
        );
        _lastTimeline = timeline;
      }
      if (systemMediaError != null) {
        systemMediaError = null;
        app.reportCapability('系统媒体控制', '已连接 Windows SMTC');
      }
    } catch (failure) {
      systemMediaError = failure.toString();
      app.reportCapability('系统媒体控制', '状态更新失败，应用内控制仍可使用');
    }
  }

  Future<void> _syncLyrics() async {
    if (!Platform.isWindows || exiting) return;
    await _lyricsUpdate;
    if (exiting) return;
    await (_lyricsUpdate ??= _updateLyrics().whenComplete(
      () => _lyricsUpdate = null,
    ));
  }

  Future<void> _updateLyrics() async {
    try {
      var visible =
          app.floatingLyrics &&
          app.lyricLines.isNotEmpty &&
          app.playback.committed != null;
      if (!visible && _lastLyrics == null) return;
      final lines = app.lyricLines;
      final active = activeLyricLine(
        lines,
        app.playback.position,
        app.lyricsOffset,
      );
      if (lines.isNotEmpty && lines.first.startMs != null && active < 0) {
        visible = false;
      }
      final index = lines.isEmpty ? -1 : active.clamp(0, lines.length - 1);
      final current = index < 0 ? null : lines[index];
      final next = index >= 0 && index + 1 < lines.length
          ? lines[index + 1]
          : null;
      final payload = <String, dynamic>{
        'visible': visible,
        'current': current?.text ?? '',
        'next': next?.text ?? '',
        'translation': app.showTranslation ? current?.translation ?? '' : '',
        'refKey': app.playback.committed?.entry?.ref.key ?? '',
        'size': app.floatingLyricsSize,
        'doubleLine': app.floatingDoubleLine,
        'color': app.floatingTextColor,
        'highlight': app.floatingHighlightColor,
        'playing': app.playback.playing,
        'timed': current?.startMs != null,
        'reduceMotion': WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations,
        'progress': current == null
            ? 0.0
            : lyricLineProgress(
                current,
                app.playback.position,
                app.lyricsOffset,
                next?.startMs ??
                    (app.playback.duration > Duration.zero
                        ? app.playback.duration.inMilliseconds
                        : null),
              ),
        'secondaryProgress':
            current?.translation?.isNotEmpty == true && app.showTranslation
            ? lyricLineProgress(
                current!,
                app.playback.position,
                app.lyricsOffset,
                next?.startMs ?? app.playback.duration.inMilliseconds,
              )
            : 0.0,
        'words':
            current?.words
                .map(
                  (word) => {
                    'text': word.text,
                    'active':
                        app.playback.position.inMilliseconds -
                            app.lyricsOffset >=
                        word.startMs,
                    'fill': (() {
                      final index = current.words.indexOf(word);
                      final end = index + 1 < current.words.length
                          ? current.words[index + 1].startMs
                          : next?.startMs ??
                                app.playback.duration.inMilliseconds;
                      return end <= word.startMs
                          ? 0.0
                          : ((app.playback.position.inMilliseconds -
                                        app.lyricsOffset -
                                        word.startMs) /
                                    (end - word.startMs))
                                .clamp(0.0, 1.0);
                    })(),
                  },
                )
                .toList() ??
            [],
      };
      final signature = jsonEncode(payload);
      if (signature != _lastLyrics && !exiting) {
        await NativeWindow.updateLyrics(payload);
        _lastLyrics = signature;
      }
    } catch (_) {
      try {
        await NativeWindow.destroyLyrics();
      } catch (_) {}
      app.floatingLyrics = false;
      app.floatingLocked = false;
      app.reportCapability('悬浮歌词', '窗口连接失败，可重新开启');
      _lastLyrics = null;
    }
  }

  Future<void> toggleFloating() async {
    app.floatingLyrics = !app.floatingLyrics;
    app.library.setPreference('floatingLyricsEnabled', app.floatingLyrics);
    app.changed();
    await _syncLyrics();
  }

  Future<void> lockFloating(bool value) async {
    if (!await NativeWindow.lockLyrics(value)) return;
    app.floatingLocked = value;
    app.changed();
  }

  Future<void> unlockFloating() => lockFloating(false);
  Future<void> resetFloating() async {
    await NativeWindow.resetLyrics();
    await unlockFloating();
  }

  Future<Map<String, dynamic>?> floatingDiagnostics() =>
      NativeWindow.lyricsMetrics();

  Future<Uint8List?> floatingScreenshot() => NativeWindow.lyricsScreenshot();

  Future<void> show() => NativeWindow.show();
  Future<void> minimize() => NativeWindow.minimize();
  Future<void> maximize() => NativeWindow.maximize();
  Future<void> drag() => NativeWindow.drag();
  Future<void> requestClose() async {
    if (exiting) return;
    if (app.closeToTray && trayReady) {
      app.checkpointQueue();
      await NativeWindow.hide();
    } else {
      await exitApplication();
    }
  }

  Future<void> dispatchMediaButton(DesktopMediaButton button) =>
      _action(button.name);

  Future<void> _action(String action) async {
    if (exiting) return;
    try {
      switch (action) {
        case 'show':
          await show();
        case 'toggle':
          await app.playback.toggle();
        case 'play':
          await app.playback.resume();
        case 'pause':
          await app.playback.pause();
        case 'stop':
          await app.playback.stop();
        case 'next':
          await app.playback.next();
        case 'previous':
          await app.playback.previous();
        case 'floating':
          await toggleFloating();
        case 'lock':
          await lockFloating(true);
        case 'unlock':
          await unlockFloating();
        case 'reset':
          await resetFloating();
        case 'hide_lyrics':
          if (app.floatingLyrics) await toggleFloating();
        case 'lyrics_options':
          await show();
          await app.openFloatingSettings?.call();
        case 'lyrics_font_up':
          app.setPreference(
            'floatingLyricsSize',
            (app.floatingLyricsSize + 1).clamp(18, 64),
          );
        case 'lyrics_font_down':
          app.setPreference(
            'floatingLyricsSize',
            (app.floatingLyricsSize - 1).clamp(18, 64),
          );
        case 'lyrics_lines':
          app.setPreference('floatingDoubleLine', !app.floatingDoubleLine);
        case 'lyrics_translation':
          app.setPreference('showTranslation', !app.showTranslation);
        case 'lyrics_gold':
          app.setPreference('floatingHighlightColor', 0xfff4cd87);
        case 'lyrics_mint':
          app.setPreference('floatingHighlightColor', 0xffa6e9c5);
        case 'lyrics_blue':
          app.setPreference('floatingHighlightColor', 0xffa7d8ff);
        case 'lyrics_white':
          app.setPreference('floatingHighlightColor', 0xffffffff);
        case 'lyrics_reset':
          await resetFloating();
        case 'exit':
          await exitApplication();
      }
    } catch (failure) {
      app.globalError = readableError(failure);
      app.changed();
    }
  }

  Future<void> exitApplication() =>
      _exitFuture ??= _exit().catchError((Object error) {
        _exitFuture = null;
        exiting = false;
        throw error;
      });
  Future<bool> prepareRestart() async {
    if (exiting) return false;
    exiting = true;
    try {
      await beforeExit?.call().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      app.saveQueue();
      await DiagnosticsLog(app.dataDirectory).write('restart-state-persisted');
      await app.shutdown(persistQueue: false);
      await dispose(keepRecoveryHandler: true);
      return true;
    } catch (error) {
      await DiagnosticsLog(app.dataDirectory)
          .write('restart-prepare-failed', failure: error);
      exiting = false;
      return false;
    }
  }

  Future<void> _exit() async {
    exiting = true;
    try {
      try {
        app.saveQueue();
      } catch (error) {
        await DiagnosticsLog(app.dataDirectory)
            .write('exit-save-queue-failed', failure: error);
      }
      try {
        await beforeExit?.call().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
      } catch (error) {
        await DiagnosticsLog(app.dataDirectory)
            .write('exit-before-exit-failed', failure: error);
      }
      await app.shutdown(persistQueue: false);
    } catch (error) {
      await DiagnosticsLog(app.dataDirectory)
          .write('exit-cleanup-failed', failure: error);
    } finally {
      try {
        await dispose();
      } finally {
        await NativeWindow.destroy();
      }
    }
  }

  Future<void> dispose({bool keepRecoveryHandler = false}) async {
    exiting = true;
    _systemTimer?.cancel();
    _lyricsTimer?.cancel();
    _launcherTimer?.cancel();
    app.removeListener(_stateChanged);
    app.playback.removeListener(_stateChanged);
    app.playback.progress.removeListener(_progressChanged);
    app.lyricsView.removeListener(_queueLyricsUpdate);
    app.playback.onSleepExit = null;
    await _lyricsUpdate;
    try {
      await NativeWindow.destroyLyrics();
    } catch (_) {}
    await _systemUpdate;
    await _buttons?.cancel();
    await _smtc?.dispose();
    _smtc = null;
    if (trayReady) {
      await NativeWindow.destroyTray();
      trayReady = false;
    }
    if (!keepRecoveryHandler) NativeWindow.channel.setMethodCallHandler(null);
  }
}
