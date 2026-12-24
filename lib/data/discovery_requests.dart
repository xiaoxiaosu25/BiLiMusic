import 'dart:async';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

/// Advance independently as requests finish, while keeping the existing
/// three-read limit for each discovery operation.
Future<void> runDiscoveryReads<T>(
  List<T> items,
  CancelToken parent,
  Future<void> Function(T item) read,
) async {
  var index = 0;
  Future<void> worker() async {
    while (!parent.isCancelled && index < items.length) {
      await read(items[index++]);
    }
  }

  await Future.wait(List.generate(3, (_) => worker()));
}

/// A child timeout releases its slot without cancelling other sources.
/// Adapters that return late still see a cancelled token when they commit.
Future<T> boundedDiscoveryRead<T>(
  CancelToken parent,
  Duration budget,
  Future<T> Function(CancelToken token) read,
) async {
  final token = CancelToken();
  if (parent.isCancelled) throw parent.cancelError!;
  final cancelled = parent.whenCancel.then<T>((failure) {
    token.cancel();
    throw failure;
  });
  return Future.any<T>([Future.sync(() => read(token)), cancelled]).timeout(
    budget,
    onTimeout: () {
      token.cancel();
      throw const SourceException('timeout', '读取超时，请稍后重试');
    },
  );
}
