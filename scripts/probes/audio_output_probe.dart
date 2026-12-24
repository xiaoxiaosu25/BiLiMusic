import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  String? option(String prefix) => args
      .where((argument) => argument.startsWith(prefix))
      .map((argument) => argument.substring(prefix.length))
      .firstOrNull;
  final declaration =
      jsonDecode(File('workspace.paths.json').readAsStringSync()) as Map;
  final root = Directory.current.path;
  String declared(String key) =>
      Directory('$root/${(declaration['paths'] as Map)[key]}').absolute.path;
  final directory = Directory(
    '${declared('testRuntime')}/audio-output-${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);
  final evidenceDirectory = p.normalize(
    p.absolute(
      option('--evidence-dir=') ??
          '${declared('artifacts')}/windows-batch5/verification',
    ),
  );
  if (!p.isWithin(p.normalize(declared('artifacts')), evidenceDirectory)) {
    throw ArgumentError(
      'Audio probe evidence must stay within declared artifacts',
    );
  }
  await Directory(evidenceDirectory).create(recursive: true);
  final output = File(p.join(evidenceDirectory, 'audio-output.json'));
  const rate = 48000, samples = rate * 6;
  final bytes = ByteData(44 + samples * 2);
  void stamp(int at, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  stamp(0, 'RIFF');
  bytes.setUint32(4, 36 + samples * 2, Endian.little);
  stamp(8, 'WAVE');
  stamp(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, rate, Endian.little);
  bytes.setUint32(28, rate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  stamp(36, 'data');
  bytes.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    bytes.setInt16(
      44 + i * 2,
      (math.sin(i * math.pi * 2 * 440 / rate) * 5000).round(),
      Endian.little,
    );
  }
  final wave = File('${directory.path}/440.wav')
    ..writeAsBytesSync(bytes.buffer.asUint8List());
  final library =
      option('--libmpv=') ??
      '${declared('build')}/windows/x64/runner/Release/libmpv-2.dll';
  Player? player;
  Future<Map> meter() async {
    final result = await Process.run('pwsh', [
      '-NoProfile',
      '-File',
      '$root/scripts/probes/windows-session-meter.ps1',
      '-BiliProcessId',
      '$pid',
    ]);
    if (result.exitCode != 0) {
      throw StateError(
        'Windows process-session meter failed: ${result.stderr}',
      );
    }
    return jsonDecode('${result.stdout}') as Map;
  }

  final evidence = <String, Object?>{
    'phase': 'audio-output',
    'platform': Platform.operatingSystem,
    'libmpv': library,
    'processId': pid,
    'dataDirectory': directory.path,
    'source': 'known 440 Hz PCM s16le / 48000 Hz mono',
    'mediaKit': '1.2.6',
    'method': 'Same Release libmpv; only this process session is metered, no system-wide or microphone recording',
    'physicalListening': 'not verified',
  };
  try {
    final before = await meter();
    evidence['before'] = before;
    if (before['endpointAvailable'] != true) {
      evidence['actualSoundOutput'] =
          'unavailable: no default Windows Core Audio render endpoint';
      throw StateError(
        'Default render endpoint unavailable; '
        'HRESULT=${before['defaultEndpointHresult']}',
      );
    }
    MediaKit.ensureInitialized(libmpv: library);
    player = Player(
      configuration: const PlayerConfiguration(
        title: 'BiLiMusic output verification',
        logLevel: MPVLogLevel.error,
      ),
    );
    final native = player.platform as NativePlayer;
    await native.setProperty('ao', 'wasapi');
    await player.setVolume(25);
    await player.open(Media(wave.uri.toString()));
    await player.stream.position
        .firstWhere((value) => value.inMilliseconds >= 350)
        .timeout(const Duration(seconds: 10));
    evidence['playing'] = await meter();
    evidence['positionMs'] = player.state.position.inMilliseconds;
    evidence['outputDriver'] = await native.getProperty('current-ao');
    evidence['audioOutParams'] = await native.getProperty('audio-out-params');
    await player.pause();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    evidence['paused'] = await meter();
    await player.stop();
    evidence['stopped'] = await meter();
    evidence['success'] =
        (evidence['playing'] as Map)['sessionFound'] == true &&
        ((evidence['playing'] as Map)['maxPeak'] as num) > .0005 &&
        ((evidence['paused'] as Map)['maxPeak'] as num) < .0001 &&
        ((evidence['stopped'] as Map)['maxPeak'] as num) < .0001 &&
        evidence['outputDriver'] == 'wasapi';
    evidence['actualSoundOutput'] = evidence['success'] == true
        ? 'passed: signal reached this Windows WASAPI render session; pause and stop returned its peak to zero'
        : 'failed: no correlated render-session signal';
  } catch (error) {
    evidence['success'] = false;
    evidence['reason'] = '$error';
  } finally {
    await player?.dispose();
  }
  evidence['checkedAt'] = DateTime.now().toUtc().toIso8601String();
  final encoded = const JsonEncoder.withIndent('  ').convert(evidence);
  final evidenceStamp = '${evidence['checkedAt']}'.replaceAll(
    RegExp('[:.]'),
    '-',
  );
  await File('${output.parent.path}/audio-output-$evidenceStamp.json')
      .writeAsString(encoded);
  await output.writeAsString(encoded);
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(evidence));
  // media_kit schedules native destruction five seconds after dispose. End the
  // isolated probe like the Flutter Windows host, instead of retaining its VM.
  exit(evidence['success'] == true ? 0 : 1);
}
