import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'library_store.dart';
import 'models.dart';
import 'sync_models.dart';

abstract interface class FavoriteRemote {
  String? get accountId;
  int get generation;
  Future<void> verify(String accountId, CancelToken token);
  Future<List<FavoriteFolder>> folders(CancelToken token);
  Future<FavoriteSnapshot> read(String folderId, CancelToken token);
  Future<MediaEntry> metadata(SourceRef ref, CancelToken token);
  Future<void> change(String folderId, String aid, bool add, CancelToken token);
  Future<FavoriteFolder> create(String title, bool private, CancelToken token);
}

class BilibiliFavoriteRemote implements FavoriteRemote {
  BilibiliFavoriteRemote(
    this.source, {
    required this.currentAccount,
    required this.currentGeneration,
  });
  final BilibiliClient source;
  final String? Function() currentAccount;
  final int Function() currentGeneration;
  @override
  String? get accountId => currentAccount();
  @override
  int get generation => currentGeneration();
  @override
  Future<void> verify(String id, CancelToken token) async {
    final epoch = generation;
    if (id != accountId) {
      throw const SourceException('authentication', '请登录关联时使用的 B站账号');
    }
    final account = await source.account(cancelToken: token);
    if (token.isCancelled || generation != epoch) {
      throw const SourceException('cancelled', '账号已变化，旧操作已停止');
    }
    if (account?.id != id) {
      throw const SourceException('authentication', 'B站登录已失效，请重新扫码后核对关联');
    }
  }

  @override
  Future<List<FavoriteFolder>> folders(CancelToken token) =>
      source.favoriteFolders(accountId!, cancelToken: token);
  @override
  Future<FavoriteSnapshot> read(String folder, CancelToken token) =>
      source.favoriteSnapshot(
        folder,
        accountId: accountId,
        cancelToken: token,
        maxResources: 5000,
      );
  @override
  Future<MediaEntry> metadata(SourceRef ref, CancelToken token) =>
      source.metadata(ref, fresh: true, cancelToken: token);
  @override
  Future<void> change(String folder, String aid, bool add, CancelToken token) =>
      source.changeFavorite(
        aid,
        addFolder: add ? folder : null,
        removeFolder: add ? null : folder,
        cancelToken: token,
      );
  @override
  Future<FavoriteFolder> create(
    String title,
    bool private,
    CancelToken token,
  ) => source.createFavoriteFolder(title, private: private, cancelToken: token);
}

List<Map<String, dynamic>> _maps(Object? value) => (value as List? ?? [])
    .map((v) => Map<String, dynamic>.from(v as Map))
    .toList();
Object? _canonicalSync(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonicalSync(value[key])};
  }
  if (value is List) return value.map(_canonicalSync).toList();
  return value;
}

bool sameSync(Object? a, Object? b) =>
    jsonEncode(_canonicalSync(a)) == jsonEncode(_canonicalSync(b));
List<Map<String, dynamic>> _scope(
  FavoriteSnapshot snapshot,
  List<Map<String, dynamic>> baseline,
) {
  if (!snapshot.complete) {
    throw const SourceException('incomplete', '远端分页尚未完整读取，未生成同步或删除差异');
  }
  final byAid = {for (final r in baseline) r['aid']: r['bvid']};
  final result = snapshot.resources
      .map(
        (r) => <String, dynamic>{
          'aid': r.aid,
          'bvid': r.bvid ?? byAid[r.aid],
          'title': r.title,
          'available': r.available,
          'video': r.video,
        },
      )
      .toList();
  if (result.length != snapshot.total ||
      result.map((r) => r['aid']).toSet().length != result.length) {
    throw const SourceException('incomplete', '远端数量或资源身份不一致，请重新读取');
  }
  return result;
}

List<Map<String, dynamic>> _scopeIdentity(List<Map<String, dynamic>> rows) {
  final result = rows
      .map((r) => {'aid': r['aid'], 'bvid': r['bvid'], 'video': r['video']})
      .toList();
  result.sort((a, b) => '${a['aid']}'.compareTo('${b['aid']}'));
  return result;
}

/// Remote effects are approved individually through a sealed preview. A durable
/// journal precedes the first POST; reconciliation only reads, never replays.
class FavoriteSync {
  FavoriteSync(this.library, this.remote, {this.onChanged});
  final LibraryStore library;
  final FavoriteRemote remote;
  final void Function()? onChanged;
  CancelToken? _token;
  bool busy = false;
  Completer<void>? _idle;
  Timer? _monitor;
  Future<void>? _inspection;
  bool _closed = false;
  int monitoringSuspended = 0;
  final _directPreviews = Expando<bool>('reviewed favorite writes');
  final observations = <String, Map<String, Object?>>{};

