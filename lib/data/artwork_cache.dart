import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'artwork_url.dart';

const _dataArtworkCacheMaxBytes = 16 * 1024 * 1024;
const _dataArtworkCacheMaxEntries = 32;
final Map<String, Uint8List> _dataArtworkCache = <String, Uint8List>{};
int _dataArtworkCacheBytes = 0;

const artworkRequestTimeout = Duration(seconds: 15);
const artworkDownloadTimeout = Duration(seconds: 30);
const maxArtworkDownloadBytes = 12 * 1024 * 1024;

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
      if (await file.length() > maxArtworkDownloadBytes) {
        await file.delete();
        return null;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        await file.delete();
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

  static Future<String?> _localPath(String url, Uri? uri) async {
    try {
      final file = uri?.scheme == 'file' ? File.fromUri(uri!) : File(url);
      return await file.exists() ? file.path : null;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _cachedPath(File file) async {
    try {
      if (!await file.exists()) return null;
      final length = await file.length();
      if (length <= 0 || length > maxArtworkDownloadBytes) {
        await file.delete();
        return null;
      }
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Returns the local disk cache path for [url] if it is already cached on disk.
  static Future<String?> cachedFilePath(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.isEmpty || uri.scheme == 'file') {
      final local = await _localPath(trimmed, uri);
      if (local != null || uri?.scheme == 'file') return local;
    }
    final directory = await _directory();
    return directory == null ? null : _cachedPath(_file(directory, trimmed));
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
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.isEmpty || uri.scheme == 'file') {
      final local = await _localPath(trimmed, uri);
      if (local != null || uri?.scheme == 'file') return local;
    }
    final directory = await _directory();
    if (directory == null) return null;
    final file = _file(directory, trimmed);
    return _inFlightFileCache.putIfAbsent(file.path, () async {
      HttpClientRequest? request;
      HttpClient? transientClient;
      try {
        final existing = await _cachedPath(file);
        if (existing != null) return existing;
        if (trimmed.startsWith('data:image/')) {
          final bytes = dataArtworkBytes(trimmed);
          if (bytes.isEmpty || !_looksLikeImage(bytes)) return null;
          await _writeFile(directory, file, bytes);
          return await _cachedPath(file);
        }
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
        final client = transientClient ?? sharedArtworkHttpClient;
        request = await client.getUrl(uri).timeout(artworkRequestTimeout);
        applyArtworkRequestHeaders(request, resolvedHeaders);
        final response = await request.close().timeout(artworkRequestTimeout);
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
              if (builder.length + chunk.length > maxArtworkDownloadBytes) {
                request?.abort();
                return false;
              }
              builder.add(chunk);
            }
            return true;
          }

          final completed = await read().timeout(artworkDownloadTimeout);
          if (!completed) return null;
        } finally {
          await iterator.cancel();
        }
        final bytes = builder.takeBytes();
        if (bytes.isEmpty || !_looksLikeImage(bytes)) return null;
        await _writeFile(directory, file, bytes);
        return await _cachedPath(file);
      } catch (_) {
        try {
          request?.abort();
        } catch (_) {}
        return null;
      } finally {
        transientClient?.close();
        _inFlightFileCache.remove(file.path);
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
    if (bytes.isEmpty) return;
    final directory = await _directory();
    if (directory == null) return;
    await _writeFile(directory, _file(directory, url), bytes);
  }

  static Future<void> _writeFile(
    Directory directory,
    File file,
    Uint8List bytes,
  ) async {
    File? temp;
    try {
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

/// Default [HttpOverrides] for the app so no `Dart/...` User-Agent leaks on
/// direct `NetworkImage` or third-party HTTP calls.
class AppArtworkHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..userAgent = sourceUserAgent;
}

final HttpClient sharedArtworkHttpClient = HttpClient()
  ..autoUncompress = false
  ..connectionTimeout = const Duration(seconds: 10)
  ..userAgent = null;

void applyArtworkRequestHeaders(
  HttpClientRequest request,
  Map<String, String> headers,
) {
  final hasUserAgent = headers.keys.any(
    (name) => name.toLowerCase() == HttpHeaders.userAgentHeader,
  );
  if (!hasUserAgent) {
    request.headers.set(HttpHeaders.userAgentHeader, sourceUserAgent);
  }
  headers.forEach(request.headers.set);
}
