import 'dart:async';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../data/favorite_sync.dart';

/// An isolated remote collection. Every write is an in-memory fixture effect;
/// this implementation has no HTTP client and cannot write a real account.
class FavoriteFixture implements FavoriteRemote {
  @override
  String? accountId = '42';
  @override
  int generation = 0;
  final foldersById = <String, FavoriteFolder>{
    '501': const FavoriteFolder('501', '隔离收藏夹', 0, private: true),
  };
  final resources = <String, Map<String, FavoriteResource>>{'501': {}};
  final writes = <Map<String, dynamic>>[];
  int reads = 0, creates = 0;
  bool complete = true,
      failAfterWrite = false,
      failAfterCreate = false,
      applyWrites = true;
  final failReads = <int>{};
  int createCopies = 1;
  String? metadataFailure;
  Future<void> Function(int, CancelToken)? onRead;
  Future<void> Function(Map<String, dynamic>, CancelToken)? onWrite;
  Future<void> Function(SourceRef, CancelToken)? onMetadata;
  static const bvs = ['BV1GJ411x7h7', 'BV1k3411f7mX', 'BV1xx411c7mD'];
  static MediaEntry entry(int number, {int part = 1}) => MediaEntry(
    ref: SourceRef(bvs[number - 1], cid: '${number * 100 + part}'),
    title: ['风从远方来', '夜航', '落日来信'][number - 1] + (part == 1 ? '' : ' · 现场'),
    artists: const ['隔离演示歌手'],
    uploader: '隔离作者',
    uploaderId: '42',
    aid: '$number',
    duration: const Duration(seconds: 120),
  );
  static FavoriteResource resource(int number, {bool available = true}) =>
      FavoriteResource(
        aid: '$number',
        bvid: bvs[number - 1],
        title: entry(number).title,
        available: available,
      );
  void seed(Iterable<int> numbers, {String folder = '501'}) {
    resources[folder] = {
      for (final number in numbers) '$number': resource(number),
    };
  }

  @override
  Future<void> verify(String account, CancelToken token) async {
    if (accountId != account) {
      throw const SourceException('authentication', '隔离账号已失效');
    }
    if (token.isCancelled) throw const SourceException('cancelled', '隔离读取已取消');
  }

  @override
  Future<List<FavoriteFolder>> folders(CancelToken token) async =>
      foldersById.values.toList();
  @override
  Future<FavoriteSnapshot> read(String folder, CancelToken token) async {
    final count = ++reads;
    await onRead?.call(count, token);
    if (failReads.contains(count)) {
      throw const SourceException('upstream', '隔离分页失败');
    }
    final rows = (resources[folder] ?? {}).values.toList();
    return FavoriteSnapshot(rows, total: rows.length, complete: complete);
  }

  @override
  Future<MediaEntry> metadata(SourceRef ref, CancelToken token) async {
    await onMetadata?.call(ref, token);
    if (metadataFailure != null) {
      throw SourceException(metadataFailure!, '隔离资料暂不可读');
    }
    final number = bvs.indexOf(ref.bvid) + 1;
    if (number == 0) throw const SourceException('not-found', '隔离资源不存在');
    final first = entry(number);
    return MediaEntry(
      ref: first.ref,
      title: first.title,
      artists: first.artists,
      aid: first.aid,
      duration: first.duration,
      uploader: first.uploader,
      uploaderId: first.uploaderId,
      parts: [first, entry(number, part: 2)],
    );
  }

  @override
  Future<void> change(
    String folder,
    String aid,
    bool add,
    CancelToken token,
  ) async {
    final operation = {'folder': folder, 'aid': aid, 'add': add};
    writes.add(operation);
    if (applyWrites) {
      final rows = resources.putIfAbsent(folder, () => {});
      if (add) {
        rows[aid] = resource(int.parse(aid));
      } else {
        rows.remove(aid);
      }
    }
    await onWrite?.call(operation, token);
    if (failAfterWrite) {
      failAfterWrite = false;
      throw const SourceException('unknown-result', '隔离写入响应超时，实际已生效');
    }
  }

  @override
  Future<FavoriteFolder> create(
    String title,
    bool private,
    CancelToken token,
  ) async {
    creates++;
    FavoriteFolder? first;
    for (var i = 0; i < createCopies; i++) {
      final folder = FavoriteFolder(
        '${700 + creates * 10 + i}',
        title,
        0,
        private: private,
      );
      foldersById[folder.id] = folder;
      resources[folder.id] = {};
      first ??= folder;
    }
    if (failAfterCreate) {
      throw const SourceException('unknown-result', '隔离新建响应超时');
    }
    return first!;
  }
}