  Future<FavoriteWritePreview> previewFavoriteWrite(
    FavoriteFolder folder,
    List<MediaEntry> entries, {
    required bool add,
  }) => _run((token) async {
    if (library.hasUnresolvedRemoteWrites) {
      throw const LibraryException('请先只读核对上次收藏夹写入，再生成新的影响预览');
    }
    final account = remote.accountId;
    if (account == null) {
      throw const SourceException('authentication', '请先扫码登录 B站');
    }
    final epoch = remote.generation;
    await remote.verify(account, token);
    final folders = await remote.folders(token);
    _check(account, epoch, token);
    final owned = folders.where((item) => item.id == folder.id).firstOrNull;
    if (owned == null) {
      throw const SourceException('restricted', '这个收藏夹不在当前账号的自建收藏夹范围');
    }
    final before = _scope(await remote.read(folder.id, token), const []);
    final operations = <Map<String, dynamic>>[];
    final seen = <String>{};
    var unchanged = 0;
    for (final entry in entries) {
      _check(account, epoch, token);
      if (entry.ref.provider != 'bilibili') {
        throw const SourceException('unsupported', 'B站收藏夹仅接受确切 B站视频');
      }
      final full = await remote.metadata(entry.ref, token);
      if (full.ref.bvid != entry.ref.bvid ||
          full.ref.provider != 'bilibili' ||
          full.aid == null ||
          !RegExp(r'^[1-9]\d{0,19}$').hasMatch(full.aid!)) {
        throw const SourceException('upstream', '收藏夹资源与确切视频身份不一致');
      }
      if (!seen.add(full.aid!)) continue;
      if (before.any((item) => item['aid'] == full.aid) == add) {
        unchanged++;
        continue;
      }
      operations.add({
        'aid': full.aid,
        'bvid': full.ref.bvid,
        'title': full.title,
        'add': add,
      });
    }
    _check(account, epoch, token);
    if (operations.length > 500) throw const LibraryException('一次最多变更 500 个视频');
    final preview = FavoriteWritePreview({
      'accountId': account,
      'generation': epoch,
      'folderId': owned.id,
      'folderTitle': owned.title,
      'private': owned.private,
      'remoteBefore': before,
      'operations': operations,
      'unchanged': unchanged,
      'expiresAt': DateTime.now().millisecondsSinceEpoch + 300000,
    });
    _directPreviews[preview] = true;
    return preview;
  });

  Future<SyncResult> commitFavoriteWrite(FavoriteWritePreview preview) => _run((
    token,
  ) async {
    final plan = preview.plan;
    if (_directPreviews[preview] != true ||
        DateTime.now().millisecondsSinceEpoch > (plan['expiresAt'] as int)) {
      throw const LibraryException('收藏夹影响预览已失效，请重新预览并确认');
    }
    _directPreviews[preview] = false;
    if (library.hasUnresolvedRemoteWrites) {
      throw const LibraryException('先核对已发出的收藏夹写入，再执行新操作');
    }
    final account = plan['accountId'] as String,
        epoch = plan['generation'] as int;
    final folder = plan['folderId'] as String;
    _check(account, epoch, token);
    await remote.verify(account, token);
    if (!(await remote.folders(token)).any((item) => item.id == folder)) {
      throw const SourceException('restricted', '收藏夹权限已变化，未执行写入');
    }
    final before = _scope(await remote.read(folder, token), const []);
    _check(account, epoch, token);
    if (!sameSync(before, _maps(plan['remoteBefore']))) {
      throw const LibraryException('收藏夹在预览后变化，未执行写入，请重新预览');
    }
    final operations = preview.operations;
    if (operations.isEmpty) {
      return const SyncResult('ready', '所选视频已处于目标状态，无需远端写入');
    }
    final id = newId('favorite-write');
    final journal = <String, dynamic>{
      'id': id,
      'state': 'pending',
      'accountId': account,
      'folderId': folder,
      'folderTitle': plan['folderTitle'],
      'operations': operations,
      'startedAt': DateTime.now().millisecondsSinceEpoch,
    };
    library.saveFavoriteWrite(id, journal);
    var posted = 0;
    for (final op in operations) {
      try {
        _check(account, epoch, token);
        posted++;
        await remote.change(
          folder,
          op['aid'] as String,
          op['add'] as bool,
          token,
        );
      } catch (_) {
        break;
      }
    }
    journal['postedCount'] = posted;
    try {
      _check(account, epoch, token);
      final actual = _scope(await remote.read(folder, token), const []);
      _check(account, epoch, token);
      return _finishFavoriteWrite(journal, actual);
    } catch (_) {
      journal['state'] = 'unknown';
      library.saveFavoriteWrite(id, journal);
      return SyncResult(
        'unknown',
        '写入实际结果暂不能读取。原记录已保留；恢复后只核对，不自动重放。',
        remoteWrites: posted,
      );
    }
  });

  SyncResult _finishFavoriteWrite(
    Map<String, dynamic> journal,
    List<Map<String, dynamic>> actual,
  ) {
    final outcomes = _maps(journal['operations'])
        .map(
          (op) => {
            ...op,
            'applied':
                actual.any((item) => item['aid'] == op['aid']) == op['add'],
          },
        )
        .toList();
    journal.addAll({
      'state': 'checked',
      'checkedAt': DateTime.now().millisecondsSinceEpoch,
      'outcomes': outcomes,
    });
    library.saveFavoriteWrite(journal['id'] as String, journal);
    final applied = outcomes.where((op) => op['applied'] == true).length;
    return SyncResult(
      applied == outcomes.length ? 'ready' : 'review',
      '已完整只读核对「${journal['folderTitle']}」（FID ${journal['folderId']}）：$applied/${outcomes.length} 项处于确认的目标状态。未重放任何写入；后续变更须重新预览。',
      remoteWrites: journal['postedCount'] as int? ?? 0,
    );
  }

