import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../data/library_store.dart';
import '../ui/pages.dart';
import 'window_capture.dart';

const benchmarkPlaylistId = 'benchmark:night';

/// Fixed, credential-free input shared by the before and after Release runs.
/// This entry point is only called after startup validates an isolated directory.
void seedBenchmarkLibrary(LibraryStore library) {
  if (library.db.select('SELECT count(*) AS n FROM songs').first['n'] != 0) {
    throw StateError('Benchmark requires an empty isolated library');
  }
  const time = 1795000000000;
  final db = library.db;
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('INSERT INTO playlists VALUES (?, ?, NULL, ?)', [
      benchmarkPlaylistId,
      '夜航 · 5,000 首隔离曲库',
      jsonEncode({
        'id': benchmarkPlaylistId,
        'name': '夜航 · 5,000 首隔离曲库',
        'createdAt': time,
        'updatedAt': time,
      }),
    ]);
    for (var i = 0; i < 5000; i++) {
      final number = i.toString().padLeft(4, '0');
      final artist = '隔离歌手 ${(i % 20).toString().padLeft(2, '0')}';
      final title = '夜航 $number';
      final songId = 'benchmark-song-$number';
      final versionId = 'benchmark-version-$number';
      db.execute('INSERT INTO songs VALUES (?, ?, ?, ?)', [
        songId,
        title,
        artist,
        jsonEncode({
          'id': songId,
          'title': title,
          'artists': [artist],
          'defaultVersionId': versionId,
          'contentKind': 'single',
          'createdAt': time + i,
          'updatedAt': time + i,
        }),
      ]);
      db.execute('INSERT INTO versions VALUES (?, ?, ?, ?)', [
        versionId,
        songId,
        'bilibili:BV1GJ411x7h7:${9700000 + i}',
        jsonEncode({
          'id': versionId,
          'songId': songId,
          'ref': {
            'provider': 'bilibili',
            'kind': 'video',
            'id': 'BV1GJ411x7h7',
            'part': '${9700000 + i}',
          },
          'label': '录音室版本',
          'kind': 'studio',
          'facts': {
            'title': title,
            'artists': [artist],
            'durationSeconds': 180,
            'uploader': artist,
          },
          'availability': {'state': 'available', 'checkedAt': time},
        }),
      ]);
      db.execute('INSERT INTO favorites VALUES (?, ?, ?, ?)', [
        'benchmark-favorite-$number',
        songId,
        i,
        jsonEncode({
          'favoriteId': 'benchmark-favorite-$number',
          'songId': songId,
          'addedAt': time + i,
        }),
      ]);
      db.execute('INSERT INTO playlist_members VALUES (?, ?, ?, NULL, ?, ?)', [
        'benchmark-member-$number',
        benchmarkPlaylistId,
        songId,
        i,
        time + i,
      ]);
    }
    db.execute("UPDATE meta SET value = value + 1 WHERE key = 'revision'");
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

Element? _find(Element root, bool Function(Element) matches) {
  if (matches(root)) return root;
  Element? found;
  root.visitChildElements((child) => found ??= _find(child, matches));
  return found;
}

Future<void> _frame() async {
  WidgetsBinding.instance.scheduleFrame();
  await WidgetsBinding.instance.endOfFrame;
}

Map<String, Object> _distribution(List<double> samples) {
  final sorted = [...samples]..sort();
  double at(double fraction) =>
      sorted[math.max(0, (sorted.length * fraction).ceil() - 1)];
  return {
    'samples': sorted.length,
    'medianMs': at(.5),
    'p95Ms': at(.95),
    'maxMs': sorted.last,
  };
}

Future<Map<String, Object>> runLibraryBenchmark(
  AppState app,
  GlobalKey captureKey,
  String directory,
  String label,
  List<String> uiErrors,
) async {
  seedBenchmarkLibrary(app.library);
  app.setPreference('themeMode', 'dark');
  await Directory(directory).create(recursive: true);
  final root = captureKey.currentContext! as Element;
  final measurements = <Map<String, Object>>[];
  final timings = <ui.FrameTiming>[];
  void collect(List<ui.FrameTiming> frames) => timings.addAll(frames);
  SchedulerBinding.instance.addTimingsCallback(collect);
  try {
    for (final page in [AppPage.playlist, AppPage.favorites]) {
      app.navigate(page, playlist: benchmarkPlaylistId);
      await _frame();
      await _frame();
      final library = _find(root, (e) => e.widget is LibraryPage)!;
      TextField input() =>
          _find(library, (e) {
                final widget = e.widget;
                return widget is TextField &&
                    (widget.key == const ValueKey('library-search') ||
                        widget.decoration?.labelText == '在歌单中搜索');
              })!.widget
              as TextField;
      Future<double> search(String query) async {
        final clock = Stopwatch()..start();
        final field = input();
        field.controller?.text = query;
        field.onChanged!(query);
        await _frame();
        return clock.elapsedMicroseconds / 1000;
      }

      const queries = ['夜', '夜航 0', '隔离歌手 07', '不存在', ''];
      for (final query in queries) {
        await search(query);
      }
      final samples = <double>[];
      final byQuery = <String, List<double>>{};
      for (var round = 0; round < 5; round++) {
        for (final query in queries) {
          final elapsed = await search(query);
          samples.add(elapsed);
          (byQuery[query] ??= []).add(elapsed);
        }
      }
      // Let Flutter flush the earlier frame batch before measuring list frames.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      timings.clear();
      final scroll =
          _find(
                library,
                (e) =>
                    e.widget is Scrollable &&
                    (e.widget as Scrollable).axisDirection ==
                        AxisDirection.down,
              )!
              as StatefulElement;
      final position = (scroll.state as ScrollableState).position;
      if (position.maxScrollExtent < 100000) {
        throw StateError('Benchmark did not find the 5,000-member list');
      }
      final listExtent = position.maxScrollExtent;
      final scrolling = <double>[];
      // 240 viewport-sized steps cover the full library in both directions.
      // No animation or network work is included; both builds use this sequence.
      for (var step = 0; step < 240; step++) {
        final clock = Stopwatch()..start();
        final fraction = step < 120 ? step / 119 : (239 - step) / 119;
        position.jumpTo(position.maxScrollExtent * fraction);
        await _frame();
        scrolling.add(clock.elapsedMicroseconds / 1000);
      }
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final measuredFrames = [...timings];
      measurements.add({
        'page': page.name,
        'listExtent': listExtent,
        'viewport': position.viewportDimension,
        'search': _distribution(samples),
        'queries': {
          for (final entry in byQuery.entries)
            entry.key: _distribution(entry.value),
        },
        'scrollResponse': _distribution(scrolling),
        'frameBuild': _distribution(
          measuredFrames
              .map((frame) => frame.buildDuration.inMicroseconds / 1000)
              .toList(),
        ),
        'frameRaster': _distribution(
          measuredFrames
              .map((frame) => frame.rasterDuration.inMicroseconds / 1000)
              .toList(),
        ),
        'framesOver16_67Ms': measuredFrames
            .where(
              (frame) =>
                  frame.buildDuration.inMicroseconds > 16670 ||
                  frame.rasterDuration.inMicroseconds > 16670,
            )
            .length,
        'rawSearchMs': samples,
        'rawScrollMs': scrolling,
        'rawFrameTimingUs': measuredFrames
            .map(
              (frame) => {
                'vsyncStart': frame.timestampInMicroseconds(
                  ui.FramePhase.vsyncStart,
                ),
                'buildStart': frame.timestampInMicroseconds(
                  ui.FramePhase.buildStart,
                ),
                'buildFinish': frame.timestampInMicroseconds(
                  ui.FramePhase.buildFinish,
                ),
                'rasterStart': frame.timestampInMicroseconds(
                  ui.FramePhase.rasterStart,
                ),
                'rasterFinish': frame.timestampInMicroseconds(
                  ui.FramePhase.rasterFinish,
                ),
                'build': frame.buildDuration.inMicroseconds,
                'raster': frame.rasterDuration.inMicroseconds,
                'vsyncOverhead': frame.vsyncOverhead.inMicroseconds,
                'total': frame.totalSpan.inMicroseconds,
              },
            )
            .toList(),
      });
      await File(p.join(directory, '$label-${page.name}.png'))
          .writeAsBytes(await captureWindow(captureKey));
    }
  } finally {
    SchedulerBinding.instance.removeTimingsCallback(collect);
  }
  return {
    'success': uiErrors.isEmpty,
    'label': label,
    'dataset': 'night-library-v2:5000-songs-5000-favorites-5000-members',
    'seed': 1795000000000,
    'platform': Platform.operatingSystem,
    'operatingSystemVersion': Platform.operatingSystemVersion,
    'computer': Platform.environment['COMPUTERNAME'] ?? Platform.localHostname,
    'dart': Platform.version,
    'window': '1440x900',
    'theme': 'paper-dark',
    'devicePixelRatio': MediaQuery.devicePixelRatioOf(
      captureKey.currentContext!,
    ),
    'mode': 'Release',
    'method': 'input callback to endOfFrame; 5 warmups, 25 searches, 240 scroll steps; Flutter FrameTiming',
    'measurements': measurements,
    'uiErrors': uiErrors,
  };
}
