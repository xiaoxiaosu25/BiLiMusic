import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:studio_player/studio_player.dart';

class PlaybackPcm extends ChangeNotifier {
  static const _channel = MethodChannel('bilimusic/native_window');
  Timer? _timer;
  bool _requested = false,
      _reading = false,
      _closed = false,
      _nativeStarted = false;
  bool running = false;
  Future<void> _operation = Future.value();
  PcmSpectrum? spectrum;
  int sequence = 0, frames = 0;
  int _generation = 0;
  DateTime? _lastSignalAt;
  String? error;
  bool get active => _requested;
  bool get hasRecentSignal {
    final at = _lastSignalAt;
    if (!running || spectrum == null || at == null) return false;
    return DateTime.now().difference(at) < const Duration(milliseconds: 700);
  }
  Future<Map<String, dynamic>> nativeStatus() async {
    if (!Platform.isWindows) return {};
    return await _channel.invokeMapMethod<String, dynamic>('pcm_read') ?? {};
  }

  Future<void> setActive(bool value) {
    if (!Platform.isWindows || _closed || value == _requested) {
      return _operation;
    }
    _requested = value;
    final generation = ++_generation;
    _timer?.cancel();
    spectrum = null;
    running = false;
    _lastSignalAt = null;
    notifyListeners();
    return _operation = _operation.then((_) async {
      if (generation != _generation) return;
      try {
        if (_closed || !_requested) {
          if (_nativeStarted) await _channel.invokeMethod('pcm_stop');
          _nativeStarted = false;
          return;
        }
        error = null;
        if (!_nativeStarted) {
          await _channel.invokeMethod('pcm_start');
          _nativeStarted = true;
        }
        if (!_closed && _requested && generation == _generation) {
          sequence = frames = 0;
          _timer = Timer.periodic(
            const Duration(milliseconds: 40),
            (_) => unawaited(read()),
          );
        }
      } catch (failure) {
        error = '此设备暂时无法读取播放采样';
        if (!_closed) notifyListeners();
      }
    });
  }

  Future<void> read() async {
    if (!Platform.isWindows || _reading || !_requested || _closed) return;
    _reading = true;
    final generation = _generation;
    try {
      final value = await _channel.invokeMapMethod<String, dynamic>('pcm_read');
      if (_closed ||
          !_requested ||
          value == null ||
          generation != _generation) {
        return;
      }
      final code = value['hresult'] as int;
      running = value['running'] == true;
      if (code < 0 && code != -2147483638) {
        error = '此设备暂时无法读取播放采样（$code）';
        spectrum = null;
      } else if (running && value['sequence'] != sequence) {
        sequence = value['sequence'] as int;
        frames = value['frames'] as int;
        final next = PcmSpectrum(
          (value['samples'] as List).cast<double>(),
          value['sampleRate'] as int,
        );
        spectrum = next;
        if (next.rms >= 0.0005) {
          _lastSignalAt = DateTime.now();
        }
        error = null;
      }
      notifyListeners();
    } catch (_) {
      if (!_closed) {
        error = '此设备暂时无法读取播放采样，可重试';
        spectrum = null;
        running = false;
        _timer?.cancel();
        notifyListeners();
      }
    } finally {
      _reading = false;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _generation++;
    _requested = false;
    running = false;
    _timer?.cancel();
    try {
      await _operation;
      if (Platform.isWindows && _nativeStarted) {
        await _channel.invokeMethod('pcm_stop');
      }
    } finally {
      _nativeStarted = false;
      super.dispose();
    }
  }
}
