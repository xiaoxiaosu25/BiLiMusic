import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'contracts.dart';
import 'audio_prefix.dart';
part 'youtube_web.dart';

/// The host selects an installed tool. No shell, installation, cookies,
/// background service or persistent media cache is created by this library.
abstract interface class SourceToolPort {
  Future<String> run(
    String executable,
    List<String> arguments, {
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 45),
    int maxBytes = 16 * 1024 * 1024,
  });
}

class NativeSourceToolPort implements SourceToolPort {
  @override
  Future<String> run(
    String executable,
    List<String> arguments, {
    CancelToken? cancelToken,
    Duration timeout = const Duration(seconds: 45),
    int maxBytes = 16 * 1024 * 1024,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '取源已取消');
    }
    Process process;
    try {
      process = await Process.start(executable, arguments, runInShell: false);
    } on ProcessException {
      throw const SourceException(
        'tool-unavailable',
        'YouTube 取源工具不能启动，请检查本机配置',
      );
    }
    var timedOut = false, overflow = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      process.kill();
    });
    unawaited(cancelToken?.whenCancel.then((_) => process.kill()));
    if (cancelToken?.isCancelled == true) process.kill();
    Future<Uint8List> collect(Stream<List<int>> stream, int bound) async {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in stream) {
        if (bytes.length + chunk.length > bound) {
          overflow = true;
          process.kill();
          continue;
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    }

    try {
      final stdout = collect(process.stdout, maxBytes);
      final stderr = collect(process.stderr, 128 * 1024);
      final exit = await process.exitCode;
      final output = utf8.decode(await stdout, allowMalformed: true);
      final issue = utf8.decode(await stderr, allowMalformed: true);
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '取源已取消');
      }
      if (timedOut) {
        throw const SourceException('network', 'YouTube 读取超时，请检查网络后重试');
      }
      if (overflow) throw const SourceException('budget', 'YouTube 返回资料超过读取上限');
      if (exit != 0) {
        final lower = issue.toLowerCase();
        if (lower.contains('not available in your country') ||
            lower.contains('geo restricted')) {
          throw const SourceException('region', '此视频在当前地区不可用');
        }
        if (lower.contains('sign in') ||
            lower.contains('private video') ||
            lower.contains('age-restricted')) {
          throw const SourceException(
            'authentication',
            'YouTube 要求账号或访问验证；当前仅接入公开视频',
          );
        }
        if (lower.contains('video unavailable') ||
            lower.contains('removed by') ||
            lower.contains('video has been removed')) {
          throw const SourceException('not-found', 'YouTube 已明确报告该视频不存在');
        }
        if (lower.contains('unable to download') ||
            lower.contains('timed out') ||
            lower.contains('connection') ||
            lower.contains('certificate')) {
          throw const SourceException('network', 'YouTube 网络读取失败，暂时无法确认来源状态');
        }
        throw const SourceException(
          'tool-extraction',
          'YouTube 取源工具未完成解析，请检查工具版本与访问条件',
        );
      }
      return output;
    } finally {
      timer.cancel();
    }
  }
}

class YoutubeClient {
  YoutubeClient({
    this.executable = '',
    this.nodeRuntime,
    this.prefixArgs = const [],
    SourceToolPort? tool,
    Dio? http,
  }) : tool = tool ?? NativeSourceToolPort(),
       http = http ?? Dio();
  String executable;
  String? nodeRuntime;
  List<String> prefixArgs;
  final SourceToolPort tool;
  final Dio http;
  bool enabled = false, _closed = false;
  int _generation = 0;
  final Set<CancelToken> _tokens = {};
  final Set<Future<Object?>> _pending = {};
  final _webCursors = <String, _YoutubeWebCursor>{};
  int _webSerial = 0;
  int get activeReads => _tokens.length;

