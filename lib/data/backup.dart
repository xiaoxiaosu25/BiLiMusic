import 'dart:convert';

import 'package:studio_lyrics/studio_lyrics.dart';

import 'models.dart';
import 'settings.dart';

const maxBackupBytes = 64 * 1024 * 1024;
const portableSettings = {
  'palette',
  'themeMode',
  'lyricsFontSize',
  'showTranslation',
  'lyricsScript',
  'lyricsAlignment',
  'lyricsKaraokeMode',
  'lyricsHighlightStyle',
  'lyricsMotionStyle',
  'artworkStyle',
  'bottomStyle',
  'quality',
  'closeToTray',
  'resumePlaybackEnabled',
  'resumePlaybackThresholdSeconds',
  'floatingLyricsEnabled',
  'floatingDoubleLine',
  'floatingLyricsSize',
  'floatingTextColor',
  'floatingHighlightColor',
  'welcome',
  'discoveryConfig',
};

const _retiredPortableSettings = {
  'reduceMotion',
  'lyricsVisualMode',
  'recommendationConfig',
  'youtubeEnabled',
  'youtubeDisabledDisplay',
  'youtubeMusicRegion',
  'youtubeRecommendationConfig',
};

Map<String, dynamic> emptyLibrarySnapshot() => {
  'format': 'slowtune-library',
  'version': 1,
  'songs': <dynamic>[],
  'versions': <dynamic>[],
  'favorites': <dynamic>[],
  'playlists': <dynamic>[],
  'catalogLinks': <dynamic>[],
  'redirects': <dynamic>[],
};

Map<String, int> backupCounts(Map<String, dynamic> snapshot) => {
  'songs': (snapshot['songs'] as List).length,
  'versions': (snapshot['versions'] as List).length,
  'favorites': (snapshot['favorites'] as List).length,
  'playlists': (snapshot['playlists'] as List).length,
  'entries': (snapshot['playlists'] as List).fold(
    0,
    (int sum, item) => sum + ((item as Map)['entries'] as List).length,
  ),
};

Never _fail([String message = '备份格式或资料关系无效']) =>
    throw LibraryException(message);
Map<String, dynamic> _object(Object? value) {
  if (value is! Map) _fail();
  return Map<String, dynamic>.from(value);
}

List<dynamic> _list(Object? value, {int max = 100000}) {
  if (value is! List || value.length > max) _fail();
  return value;
}

String _text(Object? value, {int max = 1000, bool empty = false}) {
  if (value is! String ||
      value.length > max ||
      !empty && value.trim().isEmpty ||
      value.contains('\u0000')) {
    _fail();
  }
  return value;
}

void _unique(Iterable<String> values) {
  final all = values.toList();
  if (all.toSet().length != all.length) _fail('备份包含重复身份，未导入任何资料');
}

void _privateKeys(Object? value) {
  if (value is Map) {
    for (final entry in value.entries) {
      if (RegExp(
        r'^(cookie|sessdata|bili_jct|credential|password|accessToken|refreshToken|delivery|lease)$',
        caseSensitive: false,
      ).hasMatch('${entry.key}')) {
        _fail('备份中不能包含凭据或临时播放信息');
      }
      _privateKeys(entry.value);
    }
  } else if (value is List) {
    for (final item in value) {
      _privateKeys(item);
    }
  } else if (value is String &&
      RegExp(r'^https?://', caseSensitive: false).hasMatch(value)) {
    _portableUrl(value);
  }
}

void _cover(Object? value) {
  if (value == null) return;
  if (value is! String ||
      value.length > 4 * 1024 * 1024 ||
      !RegExp(r'^data:image/(png|jpeg|webp);base64,').hasMatch(value)) {
    _fail('歌单封面格式无效');
  }
  try {
    if (base64Decode(value.split(',').last).length > 3 * 1024 * 1024) {
      _fail('歌单封面过大');
    }
  } on FormatException {
    _fail('歌单封面编码无效');
  }
}

void validateSongArtworkUrl(String value) =>
    _portableUrl(value, allowEmbeddedArtwork: false);

