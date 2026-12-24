import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart'
    show State, StatefulWidget, Widget, BuildContext;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../data/artwork_url.dart';

const _dataArtworkCacheMaxBytes = 16 * 1024 * 1024;
const _dataArtworkCacheMaxEntries = 32;
final Map<String, Uint8List> _dataArtworkCache = <String, Uint8List>{};
int _dataArtworkCacheBytes = 0;

const _artworkRequestTimeout = Duration(seconds: 15);
const _artworkDownloadTimeout = Duration(seconds: 30);
const _artworkRetryDelay = Duration(milliseconds: 350);
const _maxArtworkDownloadBytes = 12 * 1024 * 1024;

/// Decodes embedded `data:image/...` artwork once per URL and keeps a bounded
/// LRU so repeated builds reuse the same byte buffer and image cache key.
Uint8List dataArtworkBytes(String url) {
  final cached = _dataArtworkCache.remove(url);
  if (cached != null) {
    _dataArtworkCache[url] = cached;
    return cached;
  }
  final bytes = base64Decode(url.split(',').last);
  if (bytes.isNotEmpty) {
    _dataArtworkCache[url] = bytes;
    _dataArtworkCacheBytes += bytes.length;
    while (_dataArtworkCache.length > 1 &&
        (_dataArtworkCacheBytes > _dataArtworkCacheMaxBytes ||
            _dataArtworkCache.length > _dataArtworkCacheMaxEntries)) {
      final oldest = _dataArtworkCache.keys.first;
      final removed = _dataArtworkCache.remove(oldest);
      if (removed != null) _dataArtworkCacheBytes -= removed.length;
    }
  }
  return bytes;
}

/// Sizes Flutter's in-memory image cache for the current platform. Desktop
/// windows show many large covers at once, while phones show fewer images.
void configureArtworkImageCache({required bool desktop}) {
  final cache = PaintingBinding.instance.imageCache;
  cache.maximumSize = desktop ? 1200 : 800;
  cache.maximumSizeBytes = desktop ? 256 * 1024 * 1024 : 128 * 1024 * 1024;
}

/// Best-effort persistent cache for remote artwork bytes. It avoids downloading
/// the same cover/avatar again after an app restart or after the in-memory
/// image cache evicted an entry.
class ArtworkDiskCache {
  ArtworkDiskCache._();

  static const int maxBytes = 256 * 1024 * 1024;
  static const int _pruneEveryWrites = 8;
  static Future<Directory?>? _directoryFuture;
  static Directory? _verificationDirectory;
  static int _writes = 0;
  static bool _pruning = false;

  static Future<Directory?> _directory() =>
      _directoryFuture ??= _resolveDirectory();

  static void useVerificationDirectory(String dataDirectory) {
    _verificationDirectory = Directory(p.join(dataDirectory, 'artwork-cache'));
    _directoryFuture = null;
  }

  static Future<Directory?> _resolveDirectory() async {
    try {
      final directory =
          _verificationDirectory ??
          Directory(
            p.join(
              (await getApplicationCacheDirectory()).path,
              'artwork-cache',
            ),
          );
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      return directory;
    } catch (_) {
      return null;
    }
  }

  static File _file(Directory directory, String url) {
    final digest = sha1.convert(utf8.encode(url)).toString();
    return File(p.join(directory.path, '$digest.img'));
  }

