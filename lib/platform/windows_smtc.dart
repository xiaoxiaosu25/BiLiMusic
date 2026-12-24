import 'dart:async';

import 'package:smtc_windows/smtc_windows.dart';

import 'desktop_media.dart';

class WindowsSmtcController implements DesktopMediaController {
  WindowsSmtcController._(this._smtc) {
    _buttons = _smtc.buttonPressStream
        .map(
          (button) => switch (button) {
            PressedButton.play => DesktopMediaButton.play,
            PressedButton.pause => DesktopMediaButton.pause,
            PressedButton.next => DesktopMediaButton.next,
            PressedButton.previous => DesktopMediaButton.previous,
            PressedButton.stop => DesktopMediaButton.stop,
            _ => null,
          },
        )
        .where((button) => button != null)
        .cast<DesktopMediaButton>();
  }

  final SMTCWindows _smtc;
  late final Stream<DesktopMediaButton> _buttons;

  static Future<DesktopMediaController> create() async {
    await SMTCWindows.initialize().timeout(const Duration(seconds: 10));
    final smtc = SMTCWindows(
      config: const SMTCConfig(
        playEnabled: true,
        pauseEnabled: true,
        stopEnabled: true,
        nextEnabled: true,
        prevEnabled: true,
        fastForwardEnabled: false,
        rewindEnabled: false,
      ),
      status: PlaybackStatus.stopped,
    );
    return WindowsSmtcController._(smtc);
  }

  @override
  Stream<DesktopMediaButton> get buttons => _buttons;

  @override
  Future<void> updateMetadata({
    required String title,
    required String artist,
    String? artwork,
  }) => _smtc.updateMetadata(
    MusicMetadata(title: title, artist: artist, thumbnail: artwork),
  );

  @override
  Future<void> setStatus(DesktopMediaStatus status) =>
      _smtc.setPlaybackStatus(switch (status) {
        DesktopMediaStatus.stopped => PlaybackStatus.stopped,
        DesktopMediaStatus.playing => PlaybackStatus.playing,
        DesktopMediaStatus.paused => PlaybackStatus.paused,
        DesktopMediaStatus.changing => PlaybackStatus.changing,
      });

  @override
  Future<void> updateTimeline({
    required int positionMs,
    required int endTimeMs,
  }) => _smtc.updateTimeline(
    PlaybackTimeline(
      positionMs: positionMs,
      startTimeMs: 0,
      endTimeMs: endTimeMs,
      minSeekTimeMs: 0,
      maxSeekTimeMs: endTimeMs,
    ),
  );

  @override
  Future<void> dispose() => _smtc.dispose();
}