void _portableUrl(Object? raw, {bool allowEmbeddedArtwork = true}) {
  if (raw == null) return;
  final value = _text(raw, max: 4000);
  if (allowEmbeddedArtwork && value.startsWith('data:image/')) return;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      (!allowEmbeddedArtwork && uri.host.isEmpty) ||
      uri.userInfo.isNotEmpty ||
      RegExp(
        r'(^|\.)(bilivideo\.(com|cn|net)|googlevideo\.com)$',
        caseSensitive: false,
      ).hasMatch(uri.host) ||
      uri.queryParameters.keys.any(
        (key) => RegExp(
          r'token|credential|signature|cookie|auth|expire|lease|session|deadline',
          caseSensitive: false,
        ).hasMatch(key),
      )) {
    _fail('备份只能保存来源页面和封面，不能保存临时媒体地址');
  }
}

Map<String, dynamic> validateLibrarySnapshot(Map<String, dynamic> value) {
  if (value['format'] != 'slowtune-library' || value['version'] != 1) {
    _fail('不支持这个歌库备份版本');
  }
  const allowed = {
    'format',
    'version',
    'songs',
    'versions',
    'favorites',
    'desktopFavoritesCover',
    'playlists',
    'catalogLinks',
    'redirects',
  };
  if (value.keys.any((key) => !allowed.contains(key))) _fail('歌库备份包含未知字段');
  final songs = _list(value['songs']).map(_object).toList();
  final versions = _list(value['versions']).map(_object).toList();
  final favorites = _list(value['favorites']).map(_object).toList();
  final playlists = _list(value['playlists'], max: 1000).map(_object).toList();
  value['catalogLinks'] ??= <dynamic>[];
  value['redirects'] ??= <dynamic>[];
  _list(value['catalogLinks']);
  _list(value['redirects']);
  _privateKeys(value);
  _unique(songs.map((song) => _text(song['id'], max: 200)));
  _unique(versions.map((version) => _text(version['id'], max: 200)));
  _unique(playlists.map((playlist) => _text(playlist['id'], max: 200)));
  _unique(favorites.map((favorite) => _text(favorite['favoriteId'], max: 200)));
  _unique(favorites.map((favorite) => _text(favorite['songId'], max: 200)));
  final songMap = {for (final song in songs) song['id']: song};
  final versionMap = {for (final version in versions) version['id']: version};
  final sourceKeys = <String>[];
  for (final song in songs) {
    _text(song['title']);
    final contentKind = song['contentKind'];
    if (contentKind != null && !songContentKinds.contains(contentKind)) {
      _fail('曲目内容类型无效');
    }
    for (final artist in _list(song['artists'] ?? [], max: 100)) {
      _text(artist);
    }
    _portableUrl(song['artwork']);
    if (song['desktopCatalog'] != null) {
      final selection = _object(song['desktopCatalog']);
      if (![
            'matched',
            'review',
            'not-found',
            'error',
            'disabled',
          ].contains(selection['state']) ||
          selection['checkedAt'] is! num ||
          !(selection['checkedAt'] as num).isFinite ||
          (selection['checkedAt'] as num) < 0) {
        _fail('桌面目录状态无效');
      }
      if (selection['state'] == 'matched') {
        final record = _object(selection['record']);
        if (record['provider'] != 'netease' ||
            !RegExp(r'^[1-9]\d{0,15}$')
                .hasMatch(_text(record['id'], max: 16)) ||
            !['automatic', 'manual'].contains(selection['selection'])) {
          _fail('桌面目录身份无效');
        }
        _text(record['title']);
        for (final name in _list(record['artists'], max: 100)) {
          _text(name);
        }
        if (record['album'] != null) _text(record['album']);
        _portableUrl(record['artwork']);
        _portableUrl(record['url'] ?? record['sourceUrl']);
        final duration = record['durationSeconds'];
        if (duration != null &&
            (duration is! num ||
                !duration.isFinite ||
                duration < 0 ||
                duration > 864000)) {
          _fail('目录时长无效');
        }
      }
    }
    final defaultId = song['defaultVersionId'];
    if (defaultId != null && versionMap[defaultId]?['songId'] != song['id']) {
      _fail('歌曲默认版本不属于该歌曲');
    }
  }
  for (final version in versions) {
    if (!songMap.containsKey(version['songId'])) _fail('版本对应的歌曲不存在');
    final ref = _object(version['ref']);
    final provider = ref['provider'];
    final id = _text(ref['id'], max: 200);
    if (ref['kind'] != 'video' || !['bilibili', 'youtube'].contains(provider)) {
      _fail('不支持这个来源身份');
    }
    if (provider == 'bilibili' &&
        (!RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(id) ||
            ref['part'] is! String ||
            !RegExp(r'^[1-9]\d{0,19}$').hasMatch(ref['part'] as String))) {
      _fail('B站版本缺少确切分 P 身份');
    }
    if (provider == 'youtube' &&
        (!RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id) || ref['part'] != null)) {
      _fail('来源身份无效');
    }
    sourceKeys.add('$provider:$id:${ref['part'] ?? ''}');
    final facts = _object(version['facts']);
    _text(facts['title']);
    if (version['label'] != null) _text(version['label'], empty: true);
    validateVersionPerformers(version['performers']);
    for (final artist in _list(facts['artists'] ?? [], max: 100)) {
      _text(artist);
    }
    if (facts['durationSeconds'] != null &&
        (facts['durationSeconds'] is! num ||
            !(facts['durationSeconds'] as num).isFinite ||
            (facts['durationSeconds'] as num) < 0)) {
      _fail('来源时长无效');
    }
    _portableUrl(facts['url']);
    _portableUrl(facts['artwork']);
  }
  _unique(sourceKeys);
  final members = <String>[];
  for (var index = 0; index < favorites.length; index++) {
    if (!songMap.containsKey(favorites[index]['songId']) ||
        favorites[index]['position'] != index) {
      _fail('收藏次序或歌曲关系无效');
    }
  }
  var entries = 0;
  _cover(value['desktopFavoritesCover']);
  for (final playlist in playlists) {
    _text(playlist['name'], max: 500);
    _cover(playlist['desktopCover']);
    final rows = _list(playlist['entries']);
    entries += rows.length;
    if (entries > 100000) _fail('歌单成员数量过多');
    for (var index = 0; index < rows.length; index++) {
      final member = _object(rows[index]);
      members.add(_text(member['entryId'], max: 200));
      if (!songMap.containsKey(member['songId']) ||
          member['position'] != index) {
        _fail('歌单成员关系无效');
      }
      if (member['addedAt'] is! int || (member['addedAt'] as int) < 0) {
        _fail('歌单成员时间无效');
      }
      if (member['pinnedVersionId'] != null &&
          versionMap[member['pinnedVersionId']]?['songId'] !=
              member['songId']) {
        _fail('固定版本不属于该歌单歌曲');
      }
    }
  }
  _unique(members);
  final links = _list(value['catalogLinks']).map(_object).toList();
  _unique(links.map((link) => _text(link['id'], max: 300)));
  for (final link in links) {
    if (!songMap.containsKey(link['songId'])) _fail('榜单关联歌曲不存在');
  }
  final redirects = _list(value['redirects']).map(_object).toList();
  _unique(redirects.map((link) => _text(link['from'], max: 200)));
  for (final link in redirects) {
    if (!songMap.containsKey(link['to']) ||
        link['from'] == link['to'] ||
        songMap.containsKey(link['from'])) {
      _fail('歌曲重定向无效');
    }
  }
  return value;
}

