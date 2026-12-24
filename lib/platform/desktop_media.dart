import 'dart:async';

enum DesktopMediaButton { play, pause, next, previous, stop }

enum DesktopMediaStatus { stopped, playing, paused, changing }

/// Platform-agnostic interface for desktop system media transport controls.
abstract interface class DesktopMediaController {
  Stream<DesktopMediaButton> get buttons;

  Future<void> updateMetadata({
    required String title,
    required String artist,
    String? artwork,
  });

  Future<void> setStatus(DesktopMediaStatus status);

  Future<void> updateTimeline({
    required int positionMs,
    required int endTimeMs,
  });

  Future<void> dispose();
}

typedef DesktopMediaFactory = Future<DesktopMediaController> Function();
