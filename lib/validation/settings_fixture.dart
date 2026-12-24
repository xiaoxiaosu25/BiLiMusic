import 'package:dio/dio.dart';
import 'package:studio_lyrics/studio_lyrics.dart';

class SettingsFixtureLyrics extends LyricsClient {
  @override
  Future<LyricSearchResult> search(
    LyricQuery query, {
    CancelToken? cancelToken,
    void Function(LyricSearchResult)? onResults,
  }) async => const LyricSearchResult([], {});
}
