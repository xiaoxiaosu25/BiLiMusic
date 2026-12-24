import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../playback/startup_trace.dart';

/// Diagnostics deliberately record typed facts, never exception messages,
/// request bodies, cookies or temporary playback URLs.
class DiagnosticsLog {
  DiagnosticsLog(this.directory);
  final String directory;
  String get path => p.join(directory, 'logs', 'client.jsonl');

  static Map<String, Object?> failureFacts(Object failure) => {
    'type': failure.runtimeType.toString(),
    if (failure is FileSystemException) 'osCode': failure.osError?.errorCode,
    if (failure is SqliteException) ...{
      'sqliteCode': failure.resultCode,
      'sqliteExtendedCode': failure.extendedResultCode,
    },
    if (failure is PlatformException) ...{
      'platformCode': failure.code,
      if (failure.details is int) 'nativeCode': failure.details,
    },
    if (failure is SourceException) 'sourceKind': failure.kind,
  };

  Future<bool> startup(StartupTrace trace) =>
      write('playback-startup', trace: trace);

  Future<bool> write(
    String event, {
    Object? failure,
    StartupTrace? trace,
    int? startupElapsedMs,
  }) async {
    try {
      final log = File(path);
      await log.parent.create(recursive: true);
      if (await log.exists() && await log.length() > 256 * 1024) {
        final previous = File('$path.previous');
        if (await previous.exists()) await previous.delete();
        await log.rename(previous.path);
      }
      await log.writeAsString(
        '${jsonEncode({'at': DateTime.now().toUtc().toIso8601String(), 'event': event, 'pid': pid, 'startupElapsedMs': ?startupElapsedMs, if (failure != null) 'failure': failureFacts(failure), if (trace != null) 'startup': trace.toJson()})}\n',
        mode: FileMode.append,
        flush: true,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