  Future<List<SyncResult>> reconcileFavoriteWrites() => _run((token) async {
    final pending = library.pendingFavoriteWrites();
    final results = <SyncResult>[];
    final account = remote.accountId;
    if (account == null) {
      throw const SourceException('authentication', '请先登录上次写入使用的 B站账号');
    }
    final epoch = remote.generation;
    await remote.verify(account, token);
    for (final journal in pending) {
      _check(account, epoch, token);
      if (journal['accountId'] != account) {
        throw const SourceException(
          'authentication',
          '待核对记录属于另一 B站账号，请登录原账号后核对',
        );
      }
      final actual = _scope(
        await remote.read(journal['folderId'] as String, token),
        const [],
      );
      _check(account, epoch, token);
      results.add(_finishFavoriteWrite(journal, actual));
    }
    return results;
  });
  void startMonitoring() {
    if (_closed || _monitor != null) return;
    _monitor = Timer.periodic(const Duration(minutes: 2), (_) {
      _inspection = inspectLinks();
    });
  }

  /// Background work reads only. Each remote mutation still needs a fresh
  /// concrete preview and the UI's explicit confirmation.
  Future<void> inspectLinks() async {
    if (_closed ||
        busy ||
        monitoringSuspended > 0 ||
        remote.accountId == null) {
      return;
    }
    final links = library
        .syncLinks()
        .where(
          (l) => l['state'] != 'paused' && l['accountId'] == remote.accountId,
        )
        .toList();
    for (final link in links) {
      if (_closed || busy || monitoringSuspended > 0) break;
      final id = link['id'] as String;
      try {
        if (link['pending'] != null || link['creation'] != null) {
          observations[id] = {'state': 'unknown', 'message': '请先核对上次写入或新建结果'};
          continue;
        }
        final next = await preview(link);
        if (_closed) break;
        observations[id] = {
          'state': next.conflicts.isNotEmpty
              ? 'conflict'
              : next.operations.isNotEmpty ||
                    next.localAdds > 0 ||
                    next.localRemoves > 0
              ? 'review'
              : 'ready',
          'checkedAt': DateTime.now().millisecondsSinceEpoch,
          'remoteWrites': next.operations.length,
          'localAdds': next.localAdds,
          'localRemoves': next.localRemoves,
          'conflicts': next.conflicts.length,
          'message': '后台只核对差异，写入前仍需预览确认',
        };
      } catch (failure) {
        if (_closed) break;
        observations[id] = {
          'state': 'review',
          'message': failure is SourceException ? failure.message : '$failure',
        };
      }
    }
    if (!_closed) onChanged?.call();
  }

  Future<void> close() async {
    _closed = true;
    _monitor?.cancel();
    cancel();
    await _inspection;
    await _idle?.future;
  }

  void cancel() => _token?.cancel();
  void _check(String account, int generation, CancelToken token) {
    if (token.isCancelled || remote.generation != generation) {
      throw const SourceException('cancelled', '同步已停止，原资料保留；已发出的写入须先核对');
    }
    if (remote.accountId != account) {
      throw const SourceException('authentication', '请登录关联时使用的 B站账号');
    }
  }

  Future<T> _run<T>(Future<T> Function(CancelToken) work) async {
    if (_closed) throw const LibraryException('关联操作已关闭');
    if (busy) throw const LibraryException('另一项关联操作正在进行');
    busy = true;
    _idle = Completer<void>();
    final token = _token = CancelToken();
    onChanged?.call();
    try {
      return await work(token);
    } finally {
      busy = false;
      _token = null;
      _idle!.complete();
      _idle = null;
      onChanged?.call();
    }
  }

  Map<String, dynamic> draft(
    FavoriteFolder folder,
    String targetId, {
    String direction = 'twoWay',
  }) {
    final account = remote.accountId;
    if (account == null) {
      throw const SourceException('authentication', '请先扫码登录 B站');
    }
    if (!['twoWay', 'pull', 'push'].contains(direction)) {
      throw const LibraryException('同步方向无效');
    }
    if (targetId != 'new') library.syncMembers(targetId);
    if (library.syncLinks().any(
      (l) =>
          l['accountId'] == account &&
          (l['folderId'] == folder.id || l['targetId'] == targetId),
    )) {
      throw const LibraryException('这个收藏夹或本地歌单已有同账号关联，请先查看原关联');
    }
    return {
      'id': newId('sync'),
      'provider': 'bilibili',
      'accountId': account,
      'folderId': folder.id,
      'folderTitle': folder.title,
      'targetId': targetId == 'new' ? newId('playlist-draft') : targetId,
      if (targetId == 'new') 'newTarget': true,
      'direction': direction,
      'state': 'review',
      'mappings': [],
      'localBase': [],
      'remoteBase': [],
      'detachedMembers': [],
      'maintenanceRemovals': [],
    };
  }

