import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/data/favorite_sync.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/data/sync_models.dart';
import 'package:bilimusic/validation/favorite_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

void main() {
  late LibraryStore store;
  late FavoriteFixture remote;
  late FavoriteSync sync;
  late String file;
  setUp(() {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    file = p.join(
      root.createTempSync('direct-favorite-').path,
      'library.sqlite3',
    );
    store = LibraryStore.open(file);
    remote = FavoriteFixture();
    sync = FavoriteSync(store, remote);
  });
  tearDown(() async {
    await sync.close();
    store.close();
  });
  Future<FavoriteWritePreview> preview({
    bool add = true,
    List<int> numbers = const [1],
  }) => sync.previewFavoriteWrite(
    remote.foldersById['501']!,
    numbers.map(FavoriteFixture.entry).toList(),
    add: add,
  );

  test('确切资源预览只读，多分 P 投影到一个 BV，已存在资源不重复写入', () async {
    remote.seed([2]);
    final before = jsonEncode(store.snapshot());
    final result = await sync.previewFavoriteWrite(remote.foldersById['501']!, [
      FavoriteFixture.entry(1),
      FavoriteFixture.entry(1, part: 2),
      FavoriteFixture.entry(2),
    ], add: true);
    expect(result.plan['accountId'], '42');
    expect(result.plan['folderId'], '501');
    expect(result.plan['private'], true);
    expect(result.operations, hasLength(1));
    expect(result.operations.single['aid'], '1');
    expect(result.operations.single['bvid'], FavoriteFixture.bvs.first);
    expect(result.operations.single['title'], FavoriteFixture.entry(1).title);
    expect(result.plan['unchanged'], 1);
    expect(remote.writes, isEmpty);
    expect(jsonEncode(store.snapshot()), before);
  });

  test('非自建收藏夹和不完整分页都拒绝生成写入预览', () async {
    await expectLater(
      sync.previewFavoriteWrite(const FavoriteFolder('999', '其他账号', 1), [
        FavoriteFixture.entry(1),
      ], add: true),
      throwsA(isA<SourceException>()),
    );
    remote.complete = false;
    await expectLater(preview(), throwsA(isA<SourceException>()));
    expect(remote.writes, isEmpty);
    expect(store.pendingFavoriteWrites(), isEmpty);
  });

  test('预览副本不能修改确认范围，伪造及重复提交均不写远端', () async {
    final result = await preview();
    result.plan['operations'] = [];
    await expectLater(
      sync.commitFavoriteWrite(FavoriteWritePreview(result.plan)),
      throwsA(isA<LibraryException>()),
    );
    expect(remote.writes, isEmpty);
    expect((await sync.commitFavoriteWrite(result)).state, 'ready');
    expect(remote.writes, hasLength(1));
    await expectLater(
      sync.commitFavoriteWrite(result),
      throwsA(isA<LibraryException>()),
    );
    expect(remote.writes, hasLength(1));
    expect(store.pendingFavoriteWrites(), isEmpty);
  });

  test('账号变化或预览后远端变化，提交前拒绝写入', () async {
    final accountPlan = await preview();
    remote.generation++;
    await expectLater(
      sync.commitFavoriteWrite(accountPlan),
      throwsA(isA<SourceException>()),
    );
    final contentPlan = await preview();
    remote.seed([2]);
    await expectLater(
      sync.commitFavoriteWrite(contentPlan),
      throwsA(isA<LibraryException>()),
    );
    expect(remote.writes, isEmpty);
  });

  test('直接移除只作用于确认的远端资源，本地成员和歌词保留', () async {
    remote.seed([1, 2]);
    final song = store.saveSource(FavoriteFixture.entry(1), favorite: true);
    final playlist = store.createPlaylist('保留重复成员');
    final version = store.versionForRef(FavoriteFixture.entry(1).ref)!.id;
    store.addMember(playlist, song.id, pinnedVersionId: version);
    store.addMember(playlist, song.id, pinnedVersionId: version);
    final ref = FavoriteFixture.entry(1).ref.key;
    const text = '[00:00]保留确切版本歌词\n[00:12]保留偏移';
    store.saveLyrics(SavedLyrics(refKey: ref, text: text, offsetMs: 250));
    final before = jsonEncode(store.snapshot());
    final result = await sync.commitFavoriteWrite(await preview(add: false));
    expect(result.state, 'ready');
    expect(remote.resources['501']!.keys, ['2']);
    expect(jsonEncode(store.snapshot()), before);
    expect(store.members(playlist), hasLength(2));
    expect(store.lyrics(ref)?.text, text);
    expect(store.lyrics(ref)?.offsetMs, 250);
  });

  test('写入超时且读回失败跨重开保留日志，核对只读且备份导入恢复保护', () async {
    final backup = await store.exportBackup();
    final selected = await preview();
    remote.failAfterWrite = true;
    remote.failReads.add(3);
    expect((await sync.commitFavoriteWrite(selected)).state, 'unknown');
    expect(store.pendingFavoriteWrites(), hasLength(1));
    expect(remote.writes, hasLength(1));
    await expectLater(store.exportBackup(), throwsA(isA<LibraryException>()));
    expect(await store.exportBackup(legacy: true), isNotEmpty);
    await expectLater(
      store.previewImport(backup, replace: true),
      throwsA(isA<LibraryException>()),
    );
    await expectLater(preview(), throwsA(isA<LibraryException>()));
    await sync.close();
    store.close();
    store = LibraryStore.open(file);
    sync = FavoriteSync(store, remote);
    expect(store.pendingFavoriteWrites(), hasLength(1));
    expect((await sync.reconcileFavoriteWrites()).single.state, 'ready');
    expect(remote.writes, hasLength(1));
    expect(store.pendingFavoriteWrites(), isEmpty);
    expect(await store.exportBackup(), isNotEmpty);
  });

  test('部分写入停止后完整读回实际状态，不自动补发下一项', () async {
    final result = await preview(numbers: [1, 2]);
    remote.failAfterWrite = true;
    final committed = await sync.commitFavoriteWrite(result);
    expect(committed.state, 'review');
    expect(remote.writes, hasLength(1));
    expect(remote.resources['501']!.keys, ['1']);
    expect(store.pendingFavoriteWrites(), isEmpty);
    expect((await preview(numbers: [1, 2])).operations.single['aid'], '2');
    expect(remote.writes, hasLength(1));
  });

  test('不完整读回保留未知状态，后续完整核对不会重放 POST', () async {
    final result = await preview();
    remote.onWrite = (_, _) async {
      remote.complete = false;
    };
    expect((await sync.commitFavoriteWrite(result)).state, 'unknown');
    await expectLater(
      sync.reconcileFavoriteWrites(),
      throwsA(isA<SourceException>()),
    );
    expect(store.pendingFavoriteWrites(), hasLength(1));
    remote.complete = true;
    await sync.reconcileFavoriteWrites();
    expect(store.pendingFavoriteWrites(), isEmpty);
    expect(remote.writes, hasLength(1));
  });

  test('持久日志写入失败时不发送远端请求', () async {
    final result = await preview();
    store.db.execute(
      "CREATE TRIGGER deny_favorite_journal BEFORE INSERT ON favorite_writes BEGIN SELECT RAISE(ABORT, 'isolated journal failure'); END",
    );
    await expectLater(
      sync.commitFavoriteWrite(result),
      throwsA(isA<Exception>()),
    );
    expect(remote.writes, isEmpty);
    expect(store.pendingFavoriteWrites(), isEmpty);
  });
}