  static Future<Uint8List?> read(String url) async {
    try {
      final directory = await _directory();
      if (directory == null) return null;
      final file = _file(directory, url);
      if (!await file.exists()) return null;
      if (await file.length() > _maxArtworkDownloadBytes) {
        await remove(url);
        return null;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        await remove(url);
        return null;
      }
      unawaited(
        file.setLastModified(DateTime.now()).then((_) {}, onError: (_) {}),
      );
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static int _tempSequence = 0;
  static final Map<String, Future<String?>> _inFlightFileCache = {};

  /// Returns the local disk cache path for [url] if it is already cached on disk.
  static Future<String?> cachedFilePath(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.scheme == 'file') {
      final local = File.fromUri(parsed);
      return await local.exists() ? local.path : null;
    }
    if (parsed == null || parsed.scheme.isEmpty) {
      final local = File(trimmed);
      if (await local.exists()) return local.path;
    }
    try {
      final directory = await _directory();
      if (directory == null) return null;
      final file = _file(directory, trimmed);
      if (!await file.exists()) return null;
      final length = await file.length();
      if (length <= 0 || length > _maxArtworkDownloadBytes) {
        await remove(trimmed);
        return null;
      }
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Ensures [url] (remote HTTP/HTTPS or embedded `data:image/...`) is cached on
  /// disk and returns its local file path for native consumers (iOS Now Playing /
  /// CarPlay) that cannot reliably supply CDN Referer headers.
  static Future<String?> ensureCachedFilePath(
    String url, {
    Map<String, String>? headers,
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final existing = await cachedFilePath(trimmed);
    if (existing != null) return existing;
    return _inFlightFileCache.putIfAbsent(trimmed, () async {
      HttpClientRequest? request;
      HttpClient? transientClient;
      try {
        if (trimmed.startsWith('data:image/')) {
          final bytes = dataArtworkBytes(trimmed);
          if (bytes.isEmpty || !_looksLikeImage(bytes)) return null;
          await write(trimmed, bytes);
          return await cachedFilePath(trimmed);
        }
        final uri = Uri.tryParse(trimmed);
        if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
          return null;
        }
        final resolvedHeaders = headers ?? artworkRequestHeaders(trimmed);
        final overrides = HttpOverrides.current;
        if (overrides != null && overrides is! AppArtworkHttpOverrides) {
          transientClient = HttpClient()
            ..autoUncompress = false
            ..connectionTimeout = const Duration(seconds: 10)
            ..userAgent = null;
        }
        final client = transientClient ?? ArtworkNetworkImage._sharedClient;
        request = await client.getUrl(uri).timeout(_artworkRequestTimeout);
        final hasUserAgent = resolvedHeaders.keys.any(
          (name) => name.toLowerCase() == HttpHeaders.userAgentHeader,
        );
        if (!hasUserAgent) {
          request.headers.set(HttpHeaders.userAgentHeader, sourceUserAgent);
        }
        resolvedHeaders.forEach(request.headers.set);
        final response = await request.close().timeout(_artworkRequestTimeout);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          unawaited(response.listen(null).cancel());
          return null;
        }
        final mimeType = response.headers.contentType?.mimeType.toLowerCase();
        if (mimeType != null &&
            mimeType.isNotEmpty &&
            !mimeType.startsWith('image/') &&
            mimeType != 'application/octet-stream' &&
            mimeType != 'binary/octet-stream') {
          request.abort();
          return null;
        }
        final compressed =
            response.compressionState ==
            HttpClientResponseCompressionState.compressed;
        final stream = compressed ? gzip.decoder.bind(response) : response;
        final builder = BytesBuilder(copy: false);
        final iterator = StreamIterator(stream);
        try {
          Future<bool> read() async {
            while (await iterator.moveNext()) {
              final chunk = iterator.current;
              if (builder.length + chunk.length > _maxArtworkDownloadBytes) {
                request?.abort();
                return false;
              }
              builder.add(chunk);
            }
            return true;
          }

          final completed = await read().timeout(_artworkDownloadTimeout);
          if (!completed) return null;
        } finally {
          await iterator.cancel();
        }
        final bytes = builder.takeBytes();
        if (bytes.isEmpty || !_looksLikeImage(bytes)) return null;
        await write(trimmed, bytes);
        return await cachedFilePath(trimmed);
      } catch (_) {
        try {
          request?.abort();
        } catch (_) {}
        return null;
      } finally {
        transientClient?.close();
        _inFlightFileCache.remove(trimmed);
      }
    });
  }

  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // JPEG
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
    // PNG
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return true;
    }
    // GIF
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return true;
    }
    // WebP (RIFF....WEBP)
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    // BMP
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
    // ICO
    if (bytes[0] == 0x00 &&
        bytes[1] == 0x00 &&
        bytes[2] == 0x01 &&
        bytes[3] == 0x00) {
      return true;
    }
    // TIFF
    if ((bytes[0] == 0x49 &&
            bytes[1] == 0x49 &&
            bytes[2] == 0x2A &&
            bytes[3] == 0x00) ||
        (bytes[0] == 0x4D &&
            bytes[1] == 0x4D &&
            bytes[2] == 0x00 &&
            bytes[3] == 0x2A)) {
      return true;
    }
    // ISO BMFF (AVIF / HEIF / HEIC): ....ftyp
    if (bytes.length >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return true;
    }
    return false;
  }

  static Future<void> write(String url, Uint8List bytes) async {
    File? temp;
    try {
      if (bytes.isEmpty) return;
      final directory = await _directory();
      if (directory == null) return;
      final file = _file(directory, url);
      temp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.${++_tempSequence}.tmp',
      );
      await temp.writeAsBytes(bytes, flush: false);
      await temp.rename(file.path);
      if (++_writes % _pruneEveryWrites == 0) {
        unawaited(_prune(directory));
      }
    } catch (_) {
      if (temp != null) {
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {}
      }
      // Disk cache is an optimization; network loading must still succeed.
    }
  }

  static Future<void> remove(String url) async {
    try {
      final directory = await _directory();
      if (directory == null) return;
      final file = _file(directory, url);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<void> _prune(Directory directory) async {
    if (_pruning) return;
    _pruning = true;
    try {
      final entries = <(File, FileStat)>[];
      var total = 0;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          entries.add((entity, stat));
          total += stat.size;
        } catch (_) {}
      }
      if (total <= maxBytes) return;
      entries.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final (file, stat) in entries) {
        if (total <= maxBytes) break;
        try {
          await file.delete();
          total -= stat.size;
        } catch (_) {}
      }
    } catch (_) {
      // Ignore pruning failures.
    } finally {
      _pruning = false;
    }
  }
}