Map<String, dynamic> decodeBackup(String text) {
  if (utf8.encode(text).length > maxBackupBytes) _fail('备份文件超过 64 MiB');
  Map<String, dynamic> value;
  try {
    value = _object(jsonDecode(text));
  } on FormatException {
    _fail('文件不是有效 JSON 备份');
  }
  if (value['format'] == 'slowtune-library') {
    return {
      'format': 'bilimusic-backup',
      'version': 1,
      'library': validateLibrarySnapshot(value),
      'legacy': true,
      'lyrics': [],
      'follows': [],
      'settings': {},
      'syncLinks': [],
    };
  }
  if (value['format'] != 'bilimusic-backup' ||
      ![1, 2].contains(value['version'])) {
    _fail('请选择 BiLiMusic 或 slowtune 歌库备份');
  }
  const allowed = {
    'format',
    'version',
    'exportedAt',
    'library',
    'lyrics',
    'follows',
    'settings',
    'syncLinks',
  };
  if (value.keys.any((key) => !allowed.contains(key))) _fail('备份包含未知或运行时字段');
  _privateKeys(value);
  validateLibrarySnapshot(_object(value['library']));
  for (final raw in _list(value['lyrics'] ?? [])) {
    final lyric = _object(raw);
    _text(lyric['refKey'], max: 300);
    if (lyric['candidateId'] != null && lyric['candidateId'] is! String) {
      _fail('歌词候选身份类型无效');
    }
    parseLyrics(
      _text(lyric['text'], max: maxLyricsBytes, empty: true),
      translation: lyric['translation'] as String?,
    );
    if (lyric['offsetMs'] is! int ||
        (lyric['offsetMs'] as int).abs() > 3600000) {
      _fail('歌词偏移无效');
    }
  }
  _unique(
    _list(value['lyrics'] ?? [])
        .map((raw) => _text(_object(raw)['refKey'], max: 300)),
  );
  for (final raw in _list(value['follows'] ?? [], max: 10000)) {
    final follow = _object(raw);
    _text(follow['id'], max: 100);
    if (!['bilibili', 'youtube'].contains(follow['provider'] ?? 'bilibili')) {
      _fail('关注作者来源无效');
    }
    _text(follow['name']);
    _portableUrl(follow['avatar']);
    if ((follow['description'] != null && follow['description'] is! String) ||
        (follow['fans'] != null && follow['fans'] is! int)) {
      _fail('关注作者资料字段类型无效');
    }
  }
  _unique(
    _list(value['follows'] ?? []).map((raw) {
      final follow = _object(raw);
      return '${follow['provider'] ?? 'bilibili'}:${_text(follow['id'], max: 100)}';
    }),
  );
  final rawSettings = _object(value['settings'] ?? {});
  final settings = <String, dynamic>{};
  for (final entry in rawSettings.entries) {
    if (_retiredPortableSettings.contains(entry.key)) continue;
    if (!portableSettings.contains(entry.key)) {
      _fail('备份包含不能迁移的设置');
    }
    validatePreference(entry.key, entry.value);
    settings[entry.key] = entry.value;
  }
  value['lyrics'] ??= [];
  value['follows'] ??= [];
  value['settings'] = settings;
  if (value['version'] == 1 && value['syncLinks'] != null) {
    _fail('旧完整备份不能携带新的关联字段');
  }
  value['syncLinks'] = validateBackupSyncLinks(
    value['syncLinks'] ?? [],
    _object(value['library']),
  );
  value['legacy'] = false;
  return value;
}

Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