  Future<SyncPreview> preview(
    Map<String, dynamic> candidate, {
    Map<String, String> versionChoices = const {},
    Map<String, String> remoteParts = const {},
    Map<String, String> resolutions = const {},
  }) => _run((token) async {
    if (library.pendingFavoriteWrites().isNotEmpty) {
      throw const LibraryException('请先只读核对上次收藏夹写入，再预览关联');
    }
    final link = Map<String, dynamic>.from(
      jsonDecode(jsonEncode(candidate)) as Map,
    );
    final savedLink = library.syncLink(link['id'] as String);
    if (savedLink != null && !sameSync(savedLink, link)) {
      throw const LibraryException('关联在读取前已变化，请重读当前关联再预览');
    }
    if (link['pending'] != null || link['creation'] != null) {
      throw const LibraryException('先核对上次远端写入结果，再生成新预览');
    }
    if (link['state'] == 'paused') throw const LibraryException('请先恢复这个关联');
    final base = library.revision,
        epoch = remote.generation,
        account = link['accountId'] as String;
    _check(account, epoch, token);
    await remote.verify(account, token);
    _check(account, epoch, token);
    final previousRemote = _maps(link['remoteBase']);
    final scope = _scope(
      await remote.read(link['folderId'] as String, token),
      previousRemote,
    );
    _check(account, epoch, token);
    final remoteByBv = {
      for (final r in scope.where(
        (r) => r['video'] == true && r['bvid'] != null,
      ))
        r['bvid'] as String: r,
    };
    if (remoteByBv.length !=
        scope.where((r) => r['video'] == true && r['bvid'] != null).length) {
      throw const SourceException('upstream', '远端同一 BV 重复出现，未生成删除差异');
    }
    final oldMaps = _maps(link['mappings']),
        oldLocal = _maps(link['localBase']);
    final localMembers = link['newTarget'] == true
        ? <Map<String, dynamic>>[]
        : library.syncMembers(link['targetId'] as String);
    final memberIds = localMembers.map((m) => m['memberId']).toSet();
    if (versionChoices.keys.any((id) => !memberIds.contains(id))) {
      throw const LibraryException('映射选择包含已不存在的成员');
    }
    final oldByMember = {for (final m in oldMaps) m['memberId']: m};
    final ignored = (link['detachedMembers'] as List? ?? [])
        .cast<String>()
        .toSet();
    ignored.removeAll(versionChoices.keys);
    ignored.addAll(
      versionChoices.entries.where((e) => e.value.isEmpty).map((e) => e.key),
    );
    final projected = <Map<String, dynamic>>[],
        warnings = <String>[],
        conflicts = <Map<String, dynamic>>[];
    final changedPins = <String>{};
    for (final m in localMembers) {
      final id = m['memberId'] as String;
      if (ignored.contains(id)) continue;
      final old = oldByMember[id];
      final song = library.song(m['songId'] as String)!;
      final versionId =
          versionChoices[id] ??
          old?['versionId'] ??
          m['pinnedVersionId'] ??
          song.defaultVersionId;
      final version = versionId == null
          ? null
          : library.version(versionId as String);
      if (version == null ||
          version.songId != song.id ||
          version.ref.provider != 'bilibili') {
        if (versionChoices.containsKey(id)) {
          throw const LibraryException('请选择这个成员所属歌曲的确切 B站版本');
        }
        warnings.add('「${song.title}」没有选定可关联的 B站版本，成员保持本地。');
        continue;
      }
      if (old != null &&
          versionChoices[id] == null &&
          old['pinnedAtLink'] != m['pinnedVersionId']) {
        changedPins.add(version.ref.bvid);
      }
      projected.add({
        'memberId': id,
        'songId': song.id,
        'versionId': version.id,
        'bvid': version.ref.bvid,
        'cid': version.ref.cid,
        'aid': old?['aid'],
        'title': song.title,
        'pinnedAtLink': m['pinnedVersionId'],
        'createdBySync':
            old?['createdBySync'] == true &&
            old?['songId'] == m['songId'] &&
            old?['pinnedAtLink'] == m['pinnedVersionId'],
      });
    }
    final beforeBvs = previousRemote
        .where((r) => r['video'] == true)
        .map((r) => r['bvid'])
        .whereType<String>()
        .toSet();
    final localBvs = projected.map((m) => m['bvid'] as String).toSet();
    final allBvs = {
      ...beforeBvs,
      ...localBvs,
      ...remoteByBv.keys,
      ...(link['maintenanceRemovals'] as List? ?? []).cast<String>(),
    };
    final imports = <Map<String, dynamic>>[],
        removes = <String>{},
        detached = {...ignored};
    final importedFavoriteSongs = <String>{};
    final operations = <Map<String, dynamic>>[], frozen = <String>{};
    final details = <String, Future<MediaEntry>>{};
    Future<MediaEntry> metadata(String bv) =>
        details.putIfAbsent(bv, () => remote.metadata(SourceRef(bv), token));
    List<String> composition(List<Map<String, dynamic>> rows, String bv) =>
        rows
            .where((m) => m['bvid'] == bv)
            .map((m) => '${m['memberId']}:${m['versionId']}')
            .toList()
          ..sort();
    void detach(String bv) {
      final contributions = <String, Map<String, dynamic>>{
        for (final m in projected.where((m) => m['bvid'] == bv))
          m['memberId'] as String: m,
        for (final m in oldMaps.where((m) => m['bvid'] == bv))
          m['memberId'] as String: m,
      };
      for (final m in contributions.values) {
        final live = library
            .syncMembers(link['targetId'] as String)
            .where((r) => r['memberId'] == m['memberId'])
            .firstOrNull;
        if (live == null) continue;
        if (m['createdBySync'] == true &&
            m['songId'] == live['songId'] &&
            m['pinnedAtLink'] == live['pinnedVersionId']) {
          removes.add(m['memberId'] as String);
        } else {
          detached.add(m['memberId'] as String);
        }
      }
      projected.removeWhere((m) => m['bvid'] == bv);
    }

    for (final bv in allBvs) {
      _check(account, epoch, token);
      final presentRemote = remoteByBv.containsKey(bv),
          presentLocal = localBvs.contains(bv);
      final priorMembers = composition(oldLocal, bv),
          nowMembers = composition(projected, bv);
      final localChanged = !sameSync(priorMembers, nowMembers);
      final remoteRemoved = beforeBvs.contains(bv) && !presentRemote;
      final localRemoved = priorMembers.isNotEmpty && !presentLocal;
      final choice = resolutions[bv];
      if (choice != null && !['local', 'remote', 'keep'].contains(choice)) {
        throw const LibraryException('冲突处理选项无效');
      }
      final direction = link['direction'] as String;
      if ((changedPins.contains(bv) ||
              direction == 'twoWay' &&
                  remoteRemoved &&
                  localChanged &&
                  presentLocal) &&
          choice == null) {
        conflicts.add({
          'bvid': bv,
          'title':
              projected.where((m) => m['bvid'] == bv).firstOrNull?['title'] ??
              bv,
          'reason': changedPins.contains(bv)
              ? '本地固定版本已变化，关联仍保留原确切版本。请选择版本后重新预览，或明确保留哪端贡献。'
              : '远端删除了这个 BV，同时本地成员发生变化。',
        });
        continue;
      }
      var pull = false, push = false, deleteRemote = false, unlinkLocal = false;
      if (choice == 'remote') {
        unlinkLocal = !presentRemote;
        pull = presentRemote && !presentLocal;
      } else if (choice == 'local' || choice == 'keep') {
        push = presentLocal && !presentRemote;
        deleteRemote = choice == 'local' && !presentLocal && presentRemote;
      } else if (direction == 'push') {
        push = presentLocal && !presentRemote;
        deleteRemote = !presentLocal && presentRemote;
      } else if (direction == 'pull') {
        pull = presentRemote && !presentLocal;
        unlinkLocal = remoteRemoved;
      } else if (remoteRemoved) {
        unlinkLocal = true;
      } else if (localRemoved ||
          (link['maintenanceRemovals'] as List? ?? []).contains(bv) &&
              !presentLocal) {
        deleteRemote = presentRemote;
      } else {
        pull = presentRemote && !presentLocal;
        push = presentLocal && !presentRemote;
      }
      if (remoteByBv[bv]?['available'] == false) {
        warnings.add('远端「${remoteByBv[bv]!['title']}」暂不可用，保留其资源身份及既有关联。');
        frozen.add(bv);
        continue;
      }
      if (unlinkLocal) detach(bv);
      if (deleteRemote) {
        final r = remoteByBv[bv]!;
        operations.add({
          'add': false,
          'bvid': bv,
          'aid': r['aid'],
          'title': r['title'],
        });
        detach(bv);
      }
      if (pull || push) {
        MediaEntry full;
        try {
          full = await metadata(bv);
        } on SourceException catch (failure) {
          if (failure.kind != 'not-found') rethrow;
          warnings.add('「$bv」明确不存在，本次不新增或清理它的关联。');
          frozen.add(bv);
          continue;
        }
        if (full.ref.bvid != bv ||
            full.ref.provider != 'bilibili' ||
            full.aid == null ||
            !RegExp(r'^[1-9]\d{0,19}$').hasMatch(full.aid!)) {
          throw const SourceException('upstream', '远端资源与视频身份不一致');
        }
        if (pull) {
          final part = remoteParts[bv] == null
              ? full
              : full.selectPart(remoteParts[bv]!, includeParts: false);
          if (link['targetId'] == 'system:favorites') {
            final known = library.versionForRef(part.ref);
            if (known != null) {
              final member = localMembers
                  .where((m) => m['songId'] == known.songId)
                  .firstOrNull;
              if (detached.contains(member?['memberId']) ||
                  projected.any((m) => m['songId'] == known.songId) ||
                  !importedFavoriteSongs.add(known.songId)) {
                warnings.add('「${part.title}」属于已有收藏歌曲，保留当前关联选择，未新增成员。');
                continue;
              }
            }
          }
          imports.add({
            'bvid': bv,
            'aid': full.aid,
            'entry': part.toJson(),
            'parts': (full.parts.isEmpty ? [full] : full.parts)
                .map((p) => p.toJson())
                .toList(),
          });
        }
        if (push) {
          operations.add({
            'add': true,
            'bvid': bv,
            'aid': full.aid,
            'title': projected.where((m) => m['bvid'] == bv).first['title'],
          });
          for (final m in projected.where((m) => m['bvid'] == bv)) {
            m['aid'] = full.aid;
          }
        }
      }
      if (presentRemote) {
        for (final m in projected.where((m) => m['bvid'] == bv)) {
          m['aid'] = remoteByBv[bv]!['aid'];
        }
      }
    }
    for (final r in scope.where(
      (r) => r['bvid'] == null || r['video'] != true,
    )) {
      warnings.add('远端资源 ${r['aid']}（${r['title']}）不在可同步视频范围，保留原资源。');
    }
    if (operations.length > 500 || imports.length > 500) {
      throw const LibraryException('一次关联操作最多变更 500 个视频，请拆分歌单后再预览');
    }
    _check(account, epoch, token);
    if (library.revision != base) {
      throw const LibraryException('资料在读取期间变化，请重新预览');
    }
    final expected = scope.map((r) => Map<String, dynamic>.from(r)).toList();
    for (final op in operations) {
      if (op['add'] == true) {
        expected.add({'aid': op['aid'], 'bvid': op['bvid'], 'video': true});
      } else {
        expected.removeWhere((r) => r['aid'] == op['aid']);
      }
    }
    return SyncPreview({
      'link': link,
      'revision': base,
      'generation': epoch,
      'expiresAt': DateTime.now().millisecondsSinceEpoch + 300000,
      'remoteBefore': scope,
      'remoteExpected': expected,
      'operations': operations,
      'imports': imports,
      'removeMembers': removes.toList(),
      'detachedMembers': detached.toList(),
      'mappings': projected,
      'localMembers': localMembers,
      'frozen': frozen.toList(),
      'conflicts': conflicts,
      'warnings': warnings,
    });
  });

