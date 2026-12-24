import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

// Run with the Windows Dart SDK and the same libmpv shipped in the Release.
// A second decoder, a file audio output or system-wide loopback is deliberately
// not substituted for PCM from the application's playback chain.
Future<void> main(List<String> args) async {
  final declaration =
      jsonDecode(File('workspace.paths.json').readAsStringSync()) as Map;
  final root = Directory.current.absolute.path;
  String declared(String key) =>
      Directory('$root/${(declaration['paths'] as Map)[key]}').absolute.path;
  final runtime = Directory(
    '${declared('testRuntime')}/sampling-${DateTime.now().microsecondsSinceEpoch}',
  )..createSync(recursive: true);
  final evidence = Directory(
    '${declared('artifacts')}/windows-batch4/verification',
  )..createSync(recursive: true);
  final library =
      args.firstOrNull ??
      '${declared('build')}/windows/x64/runner/Release/libmpv-2.dll';
  MediaKit.ensureInitialized(libmpv: library);
  final player = Player(
    configuration: const PlayerConfiguration(logLevel: MPVLogLevel.error),
  );
  final native = player.platform as NativePlayer;
  final source = BilibiliClient();
  final checks = <Map<String, Object?>>[];
  Future<Object?> property(String name) async {
    try {
      final value = await native
          .getProperty(name)
          .timeout(const Duration(seconds: 2));
      try {
        return jsonDecode(value);
      } catch (_) {
        return value;
      }
    } catch (_) {
      return null;
    }
  }

  try {
    await native.setProperty('ao', 'null');
    final propertyList = await property('property-list');
    final properties = propertyList is List
        ? propertyList.cast<String>()
        : '$propertyList'.split(',');
    final commands = await property('command-list');
    final audioProperties = properties
        .where(
          (name) =>
              RegExp('audio|pcm|sample|spectrum|af-metadata').hasMatch(name),
        )
        .toList();
    Future<void> probe(String name, Media media, {int? frequency}) async {
      await player.stop();
      await player.open(media);
      final clock = Stopwatch()..start();
      while (player.state.position.inMilliseconds < 400 &&
          clock.elapsed.inSeconds < 20) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final decoded = player.state.position > Duration.zero;
      final before = await property('audio-params');
      Object? metadata;
      String? filterError;
      try {
        await native.command([
          'af',
          'add',
          '@bilimusicprobe:lavfi=[astats=metadata=1:reset=1]',
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        metadata = await property('af-metadata/bilimusicprobe');
      } catch (error) {
        filterError = error.toString();
      }
      await native.command(['af', 'remove', '@bilimusicprobe']);
      await player.pause();
      final paused = player.state.position;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      checks.add({
        'name': name,
        'knownFrequencyHz': frequency,
        'decoded': decoded,
        'positionMs': paused.inMilliseconds,
        'audioParams': before,
        'audioOutParams': await property('audio-out-params'),
        'pauseHeld':
            (player.state.position - paused).inMilliseconds.abs() < 100,
        'filterMetadata': metadata,
        'filterError': filterError,
        'pcmFramesAvailable': false,
      });
    }

    for (final frequency in [440, 1000]) {
      const rate = 48000;
      const samples = rate * 3;
      final bytes = ByteData(44 + samples * 2);
      void text(int at, String value) {
        for (var i = 0; i < value.length; i++) {
          bytes.setUint8(at + i, value.codeUnitAt(i));
        }
      }

      text(0, 'RIFF');
      bytes.setUint32(4, 36 + samples * 2, Endian.little);
      text(8, 'WAVE');
      text(12, 'fmt ');
      bytes.setUint32(16, 16, Endian.little);
      bytes.setUint16(20, 1, Endian.little);
      bytes.setUint16(22, 1, Endian.little);
      bytes.setUint32(24, rate, Endian.little);
      bytes.setUint32(28, rate * 2, Endian.little);
      bytes.setUint16(32, 2, Endian.little);
      bytes.setUint16(34, 16, Endian.little);
      text(36, 'data');
      bytes.setUint32(40, samples * 2, Endian.little);
      for (var i = 0; i < samples; i++) {
        bytes.setInt16(
          44 + i * 2,
          (math.sin(i * 2 * math.pi * frequency / rate) * 4000).round(),
          Endian.little,
        );
      }
      final file = File('${runtime.path}/$frequency.wav')
        ..writeAsBytesSync(bytes.buffer.asUint8List());
      await probe(
        'pcm-$frequency',
        Media(file.uri.toString()),
        frequency: frequency,
      );
    }
    final prepared = await source.prepare(
      const SourceRef('BV1k3411f7mX', cid: '900033694'),
      quality: AudioQuality.compatible,
    );
    await probe(
      'anonymous-bilibili-p2',
      Media(prepared.track.url, httpHeaders: prepared.headers),
    );
    final report = {
      'phase': 'sampling-probe',
      'platform': Platform.operatingSystem,
      'runtime': runtime.path,
      'libmpv': library,
      'mpvVersion': await property('mpv-version'),
      'mediaKit': '1.2.6',
      'audioOutput': 'null',
      'audioProperties': audioProperties,
      'pcmCommand': commands is List
          ? commands
                .where((row) => RegExp('pcm|sample|spectrum').hasMatch('$row'))
                .toList()
          : '$commands',
      'checks': checks,
      'success':
          checks.length == 3 &&
          checks.every(
            (row) => row['decoded'] == true && row['pauseHeld'] == true,
          ),
      'sampling': 'unavailable',
      'reason': 'The existing media_kit streams and libmpv property/command API expose decoder specifications and filter statistics, but no decoded PCM frames or PCM tap. astats metadata is not a frequency spectrum.',
      'display': 'Static artwork for waveform and halo; no synthetic spectrum or extra audio output.',
      'hardwareAudioOutput': 'not verified',
      'finishedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final encoded = const JsonEncoder.withIndent('  ').convert(report);
    final evidenceStamp = '${report['finishedAt']}'.replaceAll(
      RegExp('[:.]'),
      '-',
    );
    File('${evidence.path}/sampling-probe-$evidenceStamp.json')
        .writeAsStringSync(encoded);
    File('${evidence.path}/sampling-probe.json').writeAsStringSync(encoded);
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
    if (report['success'] != true) exitCode = 1;
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exitCode = 1;
  } finally {
    source.dispose();
    await player.dispose();
  }
  // Match the Flutter Windows host's process exit after dispose; media_kit's
  // five-second delayed native destruction requires a still-live host.
  exit(exitCode);
}
