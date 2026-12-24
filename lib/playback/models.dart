import 'package:studio_music_sources/studio_music_sources.dart';

class PlaybackItem {
  const PlaybackItem({
    required this.title,
    this.artists = const [],
    this.artwork,
    this.entry,
    this.songId,
    this.pinnedVersionId,
    this.explicitVersionId,
    this.playlistMemberId,
    this.catalogue,
    this.localPath,
  });
  factory PlaybackItem.source(MediaEntry entry) => PlaybackItem(
    title: entry.title,
    artists: entry.artists,
    artwork: entry.artwork,
    entry: entry,
  );
  factory PlaybackItem.chart(CatalogueSong song) => PlaybackItem(
    title: song.title,
    artists: song.artists,
    artwork: song.artwork,
    catalogue: song,
    entry: song.provider == 'bilibili' ? null : song.directEntry,
  );
  final String title;
  final List<String> artists;
  final String? artwork;
  final MediaEntry? entry;
  final String? songId;
  final String? pinnedVersionId;
  final String? explicitVersionId;
  final String? playlistMemberId;
  final CatalogueSong? catalogue;
  // Only used by the isolated native audio verification, never by library backups.
  final String? localPath;
}

class AudioLease {
  const AudioLease({
    required this.item,
    required this.uri,
    this.headers = const {},
    this.entry,
    this.track,
    this.expiresAt,
    this.quality,
    this.selectedFormatId,
    this.inferred = false,
  });
  final PlaybackItem item;
  final String uri;
  final Map<String, String> headers;
  final MediaEntry? entry;
  final AudioTrack? track;
  final DateTime? expiresAt;
  final AudioQuality? quality;
  final String? selectedFormatId;
  // Guesses and search preferences must never create a durable song default.
  final bool inferred;

  AudioLease withSelection(
    AudioQuality preference,
    String? formatId, {
    bool? preserveInference,
  }) => AudioLease(
    item: item,
    uri: uri,
    headers: headers,
    entry: entry,
    track: track,
    expiresAt: expiresAt,
    quality: preference,
    selectedFormatId: formatId,
    inferred: preserveInference ?? inferred,
  );
}