  Future<SyncResult> commit(SyncPreview preview) => _run((token) async {
    if (library.pendingFavoriteWrites().isNotEmpty) {
      throw const LibraryException('请先只读核对上次收藏夹写入，再提交关联');
    }
    final plan = preview.plan;
    if (!preview.canCommit) throw const LibraryException('请先处理全部冲突并更新影响预览');
    if (library.revision != plan['revision'] ||
        DateTime.now().millisecondsSinceEpoch > (plan['expiresAt'] as int)) {
      throw const LibraryException('预览已过期或资料已变化，请重新预览');
    }
    final link = Map<String, dynamic>.from(plan['link'] as Map),
        account = link['accountId'] as String,
        epoch = plan['generation'] as int;
    _check(account, epoch, token);
    await remote.verify(account, token);
    final latest = _scope(
      await remote.read(link['folderId'] as String, token),
      _maps(plan['remoteBefore']),
    );
    _check(account, epoch, token);
    if (!sameSync(
          _scopeIdentity(latest),
          _scopeIdentity(_maps(plan['remoteBefore'])),
        ) ||
        !sameSync(
          {for (final r in latest) r['aid'] as String: r['available']},
          {
            for (final r in _maps(plan['remoteBefore']))
              r['aid'] as String: r['available'],
          },
        ) ||
        library.revision != plan['revision']) {
      throw const LibraryException('远端或本地在预览后变化，未执行写入，请重新预览');
    }
    final operations = preview.operations;
    if (operations.isEmpty) return _finish(plan, latest, library.revision);
    final journalId = newId('remote-write');
    link['pending'] = {
      'id': journalId,
      'plan': plan,
      'startedAt': DateTime.now().millisecondsSinceEpoch,
    };
    link['state'] = 'running';
    library.saveSyncLink(link['id'] as String, link);
    final expectedRevision = library.revision;
    Object? failure;
    for (final op in operations) {
      try {
        _check(account, epoch, token);
        await remote.change(
          link['folderId'] as String,
          op['aid'] as String,
          op['add'] as bool,
          token,
        );
      } catch (issue) {
        failure = issue;
        break;
      }
    }
    // Never retry a POST. Even a timeout can mean the server applied it.
    if (token.isCancelled ||
        remote.generation != epoch ||
        remote.accountId != account) {
      return _retainPending(link, 'unknown', '操作已停止；已发出的远端写入先核对，原本地资料保留。');
    }
    try {
      final actual = _scope(
        await remote.read(link['folderId'] as String, token),
        latest,
      );
      _check(account, epoch, token);
      if (sameSync(
            _scopeIdentity(actual),
            _scopeIdentity(_maps(plan['remoteExpected'])),
          ) &&
          library.revision == expectedRevision) {
        return _finish(
          plan,
          actual,
          expectedRevision,
          remoteWrites: operations.length,
        );
      }
      return _recordReadback(
        link,
        actual,
        failure == null
            ? '远端在写入期间变化或本地已编辑，请重新预览。'
            : '已核对写入实际结果，请审阅剩余差异后再确认；未重试写入。',
      );
    } catch (_) {
      return _retainPending(
        link,
        'unknown',
        '远端写入实际结果暂不能读取，原本地资料保留。恢复后只核对，不自动重试。',
      );
    }
  });

