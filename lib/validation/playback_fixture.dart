import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../playback/playback_source.dart';

import 'smoke.dart';

/// Actual AAC/FLAC decoding over an isolated loopback HTTP origin. The catalogue,
/// failures and lyric candidates are controlled; no user credentials are read.
class PlaybackFixture {
  final files = <String, File>{};
  final reads = <Map<String, Object?>>[];
  final preparations = <Map<String, Object?>>[];
  final badPrefixes = <String>{};
  final badDecoders = <String>{};
  final gates = <String, Completer<void>>{};
  final decoderGates = <String, Completer<void>>{};
  late HttpServer server;
  late PlaybackFixtureSource source;
  final lyrics = PlaybackFixtureLyrics();
  int activeReads = 0;
  int activePreparations = 0;
  int serial = 0;
  int minimumLease = 0;
  String? ffmpegVersion;

  Future<void> initialize(String directory, String ffmpeg) async {
    if (!File(ffmpeg).existsSync()) {
      throw StateError(
        'The declared Windows verification FFmpeg is unavailable',
      );
    }
    final version = await Process.run(ffmpeg, ['-version']);
    ffmpegVersion = '${version.stdout}'.split('\n').first;
    final wave = await createVerificationWave(
      directory,
      'quality-source',
      30,
      440,
    );
    for (final (id, bitrate) in [
      ('30280', '192k'),
      ('30232', '96k'),
      ('30216', '64k'),
      ('30300', 'flac'),
    ]) {
      final file = File(
        '$directory/quality-$id.${bitrate == 'flac' ? 'flac' : 'm4a'}',
      );
      final result = await Process.run(ffmpeg, [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-y',
        '-i',
        wave,
        '-ar',
        '48000',
        '-ac',
        '2',
        '-c:a',
        bitrate == 'flac' ? 'flac' : 'aac',
        if (bitrate != 'flac') ...['-b:a', bitrate, '-movflags', '+faststart'],
        file.path,
      ]);
      if (result.exitCode != 0) {
        throw StateError(
          'Windows AAC/FLAC fixture encoding failed: ${result.stderr}',
        );
      }
      files[id] = file;
    }
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      activeReads++;
      final id = request.uri.pathSegments.last;
      final range = request.headers.value('Range');
      final prefix = range == 'bytes=0-32767';
      final event = <String, Object?>{
        'formatId': id,
        'prefix': prefix,
        'range': range,
        'lease': request.uri.queryParameters['lease'],
        'status': 200,
      };
      reads.add(event);
      try {
        if (!prefix && decoderGates[id] != null) await decoderGates[id]!.future;
        if ((int.tryParse(request.uri.queryParameters['lease'] ?? '') ?? 0) <
            minimumLease) {
          request.response.statusCode = 403;
          event['status'] = 403;
        } else if (badPrefixes.contains(id)) {
          request.response.headers.contentType = ContentType.html;
          request.response.write('<html>Controlled rejected candidate</html>');
        } else {
          final data = badDecoders.contains(id)
              ? (Uint8List(4096)..setRange(4, 8, 'ftyp'.codeUnits))
              : await files[id]!.readAsBytes();
          request.response.headers.contentType = ContentType.parse(
            id == '30300' ? 'audio/flac' : 'audio/mp4',
          );
          request.response.headers.set('Accept-Ranges', 'bytes');
          final parsed = range == null
              ? null
              : RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
          final start = parsed == null ? 0 : int.parse(parsed.group(1)!);
          final end = parsed == null || parsed.group(2)!.isEmpty
              ? data.length - 1
              : int.parse(parsed.group(2)!).clamp(0, data.length - 1);
          if (start >= data.length || start > end) {
            request.response.statusCode = 416;
            event['status'] = 416;
          } else {
            if (parsed != null) {
              request.response.statusCode = 206;
              event['status'] = 206;
              request.response.headers.set(
                'Content-Range',
                'bytes $start-$end/${data.length}',
              );
            }
            request.response.contentLength = end - start + 1;
            request.response.add(data.sublist(start, end + 1));
          }
        }
        await request.response.close();
      } catch (_) {
        try {
          await request.response.close();
        } catch (_) {}
      } finally {
        activeReads--;
      }
    });
    source = PlaybackFixtureSource(this);
  }

  Future<void> dispose() async {
    for (final gate in gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    for (final gate in decoderGates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await server.close(force: true);
  }
}

class PlaybackFixtureSource extends PlaybackSource {
  PlaybackFixtureSource(this.fixture);
  final PlaybackFixture fixture;
  int trackReads = 0;
  @override
  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) async {
    final cid = ref.cid ?? '1';
    final parts = [
      for (final part in ['1', '2', '3'])
        MediaEntry(
          ref: SourceRef(ref.bvid, cid: part),
          title: '现场分曲 $part',
          videoTitle: '晚风现场 · 完整演唱会',
          artists: const ['BiLiMusic 演示'],
          duration: const Duration(seconds: 30),
        ),
    ];
    return MediaEntry(
      ref: SourceRef(ref.bvid, cid: cid),
      title: '现场分曲 $cid',
      artists: const ['BiLiMusic 演示'],
      duration: const Duration(seconds: 30),
      parts: parts,
      videoTitle: '晚风现场 · 完整演唱会',
    );
  }

  @override
  Future<List<AudioTrack>> tracks(
    SourceRef ref, {
    CancelToken? cancelToken,
  }) async {
    trackReads++;
    final serial = ++fixture.serial;
    return [
      for (final id in ['30280', '30232', '30216', '30300'])
        AudioTrack(
          id: id,
          codec: id == '30300' ? 'flac' : 'mp4a.40.2',
          mimeType: id == '30300' ? 'audio/flac' : 'audio/mp4',
          bitrate: id == '30300'
              ? (fixture.files[id]!.lengthSync() * 8 / 30).round()
              : id == '30280'
              ? 192000
              : id == '30232'
              ? 96000
              : 64000,
          url:
              'http://127.0.0.1:${fixture.server.port}/audio/${ref.cid}/$id?lease=$serial',
          sampleRate: 48000,
          bitDepth: id == '30300' ? 16 : null,
          channels: 2,
        ),
    ];
  }

  @override
  Future<PreparedAudio> prepare(
    SourceRef ref, {
    AudioQuality quality = AudioQuality.automatic,
    String? formatId,
    CancelToken? cancelToken,
    bool checkPrefix = false,
  }) async {
    fixture.activePreparations++;
    fixture.preparations.add({
      'ref': ref.key,
      'formatId': formatId,
      'quality': quality.name,
      'prefixCheck': checkPrefix,
    });
    try {
      final gate = fixture.gates[formatId ?? quality.name];
      if (gate != null) {
        await Future.any([
          gate.future,
          if (cancelToken != null)
            cancelToken.whenCancel.then(
              (_) => throw const SourceException('cancelled', '受控准备已取消'),
            ),
        ]);
      }
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '受控准备已取消');
      }
      return await super.prepare(
        ref,
        quality: quality,
        formatId: formatId,
        cancelToken: cancelToken,
        checkPrefix: checkPrefix,
      );
    } finally {
      fixture.activePreparations--;
    }
  }
}

