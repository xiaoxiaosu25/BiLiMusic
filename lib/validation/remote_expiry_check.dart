import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../platform/native_window.dart';
import 'smoke.dart';

/// Keeps the unmodified signed lease only in memory until its upstream deadline.
/// It neither changes the system clock nor supplies a shortened test lease.
Future<Map<String, Object?>> runRemoteExpiryEvidence(AppState app) async {
  final player = app.playback;
  await player.pause();
  await player.seek(const Duration(seconds: 17));
  final original = player.committed;
  final expiry = original?.expiresAt;
  if (original?.track == null || expiry == null) {
    throw StateError('The real remote audio lease has no signed expiry');
  }
  final started = DateTime.now().toUtc();
  if (!expiry.isAfter(started) || expiry.difference(started).inHours >= 8) {
    throw StateError(
      'The real signed expiry is outside this 8-hour verification',
    );
  }
  final queueIds = player.queue.items.map((item) => item.id).toList();
  final queueId = player.queue.currentId;
  final selectedFormat = original!.track!.id;
  final progress = File('${app.dataDirectory}/natural-expiry-progress.jsonl');
  Future<void> record(Map<String, Object?> values) async {
    await progress.writeAsString(
      '${jsonEncode({'at': DateTime.now().toUtc().toIso8601String(), ...values})}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  final reads = <Map<String, Object?>>[];
  final observer = InterceptorsWrapper(
    onResponse: (response, handler) {
      reads.add({
        'at': DateTime.now().toUtc().toIso8601String(),
        'status': response.statusCode,
        'originalAddress':
            response.requestOptions.uri.toString() == original.uri,
      });
      handler.next(response);
    },
    onError: (error, handler) {
      reads.add({
        'at': DateTime.now().toUtc().toIso8601String(),
        'status': error.response?.statusCode,
        'transport': error.type.name,
        'originalAddress': error.requestOptions.uri.toString() == original.uri,
      });
      handler.next(error);
    },
  );
  app.source.http.interceptors.add(observer);
  try {
    await checkAudioPrefix(
      app.source.http,
      original.track!,
      headers: original.headers,
    );
    await record({
      'phase': 'waiting-real-signed-expiry',
      'pid': pid,
      'expiresAt': expiry.toUtc().toIso8601String(),
      'ref': original.entry?.ref.toJson(),
      'formatId': selectedFormat,
      'queueId': queueId,
      'initialPrefix': List.of(reads),
      'addressesPersisted': false,
    });
    await NativeWindow.hide();
    while (DateTime.now().isBefore(expiry.add(const Duration(seconds: 3)))) {
      final remaining = expiry
          .add(const Duration(seconds: 3))
          .difference(DateTime.now());
      await Future<void>.delayed(
        remaining > const Duration(minutes: 1)
            ? const Duration(minutes: 1)
            : remaining,
      );
      await record({
        'phase': 'waiting-real-signed-expiry',
        'remainingSeconds': expiry.difference(DateTime.now()).inSeconds,
        'positionMs': player.position.inMilliseconds,
        'wantsPlaying': player.wantsPlaying,
      });
    }
    var rejected = false;
    final attempts = <Map<String, Object?>>[];
    final rejectionDeadline = DateTime.now().add(const Duration(minutes: 10));
    do {
      reads.clear();
      var prefixAccepted = true;
      try {
        await checkAudioPrefix(
          app.source.http,
          original.track!,
          headers: original.headers,
        );
      } on SourceException {
        prefixAccepted = false;
      }
      rejected =
          !prefixAccepted &&
          reads.any((row) => [401, 403, 410].contains(row['status']));
      final attempt = {
        'prefixAccepted': prefixAccepted,
        'reads': List.of(reads),
      };
      attempts.add(attempt);
      await record({'phase': 'expired-address-prefix-check', ...attempt});
      if (rejected || DateTime.now().isAfter(rejectionDeadline)) break;
      await Future<void>.delayed(const Duration(seconds: 30));
    } while (true);
    final refreshing = player.resume();
    await player.pause();
    await refreshing;
    final restored = player.committed;
    final pausedPosition = player.position;
    final stable =
        restored != null &&
        restored.entry?.ref == original.entry?.ref &&
        restored.track?.id == selectedFormat &&
        restored.uri != original.uri &&
        restored.expiresAt?.isAfter(DateTime.now()) == true &&
        player.queue.currentId == queueId &&
        jsonEncode(player.queue.items.map((item) => item.id).toList()) ==
            jsonEncode(queueIds) &&
        pausedPosition == const Duration(seconds: 17) &&
        !player.wantsPlaying &&
        player.error == null;
    var decodedAfterResume = false;
    if (stable) {
      await player.resume();
      await waitForVerification(
        () =>
            player.playing &&
            player.position >
                pausedPosition + const Duration(milliseconds: 250),
        'fresh signed audio after real expiry',
      );
      decodedAfterResume = true;
      await player.pause();
    }
    final result = <String, Object?>{
      'success': rejected && stable && decodedAfterResume,
      'startedAt': started.toIso8601String(),
      'finishedAt': DateTime.now().toUtc().toIso8601String(),
      'expiresAt': expiry.toUtc().toIso8601String(),
      'expiredAddressRejected': rejected,
      'expiredPrefixAttempts': attempts,
      'exactTrackQueuePositionAndLatestPauseRetained': stable,
      'freshNativeDecodeAfterResume': decodedAfterResume,
      'ref': restored?.entry?.ref.toJson(),
      'formatId': restored?.track?.id,
      'pausedPositionMs': pausedPosition.inMilliseconds,
      'resumedPositionMs': player.position.inMilliseconds,
      'decodedAudio': player.decodedAudio,
      'progressFile': progress.path,
      'method': 'Unmodified signed upstream deadline passed in real wall-clock time; fixed public prefix check observed HTTP responses; normal resume refreshed the same track in the sole native decoder',
      'addressesPersisted': false,
    };
    await record({'phase': 'completed', ...result});
    return result;
  } finally {
    app.source.http.interceptors.remove(observer);
  }
}
