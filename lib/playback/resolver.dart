import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../data/library_store.dart';
import '../data/lyric_script.dart';
import '../data/search_policy.dart';
import 'models.dart';
import 'playback_source.dart';
import 'startup_trace.dart';

abstract interface class PlaybackResolver {
  Future<AudioLease> resolve(
    PlaybackItem item, {
    required AudioQuality quality,
    MediaEntry? exactEntry,
    String? formatId,
    CancelToken? cancelToken,
  });
}

class DevicePlaybackResolver implements PlaybackResolver {
  DevicePlaybackResolver(this.source, this.library, {this.verificationAudio});
  final BilibiliClient source;
  final LibraryStore library;
  // Supplied only by startup's isolated Windows page verification mode.
  final Map<String, String>? verificationAudio;

  @override
  Future<AudioLease> resolve(
    PlaybackItem item, {
    required AudioQuality quality,
    MediaEntry? exactEntry,
    String? formatId,
    CancelToken? cancelToken,
  }) async {
    if (item.localPath != null) {
      return AudioLease(
        item: item,
        uri: Uri.file(item.localPath!).toString(),
        entry: item.entry,
      );
    }
    var entry = exactEntry ?? (item.catalogue == null ? item.entry : null);
    var inferred = false;
    if (exactEntry != null && verificationAudio != null) {
      final fixture =
          verificationAudio?[library.versionForRef(exactEntry.ref)?.id];
      if (fixture != null) {
        return AudioLease(
          item: item,
          uri: Uri.file(fixture).toString(),
          entry: exactEntry,
        );
      }
    }
    final chart = item.catalogue;
    final songId = exactEntry != null
        ? null
        : item.songId ??
              (chart == null ? null : library.findCatalogueSong(chart)?.id);
    if (songId != null) {
      final song = library.song(library.resolveSongId(songId));
      if (song == null) {
        throw const SourceException('not-found', '歌曲已不存在，请重新读取歌单');
      }
      final versionId =
          item.explicitVersionId ??
          item.pinnedVersionId ??
          song.defaultVersionId ??
          library.versions(song.id).firstOrNull?.id;
      final version = versionId == null ? null : library.version(versionId);
      if (version == null &&
          chart != null &&
          library.versions(song.id).isEmpty &&
          item.explicitVersionId == null &&
          item.pinnedVersionId == null) {
        // A collected catalogue song is allowed to have no source yet.
      } else if (version == null || version.songId != song.id) {
        throw const SourceException('not-found', '选定版本已不存在，请在歌曲资料中重新选择');
      } else {
        entry = version.entry;
        if (entry == null) {
          throw SourceException(
            version.provider == 'youtube' ? 'source-disabled' : 'unsupported',
            '这个固定版本来自当前不支持的来源，请明确更换版本',
          );
        }
        entry = entry.withTitle(
          song.title,
          singers: song.artists,
          artwork: song.artwork,
        );
        final fixture = verificationAudio?[versionId];
        if (fixture != null) {
          return AudioLease(
            item: item,
            uri: Uri.file(fixture).toString(),
            entry: entry,
          );
        }
      }
    }
    if (entry == null && chart != null) {
      final preferred = library.preference<List<dynamic>>(
        'searchPreferred',
        [],
      );
      Map? preferredItem;
      for (final key in preferredMatchKeys(chart.title, chart.artists)) {
        preferredItem = preferred
            .whereType<Map>()
            .where((raw) => raw['key'] == key)
            .firstOrNull;
        if (preferredItem != null) break;
      }
      if (preferredItem != null) {
        inferred = true;
        entry =
            MediaEntry.fromJson(
              Map<String, dynamic>.from(preferredItem['entry'] as Map),
            ).withTitle(
              chart.title,
              singers: chart.artists,
              artwork: chart.artwork,
            );
      }
    }
    entry ??=
        (chart?.provider == 'bilibili' ? null : chart?.directEntry) ??
        item.entry;
    if (entry == null && chart != null) {
      inferred = true;
      final trace = StartupTrace.current;
      trace?.automatic = true;
      final client = source;
      final query = '${chart.artists.join(' ')} ${chart.title}';
      final matches = client is PlaybackSource
          ? await client.candidates(query, cancelToken)
          : (await client.searchVideos(query, cancelToken: cancelToken)).items;
      trace?.candidates = matches.length;
      trace?.begin(StartupStep.match);
      SearchConfig config;
      try {
        config = SearchConfig.fromJson(
          library.preference<Map<String, dynamic>>('searchConfig', {}),
        );
      } catch (_) {
        config = const SearchConfig();
      }
      await LyricScriptConverter.ensureLoaded('simplified');
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '已取消播放');
      }
      final selection = AutomaticSelection(config, chart);
      final reliable = selection.rank(matches);
      trace?.eligible = reliable.length;
      if (reliable.isEmpty) {
        throw const SourceException('needs-selection', '暂未找到可靠来源，请为这首榜单歌曲选择版本');
      }
      trace?.begin(StartupStep.metadata);
      final video = await source.metadata(
        reliable.first.ref,
        cancelToken: cancelToken,
      );
      trace?.parts = video.parts.length;
      entry = selection
          .choosePart(video, reliable.first)
          .withTitle(
            chart.title,
            singers: chart.artists,
            artwork: chart.artwork,
          );
    }
    if (entry == null) throw const SourceException('not-found', '没有可播放的来源');
    if (entry.ref.provider != 'bilibili') {
      throw SourceException(
        entry.ref.provider == 'youtube' ? 'source-disabled' : 'unsupported',
        '这个来源当前不受支持，请明确更换版本',
      );
    }
    final prepared = await source.prepare(
      entry.ref,
      quality: quality,
      formatId: formatId,
      cancelToken: cancelToken,
      checkPrefix: verificationAudio == null,
    );
    final actual = prepared.entry.withTitle(
      entry.title,
      singers: entry.artists,
      artwork: entry.artwork,
    );
    final fixture = verificationAudio?[actual.ref.key];
    if (fixture != null) {
      return AudioLease(
        item: item,
        uri: Uri.file(fixture).toString(),
        entry: actual,
        inferred: inferred,
      );
    }
    return AudioLease(
      item: item,
      uri: prepared.track.url,
      headers: prepared.headers,
      entry: actual,
      inferred: inferred,
      track: prepared.track,
      expiresAt: prepared.expiresAt,
    );
  }
}
