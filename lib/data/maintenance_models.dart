import 'dart:convert';

import 'models.dart';

class MaintenanceAction {
  const MaintenanceAction(
    this.type, {
    this.songId,
    this.targetId,
    this.versionId,
    this.versionIds = const [],
    this.title,
    this.artists,
    this.artwork,
    this.clearArtwork = false,
    this.resetArtworkProtection = false,
    this.contentKind,
    this.defaultVersionId,
    this.kind,
    this.performers,
  });
  final String type;
  final String? songId,
      targetId,
      versionId,
      title,
      artwork,
      contentKind,
      defaultVersionId,
      kind;
  final bool clearArtwork, resetArtworkProtection;
  final List<String> versionIds;
  final List<String>? artists, performers;
  Map<String, dynamic> toJson() => {
    'type': type,
    'songId': songId,
    'targetId': targetId,
    'versionId': versionId,
    'versionIds': versionIds,
    'title': title,
    'artists': artists,
    'artwork': artwork,
    'clearArtwork': clearArtwork,
    'resetArtworkProtection': resetArtworkProtection,
    'contentKind': contentKind,
    'defaultVersionId': defaultVersionId,
    'kind': kind,
    'performers': performers,
  };
  factory MaintenanceAction.fromJson(Map<String, dynamic> value) =>
      MaintenanceAction(
        value['type'] as String,
        songId: value['songId'] as String?,
        targetId: value['targetId'] as String?,
        versionId: value['versionId'] as String?,
        versionIds: (value['versionIds'] as List? ?? []).cast<String>(),
        title: value['title'] as String?,
        artists: (value['artists'] as List?)?.cast<String>(),
        artwork: value['artwork'] as String?,
        clearArtwork: value['clearArtwork'] == true,
        resetArtworkProtection: value['resetArtworkProtection'] == true,
        contentKind: value['contentKind'] as String?,
        defaultVersionId: value['defaultVersionId'] as String?,
        kind: value['kind'] as String?,
        performers: (value['performers'] as List?)?.cast<String>(),
      );
}

class MaintenancePreview {
  MaintenancePreview({
    required MaintenanceAction action,
    required this.revision,
    required this.expiresAt,
    required Map<String, dynamic> impact,
    required this.affectedSongs,
    required this.affectedVersions,
  }) : _action = jsonEncode(action.toJson()),
       impact = Map.unmodifiable(impact);
  final String _action;
  MaintenanceAction get action => MaintenanceAction.fromJson(
    Map<String, dynamic>.from(jsonDecode(_action) as Map),
  );
  final int revision, expiresAt;
  final Map<String, dynamic> impact;
  final List<String> affectedSongs, affectedVersions;
  String describe() =>
      '歌曲 ${impact['songs']}，版本 ${impact['versions']}，收藏 ${impact['favorites']}，歌单成员 ${impact['members']}；'
      '取消默认 ${impact['defaults']}、固定选择 ${impact['pins']}；解除映射 ${impact['mappings']}。'
      '\n歌词与偏移按来源保留 ${impact['lyrics']} 份；远端待核对删除 ${(impact['remoteRemovals'] as List).length} 个 BV。';
}

class SourceCheckResult {
  const SourceCheckResult(
    this.checked,
    this.unavailable,
    this.uncertain,
    this.skipped,
    this.stoppedReason,
  );
  final int checked, unavailable, uncertain, skipped;
  final String? stoppedReason;
}

void requireCurrentPreview(int revision, int expected, int expiresAt) {
  if (revision != expected) {
    throw const LibraryException('资料在预览后发生变化，请重新预览；原资料已保留');
  }
  if (DateTime.now().millisecondsSinceEpoch >= expiresAt) {
    throw const LibraryException('预览已到期，请重新生成');
  }
}