  SyncResult _retainPending(
    Map<String, dynamic> link,
    String state,
    String message,
  ) {
    final current = library.syncLink(link['id'] as String);
    if (current == null) throw const LibraryException('关联在写入期间已变化');
    if (current['state'] != 'paused') current['state'] = state;
    current['message'] = message;
    library.saveSyncLink(current['id'] as String, current);
    onChanged?.call();
    return SyncResult(state, message);
  }

  SyncResult _recordReadback(
    Map<String, dynamic> link,
    List<Map<String, dynamic>> scope,
    String message,
  ) {
    final current = library.syncLink(link['id'] as String)!;
    final pending = Map<String, dynamic>.from(current['pending'] as Map);
    final plan = Map<String, dynamic>.from(pending['plan'] as Map);
    current['lastWrite'] = {
      'id': pending['id'],
      'checkedAt': DateTime.now().millisecondsSinceEpoch,
      'outcomes': _maps(plan['operations'])
          .map(
            (op) => {
              ...op,
              'applied': scope.any((r) => r['aid'] == op['aid']) == op['add'],
            },
          )
          .toList(),
    };
    current.remove('pending');
    if (current['state'] != 'paused') current['state'] = 'review';
    current['message'] = message;
    library.saveSyncLink(current['id'] as String, current);
    onChanged?.call();
    return SyncResult('review', message);
  }

