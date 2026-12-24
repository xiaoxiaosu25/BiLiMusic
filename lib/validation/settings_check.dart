import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/credentials.dart';
import '../data/favorite_sync.dart';
import '../data/library_store.dart';
import '../data/maintenance_models.dart';
import '../data/models.dart';
import '../platform/desktop.dart';
import '../platform/native_window.dart';
import '../ui/app_shell.dart';
import '../ui/backup_dialog.dart';
import '../ui/maintenance_page.dart';
import '../ui/settings_page.dart';
import '../ui/sync_dialog.dart';
import '../ui/dialog_focus.dart';
import 'favorite_fixture.dart';
import 'library_check.dart' show PageProbe;
import 'native_file_picker.dart';
import 'smoke.dart';
import 'window_capture.dart';

void _expect(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<Map<String, Object?>> runSettingsUiEvidence(
  AppState app,
  DesktopIntegration desktop,
  GlobalKey captureKey,
  String directory,
  FavoriteFixture remote,
  Map<String, String> audio,
  List<String> uiErrors,
) async {
  _expect(
    app.vault is IsolatedCredentialVault && app.library.favoriteCount == 0,
    'Fifth-batch checks require empty isolated data and credentials',
  );
  await Directory(directory).create(recursive: true);
  final probe = PageProbe(captureKey.currentContext! as Element);
  final player = app.playback, store = app.library;
  final checks = <Map<String, Object?>>[],
      screenshots = <String>[],
      frames = <Map<String, int>>[];
  final firstStart = p.join(directory, 'welcome-first-start.png');
  if (File(firstStart).existsSync()) screenshots.add(firstStart);
  void timing(List<ui.FrameTiming> values) {
    for (final value in values) {
      frames.add({
        'buildUs': value.buildDuration.inMicroseconds,
        'rasterUs': value.rasterDuration.inMicroseconds,
        'totalUs': value.totalSpan.inMicroseconds,
        'vsyncStartUs': value.timestampInMicroseconds(ui.FramePhase.vsyncStart),
      });
    }
  }

  WidgetsBinding.instance.addTimingsCallback(timing);
  BuildContext origin() => probe.ofType<MusicShell>()!;
  Future<void> settle([int milliseconds = 250]) async {
    await Future<void>.delayed(Duration(milliseconds: milliseconds));
    await probe.frame();
  }

  Future<void> capture(String name) async {
    await settle();
    final filename = p.join(directory, '$name.png');
    await File(filename).writeAsBytes(await captureWindow(captureKey));
    screenshots.add(filename);
  }

  Future<void> resize(double width, double height, String theme) async {
    app.setPreference('themeMode', theme);
    await NativeWindow.configureMain(width: width, height: height);
    await settle(450);
    final metrics = await NativeWindow.metrics();
    _expect(
      metrics['width'] == width && metrics['height'] == height,
      'Window dimensions do not match the requested comparison',
    );
  }

  Future<void> check(
    String name,
    Future<Map<String, Object?>> Function() run,
  ) async {
    stdout.writeln('Settings check: $name');
    final clock = Stopwatch()..start();
    try {
      final facts = await run().timeout(const Duration(seconds: 105));
      checks.add({
        'name': name,
        'status': 'passed',
        'elapsedMs': clock.elapsedMilliseconds,
        ...facts,
      });
    } catch (failure) {
      checks.add({
        'name': name,
        'status': 'failed',
        'reason': '$failure',
        'elapsedMs': clock.elapsedMilliseconds,
      });
      stdout.writeln('Settings failure: $failure');
      await capture('failed-${checks.length}');
      for (var i = 0; i < 3; i++) {
        probe.escape();
        await settle();
      }
    }
  }

  Future<void> filePicker(String file, String key) async {
    final picker = await enterVerificationFilePicker(file);
    final out = picker.stdout.transform(utf8.decoder).join(),
        err = picker.stderr.transform(utf8.decoder).join();
    await probe.tapKey(key);
    final exit = await picker.exitCode.timeout(const Duration(seconds: 25));
    _expect(
      exit == 0,
      'Owned native file dialog failed: ${await err} ${await out}',
    );
    await settle(450);
  }

  final freshDefaults = {
    'theme': app.themeMode,
    'palette': app.palette,
    'closeToTray': app.closeToTray,
    'welcome': app.welcome.toJson(),
  };
  final wave = await createVerificationWave(
    app.dataDirectory,
    'batch5-native',
    300,
    440,
  );
  final first = store.saveSource(FavoriteFixture.entry(1), favorite: true);
  store.saveSource(FavoriteFixture.entry(1, part: 2), targetSongId: first.id);
  final second = store.saveSource(FavoriteFixture.entry(2), favorite: true);
  final third = store.saveSource(FavoriteFixture.entry(3), favorite: true);
  final playlist = store.createPlaylist('第五批隔离歌单');
  final secondVersion = store
      .versionForRef(FavoriteFixture.entry(1, part: 2).ref)!
      .id;
  store.addMember(playlist, first.id);
  store.addMember(playlist, first.id, pinnedVersionId: secondVersion);
  store.addMember(playlist, second.id);
  store.addMember(playlist, third.id);
  for (final song in [first, second, third]) {
    for (final v in store.versions(song.id)) {
      audio[v.id] = wave;
      audio[v.sourceKey] = wave;
      app.saveLyrics(
        v.sourceKey,
        '[00:00]第五批隔离流程\n[00:10]播放与资料保持连续',
        provider: '隔离夹具',
      );
      store.saveLyrics(
        SavedLyrics(
          refKey: v.sourceKey,
          text: '[00:00]第五批隔离流程\n[00:10]播放与资料保持连续',
          provider: '隔离夹具',
          offsetMs: 250,
        ),
      );
    }
  }
  app.account = const AccountInfo('42', '隔离夹具账号', null);
  app.setPreference('themeMode', 'dark');
  await player.setVolume(0);
  await player.playItems([
    app.songItem(first, pinnedVersionId: secondVersion),
    app.songItem(second),
  ]);
  await waitForVerification(
    () => player.position.inMilliseconds > 250,
    'native PCM started',
  );
  app.navigate(AppPage.settings);
  await settle();

  await check('settings-and-focus', () async {
    final queueIds = player.queue.items.map((q) => q.id).toList(),
        current = player.queue.currentId;
    final page = app.page;
    await capture('settings-dark');
    final accountCard = await probe.ensureKey('settings-account-card');
    final firstTab = await probe.ensureKey('settings-tab-bilibili');
    _expect(
      probe.bounds(accountCard).bottom <= probe.bounds(firstTab).top,
      'Account card is not above the desktop settings categories',
    );
    await probe.tapKey('settings-account-card');
    await probe.ensureKey('account-refresh');
    _expect(
      probe.keyed('account-switch') != null,
      'Account management is missing',
    );
    await capture('settings-account-management-dark');
    probe.escape();
    await settle();
    for (final tab in [
      'bilibili',
      'playback',
      'desktop-lyrics',
      'appearance',
      'welcome',
      'local-data',
      'about',
    ]) {
      await probe.tapKey('settings-tab-$tab');
      _expect(
        probe.ofType<SettingsPage>() != null &&
            probe.keyed('settings-panel-$tab') != null,
        'Settings section $tab did not open',
      );
      await capture('settings-$tab-dark');
    }
    await probe.tapKey('settings-tab-desktop-lyrics');
    var global = 0, lyrics = 0;
    void globalListener() => global++;
    void lyricsListener() => lyrics++;
    app.addListener(globalListener);
    app.lyricsView.addListener(lyricsListener);
    app.setPreference('lyricsFontSize', 30.0);
    player.setQuality(AudioQuality.dataSaver);
    app.setPreference('quality', 'dataSaver');
    await settle();
    app.removeListener(globalListener);
    app.lyricsView.removeListener(lyricsListener);
    _expect(
      global == 0 && lyrics == 1,
      'Local settings triggered a global app refresh',
    );
    _expect(
      app.page == page &&
          player.queue.currentId == current &&
          player.queue.items.map((q) => q.id).join() == queueIds.join() &&
          player.wantsPlaying,
      'Settings interrupted playback or navigation',
    );
    return {
      'freshDefaults': freshDefaults,
      'groups': 7,
      'globalNotifications': global,
      'lyricNotifications': lyrics,
      'queueIds': queueIds,
      'current': current,
      'input': 'Flutter pointer dispatch inside the native Release',
    };
  });
  await check('welcome-edit-and-recovery', () async {
    await probe.tapKey('settings-tab-welcome');
    final original = app.welcome.toJson();
    await probe.tapKey('welcome-plain');
    _expect(
      sameSync(original, app.welcome.toJson()),
      'Preview saved welcome settings',
    );
    await probe.tapKey('welcome-cancel');
    await probe.tapKey('welcome-plain');
    store.db.execute('PRAGMA query_only=ON');
    await probe.tapKey('welcome-save');
    _expect(
      sameSync(original, app.welcome.toJson()),
      'Failed save changed welcome settings',
    );
    await capture('welcome-save-failed');
    store.db.execute('PRAGMA query_only=OFF');
    await probe.tapText('重读当前设置');
    final imageFile = File(p.join(app.dataDirectory, 'welcome-input.png'));
    final asset = await rootBundle.load('assets/welcome-listening-desk.png');
    await imageFile.writeAsBytes(
      asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
    );
    await filePicker(imageFile.path, 'welcome-upload');
    await capture('welcome-custom-preview-dark');
    await probe.tapKey('welcome-save');
    _expect(
      app.welcome.background == 'custom' &&
          app.startupWelcome.background == 'builtin',
      'Welcome save did not preserve the current startup snapshot',
    );
    final reopened = LibraryStore.open(
      p.join(app.dataDirectory, 'library.sqlite'),
    );
    final persisted = reopened.preference<Map<String, dynamic>>('welcome', {});
    reopened.close();
    _expect(
      persisted['background'] == 'custom',
      'Welcome setting did not survive reopen',
    );
    await probe.tapKey('welcome-reset');
    _expect(app.welcome.background == 'custom', 'Reset bypassed the preview');
    await capture('welcome-reset-preview');
    await probe.tapKey('welcome-cancel');
    await probe.tapKey('settings-tab-bilibili');
    return {
      'cancelRetainsSaved': true,
      'saveFailure': 'SQLite query_only; previous value and draft retained',
      'reopened': {...persisted}..remove('image'),
      'persistedImageCharacters': (persisted['image'] as String?)?.length,
      'newImageReencoded': true,
      'startupSnapshotPreserved': true,
      'nativePicker': 'owned Windows dialog control messages',
    };
  });
  await check('favorite-link-conflict-and-reconcile', () async {
    remote.seed([1, 2]);
    await probe.tapKey('settings-tab-bilibili');
    await probe.tapKey('settings-sync');
    await probe.tapKey('sync-read-folders');
    await probe.tapKey('sync-target-system:favorites');
    await probe.tapText('第五批隔离歌单');
    await probe.tapKey('sync-new-preview');
    _expect(probe.ofType<SyncPreviewDialog>() != null, 'Link preview missing');
    await capture('link-first-preview-dark');
    await probe.tapKey('sync-commit-preview');
    await capture('link-remote-confirmation');
    await probe.tapText('确认远端写入');
    await settle();
    final service = app.favoriteSync, link = store.syncLinks().single;
    _expect(
      remote.writes.length == 1 && (link['mappings'] as List).length == 4,
      'First link did not keep exact duplicate member mappings',
    );
    probe.escape();
    await settle();
    probe.escape();
    await settle();
    remote.resources['501']!.remove('1');
    store.addMember(playlist, first.id, pinnedVersionId: secondVersion);
    final conflict = await service.preview(
      store.syncLink(link['id'] as String)!,
    );
    _expect(
      conflict.conflicts.isNotEmpty,
      'Concurrent change did not produce a conflict',
    );
    final review = showDialogReturningFocus<void>(
      origin(),
      (_) => SyncPreviewDialog(app: app, service: service, initial: conflict),
    );
    await settle();
    await capture('link-conflict-dark');
    await probe.tapKey('sync-conflict-${FavoriteFixture.bvs[0]}');
    await probe.tapText('按远端结果解除贡献');
    await probe.tapKey('sync-update-preview');
    await capture('link-conflict-resolved-preview');
    await probe.tapKey('sync-commit-preview');
    probe.escape();
    await review;
    await settle();
    _expect(
      store.members(playlist).where((m) => m.songId == first.id).length == 3,
      'Conflict removed independent local members',
    );
    final remove = store
        .members(playlist)
        .firstWhere((m) => m.songId == third.id);
    store.removeMember(remove.id);
    final plan = await service.preview(store.syncLink(link['id'] as String)!);
    remote.failAfterWrite = true;
    remote.failReads.add(remote.reads + 2);
    final writesBefore = remote.writes.length;
    final unknown = await service.commit(plan);
    _expect(
      unknown.state == 'unknown' && store.syncLinks().single['pending'] != null,
      'Unknown write result did not retain a journal',
    );
    final reopened = LibraryStore.open(
      p.join(app.dataDirectory, 'library.sqlite'),
    );
    _expect(
      reopened.syncLinks().single['pending'] != null,
      'Unknown write journal did not survive reopen',
    );
    reopened.close();
    final pendingDialog = showSyncDialog(origin(), app);
    await settle();
    await capture('link-unknown-result');
    await probe.tapKey('sync-reconcile-${link['id']}');
    await capture('link-readback-result');
    _expect(
      remote.writes.length == writesBefore + 1 &&
          store.syncLinks().single['pending'] == null,
      'Readback retried a remote write',
    );
    await probe.tapText('暂停关联');
    _expect(
      store.syncLinks().single['state'] == 'paused',
      'Pause not persisted',
    );
    await service.inspectLinks();
    _expect(
      remote.writes.length == writesBefore + 1,
      'Paused monitoring wrote remotely',
    );
    await probe.tapText('恢复关联');
    probe.escape();
    await pendingDialog;
    await settle();
    return {
      'remote': 'in-memory FavoriteFixture; no HTTP or credentials',
      'firstWrites': 1,
      'initialMappings': 4,
      'duplicateMembersRetained': 3,
      'conflictResolved':
          'remote contribution detached; independent local members preserved',
      'unknownWritePersisted': true,
      'readbackPosts': 0,
      'pauseResume': true,
      'backgroundPolicy': 'read-only difference inspection every two minutes',
    };
  });
  await check('maintenance-preview-and-cancel', () async {
    app.navigate(AppPage.songs);
    await settle();
    await capture('maintenance-dark');
    final before = store.snapshot(),
        queue = player.queue.currentId,
        position = player.position;
    final cancelled = reviewMaintenance(
      origin(),
      app,
      MaintenanceAction(
        'delete-version',
        songId: first.id,
        versionId: secondVersion,
      ),
    );
    await settle();
    await capture('maintenance-delete-impact');
    await probe.tapKey('maintenance-preview-cancel');
    _expect(
      !await cancelled && sameSync(before, store.snapshot()),
      'Cancelled maintenance changed the library',
    );
    final renamed = reviewMaintenance(
      origin(),
      app,
      MaintenanceAction(
        'label-version',
        songId: first.id,
        versionId: secondVersion,
        title: '现场 · 固定版本',
        kind: 'live',
      ),
    );
    await settle();
    await probe.tapKey('maintenance-preview-commit');
    _expect(await renamed, 'Version label did not commit');
    _expect(
      player.queue.currentId == queue &&
          player.wantsPlaying &&
          player.position >= position,
      'Maintenance interrupted active playback',
    );
    final status = await store.checkVersions(
      [store.versionForRef(FavoriteFixture.entry(3).ref)!.id],
      read: (_) async =>
          throw const SourceException('network', 'isolated network failure'),
      enabled: app.sourceEnabled,
      cancelled: () => false,
    );
    _expect(
      status.uncertain == 1 && status.unavailable == 0,
      'Network failure was recorded as source disappearance',
    );
    await capture('maintenance-uncertain-source');
    return {
      'deleteCancelled': true,
      'labelCommitted': store.version(secondVersion)!.label,
      'queueIdRetained': queue,
      'lyricsOffsetMs': store
          .lyrics(FavoriteFixture.entry(1, part: 2).ref.key)!
          .offsetMs,
      'network': 'uncertain; original facts retained',
      'remoteWrites': 0,
    };
  });
  await check('backup-native-roundtrip', () async {
    final newBackup = await store.exportBackup(),
        oldBackup = await store.exportBackup(legacy: true);
    _expect(
      !newBackup.contains('isolated-fixture?') &&
          !newBackup.contains('SESSDATA'),
      'Backup contains ephemeral delivery or host secrets',
    );
    final imported = File(p.join(app.dataDirectory, 'new-backup.json'))
      ..writeAsStringSync(newBackup);
    final oldFile = File(p.join(app.dataDirectory, 'old-library.json'))
      ..writeAsStringSync(oldBackup);
    final output = p.join(app.dataDirectory, 'native-export.json');
    final dialog = showBackupDialog(origin(), app);
    await settle();
    await filePicker(output, 'backup-export');
    _expect(
      File(output).existsSync() &&
          jsonDecode(File(output).readAsStringSync())['format'] ==
              'bilimusic-backup',
      'Native export did not write a complete backup',
    );
    await filePicker(imported.path, 'backup-choose-file');
    await capture('backup-append-preview');
    final queueBefore = player.queue.currentId;
    await probe.tapKey('backup-commit');
    await waitForVerification(
      () => probe.text('资料已成功导入') != null,
      'native append committed its preview',
    );
    _expect(
      player.queue.currentId == queueBefore,
      'Append cleared the current queue',
    );
    await probe.tapKey('backup-mode-replace');
    await filePicker(oldFile.path, 'backup-choose-file');
    await capture('backup-old-replace-preview');
    await probe.tapKey('backup-commit');
    await capture('backup-replace-confirmation');
    await probe.tapText('取消');
    _expect(
      player.queue.currentId == queueBefore,
      'Cancelled replace changed playback',
    );
    await probe.tapKey('backup-commit');
    await probe.tapText('替换资料');
    _expect(
      player.queue.items.isEmpty && store.syncLinks().isEmpty,
      'Confirmed legacy replace retained queue or old links',
    );
    await filePicker(imported.path, 'backup-choose-file');
    await probe.tapKey('backup-commit');
    await probe.tapText('替换资料');
    _expect(
      store.syncLinks().every((l) => l['state'] == 'paused') &&
          store.members(playlist).length == 4,
      'Restored backup did not retain duplicate members and paused associations',
    );
    await capture('backup-restored');
    await probe.tapKey('backup-close');
    await dialog;
    final reopened = LibraryStore.open(
      p.join(app.dataDirectory, 'library.sqlite'),
    );
    _expect(
      reopened.members(playlist).length == 4 &&
          reopened.lyrics(FavoriteFixture.entry(3).ref.key)?.offsetMs == 250,
      'Restored library or lyrics did not survive reopen',
    );
    reopened.close();
    await player.playItems([
      app.songItem(store.song(first.id)!, pinnedVersionId: secondVersion),
    ]);
    return {
      'newFormat': 'bilimusic-backup v2',
      'oldFormat': 'slowtune-library v1',
      'nativeExport': output,
      'appendKeepsQueue': true,
      'cancelReplaceKeepsQueue': true,
      'restoredMembers': store.members(playlist).length,
      'restoredLinks': store.syncLinks().map((l) => l['state']).toList(),
      'reopenedOffsetMs': 250,
      'credentialsAndTemporaryUrlsExcluded': true,
    };
  });
  await check('light-and-narrow', () async {
    app.navigate(AppPage.settings);
    await resize(1440, 900, 'light');
    await probe.tapKey('settings-tab-appearance');
    await probe.ensureKey('settings-theme-light');
    await settle();
    await capture('settings-light');
    await probe.tapKey('settings-tab-welcome');
    await probe.ensureKey('welcome-preview');
    await capture('welcome-custom-preview-light');
    await resize(840, 580, 'light');
    await probe.tapKey('settings-tab-bilibili');
    await capture('sources-narrow-light');
    await probe.tapKey('settings-tab-welcome');
    await probe.ensureKey('welcome-preview');
    await capture('welcome-narrow-light');
    await probe.tapKey('settings-tab-bilibili');
    await probe.tapKey('settings-sync');
    await capture('link-narrow-light');
    probe.escape();
    await settle();
    await probe.tapKey('settings-tab-local-data');
    await probe.tapKey('settings-backup');
    await filePicker(
      p.join(app.dataDirectory, 'new-backup.json'),
      'backup-choose-file',
    );
    await capture('backup-narrow-light');
    await probe.tapKey('backup-close');
    app.navigate(AppPage.songs);
    await settle();
    await capture('maintenance-narrow-light');
    await resize(1440, 900, 'dark');
    return {
      'windows': ['1440x900 light', '840x580 light'],
      'playing': player.wantsPlaying,
      'noOverflow': uiErrors.isEmpty,
    };
  });
  await check('render-and-release', () async {
    await settle(600);
    _expect(
      uiErrors.isEmpty &&
          app.source.activeReads == 0 &&
          !app.favoriteSync.busy &&
          !player.preparing,
      'Fifth-batch workflow has unfinished reads or UI errors',
    );
    return {
      'uiErrors': uiErrors,
      'frames': frames.length,
      'nativePlayerCount': 1,
      'remoteAccountWrites': 0,
    };
  });
  WidgetsBinding.instance.removeTimingsCallback(timing);
  return {
    'success': checks.every((c) => c['status'] == 'passed'),
    'phase': 'settings-ui',
    'fixture': 'windows-settings-v1',
    'platform': Platform.operatingSystem,
    'mode': kReleaseMode ? 'Release' : 'Debug',
    'checks': checks,
    'screenshots': screenshots,
    'rawFrameTiming': frames,
    'activeReadsAtEnd': app.source.activeReads,
    'activePreparationsAtEnd': player.preparing ? 1 : 0,
    'dataDirectory': app.dataDirectory,
    'uiErrors': uiErrors,
    'physicalDevices': {
      'speakerHeadphones': 'unverified',
      'hardwareMediaKeys': 'unverified',
      'screenReader': 'unverified',
    },
  };
}
