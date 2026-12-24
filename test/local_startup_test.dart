import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilimusic/app/startup_options.dart';
import 'package:bilimusic/app_state.dart';
import 'package:bilimusic/data/credentials.dart';
import 'package:bilimusic/data/library_store.dart';
import 'package:bilimusic/playback/controller.dart';
import 'package:bilimusic/playback/models.dart';
import 'package:bilimusic/validation/startup_verification.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'test_support.dart';

class _AccountSource extends BilibiliClient {
  _AccountSource(this.scenario);
  final String scenario;
  final started = Completer<CancelToken?>();
  final finished = Completer<void>();

  @override
  Future<AccountInfo?> account({CancelToken? cancelToken}) async {
    started.complete(cancelToken);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    finished.complete();
    return switch (scenario) {
      'offline' => throw const SourceException('network', '网络不可用'),
      'invalid' => null,
      _ => const AccountInfo('101', '隔离账号', ''),
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('隔离验收报告必须位于资料目录内且不覆盖启动数据', () async {
    final runtime = Directory(
      Platform.environment['BILIMUSIC_TEST_RUNTIME'] ??
          Directory.systemTemp.path,
    )..createSync(recursive: true);
    final root = runtime.createTempSync('startup-report-');
    addTearDown(() => root.deleteSync(recursive: true));
    final data = p.join(root.path, 'isolated data');
    final other = p.join(root.path, 'isolated data other');
    final database = p.join(data, 'library.sqlite');
    Future<String?> report(String path) => StartupVerification(
      StartupOptions.parse(['--smoke', '--data-dir=$data', '--report=$path']),
    ).resolveReportPath(data);

    final inside = p.join(data, 'report.json');
    expect(await report(inside), inside);
    for (final conflict in [
      p.join(other, 'report.json'),
      p.join(data, '..', 'report.json'),
      data,
      database,
      p.join(data, 'library.sqlite-wal'),
      p.join(data, 'logs', 'client.jsonl'),
      p.join(data, 'artwork-cache', 'cover.img'),
    ]) {
      await expectLater(report(conflict), throwsArgumentError);
    }
    expect(Directory(data).existsSync(), isFalse);
    expect(
      await StartupVerification(
        StartupOptions.parse(['--data-dir=$data', '--report=$database']),
      ).resolveReportPath(data),
      isNull,
    );
  });

  for (final scenario in [
    'anonymous',
    'slow',
    'invalid',
    'offline',
    'logout',
  ]) {
    test('本地启动和账号核验分段计时 $scenario', () async {
      final dir = Directory.systemTemp.createTempSync('bilimusic-startup-');
      final library = LibraryStore.open('${dir.path}/library.sqlite');
      library.setPreference('discoveryConfig', {
        'chartDiscoveryEnabled': false,
      });
      final vault = IsolatedCredentialVault();
      if (scenario != 'anonymous') await vault.saveBilibili('fixture');
      final source = _AccountSource(scenario);
      final app = AppState(
        library: library,
        playback: PlaybackController(
          engine: TestEngine(),
          resolver: TestResolver(),
        ),
        source: source,
        catalogues: CatalogueClient(),
        lyricsClient: LyricsClient(),
        vault: vault,
        dataDirectory: dir.path,
        starting: true,
      );
      addTearDown(() async {
        await app.shutdown();
        app.playback.dispose();
        app.dispose();
        dir.deleteSync(recursive: true);
      });
      final clock = Stopwatch()..start();
      await app.initialize();
      app.finishStartup();
      final localUs = clock.elapsedMicroseconds;
      app.navigate(AppPage.favorites);
      expect(app.starting, isFalse);
      expect(app.page, AppPage.favorites);
      expect(library.favoriteCount, 0);
      expect(
        await app.playback.playItems([const PlaybackItem(title: '隔离音频')]),
        isTrue,
      );
      final playableUs = clock.elapsedMicroseconds;
      if (scenario != 'anonymous') {
        if (scenario == 'logout') {
          final pending = await source.started.future;
          expect(app.accountVerifying, isTrue);
          expect(app.account, isNull);
          await app.logout();
          expect(pending?.isCancelled, isTrue);
          expect(await vault.readBilibili(), isNull);
        }
        await source.finished.future.timeout(const Duration(seconds: 3));
        await Future<void>.delayed(Duration.zero);
      }
      expect(app.account?.id, scenario == 'slow' ? '101' : null);
      stdout.writeln(
        jsonEncode({
          'scenario': scenario,
          'localUs': localUs,
          'playableUs': playableUs,
          'confirmedUs': scenario == 'anonymous'
              ? null
              : clock.elapsedMicroseconds,
        }),
      );
    });
  }
}
