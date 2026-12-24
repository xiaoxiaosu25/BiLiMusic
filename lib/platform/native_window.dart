import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../validation/window_capture.dart';

class NativeWindow {
  static const channel = MethodChannel('bilimusic/native_window');
  static bool get supported => Platform.isWindows;

  static Future<bool> claimInstance(
    String directory, {
    bool wait = false,
  }) async {
    if (!supported) return true;
    return await channel.invokeMethod<bool>('claim_instance', {
          'directory': directory,
          'wait': wait,
        }) ??
        false;
  }

  static Future<void> openLogs(String directory) async {
    if (!supported) return;
    if (await channel.invokeMethod<bool>('open_logs', {
          'directory': directory,
        }) !=
        true) {
      throw PlatformException(code: 'open-logs-failed');
    }
  }

  static Future<Map<String, dynamic>> recoveryStatus() async {
    if (!supported) return {};
    return Map<String, dynamic>.from(
      await channel.invokeMethod<Map>('recovery_status') ?? {},
    );
  }

  static Future<void> injectRenderTimeout() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('recovery_inject_timeout');
  }

  static Future<void> clearRenderInjection() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('recovery_clear_injection');
  }

  static Future<void> restart() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('recovery_restart');
  }

  static Future<void> createTray() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('tray_create');
  }

  static Future<void> updateTray({
    required String title,
    required bool playing,
    required bool floating,
    required bool locked,
  }) async {
    if (!supported) return;
    await channel.invokeMethod<bool>('tray_update', {
      'title': title,
      'playing': playing,
      'floating': floating,
      'locked': locked,
    });
  }

  static Future<void> destroyTray() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('tray_destroy');
  }

  static Future<void> configureMain({
    double width = 1360,
    double height = 900,
  }) async {
    if (!supported) return;
    await channel.invokeMethod<bool>('configure_main', {
      'width': width,
      'height': height,
    });
  }

  static Future<Map<String, dynamic>> metrics() async {
    if (!supported) return {};
    return Map<String, dynamic>.from(
      await channel.invokeMethod<Map>('metrics') ?? {},
    );
  }

  static Future<void> show() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('show');
  }

  static Future<void> hide() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('hide');
  }

  static Future<void> minimize() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('minimize');
  }

  static Future<void> maximize() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('maximize');
  }

  static Future<void> close() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('request_close');
  }

  static Future<void> destroy() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('destroy');
  }

  static Future<void> updateLyrics(Map<String, dynamic> data) async {
    if (!supported) return;
    await channel.invokeMethod<bool>('lyrics_update', data);
  }

  static Future<void> destroyLyrics() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('lyrics_destroy');
  }

  static Future<Map<String, dynamic>?> lyricsMetrics() async {
    if (!supported) return null;
    return channel.invokeMapMethod<String, dynamic>('lyrics_metrics');
  }

  static Future<Uint8List?> lyricsScreenshot() async {
    if (!supported) return null;
    final frame = await channel.invokeMapMethod<String, Object>(
      'lyrics_pixels',
    );
    if (frame == null) return null;
    final image = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      frame['pixels']! as Uint8List,
      frame['width']! as int,
      frame['height']! as int,
      ui.PixelFormat.bgra8888,
      image.complete,
    );
    return encodePng(await image.future);
  }

  static Future<void> drag() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('drag');
  }

  static Future<void> resize(int edge) async {
    if (!supported) return;
    await channel.invokeMethod<bool>('resize', {'edge': edge});
  }

  static Future<bool> lockLyrics(bool value) async {
    if (!supported) return false;
    return await channel.invokeMethod<bool>('lyrics_lock', value) ?? false;
  }

  static Future<void> resetLyrics() async {
    if (!supported) return;
    await channel.invokeMethod<bool>('lyrics_reset');
  }
}
