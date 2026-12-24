import 'dart:async';
import 'dart:math' as math;

import 'package:bilimusic/platform/pcm.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bilimusic/native_window');
  final calls = <String>[];
  Completer<Object?>? startGate, readGate;
  Map<String, Object?> sample(int sequence) => {
    'hresult': 0,
    'running': true,
    'sequence': sequence,
    'frames': 4096,
    'sampleRate': 48000,
    'samples': List<double>.generate(
      4096,
      (i) => .1 * math.sin(i * 2 * math.pi * 440 / 48000),
    ),
  };
  setUp(() {
    calls.clear();
    startGate = readGate = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'pcm_start' && startGate != null) {
            return startGate!.future;
          }
          if (call.method == 'pcm_read') return readGate?.future ?? sample(1);
          return true;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('快速显示、隐藏与再显示只持有一份原生采样，关闭释放', () async {
    final pcm = PlaybackPcm();
    startGate = Completer<Object?>();
    final first = pcm.setActive(true);
    await Future<void>.delayed(Duration.zero);
    final hidden = pcm.setActive(false), shown = pcm.setActive(true);
    startGate!.complete(true);
    await Future.wait([first, hidden, shown]);
    expect(calls.where((c) => c == 'pcm_start'), hasLength(1));
    await pcm.read();
    expect(pcm.running, true);
    expect(pcm.spectrum!.dominantHz, closeTo(440, 12));
    await pcm.setActive(false);
    expect(pcm.spectrum, isNull);
    expect(pcm.running, false);
    await pcm.close();
    expect(calls.where((c) => c == 'pcm_stop'), hasLength(1));
  });

  test('暂停或切视图后的迟到采样不写回新周期，重新采样可恢复', () async {
    final pcm = PlaybackPcm();
    await pcm.setActive(true);
    readGate = Completer<Object?>();
    final old = pcm.read();
    await pcm.setActive(false);
    await pcm.setActive(true);
    readGate!.complete(sample(999));
    await old;
    expect(pcm.spectrum, isNull);
    expect(pcm.sequence, 0);
    readGate = null;
    await pcm.read();
    expect(pcm.sequence, 1);
    expect(pcm.spectrum!.rms, greaterThan(.05));
    await pcm.close();
    expect(pcm.active, false);
    expect(calls.where((c) => c == 'pcm_stop'), hasLength(2));
  });
}
