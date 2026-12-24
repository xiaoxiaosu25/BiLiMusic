import 'package:bilimusic/playback/audio_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  test('Native output and HTTP errors remain distinct from decoding', () {
    String? classify(String prefix, String text, {bool remote = true}) =>
        nativeAudioOpenFailureKind(
          PlayerLog(prefix: prefix, level: 'error', text: text),
          remote: remote,
        );

    expect(classify('ao/wasapi', 'Error initializing device'), 'audio-output');
    expect(
      classify('cplayer', 'Could not open/initialize audio output'),
      'audio-output',
    );
    expect(classify('ffmpeg', 'https: HTTP error 403 Forbidden'), 'transport');
    expect(classify('ffmpeg', 'tcp: Connection reset'), 'transport');
    expect(
      classify('lavf', 'Invalid data found when processing input'),
      isNull,
    );
    expect(classify('ffmpeg', 'tcp: Connection reset', remote: false), isNull);
  });
}
