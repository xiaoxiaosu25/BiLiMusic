import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../data/credentials.dart';
import '../platform/native_window.dart';
import 'library_check.dart' show PageProbe;
import 'window_capture.dart';

/// Reopens a copied failed-run database in a fresh engine; no source writes.
Future<Map<String, Object?>> runRecoveryEvidence(
  AppState app,
  GlobalKey captureKey,
  String directory,
  List<String> uiErrors,
) async {
  if (app.vault is! IsolatedCredentialVault) {
    throw StateError('Recovery requires isolated credentials');
  }
  const relations = [
    'songs',
    'versions',
    'favorites',
    'playlists',
    'catalogLinks',
    'redirects',
  ];
  Map<String, dynamic> graph() {
    // A failed UI fixture can contain inline artwork. Backup portability rules
    // are separate from reopening and retaining its SQLite relationships.
    final snapshot = app.library.snapshot();
    return {for (final key in relations) key: snapshot[key]};
  }

  final before = graph(), frames = <Map<String, int>>[];
  final integrity = app.library.db
      .select('PRAGMA quick_check')
      .map((row) => row.values.first.toString())
      .toList();
  final foreignKeyErrors = app.library.db
      .select('PRAGMA foreign_key_check')
      .length;
  final pinnedOwnerErrors = app.library.db.select('''
    SELECT m.id FROM playlist_members m JOIN versions v ON v.id = m.pinned_version
    WHERE m.song_id != v.song_id
  ''').length;
  final versionOwners = {
    for (final version in before['versions'] as List)
      version['id']: version['songId'],
  };
  final defaultOwnerErrors = (before['songs'] as List)
      .where(
        (song) =>
            song['defaultVersionId'] != null &&
            versionOwners[song['defaultVersionId']] != song['id'],
      )
      .length;
  final validRelations =
      integrity.length == 1 &&
      integrity.single == 'ok' &&
      foreignKeyErrors == 0 &&
      pinnedOwnerErrors == 0 &&
      defaultOwnerErrors == 0;
  final offsets = app.library.db
      .select('SELECT ref_key, data FROM lyrics ORDER BY ref_key')
      .map((row) => Map<String, dynamic>.from(row))
      .toList();
  void collect(List<ui.FrameTiming> values) {
    for (final frame in values) {
      frames.add({
        'buildUs': frame.buildDuration.inMicroseconds,
        'rasterUs': frame.rasterDuration.inMicroseconds,
        'totalUs': frame.totalSpan.inMicroseconds,
      });
    }
  }

  WidgetsBinding.instance.addTimingsCallback(collect);
  try {
    await Directory(directory).create(recursive: true);
    await NativeWindow.configureMain(width: 1440, height: 900);
    app.navigate(AppPage.favorites);
    final probe = PageProbe(captureKey.currentContext! as Element);
    for (var i = 0; i < 12; i++) {
      await probe.frame();
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final screenshot = p.join(directory, 'reopened-failed-library.png');
    await File(screenshot).writeAsBytes(await captureWindow(captureKey));
    final retained = jsonEncode(before) == jsonEncode(graph());
    final afterOffsets = app.library.db
        .select('SELECT ref_key, data FROM lyrics ORDER BY ref_key')
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final lyricsRetained = jsonEncode(offsets) == jsonEncode(afterOffsets);
    return {
      'success':
          retained &&
          validRelations &&
          lyricsRetained &&
          frames.length >= 10 &&
          uiErrors.isEmpty,
      'phase': 'recovery-check',
      'platform': Platform.operatingSystem,
      'mode': kReleaseMode ? 'Release' : 'Debug',
      'counts': {
        for (final key in relations) key: (before[key] as List).length,
        'playlistMembers': (before['playlists'] as List).fold<int>(
          0,
          (count, playlist) => count + (playlist['entries'] as List).length,
        ),
      },
      'libraryRelationsRetained': retained,
      'sqliteIntegrity': integrity,
      'foreignKeyErrors': foreignKeyErrors,
      'pinnedVersionOwnerErrors': pinnedOwnerErrors,
      'defaultVersionOwnerErrors': defaultOwnerErrors,
      'lyricsAndOffsetsRetained': lyricsRetained,
      'rawFrameTiming': frames,
      'screenshots': [screenshot],
      'uiErrors': uiErrors,
      'method': 'Fresh engine reopened a copy of the prior failed-run SQLite database; original evidence unchanged',
      'inProcessContextRecovery': 'not demonstrated',
    };
  } finally {
    WidgetsBinding.instance.removeTimingsCallback(collect);
  }
}
