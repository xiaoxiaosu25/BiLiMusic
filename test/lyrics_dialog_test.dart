import 'dart:async';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/ui/lyrics_dialog.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _PartialLyricsClient extends LyricsClient {
  _PartialLyricsClient({required this.publishFinalResult});

  final bool publishFinalResult;
  final finish = Completer<void>();
  final loaded = <String>[];
  static const lrclib = LyricCandidate(
    id: 'lrc',
    provider: 'LRCLIB',
    title: 'LRCLIB 候选',
    syncedText: '[00:00]LRCLIB 正文',
  );
  static const netease = LyricCandidate(
    id: 'net',
    provider: '网易云',
    title: '网易云候选',
    syncedText: '[00:00]网易云正文',
  );

  @override
  Future<LyricSearchResult> search(
    LyricQuery query, {
    CancelToken? cancelToken,
    void Function(LyricSearchResult)? onResults,
  }) async {
    onResults?.call(const LyricSearchResult([lrclib], {}));
    await finish.future;
    const result = LyricSearchResult([lrclib, netease], {});
    if (publishFinalResult) onResults?.call(result);
    return result;
  }

  @override
  Future<LyricCandidate> load(
    LyricCandidate candidate, {
    CancelToken? cancelToken,
  }) async {
    loaded.add(candidate.provider);
    return candidate;
  }
}

void main() {
  for (final publishFinalResult in [true, false]) {
    testWidgets(
      publishFinalResult ? '分批搜索仅自动预览当前提供方，隐藏候选不可采用' : '最终结果未回调时仍按当前提供方自动预览并采用',
      (tester) async {
        final base = Directory(
          Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
              Directory.systemTemp.path,
        )..createSync(recursive: true);
        final runtime = base.createTempSync('lyrics-ui-');
        final store = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
        final lyrics = _PartialLyricsClient(
          publishFinalResult: publishFinalResult,
        );
        final player = PlaybackController(
          engine: TestEngine(),
          resolver: TestResolver(),
          library: store,
        );
        final app = AppState(
          library: store,
          playback: player,
          source: BilibiliClient(),
          catalogues: CatalogueClient(),
          lyricsClient: lyrics,
          vault: IsolatedCredentialVault(),
          dataDirectory: runtime.path,
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(() async {
          if (!lyrics.finish.isCompleted) lyrics.finish.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          final closing = app.shutdown();
          await tester.pump();
          await closing;
          player.dispose();
          app.dispose();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await player.playItems([
          const PlaybackItem(
            title: '测试曲',
            localPath: 'isolated-fixture.wav',
            entry: MediaEntry(
              ref: SourceRef('BV1GJ411x7h7', cid: '1'),
              title: '测试曲',
            ),
          ),
        ]);
        app.cacheLyricCandidates([_PartialLyricsClient.lrclib]);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showLyricsPicker(context, app),
                  child: const Text('打开歌词'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开歌词'));
        await tester.pumpAndSettle();
        expect(find.text('LRCLIB 正文'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('lyrics-provider-网易云')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('查找歌词'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final adopt = find.byKey(const ValueKey('lyrics-adopt'));
        expect(tester.widget<FilledButton>(adopt).onPressed, isNull);
        expect(find.text('LRCLIB 正文'), findsNothing);
        expect(lyrics.loaded, ['LRCLIB']);

        lyrics.finish.complete();
        await tester.pumpAndSettle();
        final filter = tester.widget<MusicSegmentedTabItem>(
          find.byKey(const ValueKey('lyrics-provider-网易云')),
        );
        expect(filter.selected, isTrue);
        expect(filter.badge, '1');
        expect(
          find.byKey(const ValueKey('lyric-candidate:网易云:net')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('lyric-candidate:LRCLIB:lrc')),
          findsNothing,
        );
        expect(find.text('网易云正文'), findsOneWidget);
        expect(find.text('LRCLIB 正文'), findsNothing);
        expect(lyrics.loaded, ['LRCLIB', '网易云']);
        expect(tester.widget<FilledButton>(adopt).onPressed, isNotNull);

        await tester.tap(adopt);
        await tester.pumpAndSettle();
        expect(app.savedLyrics?.provider, '网易云');
        expect(app.savedLyrics?.candidateId, 'net');
        expect(app.savedLyrics?.text, _PartialLyricsClient.netease.body);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('自动匹配跳过纯音乐和空歌词候选顺延采用后续候选，且支持清除已保存歌词', () async {
    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final runtime = base.createTempSync('lyrics-fallback-');
    final store = LibraryStore.open(p.join(runtime.path, 'library.sqlite'));
    final lyrics = _FallbackLyricsClient();
    final player = PlaybackController(
      engine: TestEngine(),
      resolver: TestResolver(),
      library: store,
    );
    final app = AppState(
      library: store,
      playback: player,
      source: BilibiliClient(),
      catalogues: CatalogueClient(),
      lyricsClient: lyrics,
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
    );
    addTearDown(() async {
      await app.shutdown();
      player.dispose();
      app.dispose();
    });
    const media = MediaEntry(
      ref: SourceRef('BV1GJ411x7h7', cid: '2'),
      title: '晴天',
      artists: ['周杰伦'],
      duration: Duration(seconds: 269),
    );
    await player.playItems([PlaybackItem.source(media)]);
    while (app.lyricsBusy) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(lyrics.loads, ['1', '2']);
    expect(app.savedLyrics?.candidateId, '2');
    expect(app.savedLyrics?.text, '[00:01]刮风这天');

    app.clearLyrics(media.ref.key, expected: app.savedLyrics);
    expect(app.savedLyrics, isNull);
    expect(store.lyrics(media.ref.key), isNull);
  });
}

class _FallbackLyricsClient extends LyricsClient {
  final loads = <String>[];
  @override
  Future<LyricSearchResult> search(
    LyricQuery query, {
    CancelToken? cancelToken,
    void Function(LyricSearchResult)? onResults,
  }) async => const LyricSearchResult([
    LyricCandidate(
      id: '1',
      provider: '网易云',
      title: '晴天',
      artist: '周杰伦',
      durationSeconds: 269,
    ),
    LyricCandidate(
      id: '2',
      provider: '网易云',
      title: '晴天',
      artist: '周杰伦',
      durationSeconds: 269,
    ),
  ], {});

  @override
  Future<LyricCandidate> load(
    LyricCandidate candidate, {
    CancelToken? cancelToken,
  }) async {
    loads.add(candidate.id);
    if (candidate.id == '1') {
      return LyricCandidate(
        id: '1',
        provider: candidate.provider,
        title: candidate.title,
        artist: candidate.artist,
        instrumental: true,
      );
    }
    return LyricCandidate(
      id: '2',
      provider: candidate.provider,
      title: candidate.title,
      artist: candidate.artist,
      syncedText: '[00:01]刮风这天',
    );
  }
}