  Future<SyncResult> reconcile(String id) => _run((token) async {
    final link = library.syncLink(id);
    if (link == null || link['pending'] is! Map) {
      throw const LibraryException('这个关联没有待核对写入');
    }
    final account = link['accountId'] as String, epoch = remote.generation;
    _check(account, epoch, token);
    await remote.verify(account, token);
    final plan = Map<String, dynamic>.from(
      (link['pending'] as Map)['plan'] as Map,
    );
    final actual = _scope(
      await remote.read(link['folderId'] as String, token),
      _maps(plan['remoteBefore']),
    );
    _check(account, epoch, token);
    return _recordReadback(link, actual, '上次写入结果已核对，原本地编辑保留。请重新预览下一笔变更。');
  });

  SyncResult _finish(
    Map<String, dynamic> plan,
    List<Map<String, dynamic>> scope,
    int expected, {
    int remoteWrites = 0,
  }) {
    final link = Map<String, dynamic>.from(plan['link'] as Map);
    library.atomicSync(expected, () {
      if (link.remove('newTarget') == true) {
        link['targetId'] = library.createPlaylist(
          link['folderTitle'] as String,
        );
      }
      final mappings = _maps(plan['mappings']);
      for (final id in (plan['removeMembers'] as List).cast<String>()) {
        library.removeSyncMember(link['targetId'] as String, id);
      }
      for (final addition in _maps(plan['imports'])) {
        final entry = MediaEntry.fromJson(
          Map<String, dynamic>.from(addition['entry'] as Map),
        );
        final m = library.addSyncMember(link['targetId'] as String, entry);
        if (mappings.any((row) => row['memberId'] == m['memberId'])) continue;
        mappings.add({
          ...m,
          'bvid': entry.ref.bvid,
          'cid': entry.ref.cid,
          'aid': addition['aid'],
          'title': entry.title,
          'createdBySync': m['created'] == true,
        });
      }
      link.remove('pending');
      link['mappings'] = mappings;
      final frozen = (plan['frozen'] as List).cast<String>().toSet();
      link['localBase'] = [
        ...mappings.where((m) => !frozen.contains(m['bvid'])),
        ..._maps(link['localBase']).where((m) => frozen.contains(m['bvid'])),
      ];
      final previousRemote = _maps(link['remoteBase']);
      final priorFrozen = previousRemote
          .where((r) => frozen.contains(r['bvid']))
          .map((r) => r['bvid'])
          .toSet();
      link['remoteBase'] = [
        ...scope.where((r) => !priorFrozen.contains(r['bvid'])),
        ...previousRemote.where((r) => frozen.contains(r['bvid'])),
      ];
      link['detachedMembers'] = plan['detachedMembers'];
      link['maintenanceRemovals'] = (link['maintenanceRemovals'] as List? ?? [])
          .where(frozen.contains)
          .toList();
      link['state'] = (plan['warnings'] as List).isEmpty ? 'ready' : 'review';
      link['lastSyncedAt'] = DateTime.now().millisecondsSinceEpoch;
      link['message'] = '已核对并同步，本地人工资料与独立成员保留。';
      library.saveSyncLink(link['id'] as String, link);
    });
    onChanged?.call();
    return SyncResult(
      link['state'] as String,
      link['message'] as String,
      remoteWrites: remoteWrites,
      localAdds: (plan['imports'] as List).length,
      localRemoves: (plan['removeMembers'] as List).length,
    );
  }