bool _equal(Object? left, Object? right) =>
    jsonEncode(_canonical(left)) == jsonEncode(_canonical(right));

List<Map<String, dynamic>> _objects(Object? value, {int max = 100000}) =>
    _list(value, max: max).map(_object).toList();

String _sourceIdentity(Map value) {
  final ref = value['ref'] as Map;
  return '${ref['provider']}:${ref['id']}:${ref['part'] ?? ''}';
}

/// Runtime approvals and unfinished POST journals never migrate to another
/// device. Such a journal must be reconciled before making a complete backup.
List<Map<String, dynamic>> portableSyncLinks(List<Map<String, dynamic>> links) {
  return links.map((link) {
    if (link['pending'] != null || link['creation'] != null) {
      _fail('远端写入结果尚未核对，请先核对关联；仍可单独导出旧格式歌库');
    }
    List<Map<String, dynamic>> mappings(Object? raw) => _objects(raw ?? [])
        .map(
          (m) => <String, dynamic>{
            for (final key in [
              'memberId',
              'songId',
              'versionId',
              'bvid',
              'cid',
              'aid',
              'title',
              'pinnedAtLink',
              'createdBySync',
            ])
              if (m.containsKey(key)) key: m[key],
          },
        )
        .toList();
    return <String, dynamic>{
      for (final key in [
        'id',
        'provider',
        'accountId',
        'folderId',
        'folderTitle',
        'targetId',
        'direction',
        'lastSyncedAt',
      ])
        if (link.containsKey(key)) key: link[key],
      'state': 'paused',
      'mappings': mappings(link['mappings']),
      'localBase': mappings(link['localBase']),
      'remoteBase': _objects(link['remoteBase'] ?? [])
          .map(
            (r) => <String, dynamic>{
              for (final key in ['aid', 'bvid', 'title', 'video', 'available'])
                if (r.containsKey(key)) key: r[key],
            },
          )
          .toList(),
      'detachedMembers': List<String>.from(
        link['detachedMembers'] as List? ?? [],
      ),
      'maintenanceRemovals': List<String>.from(
        link['maintenanceRemovals'] as List? ?? [],
      ),
    };
  }).toList();
}

