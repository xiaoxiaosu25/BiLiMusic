import 'dart:async';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:bilimusic/playback/audio_engine.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';

class TestEngine implements AudioEngine {
  final positionEvents = StreamController<Duration>.broadcast(sync: true);
  final durationEvents = StreamController<Duration>.broadcast(sync: true);
  final bufferedEvents = StreamController<Duration>.broadcast(sync: true);
  final playingEvents = StreamController<bool>.broadcast(sync: true);
  final bufferingEvents = StreamController<bool>.broadcast(sync: true);
  final completeEvents = StreamController<bool>.broadcast(sync: true);
  final errorEvents = StreamController<String>.broadcast(sync: true);
  final List<String> opened = [];
  String? active;
  bool isPlaying = false;
  Duration position = Duration.zero;
  String? failOnce;
  final gates = <String, Completer<void>>{};
  @override
  Stream<Duration> get positions => positionEvents.stream;
  @override
  Stream<Duration> get durations => durationEvents.stream;
  @override
  Stream<Duration> get bufferedPositions => bufferedEvents.stream;
  @override
  Stream<bool> get playing => playingEvents.stream;
  @override
  Stream<bool> get buffering => bufferingEvents.stream;
  @override
  Stream<bool> get completed => completeEvents.stream;
  @override
  Stream<String> get errors => errorEvents.stream;
  @override
  Future<void> open(AudioLease source) async {
    opened.add(source.uri);
    active = source.uri;
    if (gates[source.uri] case final gate?) await gate.future;
    if (failOnce == source.uri) {
      failOnce = null;
      throw StateError('decode');
    }
    position = Duration.zero;
    durationEvents.add(const Duration(seconds: 100));
    bufferedEvents.add(Duration.zero);
    playingEvents.add(false);
  }

  @override
  Future<void> play() async {
    isPlaying = true;
    playingEvents.add(true);
  }

  @override
  Future<void> pause() async {
    isPlaying = false;
    playingEvents.add(false);
  }

  @override
  Future<void> stop() async {
    active = null;
    await pause();
  }

  @override
  Future<void> seek(Duration target) async {
    position = target;
    positionEvents.add(target);
  }

  @override
  Future<void> setVolume(double value) async {}
  @override
  Future<void> setRate(double value) async {}
  @override
  Future<void> dispose() async {
    await Future.wait([
      positionEvents.close(),
      durationEvents.close(),
      bufferedEvents.close(),
      playingEvents.close(),
      bufferingEvents.close(),
      completeEvents.close(),
      errorEvents.close(),
    ]);
  }
}

class TestResolver implements PlaybackResolver {
  final gates = <String, Completer<AudioLease>>{};
  final calls = <String?>[];
  final exactEntries = <MediaEntry?>[];
  final qualities = <AudioQuality>[];
  AudioLease lease(PlaybackItem item, [String? format, MediaEntry? entry]) =>
      AudioLease(
        item: item,
        uri: '${item.title}:${format ?? '30280'}',
        entry: entry ?? item.entry,
        track: AudioTrack(
          id: format ?? '30280',
          codec: 'mp4a',
          mimeType: 'audio/mp4',
          bitrate: 128000,
          url: 'https://cdn.example/audio',
        ),
      );
  @override
  Future<AudioLease> resolve(
    PlaybackItem item, {
    required AudioQuality quality,
    MediaEntry? exactEntry,
    String? formatId,
    CancelToken? cancelToken,
  }) async {
    calls.add(formatId);
    qualities.add(quality);
    exactEntries.add(exactEntry);
    return gates[item.title]?.future ??
        Future.value(lease(item, formatId, exactEntry));
  }
}
