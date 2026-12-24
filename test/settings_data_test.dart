import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/backup.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/favorite_sync.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/data/maintenance_models.dart';
import 'package:bilimusic/data/models.dart';
import 'package:bilimusic/data/search_policy.dart';
import 'package:bilimusic/data/settings.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/validation/favorite_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _StopFailure extends TestEngine {
  bool fail = true;
  @override
  Future<void> stop() async {
    if (fail) {
      fail = false;
      throw StateError('stop failed');
    }
    await super.stop();
  }
}

void main() {
  late Directory runtime;
  late LibraryStore store;
  setUp(() {
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    runtime = root.createTempSync('batch5-data-');
    store = LibraryStore.open(p.join(runtime.path, 'library.sqlite3'));
  });
  tearDown(() => store.close());

  test('D01 清队列后事务中断完整回滚，追加保留队列，替换阻止旧窗口写回', () async {
    store.setPreference('quality', 'dataSaver');
    final backup = await store.exportBackup();
    store.setPreference('quality', 'automatic');
    final oldEpoch = store.queueEpoch;
    final queue = {
      'version': 1,
      'items': [
        {'id': 'old'},
      ],
    };
    store.saveQueueIfCurrent(oldEpoch, queue);
    store.createPlaylist('原歌单');
    final plan = await store.previewImport(backup, replace: true);
    store.db.execute("""CREATE TRIGGER fail_import BEFORE INSERT ON preferences
      WHEN new.key='quality' BEGIN SELECT RAISE(ABORT, 'injected'); END""");
    await expectLater(
      store.commitImport(plan),
      throwsA(predicate<Object>((e) => e.toString().contains('injected'))),
    );
    store.db.execute('DROP TRIGGER fail_import');
    expect(store.queueEpoch, oldEpoch);
    expect(store.playlists().single.name, '原歌单');
    store.invalidatePreferences();
    expect(store.preference('quality', ''), 'automatic');
    expect(store.preference<Object?>('queue', null), queue);
    final conflict = await store.previewImport(backup, replace: false);
    expect(conflict.canCommit, isFalse);
    expect(conflict.conflicts, hasLength(1));
    final compatible = await store.exportBackup(legacy: true);
    await store.commitImport(
      await store.previewImport(compatible, replace: false),
    );
    expect(store.preference<Object?>('queue', null), queue);
    expect(store.queueEpoch, oldEpoch);
    await store.commitImport(await store.previewImport(backup, replace: true));
    store.saveQueueIfCurrent(oldEpoch, queue);
    final reopened = LibraryStore.open(store.filePath);
    try {
      expect(reopened.preference<Object?>('queue', null), isNull);
      expect(reopened.preference('quality', ''), 'dataSaver');
      expect(reopened.playlists(), isEmpty);
      expect(reopened.queueEpoch, oldEpoch + 1);
    } finally {
      reopened.close();
    }
  });

  test('D01 旧取源迟到与停止失败只需重载，不能二次提交', () async {
    final lib = LibraryStore.open(store.filePath);
    final resolver = TestResolver();
    final engine = _StopFailure();
    final pc = PlaybackController(
      engine: engine,
      resolver: resolver,
      library: lib,
    );
    final app = AppState(
      library: lib,
      playback: pc,
      source: BilibiliClient(),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: runtime.path,
    );
    addTearDown(() async {
      await app.shutdown(persistQueue: false);
      pc.dispose();
      app.dispose();
    });
    pc.setQuality(AudioQuality.dataSaver);
    final originalDiscovery = app.discoveryConfig;
    app.setDiscoveryConfig(originalDiscovery.copyWith(chartsEnabled: false));
    app.setPreference(
      'searchConfig',
      const SearchConfig(filterByDefault: false).toJson(),
    );
    app.setPreference('lyricsFontSize', 34);
    final backup = await lib.exportBackup();
    pc.setQuality(AudioQuality.automatic);
    app.setDiscoveryConfig(originalDiscovery);
    app.setPreference('searchConfig', const SearchConfig().toJson());
    app.setPreference('lyricsFontSize', 24);
    app.previewFontSize(30);
    expect(app.searchShowAll, isFalse);
    expect(app.lyricsFontSize, 30);
    app.page = AppPage.charts;
    const b = PlaybackItem(title: 'B');
    await pc.playItems([const PlaybackItem(title: 'A'), b]);
    app.saveQueue();
    final gate = resolver.gates['B'] = Completer<AudioLease>();
    final pending = pc.select(pc.queue.items.last.id, play: true);
    final preview = await lib.previewImport(backup, replace: true);
    final committing = app.importBackup(preview);
    await expectLater(
      app.importBackup(preview),
      throwsA(isA<LibraryException>()),
    );
    await committing;
    final revision = lib.revision;
    gate.complete(resolver.lease(b));
    expect(await pending, isFalse);
    expect(pc.queue.items, isEmpty);
    expect(app.needsImportReload, isTrue);
    expect(app.globalError, contains('已导入'));
    expect(pc.quality, AudioQuality.dataSaver);
    expect(app.page, AppPage.discover);
    expect(app.discoveryConfig.chartsEnabled, isFalse);
    expect(app.searchShowAll, isFalse);
    expect(app.lyricsFontSize, 34);
    expect(store.preference<Object?>('queue', null), isNull);
    await app.reloadAfterImport();
    expect(engine.active, isNull);
    expect(app.needsImportReload, isFalse);
    expect(lib.revision, revision);
    expect(engine.opened, ['A:30280']);
  });

  test('新资料默认与旧资料升级保留明确选项', () {
    expect(store.preference('closeToTray', false), false);
    expect(const WelcomeSettings().toJson()['desktopFocus'], {
      'x': 50.0,
      'y': 50.0,
    });
    store.db.execute("DELETE FROM meta WHERE key='settingsSchema'");
    store.close();
    store = LibraryStore.open(p.join(runtime.path, 'library.sqlite3'));
    expect(store.preference('closeToTray', false), true);
    store.setPreference('closeToTray', false);
    store.db.execute("DELETE FROM meta WHERE key='settingsSchema'");
    store.close();
    store = LibraryStore.open(p.join(runtime.path, 'library.sqlite3'));
    expect(store.preference('closeToTray', true), false);
  });
  test('自动深色使用系统深色或18至6点，边界小时明确', () {
    expect(automaticDark(DateTime(2026, 11, 22, 6), false), false);
    expect(automaticDark(DateTime(2026, 11, 22, 18), false), true);
    expect(automaticDark(DateTime(2026, 11, 22, 5, 59), false), true);
    expect(automaticDark(DateTime(2026, 11, 22, 12), true), true);
  });
  test('设置无效输入、陈旧草稿及SQLite保存失败保留原值', () {
    for (final pair in [
      ('palette', 'unknown'),
      ('closeToTray', 'yes'),
      ('resumePlaybackEnabled', 'yes'),
      ('resumePlaybackThresholdSeconds', -1),
      ('resumePlaybackThresholdSeconds', 301),
      ('resumePlaybackThresholdSeconds', 10.5),
      ('playbackPositions', 'invalid'),
      ('lyricsFontSize', double.nan),
      ('floatingTextColor', -1),
      ('welcome', {'background': 'custom'}),
    ]) {
      final revision = store.revision;
      expect(
        () => store.setPreference(pair.$1, pair.$2),
        throwsA(isA<LibraryException>()),
      );
      expect(store.revision, revision);
    }
    final draft = const WelcomeSettings().copyWith(shade: 20).toJson();
    store.comparePreference('welcome', null, draft);
    expect(
      () => store.comparePreference(
        'welcome',
        null,
        const WelcomeSettings().toJson(),
      ),
      throwsA(isA<LibraryException>()),
    );
    store.db.execute('PRAGMA query_only = ON');
    expect(
      () => store.comparePreference(
        'welcome',
        draft,
        const WelcomeSettings().toJson(),
      ),
      throwsException,
    );
    expect(store.preference<Map<String, dynamic>>('welcome', {})['shade'], 20);
    store.db.execute('PRAGMA query_only = OFF');
  });
  test('完整备份携带欢迎页与便携偏好，私有临时状态不导出', () async {
    store.setPreference(
      'welcome',
      const WelcomeSettings().copyWith(shade: 15).toJson(),
    );
    store.setPreference('palette', 'mint');
    store.setPreference('resumePlaybackEnabled', false);
    store.setPreference('resumePlaybackThresholdSeconds', 45);
    store.setPreference('queue', {'private': 'local-only'});
    store.setPreference('playbackPositions', {
      'version': 1,
      'items': {
        'source:bilibili:BV1GJ411x7h7:1': {
          'positionMs': 35000,
          'durationMs': 180000,
          'updatedAt': 1,
        },
      },
    });
    store.setPreference('volume', 0.3);
    store.db.execute('INSERT INTO preferences VALUES (?, ?)', [
      'reduceMotion',
      'true',
    ]);
    final exported = await store.exportBackup();
    final settings = decodeBackup(exported)['settings'] as Map;
    expect(settings['welcome']['shade'], 15);
    expect(settings['palette'], 'mint');
    expect(settings['resumePlaybackEnabled'], false);
    expect(settings['resumePlaybackThresholdSeconds'], 45);
    for (final key in ['queue', 'playbackPositions', 'volume']) {
      expect(settings.containsKey(key), false);
    }
    final legacy = jsonDecode(exported) as Map;
    final legacySettings = legacy['settings'] as Map;
    expect(legacySettings.containsKey('reduceMotion'), isFalse);
    expect(legacySettings.containsKey('lyricsVisualMode'), isFalse);
    legacySettings['reduceMotion'] = true;
    legacySettings['lyricsVisualMode'] = 'ambient';
    final copy = LibraryStore.open(p.join(runtime.path, 'restore.sqlite3'));
    try {
      expect(copy.preference('palette', 'paper'), 'paper');
      await copy.commitImport(
        await copy.previewImport(jsonEncode(legacy), replace: true),
      );
      expect(copy.preference('palette', 'paper'), 'mint');
      expect(copy.preference('resumePlaybackEnabled', true), false);
      expect(copy.preference('resumePlaybackThresholdSeconds', 10), 45);
      expect(copy.preference('reduceMotion', false), isFalse);
      final reExported =
          decodeBackup(await copy.exportBackup())['settings'] as Map;
      expect(reExported.containsKey('lyricsVisualMode'), isFalse);
    } finally {
      copy.close();
    }
  });
  test('旧库缺少可选字段可往返，缺少关系必填项仍拒绝', () async {
    final song = store.saveSource(FavoriteFixture.entry(1), favorite: true);
    final list = store.createPlaylist('旧歌单');
    store.addMember(list, song.id);
    final legacy = jsonDecode(await store.exportBackup(legacy: true)) as Map;
    legacy.remove('catalogLinks');
    legacy.remove('redirects');
    legacy['songs'][0].remove('defaultVersionId');
    final preview = await store.previewImport(
      jsonEncode(legacy),
      replace: true,
    );
    expect(preview.canCommit, true);
    await store.commitImport(preview);
    expect(store.song(song.id)!.defaultVersionId, isNull);
    expect(store.members(list).single.songId, song.id);
    legacy.remove('versions');
    expect(
      () => decodeBackup(jsonEncode(legacy)),
      throwsA(isA<LibraryException>()),
    );
  });
  test('追加按确切来源重映射歌曲版本成员与目录，保留本地人工资料和默认', () async {
    final local = store.saveSource(FavoriteFixture.entry(1), favorite: true);
    store.saveSource(FavoriteFixture.entry(1, part: 2), targetSongId: local.id);
    final chosen = store
        .versionForRef(FavoriteFixture.entry(1, part: 2).ref)!
        .id;
    store.editSong(local.id, '本地人工歌名', ['我'], defaultVersionId: chosen);
    final incoming = LibraryStore.open(
      p.join(runtime.path, 'incoming.sqlite3'),
    );
    try {
      final remote = incoming.saveSource(
        FavoriteFixture.entry(1),
        favorite: true,
      );
      incoming.saveSource(
        FavoriteFixture.entry(1, part: 2),
        targetSongId: remote.id,
      );
      final list = incoming.createPlaylist('迁入歌单');
      incoming.addMember(
        list,
        remote.id,
        pinnedVersionId: incoming.versions(remote.id).first.id,
      );
      incoming.addMember(list, remote.id);
      incoming.linkCatalogue(
        const CatalogueSong(id: 'imported', provider: 'netease', title: '目录歌名'),
        remote.id,
      );
      final plan = await store.previewImport(
        await incoming.exportBackup(),
        replace: false,
      );
      expect(plan.conflicts, isEmpty);
      await store.commitImport(plan);
      expect(store.allSongs(), hasLength(1));
      expect(store.versions(local.id), hasLength(2));
      expect(store.favoriteSongs(), hasLength(1));
      expect(store.song(local.id)!.title, '本地人工歌名');
      expect(store.song(local.id)!.defaultVersionId, chosen);
      expect(store.members(list).map((m) => m.songId), [local.id, local.id]);
      expect(
        store.members(list).first.pinnedVersionId,
        store.versionForRef(FavoriteFixture.entry(1).ref)!.id,
      );
      expect(store.songForCatalogue('netease', 'imported')!.id, local.id);
      validateLibrarySnapshot(store.snapshot());
    } finally {
      incoming.close();
    }
  });
  test('incoming歌曲来源分属多首既有歌曲时整笔冲突，不自动合并', () async {
    store.saveSource(FavoriteFixture.entry(1));
    store.saveSource(FavoriteFixture.entry(2));
    final incoming = LibraryStore.open(
      p.join(runtime.path, 'conflict.sqlite3'),
    );
    try {
      final song = incoming.saveSource(FavoriteFixture.entry(1));
      incoming.saveSource(FavoriteFixture.entry(2), targetSongId: song.id);
      final before = jsonEncode(store.snapshot()),
          plan = await store.previewImport(
            await incoming.exportBackup(),
            replace: false,
          );
      expect(plan.canCommit, false);
      expect(plan.conflicts.any((c) => c.contains('分属多首')), true);
      await expectLater(
        store.commitImport(plan),
        throwsA(isA<LibraryException>()),
      );
      expect(jsonEncode(store.snapshot()), before);
    } finally {
      incoming.close();
    }
  });
  test('追加重映射收藏成员与关联版本，恢复后不会自动写入', () async {
    final local = store.saveSource(FavoriteFixture.entry(1), favorite: true);
    final incoming = LibraryStore.open(p.join(runtime.path, 'linked.sqlite3'));
    try {
      incoming.saveSource(FavoriteFixture.entry(1), favorite: true);
      final fixture = FavoriteFixture()..seed([1]);
      final sync = FavoriteSync(incoming, fixture);
      await sync.commit(
        await sync.preview(
          sync.draft(fixture.foldersById['501']!, 'system:favorites'),
        ),
      );
      await store.commitImport(
        await store.previewImport(
          await incoming.exportBackup(),
          replace: false,
        ),
      );
      final mapping =
          (store.syncLinks().single['mappings'] as List).single as Map;
      expect(mapping['songId'], local.id);
      expect(mapping['versionId'], store.versions(local.id).single.id);
      expect(mapping['memberId'], store.collectionRows().single.id);
      expect(store.syncLinks().single['state'], 'paused');
      expect(fixture.writes, isEmpty);
    } finally {
      incoming.close();
    }
  });
  test('提交拒绝修改过的有效预览和过期资料，不允许变更预览影响', () async {
    store.saveSource(FavoriteFixture.entry(1));
    final text = await store.exportBackup();
    final plan = await store.previewImport(text, replace: true),
        revision = store.revision;
    plan.document['library']['songs'][0]['title'] = '预览后偷偷改名';
    await expectLater(
      store.commitImport(plan),
      throwsA(isA<LibraryException>()),
    );
    expect(store.revision, revision);
  });
  test('合并两个已关联收藏保留目标贡献，取消预览不写入，旧基线继续可核对', () async {
    final first = store.saveSource(FavoriteFixture.entry(1), favorite: true);
    final second = store.saveSource(FavoriteFixture.entry(2), favorite: true);
    final remote = FavoriteFixture()..seed([1, 2]);
    final sync = FavoriteSync(store, remote);
    try {
      await sync.commit(
        await sync.preview(
          sync.draft(remote.foldersById['501']!, 'system:favorites'),
        ),
      );
      final original = jsonEncode(store.snapshot());
      final preview = store.previewMaintenance(
        MaintenanceAction('merge-songs', songId: first.id, targetId: second.id),
      );
      expect(jsonEncode(store.snapshot()), original);
      expect(preview.impact['mappings'], 1);
      expect(preview.impact['remoteRemovals'], hasLength(1));
      expect(remote.writes, isEmpty);
      store.commitMaintenance(preview);
      final backup = decodeBackup(await store.exportBackup());
      final link = (backup['syncLinks'] as List).single as Map;
      expect((link['mappings'] as List).single['bvid'], FavoriteFixture.bvs[1]);
      expect(link['localBase'], hasLength(2));
      expect(store.versions(second.id), hasLength(2));
      final next = await sync.preview(store.syncLinks().single);
      expect(next.operations.single['add'], false);
      expect(next.operations.single['bvid'], FavoriteFixture.bvs[0]);
      expect(remote.writes, isEmpty);
    } finally {
      await sync.close();
    }
  });
  test('维护预览回滚所有资料，提交移动保留歌词与成员但取消默认和固定', () {
    final one = store.saveSource(FavoriteFixture.entry(1), favorite: true),
        two = store.saveSource(FavoriteFixture.entry(2));
    final version = store.versions(one.id).single.id,
        list = store.createPlaylist('维护歌单');
    store.addMember(list, one.id, pinnedVersionId: version);
    store.saveLyrics(
      SavedLyrics(
        refKey: FavoriteFixture.entry(1).ref.key,
        text: '[00:01]保留歌词',
        offsetMs: 250,
      ),
    );
    final before = jsonEncode(store.snapshot()), revision = store.revision;
    final plan = store.previewMaintenance(
      MaintenanceAction('move-version', versionId: version, targetId: two.id),
    );
    expect(jsonEncode(store.snapshot()), before);
    expect(store.revision, revision);
    expect(plan.impact['pins'], 1);
    expect(plan.impact['defaults'], 1);
    store.commitMaintenance(plan);
    expect(store.song(one.id)!.defaultVersionId, isNull);
    expect(store.members(list).single.pinnedVersionId, isNull);
    expect(store.isFavorite(one.id), true);
    expect(store.lyrics(FavoriteFixture.entry(1).ref.key)!.offsetMs, 250);
  });
  test('明确不存在与暂时失败分别保存，清理只允许not-found', () async {
    store.saveSource(FavoriteFixture.entry(1));
    store.saveSource(FavoriteFixture.entry(2));
    final ids = [
      for (final n in [1, 2])
        store.versionForRef(FavoriteFixture.entry(n).ref)!.id,
    ];
    final result = await store.checkVersions(
      ids,
      enabled: (_) => true,
      cancelled: () => false,
      read: (ref) async {
        throw SourceException(
          ref == FavoriteFixture.entry(1).ref ? 'not-found' : 'upstream',
          '受控读取失败',
        );
      },
    );
    expect(result.unavailable, 1);
    expect(result.uncertain, 1);
    final uncertain = store.versionForRef(FavoriteFixture.entry(2).ref)!;
    expect(
      () => store.previewMaintenance(
        MaintenanceAction('clean-unavailable', versionIds: [uncertain.id]),
      ),
      throwsA(isA<LibraryException>()),
    );
    final missing = store.versionForRef(FavoriteFixture.entry(1).ref)!;
    store.commitMaintenance(
      store.previewMaintenance(
        MaintenanceAction('clean-unavailable', versionIds: [missing.id]),
      ),
    );
    expect(store.versionForRef(FavoriteFixture.entry(2).ref), isNotNull);
    expect(store.versionForRef(FavoriteFixture.entry(1).ref), isNull);
  });
  test('取消检查或读取期间并发编辑不写半次可用性结果', () async {
    final song = store.saveSource(FavoriteFixture.entry(1)),
        id = store.versions(store.allSongs().single.id).single.id;
    for (final change in ['cancel', 'edit']) {
      var cancelled = false;
      final gate = Completer<MediaEntry>();
      final before = store.version(id)!.data;
      final work = store.checkVersions(
        [id],
        enabled: (_) => true,
        cancelled: () => cancelled,
        read: (_) => gate.future,
      );
      final checked = expectLater(work, throwsA(isA<LibraryException>()));
      if (change == 'cancel') {
        cancelled = true;
      } else {
        store.renameSong(song.id, '并发人工编辑', ['我']);
      }
      gate.complete(FavoriteFixture.entry(1));
      await checked;
      expect(store.version(id)!.data, before);
    }
  });
  test('删除最后远端贡献只形成待预览记录，维护不调用远端', () async {
    final song = store.saveSource(FavoriteFixture.entry(1), favorite: true),
        fixture = FavoriteFixture()..seed([1]);
    final sync = FavoriteSync(store, fixture);
    await sync.commit(
      await sync.preview(
        sync.draft(fixture.foldersById['501']!, 'system:favorites'),
      ),
    );
    final id = store.versions(song.id).single.id,
        plan = store.previewMaintenance(
          MaintenanceAction('delete-version', versionId: id),
        );
    expect(plan.impact['remoteRemovals'], hasLength(1));
    store.commitMaintenance(plan);
    expect(fixture.writes, isEmpty);
    expect(store.syncLinks().single['maintenanceRemovals'], [
      FavoriteFixture.bvs[0],
    ]);
    decodeBackup(await store.exportBackup());
    expect(
      (await sync.preview(store.syncLinks().single)).operations.single['add'],
      false,
    );
  });

  test('歌曲封面编辑拒绝无法备份的地址并保留可导出的封面', () async {
    final song = store.saveSource(FavoriteFixture.entry(1));
    const cover = 'https://example.com/cover.png';
    store.editSong(song.id, song.title, song.artists, artwork: cover);
    for (final invalid in [
      '$cover?token=fixture',
      'https://audio.bilivideo.com/stream',
    ]) {
      final revision = store.revision;
      expect(
        () =>
            store.editSong(song.id, song.title, song.artists, artwork: invalid),
        throwsA(isA<LibraryException>()),
      );
      expect(store.revision, revision);
      expect(store.song(song.id)?.artwork, cover);
    }
    for (final legacy in [false, true]) {
      final library = decodeBackup(await store.exportBackup(legacy: legacy));
      expect(library['library']['songs'].single['artwork'], cover);
    }
  });

  test('备份预览拒绝损坏的内容类型和演唱者并保留旧备份缺省值', () async {
    final song = store.saveSource(FavoriteFixture.entry(1));
    final version = store.versions(song.id).single;
    store.labelVersion(version.id, '现场', 'live', performers: ['歌手']);
    final exported = await store.exportBackup();
    final revision = store.revision;
    for (final (collection, key, value) in [
      ('songs', 'contentKind', 42),
      ('songs', 'contentKind', 'invalid'),
      ('versions', 'performers', '歌手'),
      ('versions', 'performers', [42]),
    ]) {
      final document = jsonDecode(exported) as Map<String, dynamic>;
      document['library'][collection].single[key] = value;
      await expectLater(
        store.previewImport(jsonEncode(document), replace: true),
        throwsA(isA<LibraryException>()),
      );
    }
    expect(store.revision, revision);
    expect(store.version(version.id)?.performers, ['歌手']);

    final legacy = jsonDecode(exported) as Map<String, dynamic>;
    legacy['library']['songs'].single.remove('contentKind');
    legacy['library']['versions'].single.remove('performers');
    await store.commitImport(
      await store.previewImport(jsonEncode(legacy), replace: true),
    );
    expect(store.song(song.id)?.contentKind, 'single');
    expect(store.version(version.id)?.performers, isEmpty);
  });

  test('旧版备份包含已下线来源与旧偏好键时仍可导出与导入', () async {
    store.saveSource(FavoriteFixture.entry(1), favorite: true);
    store.saveSource(
      const MediaEntry(
        ref: SourceRef.youtube('dQw4w9WgXcQ'),
        title: '旧版未启用来源曲目',
        artists: ['测试歌手'],
      ),
      favorite: true,
    );
    store.setFollow(
      const Creator('UCuAXFkgsw1L7xaCfnd5JJOw', '旧版作者', provider: 'youtube'),
      true,
    );
    final exported = await store.exportBackup();
    final document = jsonDecode(exported) as Map<String, dynamic>;
    (document['settings'] as Map<String, dynamic>).addAll({
      'youtubeEnabled': true,
      'youtubeDisabledDisplay': 'hide',
      'youtubeMusicRegion': 'HK',
      'youtubeRecommendationConfig': {'count': 12},
      'palette': 'ocean',
    });
    final decoded = decodeBackup(jsonEncode(document));
    final settings = decoded['settings'] as Map;
    expect(settings['palette'], 'ocean');
    expect(settings.containsKey('youtubeEnabled'), false);
    expect(settings.containsKey('youtubeMusicRegion'), false);

    final copy = LibraryStore.open(p.join(runtime.path, 'legacy_yt.sqlite3'));
    try {
      await copy.commitImport(
        await copy.previewImport(jsonEncode(document), replace: true),
      );
      expect(copy.preference('palette', 'paper'), 'ocean');
      expect(copy.allSongs(), hasLength(2));
      expect(copy.follows(), hasLength(1));
    } finally {
      copy.close();
    }
  });
}