List<Map<String, dynamic>> validateBackupSyncLinks(
  Object? value,
  Map<String, dynamic> library,
) {
  final links = _objects(value, max: 1000);
  _unique(links.map((l) => _text(l['id'], max: 200)));
  _unique(links.map((l) => '${l['accountId']}:${l['folderId']}'));
  _unique(links.map((l) => '${l['accountId']}:${l['targetId']}'));
  final songs = {for (final s in _objects(library['songs'])) s['id']: s};
  final versions = {for (final v in _objects(library['versions'])) v['id']: v};
  final targets = <String, Map<String, Map>>{
    'system:favorites': {
      for (final f in _objects(library['favorites']))
        f['favoriteId'] as String: {
          'songId': f['songId'],
          'pinnedVersionId': null,
        },
    },
    for (final p in _objects(library['playlists']))
      p['id'] as String: {
        for (final m in _objects(p['entries'])) m['entryId'] as String: m,
      },
  };
  const allowed = {
    'id',
    'provider',
    'accountId',
    'folderId',
    'folderTitle',
    'targetId',
    'direction',
    'state',
    'mappings',
    'localBase',
    'remoteBase',
    'detachedMembers',
    'maintenanceRemovals',
    'lastSyncedAt',
  };
  for (final link in links) {
    if (link.keys.any((k) => !allowed.contains(k)) ||
        link['provider'] != 'bilibili' ||
        link['state'] != 'paused' ||
        !['twoWay', 'pull', 'push'].contains(link['direction'])) {
      _fail('备份中的关联状态或字段无效');
    }
    for (final key in ['accountId', 'folderId']) {
      if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(_text(link[key], max: 20))) {
        _fail('关联账号或收藏夹身份无效');
      }
    }
    _text(link['folderTitle'], max: 500);
    final target = targets[link['targetId']];
    if (target == null) _fail('关联的本地目标不存在');
    for (final field in ['mappings', 'localBase']) {
      final rows = _objects(link[field]);
      _unique(rows.map((m) => _text(m['memberId'], max: 200)));
      for (final m in rows) {
        _text(m['songId'], max: 200);
        _text(m['versionId'], max: 200);
        if (!RegExp(r'^BV[a-zA-Z0-9]{10}$')
                .hasMatch(_text(m['bvid'], max: 12)) ||
            !RegExp(r'^[1-9]\d{0,19}$').hasMatch(_text(m['cid'], max: 20))) {
          _fail('关联的 BV／cid 无效');
        }
        final version = versions[m['versionId']];
        // localBase includes tombstones of locally removed members/versions.
        // Live mappings must match the current library; historical IDs remain
        // necessary to preview the last remote contribution correctly.
        if (field == 'mappings') {
          if (!songs.containsKey(m['songId']) ||
              version == null ||
              version['songId'] != m['songId']) {
            _fail('关联的歌曲或确切版本关系无效');
          }
          final ref = version['ref'] as Map;
          if (ref['provider'] != 'bilibili' ||
              ref['id'] != m['bvid'] ||
              ref['part'] != m['cid']) {
            _fail('关联的 BV／cid 与播放版本不一致');
          }
          if (target[m['memberId']]?['songId'] != m['songId']) {
            _fail('关联成员不存在或所属歌曲已变化');
          }
          if (m['pinnedAtLink'] != null &&
              versions[m['pinnedAtLink']]?['songId'] != m['songId']) {
            _fail('关联的固定版本关系无效');
          }
        }
        if (m['createdBySync'] != null && m['createdBySync'] is! bool) {
          _fail('关联贡献类型无效');
        }
        if (m['aid'] != null &&
            !RegExp(r'^[1-9]\d{0,19}$').hasMatch(_text(m['aid'], max: 20))) {
          _fail('关联远端资源身份无效');
        }
      }
    }
    for (final r in _objects(link['remoteBase'])) {
      if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(_text(r['aid'], max: 20)) ||
          r['video'] is! bool) {
        _fail('关联远端基线无效');
      }
      if (r['bvid'] != null &&
          !RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(_text(r['bvid'], max: 12))) {
        _fail('关联远端 BV 无效');
      }
    }
    _unique(_objects(link['remoteBase']).map((r) => r['aid'] as String));
    for (final id in _list(link['detachedMembers'])) {
      _text(id, max: 200);
    }
    for (final bv in _list(link['maintenanceRemovals'])) {
      if (!RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(_text(bv, max: 12))) {
        _fail('待核对的远端 BV 无效');
      }
    }
  }
  return links;
}

