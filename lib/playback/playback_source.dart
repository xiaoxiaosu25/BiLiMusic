import 'dart:io';

import 'package:dio/dio.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import 'startup_trace.dart';

/// Product budgets and diagnostics around the fixed provider's public API.
class PlaybackSource extends BilibiliClient {
  PlaybackSource({super.http, super.now}) {
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final trace = StartupTrace.current;
          final limit = restriction;
          final sourceApi =
              options.uri.host == 'api.bilibili.com' &&
              (options.method == 'GET' ||
                  options.uri.path == '/x/internal/gaia-gateway/ExClimbWuzhi');
          // Do not replay an activation, alternate CDN or background read after
          // the first denial. Never intercept unrelated account writes.
          if (limit != null && (trace != null || sourceApi)) {
            trace?.restriction ??= limit;
            handler.reject(DioException(requestOptions: options, error: limit));
            return;
          }
          trace?.request(options);
          handler.next(options);
        },
        onResponse: (res, handler) {
          _observe(res);
          handler.next(res);
        },
        onError: (error, handler) {
          if (error.response != null) _observe(error.response!);
          handler.next(error);
        },
      ),
    );
  }

  DateTime? _until;
  SourceException? _limit;
  SourceException? get restriction =>
      _until != null && now().isBefore(_until!) ? _limit : null;

  void backOff(SourceException error) {
    if (identical(error, restriction)) return;
    if (!['restricted', 'rate-limited'].contains(error.kind)) return;
    _limit = error;
    _until = now().add(error.retryAfter ?? const Duration(seconds: 60));
  }

  Duration? _retryDelay(String? header) {
    if (header == null) return null;
    final seconds = int.tryParse(header);
    if (seconds != null) {
      // A long server cooldown takes precedence over the normal local wait.
      return Duration(seconds: seconds.clamp(1, 0x7fffffff));
    }
    try {
      final delay = HttpDate.parse(header).difference(now());
      if (delay > Duration.zero) return delay;
    } on HttpException {
      // Fall back to the default cooldown for a malformed HTTP date.
    }
    return null;
  }

  void _observe(Response<dynamic> res) {
    final trace = StartupTrace.current;
    final tracked = trace != null && !trace.done && trace.restriction == null;
    final status = res.statusCode;
    if (tracked) {
      trace.response(status);
      if (trace.step == StartupStep.prefix && res.data is ResponseBody) {
        final body = res.data as ResponseBody;
        trace.prefixBytes = 0;
        body.stream = body.stream.map((chunk) {
          if (!trace.done) trace.prefixBytes += chunk.length;
          return chunk;
        });
      }
    }
    // The same denial can be reported inside an otherwise successful API
    // envelope. Read only the numeric code, never retain the response.
    final body = res.data;
    final code = body is String && status == 200
        ? int.tryParse(
            RegExp(r'^\s*\{\s*"code"\s*:\s*(-412|-352)\s*[,}]')
                    .firstMatch(body)?[1] ??
                '',
          )
        : null;
    if (status != 412 && status != 403 && status != 429 && code == null) return;
    // UI search/metadata/comment calls outside StartupTrace share this client;
    // enter cooldown on their first API denial so retries cannot fan out.
    if (!tracked &&
        (res.requestOptions.uri.host != 'api.bilibili.com' ||
            restriction != null)) {
      return;
    }
    final error = SourceException(
      status == 429 ? 'rate-limited' : 'restricted',
      '来源暂时限制请求，请稍后重试',
      code: code ?? status,
      retryAfter: _retryDelay(res.headers['retry-after']?.firstOrNull),
    );
    if (tracked) trace.restriction = error;
    backOff(error);
  }

  // Only successful, raw, default-order first pages. Never cache URLs here.
  final _pages = <String, ({DateTime until, List<MediaEntry> items})>{};
  int _epoch = 0;
  @override
  void cancelAll() {
    _epoch++;
    _pages.clear();
    super.cancelAll();
  }

  Future<List<MediaEntry>> candidates(String query, CancelToken? token) async {
    final trace = StartupTrace.current;
    final cached = _pages.remove(query);
    final hit = cached != null && now().isBefore(cached.until);
    trace?.begin(StartupStep.search, cached: hit);
    if (hit) {
      _pages[query] = cached;
      return cached.items;
    }
    final epoch = _epoch;
    final page = await searchVideos(query, cancelToken: token);
    if (epoch != _epoch || token?.isCancelled == true) {
      throw const SourceException('cancelled', '已取消播放');
    }
    if (page.items.isNotEmpty) {
      if (_pages.length >= 16) _pages.remove(_pages.keys.first);
      _pages[query] = (
        until: now().add(const Duration(seconds: 45)),
        items: List.unmodifiable(page.items),
      );
    }
    return page.items;
  }

  @override
  Future<PreparedAudio> prepare(
    SourceRef ref, {
    AudioQuality quality = AudioQuality.automatic,
    String? formatId,
    CancelToken? cancelToken,
    bool checkPrefix = false,
  }) async {
    final trace = StartupTrace.current;
    void check() {
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '已取消播放');
      }
      if (restriction case final error?) throw error;
    }

    if (trace?.step != StartupStep.metadata) trace?.begin(StartupStep.metadata);
    check();
    final entry = await metadata(ref, cancelToken: cancelToken);
    trace?.parts = entry.parts.length;
    check();
    trace?.begin(StartupStep.tracks);
    final formats = await tracks(entry.ref, cancelToken: cancelToken);
    check();
    trace?.tracks = formats.length;
    trace?.begin(StartupStep.address);
    var track = selectAudioTrack(formats, quality, formatId: formatId);
    const headers = {
      'User-Agent': sourceUserAgent,
      'Referer': 'https://www.bilibili.com/',
    };
    if (checkPrefix) {
      trace?.begin(StartupStep.prefix);
      track = await checkAudioPrefix(
        http,
        track,
        headers: headers,
        cancelToken: cancelToken,
        budget: const Duration(seconds: 6),
      );
      check();
    }
    final deadline = int.tryParse(
      Uri.parse(track.url).queryParameters['deadline'] ?? '',
    );
    return PreparedAudio(
      entry,
      track,
      headers: headers,
      expiresAt: deadline == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(deadline * 1000),
    );
  }
}