  void configure({
    required bool enabled,
    String? executable,
    String? nodeRuntime,
    List<String>? prefixArgs,
  }) {
    if (this.enabled == enabled &&
        (executable == null || this.executable == executable) &&
        (nodeRuntime == null || this.nodeRuntime == nodeRuntime) &&
        prefixArgs == null) {
      return;
    }
    ++_generation;
    _webCursors.clear();
    for (final token in _tokens.toList()) {
      token.cancel();
    }
    this.enabled = enabled;
    if (executable != null) this.executable = executable;
    if (nodeRuntime != null) this.nodeRuntime = nodeRuntime;
    if (prefixArgs != null) this.prefixArgs = List.unmodifiable(prefixArgs);
  }

  Future<T> _read<T>(
    Future<T> Function(CancelToken) operation,
    CancelToken? cancelToken,
  ) async {
    if (_closed || !enabled) {
      throw const SourceException('source-disabled', 'YouTube 已关闭，资料仍保留');
    }
    if (executable.trim().isEmpty) {
      throw const SourceException('tool-unavailable', '尚未配置本机 YouTube 取源工具');
    }
    if (_tokens.length >= 2) {
      throw const SourceException('busy', 'YouTube 已有两项读取，请取消或稍后重试');
    }
    final token = CancelToken();
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '取源已取消');
    }
    unawaited(cancelToken?.whenCancel.then((_) => token.cancel()));
    final generation = _generation;
    _tokens.add(token);
    final work = Future<T>.sync(() => operation(token));
    _pending.add(work);
    try {
      final result = await work;
      if (generation != _generation || token.isCancelled || _closed) {
        throw const SourceException('cancelled', '旧来源响应已丢弃');
      }
      return result;
    } finally {
      _tokens.remove(token);
      _pending.remove(work);
    }
  }

  Future<String> _toolRun(
    List<String> args,
    CancelToken token, {
    bool version = false,
  }) => tool.run(
    executable,
    [
      ...prefixArgs,
      '--ignore-config',
      '--no-cache-dir',
      '--no-cookies',
      '--socket-timeout',
      '15',
      '--retries',
      '0',
      if (nodeRuntime?.isNotEmpty == true) ...[
        '--js-runtimes',
        'node:$nodeRuntime',
      ],
      ...args,
    ],
    cancelToken: token,
    timeout: Duration(seconds: version ? 15 : 60),
  );

  Future<String> _run(
    List<String> args,
    CancelToken? cancelToken, {
    bool version = false,
  }) => _read((token) => _toolRun(args, token, version: version), cancelToken);

  Future<String> check({CancelToken? cancelToken}) =>
      _run(['--version'], cancelToken, version: true);
  Future<Map<String, dynamic>> _json(List<String> args, CancelToken? token) =>
      _read((localToken) => _toolJson(args, localToken), token);

  Future<Map<String, dynamic>> _toolJson(
    List<String> args,
    CancelToken token,
  ) async {
    try {
      final value = jsonDecode(
        await _toolRun([
          '--skip-download',
          '--dump-single-json',
          ...args,
        ], token),
      );
      if (value is! Map) throw const FormatException();
      return Map<String, dynamic>.from(value);
    } on FormatException {
      throw const SourceException('upstream', 'YouTube 工具返回了无效资料');
    }
  }

  List<dynamic> _rows(Map data, String key) {
    final value = data[key];
    if (value == null) return const [];
    if (value is! List) {
      throw SourceException('upstream', 'YouTube 的 $key 资料不是列表');
    }
    return value;
  }

  String? _string(Map data, String key) {
    final value = data[key];
    if (value != null && value is! String) {
      throw SourceException('upstream', 'YouTube 的 $key 字段无效');
    }
    return value as String?;
  }

  num? _number(Map data, String key) {
    final value = data[key];
    if (value != null && (value is! num || !value.isFinite || value < 0)) {
      throw SourceException('upstream', 'YouTube 的 $key 数值无效');
    }
    return value as num?;
  }

  MediaEntry _entry(Map row) {
    final id = row['id'];
    final title = row['title'];
    if (id is! String ||
        !SourceRef.youtube(id).isValid ||
        title is! String ||
        title.isEmpty) {
      throw const SourceException('upstream', 'YouTube 返回资料缺少视频身份或标题');
    }
    final thumbnails = _rows(row, 'thumbnails').whereType<Map>();
    final art = row['thumbnail'] ?? thumbnails.lastOrNull?['url'];
    final artist =
        row['artist'] ?? row['creator'] ?? row['uploader'] ?? row['channel'];
    final duration = row['duration'];
    if (duration != null &&
        (duration is! num || !duration.isFinite || duration < 0)) {
      throw const SourceException('upstream', 'YouTube 来源时长无效');
    }
    return MediaEntry(
      ref: SourceRef.youtube(id),
      title: title,
      videoTitle: title,
      artwork: art is String && Uri.tryParse(art)?.scheme == 'https'
          ? art
          : null,
      artists: artist is String && artist.isNotEmpty ? [artist] : const [],
      uploader: _string(row, 'channel') ?? _string(row, 'uploader'),
      uploaderId: _string(row, 'channel_id'),
      duration: Duration(
        milliseconds: ((duration as num? ?? 0) * 1000).round(),
      ),
      playCount: _number(row, 'view_count')?.toInt(),
    );
  }

  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) async {
    _validate(ref);
    final entry = _entry(
      await _json([
        '--no-playlist',
        'https://www.youtube.com/watch?v=${ref.id}',
      ], cancelToken),
    );
    if (entry.ref != ref) {
      throw const SourceException('upstream', 'YouTube 返回了其他视频身份');
    }
    return entry;
  }

  void _validate(SourceRef ref) {
    if (ref.provider != 'youtube' || !ref.isValid) {
      throw const SourceException('invalid-input', 'YouTube 视频身份无效');
    }
  }

  Future<MediaEntry> resolveInput(String input, {CancelToken? cancelToken}) {
    final uri = Uri.tryParse(input.trim());
    final id = uri?.host == 'youtu.be'
        ? uri!.pathSegments.firstOrNull
        : [
            'youtube.com',
            'www.youtube.com',
            'm.youtube.com',
            'music.youtube.com',
          ].contains(uri?.host)
        ? uri!.queryParameters['v'] ??
              (['shorts', 'embed'].contains(uri.pathSegments.firstOrNull)
                  ? uri.pathSegments.lastOrNull
                  : null)
        : null;
    if (id == null) {
      throw const SourceException('invalid-input', '请输入 YouTube 公开视频链接');
    }
    return metadata(SourceRef.youtube(id), cancelToken: cancelToken);
  }

  Future<SourcePage<MediaEntry>> searchVideos(
    String query, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (query.trim().isEmpty || query.length > 200 || page < 1 || page > 10) {
      throw const SourceException('invalid-input', '搜索词或页码无效');
    }
    final json = await _json([
      '--flat-playlist',
      'ytsearch${page * 30}:${query.trim()}',
    ], cancelToken);
    final rows = _rows(json, 'entries').whereType<Map>().toList();
    final entries = rows
        .skip((page - 1) * 30)
        .where(
          (row) =>
              row['id'] is String &&
              SourceRef.youtube(row['id'] as String).isValid,
        )
        .map(_entry)
        .toList();
    return SourcePage(
      entries,
      page: page,
      pageSize: 30,
      more: rows.length == page * 30 && page < 10,
    );
  }

  Future<SourcePage<MediaEntry>> playlist(
    String id, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{10,100}$').hasMatch(id) ||
        page < 1 ||
        page > 100) {
      throw const SourceException('invalid-input', 'YouTube 歌单身份或页码无效');
    }
    final json = await _json([
      '--flat-playlist',
      '--playlist-start',
      '${(page - 1) * 30 + 1}',
      '--playlist-end',
      '${page * 30}',
      'https://www.youtube.com/playlist?list=$id',
    ], cancelToken);
    final entries = _rows(
      json,
      'entries',
    ).whereType<Map>().map(_entry).toList();
    return SourcePage(
      entries,
      page: page,
      pageSize: 30,
      more: entries.length == 30,
      total: _number(json, 'playlist_count')?.toInt() ?? 0,
    );
  }

  Future<SourcePage<MediaEntry>> creatorVideos(
    String channel, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (!RegExp(r'^UC[a-zA-Z0-9_-]{22}$').hasMatch(channel) ||
        page < 1 ||
        page > 100) {
      throw const SourceException('invalid-input', 'YouTube 作者身份或页码无效');
    }
    final json = await _json([
      '--flat-playlist',
      '--playlist-start',
      '${(page - 1) * 30 + 1}',
      '--playlist-end',
      '${page * 30}',
      'https://www.youtube.com/channel/$channel/videos',
    ], cancelToken);
    final entries = _rows(
      json,
      'entries',
    ).whereType<Map>().map(_entry).toList();
    return SourcePage(entries, page: page, more: entries.length == 30);
  }

  Future<SourcePage<SourceComment>> comments(
    SourceRef ref, {
    bool newest = false,
    int page = 1,
    String? cursor,
    CancelToken? cancelToken,
  }) => _read(
    (token) => _webComments(
      ref,
      newest: newest,
      page: page,
      cursor: cursor,
      token: token,
    ),
    cancelToken,
  );

  Future<SourcePage<SourceComment>> commentReplies(
    SourceRef ref,
    String rootId, {
    int page = 1,
    String? cursor,
    CancelToken? cancelToken,
  }) => _read(
    (token) =>
        _webReplies(ref, rootId, page: page, cursor: cursor, token: token),
    cancelToken,
  );

  Future<List<VideoCollection>> musicCatalogue(
    String region, {
    CancelToken? cancelToken,
  }) => _read((token) => _musicCatalogue(region, token), cancelToken);

  Future<SourcePage<VideoCollection>> creatorCollections(
    String channel, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (!RegExp(r'^UC[a-zA-Z0-9_-]{22}$').hasMatch(channel) ||
        page < 1 ||
        page > 100) {
      throw const SourceException('invalid-input', 'YouTube 作者身份或页码无效');
    }
    final json = await _json([
      '--flat-playlist',
      '--playlist-start',
      '${(page - 1) * 30 + 1}',
      '--playlist-end',
      '${page * 30}',
      'https://www.youtube.com/channel/$channel/playlists',
    ], cancelToken);
    final rows = _rows(json, 'entries').whereType<Map>().toList();
    final items = rows.map((row) {
      final id = _string(row, 'id'), title = _string(row, 'title');
      if (id == null ||
          !RegExp(r'^[a-zA-Z0-9_-]{10,100}$').hasMatch(id) ||
          title == null ||
          title.isEmpty) {
        throw const SourceException('upstream', 'YouTube 歌单缺少确切身份或标题');
      }
      return VideoCollection(
        id: id,
        creatorId: channel,
        title: title,
        kind: 'youtube-playlist',
        provider: 'youtube',
        artwork: _string(row, 'thumbnail'),
        count: _number(row, 'playlist_count')?.toInt() ?? 0,
      );
    }).toList();
    return SourcePage(items, page: page, pageSize: 30, more: rows.length == 30);
  }

  List<AudioTrack> _tracks(Map json) {
    final result = <AudioTrack>[];
    for (final raw in _rows(json, 'formats').whereType<Map>()) {
      final url = raw['url'];
      final codec = raw['acodec'];
      if (raw['vcodec'] != 'none' ||
          codec is! String ||
          codec == 'none' ||
          raw['format_id'] is! String ||
          url is! String ||
          Uri.tryParse(url)?.scheme != 'https') {
        continue;
      }
      final ext = raw['ext'];
      result.add(
        AudioTrack(
          id: '${raw['format_id']}',
          codec: codec == 'aac' ? 'mp4a.40.2' : codec,
          mimeType: ext == 'm4a'
              ? 'audio/mp4'
              : ext == 'webm'
              ? 'audio/webm'
              : 'audio/$ext',
          bitrate: ((_number(raw, 'abr') ?? _number(raw, 'tbr') ?? 0) * 1000)
              .round(),
          url: url,
          sampleRate: _number(raw, 'asr')?.toInt(),
          channels: _number(raw, 'audio_channels')?.toInt(),
        ),
      );
    }
    return result;
  }

  Future<List<AudioTrack>> tracks(
    SourceRef ref, {
    CancelToken? cancelToken,
  }) async {
    _validate(ref);
    return _tracks(
      await _json([
        '--no-playlist',
        'https://www.youtube.com/watch?v=${ref.id}',
      ], cancelToken),
    );
  }

  Future<PreparedAudio> prepare(
    SourceRef ref, {
    AudioQuality quality = AudioQuality.automatic,
    String? formatId,
    CancelToken? cancelToken,
    bool checkPrefix = false,
  }) async {
    _validate(ref);
    return _read((token) async {
      final json = await _toolJson([
        '--no-playlist',
        'https://www.youtube.com/watch?v=${ref.id}',
      ], token);
      final entry = _entry(json);
      if (entry.ref != ref) {
        throw const SourceException('upstream', 'YouTube 取流返回了其他视频身份');
      }
      var track = selectAudioTrack(_tracks(json), quality, formatId: formatId);
      final headers = _audioHeaders(json, track);
      if (checkPrefix) {
        track = await checkAudioPrefix(
          http,
          track,
          headers: headers,
          cancelToken: token,
        );
      }
      final expiry = int.tryParse(
        Uri.parse(track.url).queryParameters['expire'] ?? '',
      );
      return PreparedAudio(
        entry,
        track,
        headers: headers,
        expiresAt: expiry == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(expiry * 1000),
      );
    }, cancelToken);
  }

  Map<String, String> _audioHeaders(Map json, AudioTrack track) {
    final headers = <String, String>{
      'User-Agent': 'Mozilla/5.0',
      'Referer': 'https://www.youtube.com/',
    };
    final selected = _rows(
      json,
      'formats',
    ).whereType<Map>().where((row) => row['format_id'] == track.id).firstOrNull;
    // Preserve the anonymous delivery headers selected by the explicit tool.
    // Account cookies and authorization headers never enter an audio lease.
    for (final raw in [json['http_headers'], selected?['http_headers']]) {
      if (raw is! Map) continue;
      for (final entry in raw.entries) {
        if (entry.key is! String || entry.value is! String) continue;
        final key = (entry.key as String).toLowerCase();
        final name = switch (key) {
          'user-agent' => 'User-Agent',
          'referer' => 'Referer',
          'origin' => 'Origin',
          'accept' => 'Accept',
          'accept-language' => 'Accept-Language',
          _ => null,
        };
        final value = entry.value as String;
        if (name == null ||
            value.length > 2048 ||
            value.codeUnits.any((c) => c < 32 || c == 127)) {
          continue;
        }
        if (key == 'referer' || key == 'origin') {
          final uri = Uri.tryParse(value);
          if (uri?.scheme != 'https' ||
              uri!.userInfo.isNotEmpty ||
              !const [
                'youtube.com',
                'www.youtube.com',
                'm.youtube.com',
                'music.youtube.com',
              ].contains(uri.host)) {
            continue;
          }
        }
        headers[name] = value;
      }
    }
    return headers;
  }

  Future<void> close() async {
    _closed = true;
    ++_generation;
    _webCursors.clear();
    for (final token in _tokens.toList()) {
      token.cancel();
    }
    await Future.wait(
      _pending.toList().map(
        (work) => work.then<void>((_) {}, onError: (Object _) {}),
      ),
    );
    http.close(force: true);
  }
}