({
  Map<String, dynamic> library,
  List<String> conflicts,
  Map<String, String> songs,
  Map<String, String> versions,
  Map<String, String> members,
})
_mergeLibraries(Map<String, dynamic> current, Map<String, dynamic> incoming) {
  final merged = _object(jsonDecode(jsonEncode(current)));
  final conflicts = <String>[];
  final songIds = <String, String>{},
      versionIds = <String, String>{},
      memberIds = <String, String>{};
  final existingSongs = {
    for (final s in _objects(merged['songs'])) s['id'] as String: s,
  };
  final existingVersions = {
    for (final v in _objects(merged['versions'])) v['id'] as String: v,
  };
  final bySource = {
    for (final v in existingVersions.values) _sourceIdentity(v): v,
  };
  final sourceVersions = _objects(incoming['versions']);
  final incomingBySong = <String, List<Map<String, dynamic>>>{};
  for (final v in sourceVersions) {
    incomingBySong.putIfAbsent(v['songId'] as String, () => []).add(v);
  }
  for (final s in _objects(incoming['songs'])) {
    final id = s['id'] as String;
    final candidates = <String>{if (existingSongs.containsKey(id)) id};
    for (final v in incomingBySong[id] ?? <Map<String, dynamic>>[]) {
      final known = bySource[_sourceIdentity(v)];
      if (known != null) candidates.add(known['songId'] as String);
    }
    if (candidates.length > 1) conflicts.add('歌曲 $id 的来源分属多首既有歌曲，需先明确整理关系');
    songIds[id] = candidates.length == 1 ? candidates.single : id;
  }
  for (final v in sourceVersions) {
    final id = v['id'] as String, known = bySource[_sourceIdentity(v)];
    if (existingVersions.containsKey(id) &&
        _sourceIdentity(existingVersions[id]!) != _sourceIdentity(v)) {
      conflicts.add('版本身份 $id 对应不同来源');
    }
    versionIds[id] = known?['id'] as String? ?? id;
  }
  for (final s in _objects(incoming['songs'])) {
    final id = s['id'] as String, mapped = songIds[id]!;
    final value = {
      ...s,
      'id': mapped,
      if (s['defaultVersionId'] != null)
        'defaultVersionId': versionIds[s['defaultVersionId']],
    };
    final known = existingSongs[mapped];
    if (known == null) {
      (merged['songs'] as List).add(value);
      existingSongs[mapped] = value;
    } else if (id == mapped && !_equal(known, value)) {
      conflicts.add('songs：$id');
    }
    // A source match with a different local ID preserves all target edits.
  }
  for (final v in sourceVersions) {
    final id = v['id'] as String, mapped = versionIds[id]!;
    final value = {...v, 'id': mapped, 'songId': songIds[v['songId']]};
    final known = existingVersions[mapped];
    if (known == null) {
      (merged['versions'] as List).add(value);
      existingVersions[mapped] = value;
    } else if (id == mapped && !_equal(known, value)) {
      conflicts.add('versions：$id');
    }
  }
  void mergeRelations(
    String field,
    String identity,
    Map<String, dynamic> Function(Map<String, dynamic>) project,
  ) {
    final target = merged[field] as List;
    final known = {for (final raw in target) (raw as Map)[identity]: raw};
    for (final raw in _objects(incoming[field])) {
      final value = project(raw);
      if (known.containsKey(value[identity])) {
        if (!_equal(known[value[identity]], value)) {
          conflicts.add('$field：${value[identity]}');
        }
      } else {
        target.add(value);
        known[value[identity]] = value;
      }
    }
  }

  mergeRelations(
    'catalogLinks',
    'id',
    (m) => {...m, 'songId': songIds[m['songId']]},
  );
  mergeRelations('redirects', 'from', (m) => {...m, 'to': songIds[m['to']]});
  if (incoming['desktopFavoritesCover'] != null) {
    if (merged['desktopFavoritesCover'] == null) {
      merged['desktopFavoritesCover'] = incoming['desktopFavoritesCover'];
    } else if (!_equal(
      merged['desktopFavoritesCover'],
      incoming['desktopFavoritesCover'],
    )) {
      conflicts.add('收藏封面');
    }
  }
  final favorites = merged['favorites'] as List;
  final favoritesBySong = {for (final f in _objects(favorites)) f['songId']: f};
  final favoritesById = {
    for (final f in _objects(favorites)) f['favoriteId']: f,
  };
  for (final f in _objects(incoming['favorites'])) {
    final songId = songIds[f['songId']]!, known = favoritesBySong[songId];
    if (favoritesById[f['favoriteId']] != null &&
        favoritesById[f['favoriteId']]!['songId'] != songId) {
      conflicts.add('收藏身份：${f['favoriteId']}');
    }
    if (known != null) {
      memberIds[f['favoriteId'] as String] = known['favoriteId'] as String;
    } else {
      final value = {...f, 'songId': songId, 'position': favorites.length};
      favorites.add(value);
      favoritesBySong[songId] = value;
      favoritesById[f['favoriteId']] = value;
      memberIds[f['favoriteId'] as String] = f['favoriteId'] as String;
    }
  }
  final playlists = merged['playlists'] as List;
  final listsById = {for (final p in _objects(playlists)) p['id']: p};
  final memberOwners = <String, String>{
    for (final p in _objects(playlists))
      for (final m in _objects(p['entries']))
        m['entryId'] as String: p['id'] as String,
  };
  for (final p in _objects(incoming['playlists'])) {
    var target = listsById[p['id']];
    if (target == null) {
      target = {...p, 'entries': <dynamic>[]};
      playlists.add(target);
      listsById[p['id']] = target;
    } else {
      if (target['name'] != p['name']) conflicts.add('歌单名称：${p['id']}');
      if (p['desktopCover'] != null) {
        if (target['desktopCover'] == null) {
          target['desktopCover'] = p['desktopCover'];
        } else if (!_equal(target['desktopCover'], p['desktopCover'])) {
          conflicts.add('歌单封面：${p['id']}');
        }
      }
    }
    final rows = target['entries'] as List;
    final byId = {for (final m in _objects(rows)) m['entryId']: m};
    for (final m in _objects(p['entries'])) {
      final id = m['entryId'] as String;
      final value = {
        ...m,
        'songId': songIds[m['songId']],
        'pinnedVersionId': m['pinnedVersionId'] == null
            ? null
            : versionIds[m['pinnedVersionId']],
      };
      memberIds[id] = id;
      if (memberOwners[id] != null && memberOwners[id] != p['id']) {
        conflicts.add('成员 $id 已属于另一歌单');
        continue;
      }
      final known = byId[id];
      if (known != null) {
        if (!_equal({...known, 'position': 0}, {...value, 'position': 0})) {
          conflicts.add('歌单成员：$id');
        }
      } else {
        value['position'] = rows.length;
        rows.add(value);
        byId[id] = value;
        memberOwners[id] = p['id'] as String;
      }
    }
  }
  if (conflicts.isEmpty) {
    try {
      validateLibrarySnapshot(merged);
    } on LibraryException catch (failure) {
      conflicts.add(failure.message);
    }
  }
  return (
    library: conflicts.isEmpty ? merged : current,
    conflicts: conflicts,
    songs: songIds,
    versions: versionIds,
    members: memberIds,
  );
}