  void setPaused(String id, bool paused) {
    cancel();
    final link = library.syncLink(id);
    if (link == null) throw const LibraryException('关联已不存在');
    link['state'] = paused
        ? 'paused'
        : link['pending'] != null || link['creation'] != null
        ? 'unknown'
        : 'review';
    library.saveSyncLink(id, link);
    onChanged?.call();
  }

  void unlink(String id) {
    final link = library.syncLink(id);
    if (link == null) return;
    if (busy || link['pending'] != null || link['creation'] != null) {
      throw const LibraryException('先核对已发出的远端操作，再解除关联');
    }
    library.removeSyncLink(id);
    onChanged?.call();
  }

  Future<SyncResult> createFolder({
    required String title,
    required bool private,
    required String targetId,
    String direction = 'twoWay',
  }) => _run((token) async {
    if (library.pendingFavoriteWrites().isNotEmpty) {
      throw const LibraryException('请先只读核对上次收藏夹写入，再新建收藏夹');
    }
    final name = title.trim();
    if (name.isEmpty || name.runes.length > 20) {
      throw const LibraryException('收藏夹名称应为 1–20 个字符');
    }
    if (!['twoWay', 'pull', 'push'].contains(direction)) {
      throw const LibraryException('同步方向无效');
    }
    final account = remote.accountId, epoch = remote.generation;
    if (account == null) {
      throw const SourceException('authentication', '请先扫码登录 B站');
    }
    final newTarget = targetId == 'new';
    if (!newTarget) library.syncMembers(targetId);
    if (library.syncLinks().any(
      (l) => l['accountId'] == account && l['targetId'] == targetId,
    )) {
      throw const LibraryException('本地目标已有同账号关联');
    }
    await remote.verify(account, token);
    final before = await remote.folders(token);
    _check(account, epoch, token);
    final id = newId('sync');
    final link = {
      'id': id,
      'provider': 'bilibili',
      'accountId': account,
      'direction': direction,
      'state': 'unknown',
      'mappings': [],
      'localBase': [],
      'remoteBase': [],
      'detachedMembers': [],
      'maintenanceRemovals': [],
      'creation': {
        'title': name,
        'private': private,
        'beforeIds': before.map((f) => f.id).toList(),
        'startedAt': DateTime.now().millisecondsSinceEpoch,
      },
    };
    library.atomicSync(library.revision, () {
      if (!newTarget) library.syncMembers(targetId);
      link['targetId'] = newTarget ? library.createPlaylist(name) : targetId;
      library.saveSyncLink(id, link);
    });
    try {
      final created = await remote.create(name, private, token);
      (link['creation'] as Map)['returnedId'] = created.id;
      library.saveSyncLink(id, link);
    } catch (_) {
      /* The only recovery is a read, including after a timeout. */
    }
    if (token.isCancelled || remote.generation != epoch) {
      return SyncResult('unknown', '新建请求已发出，请恢复后核对，未重复新建。');
    }
    return _recoverCreation(link, token);
  });
  Future<SyncResult> recoverCreation(String id, {String? selectedFolderId}) =>
      _run((token) async {
        final link = library.syncLink(id);
        if (link == null || link['creation'] is! Map) {
          throw const LibraryException('没有待核对的新建请求');
        }
        await remote.verify(link['accountId'] as String, token);
        return _recoverCreation(link, token, selected: selectedFolderId);
      });
  Future<SyncResult> _recoverCreation(
    Map<String, dynamic> link,
    CancelToken token, {
    String? selected,
  }) async {
    final epoch = remote.generation, creation = link['creation'] as Map;
    try {
      final folders = await remote.folders(token);
      _check(link['accountId'] as String, epoch, token);
      final matches = folders
          .where(
            (f) =>
                !(creation['beforeIds'] as List).contains(f.id) &&
                f.title == creation['title'] &&
                f.private == creation['private'],
          )
          .toList();
      final knownId = selected ?? creation['returnedId'];
      final chosen = knownId != null
          ? matches.where((f) => f.id == knownId).firstOrNull
          : matches.length == 1
          ? matches.single
          : null;
      if (chosen == null) {
        creation['candidates'] = matches
            .map((f) => {'id': f.id, 'title': f.title, 'private': f.private})
            .toList();
        link['state'] = 'unknown';
        link['message'] = matches.isEmpty
            ? '未找到可确认的新收藏夹；保留请求记录，不自动重试。'
            : '发现多个同名新收藏夹，请按具体身份选择实际结果。';
      } else {
        link.remove('creation');
        link['folderId'] = chosen.id;
        link['folderTitle'] = chosen.title;
        link['state'] = 'review';
        link['message'] = '新收藏夹已核对，尚未写入成员；请预览关联差异。';
      }
      library.saveSyncLink(link['id'] as String, link);
      onChanged?.call();
      return SyncResult(link['state'] as String, link['message'] as String);
    } catch (_) {
      link['state'] = 'unknown';
      link['message'] = '新建结果暂不能核对，请恢复网络／账号后读取，未重复新建。';
      library.saveSyncLink(link['id'] as String, link);
      return SyncResult('unknown', link['message'] as String);
    }
  }
}
