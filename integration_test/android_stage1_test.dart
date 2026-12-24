import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/platform/mobile_audio.dart';
import 'package:bilimusic/playback/audio_engine.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Android Stage 1: 存储、匿名取流、音频输出、MediaSession 与跨曲切歌刷新',
    (tester) async {
      MediaKit.ensureInitialized();
      final support = await getApplicationSupportDirectory();
      final sandbox = Directory(
        p.join(
          support.path,
          'stage1_verify_${DateTime.now().millisecondsSinceEpoch}',
        ),
      );
      await sandbox.create(recursive: true);

      final dbPath = p.join(sandbox.path, 'library.sqlite');
      final store = LibraryStore.open(dbPath);
      final playlistId = store.createPlaylist('阶段一验证歌单');
      store.close();

      final reopened = LibraryStore.open(dbPath);
      expect(
        reopened.playlists().any((item) => item.id == playlistId),
        isTrue,
      );

      const vault = SystemCredentialVault(reviewScope: 'stage1-verify');
      await vault.saveBilibili('SESSDATA=stage1_smoke_cookie');
      expect(await vault.readBilibili(), 'SESSDATA=stage1_smoke_cookie');
      await vault.clearBilibili();
      expect(await vault.readBilibili(), isNull);

      final source = BilibiliClient();
      final focus = await MobileAudioBridge.prepareFocus();
      expect(focus, isNotNull);
      final engine = NativeAudioEngine(diagnostics: true);
      final playback = PlaybackController(
        engine: engine,
        resolver: DevicePlaybackResolver(source, reopened),
        library: reopened,
        focus: focus,
      );
      final mediaAttached = await MobileAudioBridge.attach(
        playback,
        requestPermission: false,
      );
      expect(mediaAttached, isTrue);
      final handler = MobileAudioBridge.handler!;

      try {
        final detail = await source.metadata(const SourceRef('BV1k3411f7mX'));
        final parts = detail.parts.length >= 2
            ? detail.parts.take(2).toList()
            : [detail];
        if (parts.length < 2) {
          final results = await source.searchVideos('许嵩');
          expect(results.items.length, greaterThanOrEqualTo(2));
          final second = await source.metadata(results.items[1].ref);
          parts.add(second);
        }

        final started = await playback.playItems(
          parts.map(PlaybackItem.source).toList(),
        );
        expect(started, isTrue, reason: 'Playback error: ${playback.error}');

        await Future<void>.delayed(const Duration(seconds: 3));
        final diag = await engine.nativeDiagnostics();
        final props = Map<String, Object?>.from(diag['properties'] as Map);
        expect(props['current-ao'], isNotNull);
        expect(props['current-ao'], isNot('null'));
        expect(props['idle-active'], 'no');
        expect(
          int.tryParse('${props['audio-params/samplerate']}') ?? 0,
          greaterThan(0),
        );
        expect(
          int.tryParse('${props['audio-out-params/samplerate']}') ?? 0,
          greaterThan(0),
        );
        expect(playback.playing, isTrue);
        expect(
          playback.position,
          greaterThan(const Duration(milliseconds: 1200)),
        );

        // Verify MediaSession metadata & playbackState projection.
        final item = handler.mediaItem.value;
        expect(item, isNotNull);
        expect(item!.title, isNotEmpty);
        expect(item.artist, isNotEmpty);
        expect(item.artUri, isNotNull);
        expect(item.duration, isNotNull);

        final state = handler.playbackState.value;
        expect(state.playing, isTrue);
        expect(state.processingState, AudioProcessingState.ready);
        expect(state.systemActions, contains(MediaAction.seek));

        // Verify lockscreen / notification handler controls: pause -> seek -> play -> next -> previous.
        await handler.pause();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(playback.wantsPlaying, isFalse);
        expect(handler.playbackState.value.playing, isFalse);

        await handler.seek(const Duration(seconds: 12));
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(playback.position.inSeconds, greaterThanOrEqualTo(11));

        await handler.play();
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(playback.playing, isTrue);
        expect(handler.playbackState.value.playing, isTrue);

        // Cross-track skip via MediaSession handler.
        final firstKey = playback.committed?.entry?.ref.key;
        await handler.skipToNext();
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(playback.committed?.entry?.ref.key, isNot(firstKey));
        expect(playback.playing, isTrue);
        expect(handler.mediaItem.value?.id, playback.committed?.entry?.ref.key);

        // Explicit temporary playback URL refresh.
        final previousUri = playback.committed?.uri;
        final refreshed = await playback.refreshCurrent();
        expect(refreshed, isTrue);
        expect(playback.committed?.uri, isNotNull);
        expect(playback.playing, isTrue);
        expect(previousUri, isNotNull);

        // Seek back <3s then skipToPrevious should go back to track 1.
        await handler.seek(Duration.zero);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await handler.skipToPrevious();
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(playback.committed?.entry?.ref.key, firstKey);

        // Seek near the end of track 1 and verify natural completion advances to track 2.
        final trackDuration = playback.duration;
        expect(trackDuration, greaterThan(const Duration(seconds: 5)));
        await handler.seek(trackDuration - const Duration(seconds: 3));
        for (var i = 0; i < 20; i++) {
          if (playback.committed?.entry?.ref.key != firstKey &&
              playback.playing) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        expect(playback.committed?.entry?.ref.key, isNot(firstKey));
        expect(playback.playing, isTrue);
        expect(handler.mediaItem.value?.id, playback.committed?.entry?.ref.key);
      } finally {
        MobileAudioBridge.detach(playback);
        await playback.shutdown();
        await source.close();
        reopened.close();
        if (await sandbox.exists()) {
          await sandbox.delete(recursive: true);
        }
      }
    },
  );
}
