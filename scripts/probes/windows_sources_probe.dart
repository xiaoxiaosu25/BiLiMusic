import 'dart:convert';
import 'dart:io';

import 'package:studio_music_sources/studio_music_sources.dart';

Future<void> main(List<String> args) async {
  String option(String name) => args
      .firstWhere(
        (value) => value.startsWith('--$name='),
        orElse: () => '--$name=',
      )
      .split('=')
      .skip(1)
      .join('=');
  final evidence = Directory(option('evidence-dir'))
    ..createSync(recursive: true);
  final catalogue = CatalogueClient();
  final checks = <Map<String, Object?>>[];
  Future<void> check(
    String name,
    Future<Map<String, Object?>> Function() run,
  ) async {
    final started = DateTime.now().toUtc();
    try {
      checks.add({
        'name': name,
        'status': 'passed',
        ...await run(),
        'startedAt': started.toIso8601String(),
      });
    } catch (failure) {
      checks.add({
        'name': name,
        'status': 'failed',
        'kind': failure is SourceException
            ? failure.kind
            : failure.runtimeType.toString(),
        'reason': failure is SourceException ? failure.message : 'Probe failed',
        'startedAt': started.toIso8601String(),
      });
    }
    File('${evidence.path}/sources-probe.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'phase': 'sources-probe',
        'checks': checks,
      }),
    );
  }

  await check('netease-directory-search', () async {
    final page = await catalogue.searchNeteasePage('许嵩 素颜');
    if (page.items.isEmpty) throw const SourceException('upstream', '目录搜索为空');
    return {
      'total': page.total,
      'pageSize': page.pageSize,
      'songs': page.items.take(4).map((song) => song.toJson()).toList(),
    };
  });
  catalogue.dispose();
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({'checks': checks}),
  );
  if (checks.any((check) => check['status'] != 'passed')) exitCode = 1;
}
