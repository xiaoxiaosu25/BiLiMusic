import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/data/backup.dart';
import 'package:bilimusic/data/favorite_sync.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/validation/favorite_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

void main() {
  late LibraryStore store;
  late FavoriteFixture remote;
  late FavoriteSync sync;
  late String target, file;
  setUp(() {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    file = p.join(root.createTempSync('batch5-sync-').path, 'library.sqlite3');
    store = LibraryStore.open(file);
    remote = FavoriteFixture();
    sync = FavoriteSync(store, remote);
    target = store.createPlaylist('隔离双向歌单');
  });
  tearDown(() async {
    await sync.close();
    store.close();
  });
  LibrarySong add(int n, {int part = 1, bool pinned = false}) {
    final e = FavoriteFixture.entry(n, part: part),
        known = store.versionForRef(FavoriteFixture.entry(n).ref);
    final song = store.saveSource(e, targetSongId: known?.songId);
    store.addMember(
      target,
      song.id,
      pinnedVersionId: pinned ? store.versionForRef(e.ref)!.id : null,
    );
    return song;
  }

  Map<String, dynamic> draft({String direction = 'twoWay'}) =>
      sync.draft(remote.foldersById['501']!, target, direction: direction);
  Map<String, dynamic> getLink() => store.syncLinks().single;
  Future<void> attach({String direction = 'twoWay'}) async =>
      sync.commit(await sync.preview(draft(direction: direction)));

  test('同曲多个 BV 保留收藏的既选映射，完整备份与后续预览均有效', () async {
    final song = store.saveSource(FavoriteFixture.entry(1), favorite: true);
    final selected = store.versionForRef(FavoriteFixture.entry(1).ref)!.id;
    store.saveSource(FavoriteFixture.entry(2), targetSongId: song.id);
    remote.seed([1, 2]);
    final plan = await sync.preview(
      sync.draft(remote.foldersById['501']!, 'system:favorites'),
    );
    expect(plan.canCommit, true);
    expect(plan.localAdds, 0);
    expect(plan.warnings, isNotEmpty);
    await sync.commit(plan);
    expect(store.syncMembers('system:favorites'), hasLength(1));
    expect((getLink()['mappings'] as List).single['versionId'], selected);
    expect(getLink()['localBase'], hasLength(1));
    expect(decodeBackup(await store.exportBackup())['syncLinks'], hasLength(1));

    store.setDefaultVersion(
      song.id,
      store.versionForRef(FavoriteFixture.entry(2).ref)!.id,
    );
    final again = await sync.preview(getLink());
    expect(again.localAdds, 0);
    expect(again.operations, isEmpty);
    expect((again.plan['mappings'] as List).single['versionId'], selected);
    expect(remote.writes, isEmpty);
  });
  test('同曲两个已存 BV 首次拉入收藏只新增一个成员映射', () async {
    final song = store.saveSource(FavoriteFixture.entry(1));
    store.saveSource(FavoriteFixture.entry(2), targetSongId: song.id);
    remote.seed([1, 2]);
    final plan = await sync.preview(
      sync.draft(remote.foldersById['501']!, 'system:favorites'),
    );
    expect(plan.localAdds, 1);
    await sync.commit(plan);
    expect(store.syncMembers('system:favorites'), hasLength(1));
    expect(getLink()['mappings'], hasLength(1));
    expect(decodeBackup(await store.exportBackup())['syncLinks'], hasLength(1));
    expect((await sync.preview(getLink())).localAdds, 0);
    expect(remote.writes, isEmpty);
  });
  test('删除关联歌单原子解除其关联，其他歌单和远端内容保留且可备份', () async {
    add(1);
    remote.seed([1]);
    await attach();
    final other = store.createPlaylist('另一个歌单');
    store.saveSyncLink('sync-other', {
      ...getLink(),
      'id': 'sync-other',
      'targetId': other,
      'folderId': '502',
      'mappings': [],
      'localBase': [],
    });
    final revision = store.revision;
    store.deletePlaylist(target);
    expect(store.revision, revision + 1);
    expect(store.playlists().single.id, other);
    expect(store.syncLinks().single['id'], 'sync-other');
    expect(store.members(target), isEmpty);
    expect(remote.resources['501'], hasLength(1));
    expect(remote.writes, isEmpty);
    expect(decodeBackup(await store.exportBackup())['syncLinks'], hasLength(1));
  });
  test('新建收藏夹结果未核对时禁止删除本地歌单并保留恢复记录', () async {
    remote.failAfterCreate = true;
    remote.createCopies = 2;
    await sync.createFolder(title: '待核对夹具', private: true, targetId: target);
    final before = jsonEncode(store.syncLinks()), revision = store.revision;
    expect(
      () => store.deletePlaylist(target),
      throwsA(isA<LibraryException>()),
    );
    expect(store.playlists().single.id, target);
    expect(jsonEncode(store.syncLinks()), before);
    expect(store.revision, revision);
    await sync.recoverCreation(
      getLink()['id'] as String,
      selectedFolderId: '711',
    );
    store.deletePlaylist(target);
    expect(store.syncLinks(), isEmpty);
    expect(decodeBackup(await store.exportBackup())['syncLinks'], isEmpty);
  });

  test('首次双向预览无写入，重复成员和不同 cid 共同贡献一个 BV', () async {
    final song = add(1, pinned: true);
    add(1, part: 2, pinned: true);
    remote.seed([2]);
    final base = store.revision, snapshot = jsonEncode(store.snapshot());
    final plan = await sync.preview(
      draft(),
      remoteParts: {FavoriteFixture.bvs[1]: '202'},
    );
    expect(plan.localAdds, 1);
    expect(plan.operations, hasLength(1));
    expect(plan.operations.single['aid'], '1');
    expect(store.revision, base);
    expect(jsonEncode(store.snapshot()), snapshot);
    expect(remote.writes, isEmpty);
    final result = await sync.commit(plan);
    expect(result.state, 'ready');
    expect(remote.writes, hasLength(1));
    expect(store.members(target), hasLength(3));
    expect(
      store.members(target).where((m) => m.songId == song.id),
      hasLength(2),
    );
    final mappings = getLink()['mappings'] as List;
    expect(mappings.map((m) => m['cid']), ['101', '102', '202']);
    expect(store.versions(song.id), hasLength(2));
    validateLibrarySnapshot(store.snapshot());
  });
  test('远端删除仅移除未改过的同步成员，独立成员脱离后不会重新推回', () async {
    add(1);
    remote.seed([1, 2]);
    await attach();
    remote.seed([]);
    final plan = await sync.preview(getLink());
    expect(plan.localRemoves, 1);
    expect(plan.preservedMembers, 1);
    expect(plan.operations, isEmpty);
    await sync.commit(plan);
    expect(store.members(target), hasLength(1));
    final again = await sync.preview(getLink());
    expect(again.localAdds, 0);
    expect(again.operations, isEmpty);
    expect(remote.writes, isEmpty);
    expect(getLink()['detachedMembers'], hasLength(1));
  });
  test('本地移除最后一个重复贡献时才预览远端删除', () async {
    add(1, pinned: true);
    add(1, part: 2, pinned: true);
    remote.seed([1]);
    await attach();
    store.removeMember(store.members(target).first.id);
    final first = await sync.preview(getLink());
    expect(first.operations, isEmpty);
    await sync.commit(first);
    store.removeMember(store.members(target).single.id);
    final last = await sync.preview(getLink());
    expect(last.operations.single['add'], false);
    expect(last.localAdds, 0);
    expect(remote.resources['501'], hasLength(1));
    await sync.commit(last);
    expect(remote.resources['501'], isEmpty);
  });
  test('默认版本变化不改既有映射，固定版本变化须明确处理', () async {
    final song = add(1);
    store.saveSource(FavoriteFixture.entry(1, part: 2), targetSongId: song.id);
    remote.seed([1]);
    await attach();
    final old = (getLink()['mappings'] as List).single['versionId'];
    final next = store.versionForRef(FavoriteFixture.entry(1, part: 2).ref)!.id;
    store.setDefaultVersion(song.id, next);
    final unchanged = await sync.preview(getLink());
    expect(unchanged.conflicts, isEmpty);
    expect((unchanged.plan['mappings'] as List).single['versionId'], old);
    store.pinMember(store.members(target).single.id, next);
    final conflict = await sync.preview(getLink());
    expect(conflict.canCommit, false);
    await expectLater(sync.commit(conflict), throwsA(isA<LibraryException>()));
    final resolved = await sync.preview(
      getLink(),
      versionChoices: {store.members(target).single.id: next},
    );
    expect(resolved.conflicts, isEmpty);
    await sync.commit(resolved);
    expect((getLink()['mappings'] as List).single['cid'], '102');
    expect(remote.writes, isEmpty);
  });
  test('远端删除同时本地新增贡献形成冲突，选择远端也保留新独立成员', () async {
    add(1);
    remote.seed([1]);
    await attach();
    add(1, part: 2, pinned: true);
    remote.seed([]);
    final conflict = await sync.preview(getLink());
    expect(conflict.conflicts, hasLength(1));
    final resolved = await sync.preview(
      getLink(),
      resolutions: {FavoriteFixture.bvs[0]: 'remote'},
    );
    expect(resolved.preservedMembers, 2);
    await sync.commit(resolved);
    expect(store.members(target), hasLength(2));
    expect((await sync.preview(getLink())).operations, isEmpty);
  });
  for (final problem in ['incomplete', 'network', 'account']) {
    test('完整快照或账号失败保留原库和关联：$problem', () async {
      add(1);
      remote.seed([1]);
      await attach();
      final before = jsonEncode(store.snapshot()),
          links = jsonEncode(store.syncLinks());
      if (problem == 'incomplete') remote.complete = false;
      if (problem == 'network') remote.failReads.add(remote.reads + 1);
      if (problem == 'account') remote.accountId = null;
      await expectLater(
        sync.preview(getLink()),
        throwsA(isA<SourceException>()),
      );
      expect(jsonEncode(store.snapshot()), before);
      expect(jsonEncode(store.syncLinks()), links);
      expect(remote.writes, isEmpty);
    });
  }
  test('取消或迟到元信息不得保存本地成员或开始写入', () async {
    remote.seed([1]);
    final gate = Completer<void>(), entered = Completer<void>();
    remote.onMetadata = (_, _) async {
      entered.complete();
      await gate.future;
    };
    final pending = sync.preview(draft());
    final checked = expectLater(pending, throwsA(isA<SourceException>()));
    await entered.future;
    sync.cancel();
    gate.complete();
    await checked;
    expect(store.members(target), isEmpty);
    expect(store.syncLinks(), isEmpty);
    expect(remote.writes, isEmpty);
  });
  test('预览后远端变化或账号代次变化拒绝写入', () async {
    add(1);
    final plan = await sync.preview(draft());
    remote.seed([2]);
    await expectLater(sync.commit(plan), throwsA(isA<LibraryException>()));
    expect(remote.writes, isEmpty);
    remote.seed([]);
    final next = await sync.preview(draft());
    remote.generation++;
    await expectLater(sync.commit(next), throwsA(isA<SourceException>()));
    expect(remote.writes, isEmpty);
  });
  test('写入超时但实际已生效，先读回确认且不重放 POST', () async {
    add(1);
    remote.failAfterWrite = true;
    final result = await sync.commit(await sync.preview(draft()));
    expect(result.state, 'ready');
    expect(remote.writes, hasLength(1));
    expect(remote.reads, 3);
    expect(getLink()['pending'], isNull);
    expect((await sync.preview(getLink())).operations, isEmpty);
    expect(remote.writes, hasLength(1));
  });
  test('部分写入只记录实际结果，下一笔重新预览未完成项', () async {
    add(1);
    add(2);
    remote.failAfterWrite = true;
    final result = await sync.commit(await sync.preview(draft()));
    expect(result.state, 'review');
    expect(remote.writes, hasLength(1));
    final outcomes = (getLink()['lastWrite'] as Map)['outcomes'] as List;
    expect(outcomes.map((o) => o['applied']), [true, false]);
    expect(getLink()['pending'], isNull);
    final remainder = await sync.preview(getLink());
    expect(remainder.operations, hasLength(1));
    expect(remainder.operations.single['aid'], '2');
    expect(remote.writes, hasLength(1));
    await sync.commit(remainder);
    expect(remote.writes, hasLength(2));
  });
  test('读回失败持久记录未知结果，重开后核对只读且禁止解除与替换', () async {
    add(1);
    final plan = await sync.preview(draft());
    remote.failReads.add(remote.reads + 2);
    final result = await sync.commit(plan);
    expect(result.state, 'unknown');
    expect(getLink()['pending'], isNotNull);
    expect(
      () => sync.unlink(getLink()['id'] as String),
      throwsA(isA<LibraryException>()),
    );
    final beforeDelete = jsonEncode(store.syncLinks()),
        revision = store.revision;
    expect(
      () => store.deletePlaylist(target),
      throwsA(isA<LibraryException>()),
    );
    expect(store.playlists().single.id, target);
    expect(store.members(target), hasLength(1));
    expect(jsonEncode(store.syncLinks()), beforeDelete);
    expect(store.revision, revision);
    final legacy = await store.exportBackup(legacy: true);
    await expectLater(
      store.previewImport(legacy, replace: true),
      throwsA(isA<LibraryException>()),
    );
    store.close();
    store = LibraryStore.open(file);
    sync = FavoriteSync(store, remote);
    expect(getLink()['pending'], isNotNull);
    await sync.reconcile(getLink()['id'] as String);
    expect(getLink()['pending'], isNull);
    expect(remote.writes, hasLength(1));
    await sync.commit(await sync.preview(getLink()));
    expect(remote.writes, hasLength(1));
  });
  test('写入期间本地编辑保持原资料，完成读回后仍需新预览', () async {
    final song = add(1);
    remote.seed([2]);
    remote.onWrite = (_, _) async {
      store.renameSong(song.id, '写入期间的人工编辑', ['我']);
    };
    final result = await sync.commit(await sync.preview(draft()));
    expect(result.state, 'review');
    expect(store.song(song.id)!.title, '写入期间的人工编辑');
    expect(store.members(target), hasLength(1));
    expect(store.versionForRef(FavoriteFixture.entry(2).ref), isNull);
    expect(getLink()['pending'], isNull);
  });
  test('暂停正在写入的关联保留暂停状态及待核对记录，恢复不重放', () async {
    add(1);
    final entered = Completer<void>(), release = Completer<void>();
    remote.onWrite = (_, _) async {
      entered.complete();
      await release.future;
    };
    final pending = sync.commit(await sync.preview(draft()));
    await entered.future;
    sync.setPaused(getLink()['id'] as String, true);
    release.complete();
    await pending;
    expect(getLink()['state'], 'paused');
    expect(getLink()['pending'], isNotNull);
    sync.setPaused(getLink()['id'] as String, false);
    expect(getLink()['state'], 'unknown');
    await sync.reconcile(getLink()['id'] as String);
    expect(remote.writes, hasLength(1));
  });
  test('不可用资源冻结基线，恢复后仍正确预览最后贡献删除', () async {
    add(1);
    remote.seed([1]);
    await attach();
    store.removeMember(store.members(target).single.id);
    remote.resources['501']!['1'] = FavoriteFixture.resource(
      1,
      available: false,
    );
    final frozen = await sync.preview(getLink());
    expect(frozen.operations, isEmpty);
    expect(frozen.warnings, isNotEmpty);
    await sync.commit(frozen);
    expect(getLink()['localBase'], hasLength(1));
    remote.resources['501']!['1'] = FavoriteFixture.resource(1);
    final recovered = await sync.preview(getLink());
    expect(recovered.operations.single['add'], false);
    expect(recovered.localAdds, 0);
  });
  test('新建超时同名多候选按确切 ID 恢复，不重复新建', () async {
    remote.failAfterCreate = true;
    remote.createCopies = 2;
    final result = await sync.createFolder(
      title: '新建隔离夹具',
      private: true,
      targetId: target,
    );
    expect(result.state, 'unknown');
    expect(remote.creates, 1);
    expect((getLink()['creation'] as Map)['candidates'], hasLength(2));
    await sync.recoverCreation(
      getLink()['id'] as String,
      selectedFolderId: '711',
    );
    expect(getLink()['folderId'], '711');
    expect(getLink()['creation'], isNull);
    expect(remote.creates, 1);
    expect(remote.writes, isEmpty);
  });
  test('新建私密收藏夹支持同名空歌单，未归因前保留关联目标', () async {
    remote.failAfterCreate = true;
    remote.createCopies = 2;
    final result = await sync.createFolder(
      title: '  隔离空收藏夹  ',
      private: true,
      targetId: 'new',
    );
    expect(result.state, 'unknown');
    final playlist = store.playlists().singleWhere((p) => p.id != target);
    expect(playlist.name, '隔离空收藏夹');
    expect(store.members(playlist.id), isEmpty);
    expect(getLink()['targetId'], playlist.id);
    expect(
      () => store.deletePlaylist(playlist.id),
      throwsA(isA<LibraryException>()),
    );
    await sync.recoverCreation(
      getLink()['id'] as String,
      selectedFolderId: '711',
    );
    expect(getLink()['state'], 'review');
    expect(getLink()['targetId'], playlist.id);
    expect((await sync.preview(getLink())).operations, isEmpty);
    expect(remote.creates, 1);
    expect(remote.writes, isEmpty);
  });
  test('完整备份保留关联映射并恢复为暂停，追加不暂停已有活动关联', () async {
    add(1, pinned: true);
    add(1, part: 2, pinned: true);
    remote.seed([1]);
    await attach();
    final text = await store.exportBackup(), backup = decodeBackup(text);
    expect(backup['version'], 2);
    expect((backup['syncLinks'] as List).single['state'], 'paused');
    await store.commitImport(await store.previewImport(text, replace: false));
    expect(getLink()['state'], 'ready');
    final copy = LibraryStore.open(p.join(p.dirname(file), 'restored.sqlite3'));
    try {
      await copy.commitImport(await copy.previewImport(text, replace: true));
      expect(copy.syncLinks().single['state'], 'paused');
      expect(
        (copy.syncLinks().single['mappings'] as List).map((m) => m['cid']),
        ['101', '102'],
      );
    } finally {
      copy.close();
    }
  });
  test('逐成员取消映射只在最后贡献解除时预览删除，原成员和固定版本保留', () async {
    add(1, pinned: true);
    add(1, part: 2, pinned: true);
    remote.seed([1]);
    await attach();
    final members = store.members(target);
    final partial = await sync.preview(
      getLink(),
      versionChoices: {members.first.id: ''},
    );
    expect(partial.operations, isEmpty);
    await sync.commit(partial);
    expect(getLink()['mappings'], hasLength(1));
    final last = await sync.preview(
      getLink(),
      versionChoices: {members.last.id: ''},
    );
    expect(last.operations.single['add'], false);
    expect(last.localRemoves, 0);
    await sync.commit(last);
    expect(store.members(target), hasLength(2));
    expect(
      store.members(target).map((m) => m.pinnedVersionId),
      members.map((m) => m.pinnedVersionId),
    );
  });
  test('按收藏夹新建本地歌单只在已预览事务提交后创建', () async {
    remote.seed([1, 2]);
    final before = store.playlists().length;
    final plan = await sync.preview(
      sync.draft(remote.foldersById['501']!, 'new'),
    );
    expect(store.playlists(), hasLength(before));
    expect(plan.localAdds, 2);
    await sync.commit(plan);
    expect(store.playlists(), hasLength(before + 1));
    expect(store.members(getLink()['targetId'] as String), hasLength(2));
    expect(getLink()['newTarget'], isNull);
    expect(remote.writes, isEmpty);
  });
  test('后台核对不提交写入，暂停与账号失效保持资料', () async {
    add(1);
    remote.seed([1]);
    await attach();
    add(2);
    final original = jsonEncode(store.snapshot()),
        writes = remote.writes.length;
    await sync.inspectLinks();
    expect(sync.observations[getLink()['id']]!['remoteWrites'], 1);
    expect(remote.writes, hasLength(writes));
    expect(jsonEncode(store.snapshot()), original);
    sync.setPaused(getLink()['id'] as String, true);
    final reads = remote.reads;
    await sync.inspectLinks();
    expect(remote.reads, reads);
    remote.accountId = null;
    await sync.inspectLinks();
    expect(jsonEncode(store.snapshot()), original);
  });
  test('退出等待在途写入结束，持久日记保留且不重放', () async {
    add(1);
    remote.seed([]);
    final plan = await sync.preview(draft());
    final gate = Completer<void>(), entered = Completer<void>();
    remote.onWrite = (_, _) {
      entered.complete();
      return gate.future;
    };
    final commit = sync.commit(plan);
    await entered.future;
    var closed = false;
    final closing = sync.close().then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, false);
    gate.complete();
    await commit;
    await closing;
    expect(getLink()['pending'], isNotNull);
    expect(remote.writes, hasLength(1));
  });
  test('本地删除后未知写入只读核对，备份保留墓碑且没有悬空成员映射', () async {
    add(1, pinned: true);
    add(2);
    remote.seed([1, 2]);
    await attach();
    final removed = store.members(target).last;
    store.removeMember(removed.id);
    expect(getLink()['mappings'], hasLength(1));
    expect(getLink()['localBase'], hasLength(2));
    final plan = await sync.preview(getLink());
    expect(plan.operations.single['add'], false);
    remote.failReads.add(remote.reads + 2);
    final result = await sync.commit(plan);
    expect(result.state, 'unknown');
    final writes = remote.writes.length;
    await sync.reconcile(getLink()['id'] as String);
    expect(remote.writes, hasLength(writes));
    final backup = decodeBackup(await store.exportBackup());
    final restored = (backup['syncLinks'] as List).single as Map;
    expect(restored['mappings'], hasLength(1));
    expect(restored['localBase'], hasLength(2));
    expect(restored['state'], 'paused');
    expect((await sync.preview(getLink())).operations, isEmpty);
  });
}
