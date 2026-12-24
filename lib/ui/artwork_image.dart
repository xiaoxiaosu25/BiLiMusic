import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart'
    show State, StatefulWidget, Widget, BuildContext;

import '../data/artwork_cache.dart';

const _artworkRetryDelay = Duration(milliseconds: 350);

/// Sizes Flutter's in-memory image cache for the current platform. Desktop
/// windows show many large covers at once, while phones show fewer images.
void configureArtworkImageCache({required bool desktop}) {
  final cache = PaintingBinding.instance.imageCache;
  cache.maximumSize = desktop ? 1200 : 800;
  cache.maximumSizeBytes = desktop ? 256 * 1024 * 1024 : 128 * 1024 * 1024;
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
    final client = transientClient ?? sharedArtworkHttpClient;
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
              .timeout(artworkRequestTimeout),
        );
        request = load.connection = connected;
        applyArtworkRequestHeaders(connected, key.headers);

        final response = await load.wait(
          connected.close().timeout(artworkRequestTimeout),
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
        if (bytes.length + chunk.length > maxArtworkDownloadBytes) {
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
      return await load.wait(read().timeout(artworkDownloadTimeout));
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