(Map<String, dynamic>, List<String>) mergeLibrarySnapshots(
  Map<String, dynamic> current,
  Map<String, dynamic> incoming,
) {
  final result = _mergeLibraries(current, incoming);
  return (result.library, result.conflicts);
}

(Map<String, dynamic>, List<String>) mergeBackupDocuments(
  Map<String, dynamic> current,
  Map<String, dynamic> incoming,
) {
  final merged = _mergeLibraries(
    Map<String, dynamic>.from(current['library'] as Map),
    Map<String, dynamic>.from(incoming['library'] as Map),
  );
  final conflicts = merged.conflicts;
  final result = {...incoming, 'version': 2, 'library': merged.library};
  if (incoming['legacy'] == true) return (result, conflicts);
  void merge(String field, String Function(Map) identity, String label) {
    final target = List<dynamic>.from(current[field] as List);
    final known = {for (final raw in target) identity(raw as Map): raw};
    for (final raw in incoming[field] as List) {
      final item = raw as Map;
      if (known.containsKey(identity(item))) {
        if (!_equal(known[identity(item)], item)) {
          conflicts.add('$label：${identity(item)}');
        }
      } else {
        target.add(item);
        known[identity(item)] = item;
      }
    }
    result[field] = target;
  }

  merge('lyrics', (m) => m['refKey'] as String, '歌词');
  merge('follows', (m) => '${m['provider'] ?? 'bilibili'}:${m['id']}', '关注作者');
  final settings = Map<String, dynamic>.from(current['settings'] as Map);
  for (final entry in (incoming['settings'] as Map).entries) {
    if (settings.containsKey(entry.key) &&
        !_equal(settings[entry.key], entry.value)) {
      conflicts.add('偏好：${entry.key as String}');
    } else {
      settings[entry.key as String] = entry.value;
    }
  }
  result['settings'] = settings;
  final links = _objects(current['syncLinks'] ?? []);
  final byId = {for (final l in links) l['id']: l};
  for (final l in _objects(incoming['syncLinks'] ?? [])) {
    List<Map<String, dynamic>> rebase(Object? rows) => _objects(rows)
        .map(
          (m) => <String, dynamic>{
            ...m,
            'memberId': merged.members[m['memberId']] ?? m['memberId'],
            'songId': merged.songs[m['songId']] ?? m['songId'],
            'versionId': merged.versions[m['versionId']] ?? m['versionId'],
            'pinnedAtLink': m['pinnedAtLink'] == null
                ? null
                : merged.versions[m['pinnedAtLink']] ?? m['pinnedAtLink'],
          },
        )
        .toList();
    final link = {
      ...l,
      'mappings': rebase(l['mappings']),
      'localBase': rebase(l['localBase']),
      'detachedMembers': _list(l['detachedMembers'])
          .map((id) => merged.members[id] ?? id)
          .toList(),
    };
    if (byId[link['id']] != null) {
      if (!_equal(byId[link['id']], link)) conflicts.add('关联身份：${link['id']}');
    } else if (links.any(
      (known) =>
          known['accountId'] == link['accountId'] &&
          (known['folderId'] == link['folderId'] ||
              known['targetId'] == link['targetId']),
    )) {
      conflicts.add('收藏夹或本地目标已有同账号关联：${link['folderTitle']}');
    } else {
      links.add(link);
      byId[link['id']] = link;
    }
  }
  result['syncLinks'] = links;
  if (conflicts.isEmpty) {
    try {
      validateBackupSyncLinks(links, merged.library);
    } on LibraryException catch (failure) {
      conflicts.add(failure.message);
    }
  }
  return (result, conflicts);
}
