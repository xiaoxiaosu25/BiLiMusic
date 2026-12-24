import 'dart:io';

import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/ui/account_dialog.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:bilimusic/validation/favorite_fixture.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class DialogClient extends BilibiliClient {
  DialogClient(this.remote);
  final FavoriteFixture remote;
  @override
  Future<AccountInfo?> account({CancelToken? cancelToken}) async =>
      const AccountInfo('42', '隔离账号', null);
  @override
  Future<List<FavoriteFolder>> favoriteFolders(
    String mid, {
    CancelToken? cancelToken,
  }) async => remote.foldersById.values.toList();
  @override
  Future<SourcePage<MediaEntry>> favoriteVideos(
    String folderId, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final rows = (remote.resources[folderId] ?? {}).values.toList();
    return SourcePage(
      rows
          .skip((page - 1) * 20)
          .take(20)
          .map((row) => FavoriteFixture.entry(int.parse(row.aid)))
          .toList(),
      total: rows.length,
      page: page,
      pageSize: 20,
    );
  }

  @override
  Future<FavoriteSnapshot> favoriteSnapshot(
    String folderId, {
    String? accountId,
    CancelToken? cancelToken,
    int maxResources = 1000,
  }) => remote.read(folderId, cancelToken ?? CancelToken());
}

void main() {
  late AppState app;
  late FavoriteFixture remote;
  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('管理收藏夹'));
    await tester.pumpAndSettle();
  }

  Future<void> create(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final root = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final directory = root.createTempSync('favorite-dialog-').path;
    final library = LibraryStore.open(p.join(directory, 'library.sqlite3'));
    remote = FavoriteFixture()..seed([1, 2]);
    app = AppState(
      library: library,
      playback: PlaybackController(
        engine: TestEngine(),
        resolver: TestResolver(),
        library: library,
      ),
      source: DialogClient(remote),
      catalogues: CatalogueClient(),
      lyricsClient: LyricsClient(),
      vault: IsolatedCredentialVault(),
      dataDirectory: directory,
      favoriteRemote: remote,
    );
    app.account = const AccountInfo('42', '隔离账号', null);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      final closing = app.shutdown();
      await tester.pump();
      await closing;
      app.playback.dispose();
      app.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showRemoteFavorites(context, app),
              child: const Text('管理收藏夹'),
            ),
          ),
        ),
      ),
    );
    await open(tester);
  }

  testWidgets('完整只读核对显示账号与确切收藏夹，逐项预览取消不写远端', (tester) async {
    await create(tester);
    expect(find.textContaining('UID 42'), findsOneWidget);
    expect(find.textContaining('FID 501'), findsWidgets);
    expect(find.textContaining('私密'), findsOneWidget);
    await tester.tap(find.text('只读核对完整收藏夹'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2/2 个资源'), findsOneWidget);
    expect(find.textContaining('完整分页已核对'), findsOneWidget);
    expect(remote.writes, isEmpty);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('从 B站移除'));
    await tester.pumpAndSettle();
    expect(find.text('预览从 B站移除'), findsOneWidget);
    expect(find.textContaining(FavoriteFixture.bvs.first), findsOneWidget);
    expect(find.textContaining('AV 1'), findsOneWidget);
    expect(find.text('确认移除 1 个视频'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(remote.writes, isEmpty);
    expect(remote.resources['501']!.keys, ['1', '2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未知写入关闭重开仍需只读核对，核对按钮不重发写入', (tester) async {
    await create(tester);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('从 B站移除'));
    await tester.pumpAndSettle();
    remote.failAfterWrite = true;
    remote.failReads.add(remote.reads + 2);
    await tester.tap(find.text('确认移除 1 个视频'));
    await tester.pumpAndSettle();
    expect(app.library.pendingFavoriteWrites(), hasLength(1));
    expect(remote.writes, hasLength(1));
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await open(tester);
    expect(find.text('只读核对上次写入'), findsOneWidget);
    final remove = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '从 B站移除'),
    );
    expect(remove.onPressed, isNull);
    await tester.tap(find.text('只读核对上次写入'));
    await tester.pumpAndSettle();
    expect(app.library.pendingFavoriteWrites(), isEmpty);
    expect(remote.writes, hasLength(1));
    expect(find.textContaining('未重放任何写入'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
