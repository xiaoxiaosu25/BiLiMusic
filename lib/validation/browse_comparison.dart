import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../platform/native_window.dart';
import '../playback/models.dart';
import 'library_check.dart';
import 'smoke.dart';

/// Comparable local state for existing read-only slowtune captures. This never
/// starts the reference application and is only reached by isolated browse-check.
Future<Map<String, Object>> captureBrowseComparisons(
  AppState app,
  PageProbe probe,
  Future<void> Function(String) capture,
  String wave,
) async {
  await app.playback.clear();
  for (final playlist in app.library.playlists()) {
    app.library.deletePlaylist(playlist.id);
  }
  for (final row in app.library.db.select('SELECT id FROM songs')) {
    app.library.deleteSong(row['id'] as String);
  }
  for (final author in app.library.follows()) {
    app.library.setFollow(author, false);
  }
  app.browseViews.clear();
  app.charts.cancel();
  app.chartProvider = 'netease';
  app.chartKind = 'hot';
  app.chartPage = 1;
  app.chartCacheIssue = null;
  app.charts.error = null;
  final darkSongs = [
    const CatalogueSong(
      id: 'reference-1',
      provider: 'netease',
      title: '海边慢听',
      artists: ['SlowTune'],
    ),
    const CatalogueSong(
      id: 'reference-2',
      provider: 'netease',
      title: '下一首',
      artists: ['SlowTune'],
    ),
  ];
  void chart(List<CatalogueSong> songs, String title, DateTime fetched) {
    app.charts.data = songs;
    app.chartDetails = MusicChart(
      provider: 'netease',
      title: title,
      songs: songs,
      sourceUrl: 'https://music.163.com/#/discover/toplist',
      fetchedAt: fetched,
    );
    app.page = AppPage.charts;
    app.changed();
  }

  await NativeWindow.configureMain(width: 1440, height: 900);
  app.setPreference('themeMode', 'dark');
  String? artwork;
  final artworkPath = Platform.environment['BILIMUSIC_UI_COMPARISON_ARTWORK'];
  if (artworkPath != null && File(artworkPath).existsSync()) {
    artwork =
        'data:image/png;base64,${base64Encode(File(artworkPath).readAsBytesSync())}';
  }
  await app.playback.playItems([
    PlaybackItem(
      title: '海边慢听 · 风从远方来',
      artwork: artwork,
      localPath: wave,
      entry: MediaEntry(
        ref: const SourceRef('BV0000000099', cid: '991'),
        title: '海边慢听 · 风从远方来',
        artwork: artwork,
      ),
    ),
  ]);
  await app.playback.pause();
  await app.playback.seek(Duration.zero);
  chart(darkSongs, '热歌榜', DateTime(2026, 11, 9, 22, 33, 59));
  await capture('18-reference-charts-dark-1440x900');
  app.userSearch = false;
  await probe.tapKey('global-search');
  await probe.input('desktop-search-input', '', submit: true);
  await probe.frame();
  await capture('19-reference-search-empty-dark-1440x900');
  probe.escape();
  await probe.frame();
  await app.playback.clear();
  await NativeWindow.configureMain(width: 1440, height: 742);
  app.setPreference('themeMode', 'light');
  chart(
    [
      const CatalogueSong(
        id: 'reference-3',
        provider: 'netease',
        title: '手机歌曲',
        artists: ['歌手甲', '歌手乙'],
      ),
      const CatalogueSong(id: 'reference-4', provider: 'netease', title: '缺资料'),
    ],
    '测试榜单',
    DateTime.fromMillisecondsSinceEpoch(0),
  );
  await capture('20-reference-charts-light-1440x742');
  await NativeWindow.configureMain(width: 1440, height: 900);
  app.page = AppPage.discover;
  app.changed();
  app.userSearch = true;
  app.fansFirst = true;
  await probe.tapKey('global-search');
  await probe.input('desktop-search-input', '许嵩');
  app.cancelSearch();
  app.query = '许嵩';
  app.searchPage = 2;
  app.users.data = const SourcePage(
    [
      Creator(
        'reference-user',
        '第二页作者',
        fans: 12000,
        description: '创作歌曲与现场演出，和你分享音乐日常。',
      ),
    ],
    total: 90,
    page: 2,
    pageSize: 30,
  );
  app.users.error = null;
  app.changed();
  await probe.frame();
  final search =
      probe.keyed('desktop-search-results')!.widget as CustomScrollView;
  search.controller?.jumpTo(0);
  await capture('21-reference-users-light-1440x900');
  probe.escape();
  await probe.frame();

  await NativeWindow.configureMain(width: 1440, height: 1000);
  const author = Creator('80', '测试 UP'), other = Creator('81', '测试博主');
  app.library.setFollow(author, true);
  app.library.setFollow(other, true);
  final titles = ['匹配歌曲甲', '歌曲丙', '分页歌曲丁'];
  final entries = [
    for (var i = 0; i < 3; i++)
      MediaEntry(
        ref: SourceRef(
          'BV${(80 + i).toString().padLeft(10, '0')}',
          cid: '${801 + i}',
        ),
        title: titles[i],
        uploader: author.name,
        uploaderId: author.id,
        duration: const Duration(seconds: 30),
      ),
  ];
  app.library.saveSource(entries[0], favorite: true);
  app.library.saveSource(entries[1], favorite: true);
  final songB = MediaEntry(
    ref: const SourceRef('BV0000000083', cid: '831'),
    title: '歌曲乙',
    uploader: other.name,
    uploaderId: other.id,
    duration: const Duration(seconds: 30),
  );
  app.library.saveSource(songB, favorite: true);
  final playlist = app.library.createPlaylist('重复条目歌单');
  app.library.addSources([
    entries[0],
    songB,
    entries[1],
    entries[0],
  ], playlistId: playlist);
  app.creator = author;
  app.page = AppPage.collection;
  app.collection = const VideoCollection(
    id: 'reference',
    creatorId: '80',
    title: '测试合集',
    kind: 'season',
    count: 3,
  );
  app.collectionVideos.cancel();
  app.collectionVideos.error = null;
  app.collectionVideos.data = SourcePage(entries, total: 3);
  for (final theme in ['dark', 'light']) {
    app.setPreference('themeMode', theme);
    app.changed();
    await capture('22-reference-collection-$theme-1440x1000');
  }
  final updated = DateTime(2026, 10, 12, 18, 13);
  app.followUpdates.cancel();
  app.followUpdates.error = null;
  app.followUpdateIssue = null;
  app.followUpdates.data = [songB, entries[0], entries[1]]
      .map(
        (entry) => MediaEntry(
          ref: entry.ref,
          title: entry.title,
          uploader: entry.uploader,
          uploaderId: entry.uploaderId,
          duration: entry.duration,
          publishedAt: updated,
        ),
      )
      .toList();
  app.browseView('follows').tab = 'updates';
  app.page = AppPage.follows;
  app.changed();
  await capture('23-reference-follow-updates-light-1440x1000');
  app.browseView('follows').tab = 'videos';
  app.changed();
  await capture('24-follow-author-cards-light-1440x1000');
  app.creator = author;
  app.creatorVideos.data = SourcePage(entries, total: 3);
  app.creatorCollections.data = [
    for (var i = 0; i < 8; i++)
      VideoCollection(
        id: '$i',
        creatorId: author.id,
        title: '公开合集 ${i + 1}',
        kind: 'season',
        count: 3,
      ),
  ];
  app.creatorCollectionsPage = 1;
  app.creatorCollectionsTotal = 8;
  app.creatorCollectionsMore = false;
  app.browseView('creator:80').tab = 'collections';
  app.page = AppPage.creator;
  app.changed();
  await capture('25-author-collection-cards-light-1440x1000');
  await NativeWindow.configureMain(width: 840, height: 580);
  await capture('26-author-collection-cards-light-840x580');
  await waitForVerification(
    () => !app.creatorVideos.busy && !app.creatorCollections.busy,
    'reference state settled',
  );
  return {
    'referencePairs': 7,
    'extraCardCaptures': 3,
    'referenceApplication': 'read only; existing captures',
    'sourceDifference': 'This Bilibili-only host shows the follow reference title as a synthetic Bilibili entry.',
  };
}
