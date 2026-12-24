import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:bilimusic/data/backup.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/playback/resolver.dart';
import 'package:bilimusic/validation/library_benchmark.dart';

MediaEntry source(String cid, {String title = '测试歌曲'}) => MediaEntry(
  ref: SourceRef('BV1GJ411x7h7', cid: cid),
  title: title,
  artists: const ['测试歌手'],
  duration: const Duration(seconds: 90),
);

class _PreparedSource extends BilibiliClient {
  @override
  Future<PreparedAudio> prepare(
    SourceRef ref, {
    AudioQuality quality = AudioQuality.automatic,
    String? formatId,
    CancelToken? cancelToken,
    bool checkPrefix = false,
  }) async => PreparedAudio(
    source(ref.cid!),
    AudioTrack(
      id: formatId ?? '30280',
      codec: 'mp4a',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      url: 'https://cdn.example/audio',
    ),
    headers: const {},
  );
}

void main() {
  test('歌词采用与校准拒绝陈旧修订，保留另一分 P 及候选身份', () {
    final library = LibraryStore.open(':memory:');
    try {
      final key = source('1').ref.key;
      final other = source('2').ref.key;
      final original = SavedLyrics(
        refKey: key,
        text: '[00:01]原歌词',
        candidateId: 'picked',
        updatedAt: 1,
      );
      library.saveLyrics(original, compare: true);
      library.saveLyrics(
        SavedLyrics(refKey: other, text: '[00:01]另一 P', offsetMs: 250),
      );
      library.setLyricsOffset(key, 1250, expected: original, compare: true);
      expect(library.lyrics(key)!.candidateId, 'picked');
      expect(
        () => library.saveLyrics(
          SavedLyrics(refKey: key, text: '[00:01]迟到歌词'),
          expected: original,
          compare: true,
        ),
        throwsA(isA<LibraryException>()),
      );
      expect(library.lyrics(key)!.offsetMs, 1250);
      expect(library.lyrics(other)!.offsetMs, 250);
    } finally {
      library.close();
    }
  });
  late Directory runtime;
  late LibraryStore store;
  setUp(() {
    final base = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    runtime = base.createTempSync('library-');
    store = LibraryStore.open(p.join(runtime.path, 'library.sqlite3'));
  });
  tearDown(() {
    store.close();
  });

  test('歌单展示资料一次读取并保留重复成员各自的版本选择', () {
    final song = store.saveSource(source('1'), favorite: true);
    store.saveSource(source('2'), targetSongId: song.id);
    final versions = store.versions(song.id);
    final list = store.createPlaylist('夜航');
    store.addMember(list, song.id, pinnedVersionId: versions.first.id);
    store.addMember(list, song.id);
    store.setDefaultVersion(song.id, versions.last.id);
    final rows = store.collectionRows(playlistId: list);
    expect(rows, hasLength(2));
    expect(rows.map((row) => row.id).toSet(), hasLength(2));
    expect(rows.map((row) => row.chosenVersion!.entry!.ref.cid), ['1', '2']);
    expect(rows.map((row) => row.versionCount), [2, 2]);
    expect(rows.every((row) => row.favorite), isTrue);
    expect(rows.first.member!.pinnedVersionId, versions.first.id);
    store.removeMember(rows.last.id);
    expect(store.collectionRows(playlistId: list).single.id, rows.first.id);
    expect(store.collectionRows().single.member, isNull);
    expect(store.collectionRows().single.chosenVersion!.id, versions.last.id);
  });

  test('收藏拖排拒绝过期成员集合，保存顺序可重开并导出', () {
    store.saveSource(source('1', title: 'A'), favorite: true);
    store.saveSource(source('2', title: 'B'), favorite: true);
    final ids = store.collectionRows().map((row) => row.id).toList();
    final revision = store.revision;
    expect(
      () => store.reorderFavorites([ids.first, ids.first]),
      throwsA(isA<LibraryException>()),
    );
    expect(store.revision, revision);
    store.reorderFavorites(ids.reversed.toList());
    store.close();
    store = LibraryStore.open(p.join(runtime.path, 'library.sqlite3'));
    expect(store.collectionRows().map((row) => row.song.title), ['B', 'A']);
    final favorites = store.snapshot()['favorites'] as List;
    expect(favorites.map((row) => row['position']), [0, 1]);
    expect(store.favoriteCount, 2);
  });

  test('收藏浮点时间与缺省时间导入后可重开并读取', () async {
    store.saveSource(source('1', title: '有时间'), favorite: true);
    store.saveSource(source('2', title: '旧收藏'), favorite: true);
    final document = jsonDecode(await store.exportBackup()) as Map;
    final favorites = (document['library'] as Map)['favorites'] as List;
    favorites.first['addedAt'] = 1700000000000.0;
    (favorites.last as Map).remove('addedAt');
    final preview = await store.previewImport(
      jsonEncode(document),
      replace: true,
    );
    expect(preview.canCommit, isTrue);
    await store.commitImport(preview);
    store.close();
    store = LibraryStore.open(p.join(runtime.path, 'library.sqlite3'));
    final rows = store.collectionRows();
    expect(rows.map((row) => row.addedAt), [1700000000000, 0]);
    expect(rows.map((row) => row.song.title), ['有时间', '旧收藏']);
  });

  test('5,000 首性能样本完整且每条确切分 P 都可读取', () {
    seedBenchmarkLibrary(store);
    final rows = store.collectionRows(playlistId: benchmarkPlaylistId);
    expect(rows, hasLength(5000));
    expect(store.collectionRows(), hasLength(5000));
    expect(
      rows.map((row) => row.chosenVersion!.entry!.ref.key).toSet(),
      hasLength(5000),
    );
    expect(rows.last.song.title, '夜航 4999');
    expect(rows.last.chosenVersion!.entry!.ref.cid, '9704999');
  });

  test('重新取流保留当前来源，新播放使用修改后的默认版本', () async {
    final song = store.saveSource(source('1'));
    store.saveSource(source('2'), targetSongId: song.id);
    final original = store.versionForRef(source('1').ref)!;
    final replacement = store.versionForRef(source('2').ref)!;
    store.setDefaultVersion(song.id, original.id);
    final client = _PreparedSource();
    addTearDown(client.dispose);
    final resolver = DevicePlaybackResolver(client, store);
    final item = PlaybackItem(title: song.title, songId: song.id);
    final first = await resolver.resolve(item, quality: AudioQuality.automatic);
    store.setDefaultVersion(song.id, replacement.id);
    final refreshed = await resolver.resolve(
      item,
      quality: AudioQuality.automatic,
      exactEntry: first.entry,
      formatId: '30216',
    );
    final newPlay = await resolver.resolve(
      item,
      quality: AudioQuality.automatic,
    );

    expect(refreshed.entry?.ref, source('1').ref);
    expect(refreshed.item, item);
    expect(refreshed.track?.id, '30216');
    expect(newPlay.entry?.ref, source('2').ref);
  });

  test('确切分 P 去重，收藏与多版本使用歌曲身份', () {
    final one = store.saveSource(source('1'), favorite: true);
    expect(store.saveSource(source('1')).id, one.id);
    store.saveSource(source('2'), targetSongId: one.id);
    expect(store.versions(one.id), hasLength(2));
    expect(store.favoriteSongs(), hasLength(1));
    expect(
      () => store.saveSource(
        const MediaEntry(ref: SourceRef('BV1GJ411x7h7'), title: '无 cid'),
      ),
      throwsA(isA<LibraryException>()),
    );
    final another = store.saveSource(source('3'));
    expect(
      () => store.saveSource(source('1'), targetSongId: another.id),
      throwsA(isA<LibraryException>()),
    );
  });

  test('重复歌单成员可独立排序，固定版本优先关系不变', () {
    final song = store.saveSource(source('1'));
    final first = store.versions(song.id).single.id;
    store.saveSource(source('2'), targetSongId: song.id);
    final second = store.versions(song.id).last.id;
    final list = store.createPlaylist('夜晚');
    store.addMember(list, song.id, pinnedVersionId: first);
    store.addMember(list, song.id);
    final rows = store.members(list);
    store.setDefaultVersion(song.id, second);
    store.reorderMembers(list, rows.reversed.map((row) => row.id).toList());
    expect(store.members(list).last.pinnedVersionId, first);
    expect(store.members(list).first.pinnedVersionId, isNull);
    expect(
      () => store.reorderMembers(list, [rows.first.id, rows.first.id]),
      throwsA(isA<LibraryException>()),
    );
    expect(store.members(list).map((row) => row.position), [0, 1]);
  });

  test('整批重复拒绝回滚，不留下新增来源或半批成员', () {
    final song = store.saveSource(source('1'));
    final list = store.createPlaylist('歌单');
    store.addMember(list, song.id);
    final revision = store.revision;
    expect(
      () => store.addSources(
        [source('2'), source('1')],
        playlistId: list,
        duplicatePolicy: 'reject',
      ),
      throwsA(isA<LibraryException>()),
    );
    expect(store.versionForRef(source('2').ref), isNull);
    expect(store.members(list), hasLength(1));
    expect(store.revision, revision);
  });

  test('移动和合并保持收藏与成员，清除不属于歌曲的固定版本', () {
    final one = store.saveSource(source('1'), favorite: true);
    final moving = store.versions(one.id).single.id;
    store.saveSource(source('2'), targetSongId: one.id);
    final two = store.saveSource(source('3'));
    final list = store.createPlaylist('歌单');
    store.addMember(list, one.id, pinnedVersionId: moving);
    store.moveVersion(moving, two.id);
    expect(store.members(list).single.pinnedVersionId, isNull);
    expect(store.version(moving)?.songId, two.id);
    // Moving the selected default does not silently choose another version.
    expect(store.song(one.id)?.defaultVersionId, isNull);
    store.mergeSongs(one.id, two.id);
    expect(store.song(one.id), isNull);
    expect(store.isFavorite(two.id), isTrue);
    expect(store.members(list).single.songId, two.id);
    expect(validateLibrarySnapshot(store.snapshot())['songs'], hasLength(1));
  });

  test('完整与旧格式备份往返，实际数据库重开', () async {
    final song = store.saveSource(source('1'), favorite: true);
    final list = store.createPlaylist('夜晚');
    store.addMember(
      list,
      song.id,
      pinnedVersionId: store.versions(song.id).single.id,
    );
    store.saveLyrics(
      SavedLyrics(
        refKey: source('1').ref.key,
        text: '[00:01.00]你好',
        offsetMs: 250,
      ),
    );
    store.setFollow(const Creator('42', '音乐作者'), true);
    store.setPreference('palette', 'mint');
    store.setPreference('volume', 0.5);
    final backup = await store.exportBackup();
    final value = jsonDecode(backup) as Map;
    expect((value['settings'] as Map).containsKey('volume'), isFalse);
    final copy = LibraryStore.open(p.join(runtime.path, 'copy.sqlite3'));
    await copy.commitImport(await copy.previewImport(backup, replace: true));
    copy.close();
    final reopened = LibraryStore.open(p.join(runtime.path, 'copy.sqlite3'));
    expect(reopened.favoriteSongs().single.title, song.title);
    expect(
      reopened.members(list).single.pinnedVersionId,
      store.versions(song.id).single.id,
    );
    expect(reopened.lyrics(source('1').ref.key)?.offsetMs, 250);
    expect(reopened.follows().single.id, '42');
    expect(reopened.preference('palette', 'paper'), 'mint');
    reopened.close();
    expect(
      decodeBackup(await store.exportBackup(legacy: true))['legacy'],
      isTrue,
    );
  });

  test('歌词候选身份类型无效时拒绝追加与替换预览，保留原库', () async {
    final song = store.saveSource(source('1'), favorite: true);
    final lyric = SavedLyrics(
      refKey: source('1').ref.key,
      text: '[00:00]原歌词',
      candidateId: 'picked',
    );
    store.saveLyrics(lyric);
    final document = jsonDecode(await store.exportBackup()) as Map;
    final incoming = (document['lyrics'] as List).single as Map;
    final revision = store.revision;

    for (final invalid in [
      123,
      true,
      ['picked'],
      {'id': 'picked'},
    ]) {
      incoming['candidateId'] = invalid;
      for (final replace in [false, true]) {
        await expectLater(
          store.previewImport(jsonEncode(document), replace: replace),
          throwsA(isA<LibraryException>()),
        );
      }
    }
    expect(store.revision, revision);
    expect(store.lyrics(lyric.refKey)!.toJson(), lyric.toJson());
    expect(store.favoriteSongs().single.id, song.id);
  });

  test('提交时重验歌词候选身份，拒绝修改后的预览且保留原库', () async {
    final song = store.saveSource(source('1'), favorite: true);
    final lyric = SavedLyrics(
      refKey: source('1').ref.key,
      text: '[00:00]原歌词',
      candidateId: 'picked',
    );
    store.saveLyrics(lyric);
    final backup = await store.exportBackup();
    final revision = store.revision;

    for (final replace in [false, true]) {
      final preview = await store.previewImport(backup, replace: replace);
      expect(preview.canCommit, isTrue);
      final incoming = (preview.document['lyrics'] as List).single as Map;
      incoming['candidateId'] = 123;
      await expectLater(
        store.commitImport(preview),
        throwsA(isA<LibraryException>()),
      );
      expect(store.revision, revision);
      expect(store.lyrics(lyric.refKey)!.toJson(), lyric.toJson());
      expect(store.favoriteSongs().single.id, song.id);
    }
  });

  test('歌词候选身份缺省、空值与字符串导入后可重开读取', () async {
    final lyrics = [
      SavedLyrics(refKey: source('1').ref.key, text: '[00:00]旧格式歌词'),
      SavedLyrics(refKey: source('2').ref.key, text: '[00:00]无候选歌词'),
      SavedLyrics(
        refKey: source('3').ref.key,
        text: '[00:00]已选候选歌词',
        provider: '网易云',
        candidateId: 'picked',
      ),
    ];
    final document = jsonDecode(await store.exportBackup()) as Map;
    document['lyrics'] = lyrics.map((lyric) => lyric.toJson()).toList();
    document['lyrics'][1]['candidateId'] = null;
    final backup = jsonEncode(document);

    for (final replace in [false, true]) {
      final preview = await store.previewImport(backup, replace: replace);
      expect(preview.canCommit, isTrue);
      await store.commitImport(preview);
      store.close();
      store = LibraryStore.open(p.join(runtime.path, 'library.sqlite3'));
      for (final lyric in lyrics) {
        expect(store.lyrics(lyric.refKey)!.toJson(), lyric.toJson());
      }
    }
  });

  test('关注资料字段类型无效时拒绝备份预览', () async {
    store.setFollow(const Creator('42', '音乐作者'), true);
    final document = jsonDecode(await store.exportBackup()) as Map;
    final follow = (document['follows'] as List).single as Map;

    for (final (field, invalid) in [('fans', '100'), ('description', 42)]) {
      final original = follow[field];
      follow[field] = invalid;
      await expectLater(
        store.previewImport(jsonEncode(document), replace: true),
        throwsA(isA<LibraryException>()),
      );
      follow[field] = original;
    }
    expect(store.follows().single.id, '42');
  });

  test('追加冲突整笔不写，预览过期拒绝提交', () async {
    final song = store.saveSource(source('1'), favorite: true);
    final original = await store.exportBackup();
    store.renameSong(song.id, '手动改名', ['我']);
    final conflict = await store.previewImport(original, replace: false);
    expect(conflict.canCommit, isFalse);
    await expectLater(
      store.commitImport(conflict),
      throwsA(isA<LibraryException>()),
    );
    final preview = await store.previewImport(original, replace: true);
    store.createPlaylist('预览后的变化');
    await expectLater(
      store.commitImport(preview),
      throwsA(isA<LibraryException>()),
    );
    expect(store.song(song.id)?.title, '手动改名');
    expect(store.playlists().single.name, '预览后的变化');
    final settingsPreview = await store.previewImport(original, replace: true);
    store.setPreference('palette', 'ocean');
    await expectLater(
      store.commitImport(settingsPreview),
      throwsA(isA<LibraryException>()),
    );
  });

  test('凭据、临时 URL 与损坏成员被拒绝', () async {
    final song = store.saveSource(source('1'));
    final list = store.createPlaylist('歌单');
    store.addMember(list, song.id);
    final raw = await store.exportBackup();
    final private = jsonDecode(raw) as Map<String, dynamic>;
    private['settings']['cookie'] = 'secret';
    expect(
      () => decodeBackup(jsonEncode(private)),
      throwsA(isA<LibraryException>()),
    );
    final delivery = jsonDecode(raw) as Map<String, dynamic>;
    delivery['library']['versions'][0]['facts']['url'] =
        'https://test.bilivideo.com/audio.m4s?deadline=1';
    expect(
      () => decodeBackup(jsonEncode(delivery)),
      throwsA(isA<LibraryException>()),
    );
    final broken = jsonDecode(raw) as Map<String, dynamic>;
    broken['library']['playlists'][0]['entries'][0]['pinnedVersionId'] =
        'missing';
    expect(
      () => decodeBackup(jsonEncode(broken)),
      throwsA(isA<LibraryException>()),
    );
  });

  test('歌曲编辑原子提交，错误的默认版本不会留下半次改名', () {
    final one = store.saveSource(source('1'));
    final two = store.saveSource(source('2'));
    final revision = store.revision;
    expect(
      () => store.editSong(one.id, '不应保存', [
        '不应保存',
      ], defaultVersionId: store.versions(two.id).single.id),
      throwsA(isA<LibraryException>()),
    );
    expect(store.song(one.id)?.title, one.title);
    expect(store.revision, revision);
    final version = store.versions(one.id).single.id;
    store.editSong(one.id, '新歌名', ['新歌手'], defaultVersionId: version);
    expect(store.song(one.id)?.title, '新歌名');
    expect(store.song(one.id)?.defaultVersionId, version);
  });

  test('追加导入不会覆盖已有歌词、关注或偏好', () async {
    store.saveSource(source('1'));
    store.saveLyrics(
      SavedLyrics(
        refKey: source('1').ref.key,
        text: '[00:01.00]原歌词',
        offsetMs: 0,
      ),
    );
    store.setFollow(const Creator('42', '原作者'), true);
    store.setPreference('palette', 'mint');
    final backup = await store.exportBackup();
    store.saveLyrics(
      SavedLyrics(
        refKey: source('1').ref.key,
        text: '[00:01.00]本机改过的歌词',
        offsetMs: 200,
      ),
    );
    store.setFollow(const Creator('42', '本机作者'), true);
    store.setPreference('palette', 'paper');
    final preview = await store.previewImport(backup, replace: false);
    expect(preview.canCommit, isFalse);
    expect(preview.conflicts, hasLength(3));
    await expectLater(
      store.commitImport(preview),
      throwsA(isA<LibraryException>()),
    );
    expect(store.lyrics(source('1').ref.key)?.offsetMs, 200);
    expect(store.follows().single.name, '本机作者');
    expect(store.preference('palette', 'plum'), 'paper');
  });

  test('旧库收藏封面往返，错误的可迁移选项被拒绝', () async {
    const cover =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3l0AAAAASUVORK5CYII=';
    store.setPreference('desktopFavoritesCover', cover);
    final exported = await store.exportBackup();
    final document = decodeBackup(exported);
    expect((document['library'] as Map)['desktopFavoritesCover'], cover);
    final copy = LibraryStore.open(p.join(runtime.path, 'cover.sqlite'));
    try {
      await copy.commitImport(
        await copy.previewImport(exported, replace: true),
      );
      expect(copy.snapshot()['desktopFavoritesCover'], cover);
    } finally {
      copy.close();
    }
    final broken = jsonDecode(exported) as Map;
    broken['settings']['lyricsFontSize'] = 'large';
    expect(
      () => decodeBackup(jsonEncode(broken)),
      throwsA(isA<LibraryException>()),
    );
  });
}