class PlaybackFixtureLyrics extends LyricsClient {
  int searches = 0;
  int loads = 0;
  @override
  Future<LyricSearchResult> search(
    LyricQuery query, {
    CancelToken? cancelToken,
    void Function(LyricSearchResult)? onResults,
  }) async {
    searches++;
    List<LyricCandidate> rows(String provider) => [
      for (var id = 0; id < 24; id++)
        if ((id.isEven ? 'LRCLIB' : '网易云') == provider)
          LyricCandidate(
            id: '$id',
            provider: provider,
            title: '风从远方来 · $id',
            artist: '慢听歌手',
            album: '同名专辑',
            durationSeconds: 42,
            syncedText: id == 21
                ? null
                : [
                    for (var line = 0; line < 40; line++)
                      '[00:${line.toString().padLeft(2, '0')}]预览的歌词 $line',
                  ].join('\n'),
            plainText: id == 21 ? '纯文本歌词\n没有虚构的同步时间' : null,
            translation: id == 20 ? '[00:00]Translation' : null,
          ),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final first = rows('LRCLIB');
    if (cancelToken?.isCancelled != true) {
      onResults?.call(LyricSearchResult(first, const {}));
    }
    await Future<void>.delayed(const Duration(milliseconds: 160));
    final all = [...first, ...rows('网易云')]
      ..sort((a, b) => int.parse(a.id).compareTo(int.parse(b.id)));
    if (cancelToken?.isCancelled != true) {
      onResults?.call(LyricSearchResult(all, const {}));
    }
    return LyricSearchResult(all, const {});
  }

  @override
  Future<LyricCandidate> load(
    LyricCandidate candidate, {
    CancelToken? cancelToken,
  }) async {
    loads++;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return candidate;
  }
}