class _ArtworkCancelled implements Exception {
  const _ArtworkCancelled();
}

class _ArtworkRequest {
  _ArtworkRequest(this.image);
  final ArtworkNetworkImage image;
  final _cancelled = Completer<void>();
  HttpClientRequest? connection;
  bool get cancelled => _cancelled.isCompleted;

  void cancel() {
    if (cancelled) return;
    _cancelled.complete();
    connection?.abort(const _ArtworkCancelled());
  }

  Future<T> wait<T>(Future<T> work) => Future.any([
    work,
    _cancelled.future.then<T>((_) => throw const _ArtworkCancelled()),
  ]);
}

/// Keep artwork loads alive while any mounted consumer shares the image key.
class ArtworkImageDemand extends StatefulWidget {
  const ArtworkImageDemand({
    super.key,
    required this.image,
    required this.child,
  });
  final ArtworkNetworkImage image;
  final Widget child;

  @override
  State<ArtworkImageDemand> createState() => _ArtworkImageDemandState();
}

class _ArtworkImageDemandState extends State<ArtworkImageDemand> {
  @override
  void initState() {
    super.initState();
    widget.image._retain();
  }

  @override
  void didUpdateWidget(covariant ArtworkImageDemand oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image == widget.image) return;
    oldWidget.image._release();
    widget.image._retain();
  }

  @override
  void dispose() {
    widget.image._release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ArtworkRequestLimiter {
  static const int _maxConcurrent = 6;
  static const int _maxWaiting = 48;
  static int _active = 0;
  static final _waiters = <(_ArtworkRequest, Completer<void>)>[];

  static Future<void> acquire(_ArtworkRequest request) {
    if (request.cancelled) return Future.error(const _ArtworkCancelled());
    if (_active < _maxConcurrent) {
      _active++;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    final waiter = (request, completer);
    if (_waiters.length == _maxWaiting) {
      final firstThumbnail = _waiters.indexWhere(
        (item) => !item.$1.image.priority,
      );
      if (firstThumbnail < 0 && !request.image.priority) {
        return Future.error(const _ArtworkCancelled());
      }
      final dropped = _waiters.removeAt(
        firstThumbnail < 0 ? 0 : firstThumbnail,
      );
      dropped.$2.completeError(const _ArtworkCancelled());
    }
    _waiters.add(waiter);
    unawaited(
      request._cancelled.future.then((_) {
        if (_waiters.remove(waiter)) {
          completer.completeError(const _ArtworkCancelled());
        }
      }),
    );
    return completer.future;
  }

  static void release() {
    if (_waiters.isNotEmpty) {
      final priority = _waiters.lastIndexWhere(
        (item) => item.$1.image.priority,
      );
      _waiters
          .removeAt(priority < 0 ? _waiters.length - 1 : priority)
          .$2
          .complete();
    } else if (_active > 0) {
      _active--;
    }
  }
}

bool _shouldRetryArtwork(Object error) {
  if (error is NetworkImageLoadException) {
    return error.statusCode == 429 || error.statusCode >= 500;
  }
  return error is IOException || error is TimeoutException;
}

/// Default [HttpOverrides] for the app so no `Dart/...` User-Agent leaks on
/// direct `NetworkImage` or third-party HTTP calls.
class AppArtworkHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..userAgent = sourceUserAgent;
}

/// Fetches remote artwork with exact request headers so CDNs do not reject
/// Dart's default `Dart/...` User-Agent appended by `NetworkImage`.
@immutable
class ArtworkNetworkImage extends ImageProvider<ArtworkNetworkImage> {
  const ArtworkNetworkImage(
    this.url, {
    this.scale = 1.0,
    this.headers = const {},
    this.managed = false,
    this.priority = false,
  });

  final String url;
  final double scale;
  final Map<String, String> headers;
  final bool managed;
  final bool priority;
  static final _consumers = <ArtworkNetworkImage, int>{};
  static final _requests = <ArtworkNetworkImage, Set<_ArtworkRequest>>{};

  void _retain() =>
      _consumers.update(this, (count) => count + 1, ifAbsent: () => 1);

  void _release() {
    final count = _consumers[this];
    if (count == null) return;
    if (count > 1) {
      _consumers[this] = count - 1;
      return;
    }
    _consumers.remove(this);
    scheduleMicrotask(() {
      if (_consumers.containsKey(this)) return;
      for (final request in _requests[this] ?? const <_ArtworkRequest>{}) {
        request.cancel();
      }
    });
  }

  static final HttpClient _sharedClient = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = null;

  @override
  Future<ArtworkNetworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ArtworkNetworkImage>(this);

  @override
  ImageStreamCompleter loadImage(
    ArtworkNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => [
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<ArtworkNetworkImage>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    ArtworkNetworkImage key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    assert(key == this);
    final load = _ArtworkRequest(key);
    if (key.managed) (_requests[key] ??= {}).add(load);
    final overrides = HttpOverrides.current;
    final useDiskCache = overrides is AppArtworkHttpOverrides;
    final HttpClient? transientClient =
        overrides != null && overrides is! AppArtworkHttpOverrides
        ? (HttpClient()..connectionTimeout = const Duration(seconds: 10))
        : null;
    final client = transientClient ?? _sharedClient;
    try {
      if (useDiskCache) {
        final cached = await ArtworkDiskCache.read(key.url);
        if (cached != null) {
          try {
            final buffer = await ui.ImmutableBuffer.fromUint8List(cached);
            return await decode(buffer);
          } catch (_) {
            await ArtworkDiskCache.remove(key.url);
          }
        }
      }
      final resolved = Uri.base.resolve(key.url);
      if (transientClient != null) {
        transientClient.userAgent = null;
      }
      final bytes = await _fetchBytes(load, resolved, client, chunkEvents);
      if (bytes.isEmpty) {
        throw StateError('ArtworkNetworkImage is an empty file: $resolved');
      }
      if (useDiskCache) {
        unawaited(ArtworkDiskCache.write(key.url, bytes));
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (error) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      if (_requests[key] case final requests?) {
        requests.remove(load);
        if (requests.isEmpty) _requests.remove(key);
      }
      transientClient?.close();
      await chunkEvents.close();
    }
  }

  Future<Uint8List> _fetchBytes(
    _ArtworkRequest load,
    Uri resolved,
    HttpClient client,
    StreamController<ImageChunkEvent> chunkEvents,
  ) async {
    final key = load.image;
    Object? lastError;
    StackTrace? lastStack;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await load.wait(Future<void>.delayed(_artworkRetryDelay));
      }
      await _ArtworkRequestLimiter.acquire(load);
      HttpClientRequest? request;
      try {
        final connected = await load.wait<HttpClientRequest>(
          client
              .getUrl(resolved)
              .then((clientRequest) {
                if (load.cancelled) {
                  clientRequest.abort(const _ArtworkCancelled());
                  throw const _ArtworkCancelled();
                }
                return clientRequest;
              })
              .timeout(_artworkRequestTimeout),
        );
        request = load.connection = connected;
        final hasUserAgent = key.headers.keys.any(
          (name) => name.toLowerCase() == HttpHeaders.userAgentHeader,
        );
        if (!hasUserAgent) {
          connected.headers.set(HttpHeaders.userAgentHeader, sourceUserAgent);
        }
        key.headers.forEach(connected.headers.set);

        final response = await load.wait(
          connected.close().timeout(_artworkRequestTimeout),
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          unawaited(response.listen(null).cancel());
          throw NetworkImageLoadException(
            statusCode: response.statusCode,
            uri: resolved,
          );
        }
        return await _readBody(response, load, chunkEvents);
      } catch (error, stack) {
        lastError = error;
        lastStack = stack;
        try {
          request?.abort();
        } catch (_) {}
        if (!load.cancelled && attempt == 0 && _shouldRetryArtwork(error)) {
          continue;
        }
        Error.throwWithStackTrace(error, stack);
      } finally {
        load.connection = null;
        _ArtworkRequestLimiter.release();
      }
    }
    Error.throwWithStackTrace(lastError!, lastStack!);
  }

  Future<Uint8List> _readBody(
    HttpClientResponse response,
    _ArtworkRequest load,
    StreamController<ImageChunkEvent> events,
  ) async {
    final compressed =
        response.compressionState ==
        HttpClientResponseCompressionState.compressed;
    final stream = compressed ? gzip.decoder.bind(response) : response;
    final iterator = StreamIterator(stream);
    final bytes = BytesBuilder(copy: false);
    Future<Uint8List> read() async {
      while (await iterator.moveNext()) {
        final chunk = iterator.current;
        if (bytes.length + chunk.length > _maxArtworkDownloadBytes) {
          throw StateError('封面文件过大');
        }
        bytes.add(chunk);
        events.add(
          ImageChunkEvent(
            cumulativeBytesLoaded: bytes.length,
            expectedTotalBytes: compressed || response.contentLength < 0
                ? null
                : response.contentLength,
          ),
        );
      }
      return bytes.takeBytes();
    }

    try {
      return await load.wait(read().timeout(_artworkDownloadTimeout));
    } finally {
      await iterator.cancel();
    }
  }

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) return false;
    return other is ArtworkNetworkImage &&
        other.url == url &&
        other.scale == scale &&
        other.managed == managed &&
        mapEquals(other.headers, headers);
  }

  @override
  int get hashCode => Object.hash(
    url,
    scale,
    managed,
    Object.hashAllUnordered(
      headers.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );

  @override
  String toString() =>
      '${objectRuntimeType(this, 'ArtworkNetworkImage')}("$url", scale: ${scale.toStringAsFixed(1)})';
}
