import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:html/parser.dart' show parseFragment;
import 'contracts.dart';
import 'request_pool.dart';
import 'audio_prefix.dart';
import 'bilibili_grpc.dart';
part 'bilibili_browse.dart';

const _api = 'https://api.bilibili.com';
const sourceUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36';
const _mixin = [
  46,
  47,
  18,
  2,
  53,
  8,
  23,
  32,
  15,
  50,
  10,
  31,
  58,
  3,
  45,
  35,
  27,
  43,
  5,
  49,
  33,
  9,
  42,
  19,
  29,
  28,
  14,
  39,
  12,
  38,
  41,
  13,
  37,
  48,
  7,
  16,
  24,
  55,
  40,
  61,
  26,
  17,
  0,
  1,
  60,
  51,
  30,
  4,
  22,
  25,
  54,
  21,
  56,
  59,
  6,
  63,
  57,
  62,
  11,
  36,
  20,
  34,
  44,
  52,
];

Map<String, dynamic> asObject(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
List<dynamic> asList(Object? value) => value is List ? value : const [];
String sourceText(Object? value) {
  final text = value?.toString() ?? '';
  return (text.contains('<') || text.contains('&')
          ? parseFragment(text).text ?? ''
          : text)
      .trim();
}

String? sourceImage(Object? value) {
  final raw = value?.toString();
  if (raw == null || raw.isEmpty) return null;
  final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
  return uri != null &&
          ['http', 'https'].contains(uri.scheme) &&
          uri.userInfo.isEmpty
      ? uri.replace(scheme: 'https').toString()
      : null;
}

int sourceInt(Object? value) =>
    value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;
Duration _duration(Object? value) => value is String && value.contains(':')
    ? Duration(
        seconds: value
            .split(':')
            .fold(0, (int sum, part) => sum * 60 + (int.tryParse(part) ?? 0)),
      )
    : Duration(seconds: sourceInt(value));

String wbiMixinKey(String imageUrl, String subUrl) {
  final combined = [
    imageUrl,
    subUrl,
  ].map((url) => Uri.parse(url).pathSegments.last.split('.').first).join();
  if (combined.length != 64) {
    throw const SourceException('upstream', '来源签名信息不完整，请稍后重试');
  }
  return _mixin.map((index) => combined[index]).join().substring(0, 32);
}

String signWbi(Map<String, String> values, String key, DateTime now) {
  final params = {...values, 'wts': '${now.millisecondsSinceEpoch ~/ 1000}'};
  final keys = params.keys.toList()..sort();
  final query = keys
      .map(
        (name) =>
            '${Uri.encodeComponent(name)}=${Uri.encodeComponent(params[name]!.replaceAll(RegExp(r"[!'()*]"), ''))}',
      )
      .join('&');
  return '$query&w_rid=${md5.convert(utf8.encode(query + key))}';
}

final _random = Random.secure();

String _randomBase64(int minLength, int maxLength) {
  const alphabet =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  final length = minLength + _random.nextInt(maxLength - minLength);
  final buffer = StringBuffer();
  for (var i = 0; i < length; i++) {
    buffer.write(alphabet[_random.nextInt(alphabet.length)]);
  }
  return base64Encode(utf8.encode(buffer.toString()));
}

Map<String, String> _dmImgParams() => {
  'dm_img_list': '[]',
  'dm_img_str': _randomBase64(16, 64),
  'dm_cover_img_str': _randomBase64(32, 128),
  'dm_img_inter': '{"ds":[],"wh":[0,0,0],"of":[0,0,0]}',
};

SourceException _apiError(int code) {
  if (code == -101) {
    return SourceException('authentication', 'B站登录已失效，请重新扫码登录', code: code);
  }
  if (code == -352) {
    return SourceException(
      'restricted',
      'B站触发安全风控校验（-352），请稍后重试或重新扫码登录',
      code: code,
    );
  }
  if (code == -412) {
    return SourceException(
      'restricted',
      'B站暂时拦截了这个请求（-412），请稍后重试或登录账号',
      code: code,
    );
  }
  if ([-403, -10403].contains(code)) {
    return SourceException(
      'restricted',
      'B站暂时限制了这个请求，请稍后重试或检查账号权限',
      code: code,
    );
  }
  if ([-404, 62002].contains(code)) {
    return SourceException('not-found', '这个视频或分 P 已不存在', code: code);
  }
  if (code == -509 || code == 429) {
    return SourceException('rate-limited', '来源请求过于频繁，请稍后再试', code: code);
  }
  return SourceException('upstream', 'B站读取失败（$code）', code: code);
}

class BilibiliClient {
  BilibiliClient({
    Dio? http,
    DateTime Function()? now,
    GrpcUnaryCall? grpcCall,
  }) : http = http ?? Dio(),
       now = now ?? DateTime.now,
       _grpcCall = grpcCall {
    this.http.options.connectTimeout = const Duration(seconds: 8);
    this.http.options.receiveTimeout = const Duration(seconds: 15);
    _adapter = TrackedHttpAdapter(this.http.httpClientAdapter);
    this.http.httpClientAdapter = _adapter;
  }
  final Dio http;
  final DateTime Function() now;
  final GrpcUnaryCall? _grpcCall;
  late final TrackedHttpAdapter _adapter;

  /// Adapter work remains counted until physical completion after cancellation.
  int get activeReads => _adapter.activeReads;
  String _cookie = '';
  String _visitor = '';
  String _bNut = '';
  bool _activated = false;
  DateTime? _visitorUntil;
  String? _key;
  DateTime? _keyUntil;
  final Map<String, MediaEntry> _metadata = {};
  final Map<String, int> _collectionCounts = {};
  final _commentCursors =
      <
        String,
        ({String bvid, String aid, bool newest, String offset, DateTime until})
      >{};
  final Set<CancelToken> _tokens = {};
  final _reads = RequestPool();
  final _initialization = RequestPool();
  final _metadataReads = RequestPool();
  final _periodReads = RequestPool();
  List<ChartPeriod>? _periods;
  DateTime? _periodsUntil;
  final Map<String, MusicChart> _chartCache = {};
  int _epoch = 0;
  int _distinctRead = 0;

  void setAccountCookie(String value) {
    if (value.length > 16000 || value.contains('\r') || value.contains('\n')) {
      throw const SourceException('invalid-input', '账号凭据格式无效');
    }
    cancelAll();
    _epoch++;
    _cookie = value;
    _key = null;
    _keyUntil = null;
    _visitor = '';
    _bNut = '';
    _activated = false;
    _metadata.clear();
    _collectionCounts.clear();
    _commentCursors.clear();
  }

  void cancelAll() {
    _reads.cancelAll();
    _initialization.cancelAll();
    _metadataReads.cancelAll();
    _periodReads.cancelAll();
    for (final token in _tokens.toList()) {
      token.cancel('来源会话已切换');
    }
    _tokens.clear();
  }

  void dispose() {
    cancelAll();
    _commentCursors.clear();
    _chartCache.clear();
    http.close(force: true);
  }

  Future<void> close() async {
    cancelAll();
    http.close(force: true);
    await Future.wait([
      _reads.close(),
      _initialization.close(),
      _metadataReads.close(),
      _periodReads.close(),
    ]);
    await _adapter.settleAll();
    _commentCursors.clear();
  }

  Map<String, String> _headers({
    bool anonymous = false,
    bool includeBnut = false,
    Map<String, String>? extraHeaders,
  }) {
    final parts = <String>[];
    if (anonymous) {
      if (_visitor.isNotEmpty) parts.add(_visitor);
    } else {
      if (_cookie.isNotEmpty) parts.add(_cookie);
      if (_visitor.isNotEmpty) {
        for (final pair in _visitor.split('; ')) {
          final name = pair.split('=').first;
          if (_cookie.isEmpty ||
              !RegExp('(?:^|;\\s*)$name=').hasMatch(_cookie)) {
            parts.add(pair);
          }
        }
      }
      if (includeBnut &&
          _bNut.isNotEmpty &&
          !RegExp(r'(?:^|;\s*)b_nut=').hasMatch(_cookie)) {
        parts.add('b_nut=$_bNut');
      }
    }
    final cookie = parts.where((value) => value.isNotEmpty).join('; ');
    return {
      'User-Agent': sourceUserAgent,
      'Referer': 'https://www.bilibili.com/',
      if (cookie.isNotEmpty) 'Cookie': cookie,
      ...?extraHeaders,
    };
  }

  Future<Response<dynamic>> _get(
    String url, {
    Map<String, dynamic>? parameters,
    CancelToken? cancelToken,
    bool reuse = true,
    bool anonymous = false,
    bool includeBnut = false,
    Map<String, String>? extraHeaders,
  }) {
    final parsed = Uri.parse(url);
    final params = {...parsed.queryParameters, ...?parameters}
      ..remove('wts')
      ..remove('w_rid')
      ..remove('dm_img_str')
      ..remove('dm_cover_img_str');
    final names = params.keys.toList()..sort();
    final headers = _headers(
      anonymous: anonymous,
      includeBnut: includeBnut,
      extraHeaders: extraHeaders,
    );
    final key =
        '$_epoch:${parsed.replace(query: '')}:${jsonEncode({for (final name in names) name: params[name]})}:${headers['Cookie'] ?? ''}'
        '${!reuse || parsed.host == 'passport.bilibili.com' ? ':distinct:${++_distinctRead}' : ''}';
    return _reads.run(
      key,
      cancelToken,
      (token) => _fetch(url, parameters, headers, token),
    );
  }

  Future<Response<dynamic>> _fetch(
    String url,
    Map<String, dynamic>? parameters,
    Map<String, String> requestHeaders,
    CancelToken token,
  ) async {
    final physical = Object();
    _tokens.add(token);
    try {
      final headers = {
        ...requestHeaders,
        if (Uri.parse(url).path.contains('/copyright-music-publicity/'))
          'Referer': 'https://music.bilibili.com/',
      };
      final response = await http.get<dynamic>(
        url,
        queryParameters: parameters,
        cancelToken: token,
        options: Options(
          extra: {TrackedHttpAdapter.marker: physical},
          headers: headers,
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 500,
        ),
      );
      if (token.isCancelled) throw const SourceException('cancelled', '请求已取消');
      if (response.statusCode == 429) {
        final wait = int.tryParse(response.headers.value('retry-after') ?? '');
        throw SourceException(
          'rate-limited',
          '来源请求过于频繁，请稍后再试',
          code: 429,
          retryAfter: wait == null
              ? null
              : Duration(seconds: wait.clamp(1, 300)),
        );
      }
      if (response.statusCode == 401) throw _apiError(-101);
      if (response.statusCode == 412) {
        throw const SourceException(
          'restricted',
          'B站请求被临时拦截（HTTP 412），可尝试登录账号或稍后重试',
          code: 412,
        );
      }
      if (response.statusCode == 403) {
        throw const SourceException(
          'restricted',
          'B站暂时限制了这个请求（HTTP 403），请稍后重试',
          code: 403,
        );
      }
      if (response.statusCode == 404) throw _apiError(-404);
      if (response.statusCode != 200) {
        throw SourceException(
          'network',
          '来源网络读取失败（HTTP ${response.statusCode}）',
        );
      }
      final raw = response.data;
      if (raw is String) {
        if (raw.length > 4 * 1024 * 1024 ||
            utf8.encode(raw).length > 4 * 1024 * 1024) {
          throw const SourceException('upstream', '来源响应超过读取上限');
        }
        response.data = jsonDecode(raw);
      }
      return response;
    } on FormatException {
      throw const SourceException('upstream', '来源返回了无法识别的数据');
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const SourceException('cancelled', '请求已取消');
      }
      // Host cooldown interceptors reject locally with the original SourceException
      // attached to DioException.error. Preserve its kind, code and retryAfter.
      final inner = error.error;
      if (inner is SourceException) throw inner;
      if ([
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout,
      ].contains(error.type)) {
        throw const SourceException('timeout', '来源读取超时，请稍后重试');
      }
      throw const SourceException('network', '连接来源失败，请检查网络后重试');
    } finally {
      if (token.isCancelled) await _adapter.settle(physical);
      _tokens.remove(token);
    }
  }

  Future<void> _activateBuvid(CancelToken? cancelToken) async {
    if (_activated) return;
    _activated = true;
    final token = cancelToken ?? CancelToken();
    final physical = Object();
    _tokens.add(token);
    try {
      final pngEnd = base64Encode([
        for (var i = 0; i < 32; i++) _random.nextInt(256),
        0,
        0,
        0,
        0,
        73,
        69,
        78,
        68,
        for (var i = 0; i < 4; i++) _random.nextInt(256),
      ]);
      final payload = jsonEncode({
        '3064': 1,
        '39c8': '333.1387.fp.risk',
        '3c43': {'adca': 'Linux', 'bfe9': pngEnd.substring(pngEnd.length - 50)},
      });
      await http.post<dynamic>(
        '$_api/x/internal/gaia-gateway/ExClimbWuzhi',
        data: {'payload': payload},
        cancelToken: token,
        options: Options(
          extra: {TrackedHttpAdapter.marker: physical},
          headers: _headers(includeBnut: true),
          contentType: Headers.jsonContentType,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const SourceException('cancelled', '请求已取消');
      }
    } catch (_) {
    } finally {
      if (token.isCancelled) await _adapter.settle(physical);
      _tokens.remove(token);
    }
  }

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, dynamic> parameters, {
    bool signed = false,
    CancelToken? cancelToken,
    bool reuse = true,
    bool anonymous = false,
    bool includeBnut = false,
    Map<String, String>? extraHeaders,
  }) async {
    Future<Map<String, dynamic>> sendOnce() async {
      var url = '$_api$path';
      if (signed) {
        final key = await _getKey(cancelToken);
        url =
            '$url?${signWbi(parameters.map((key, value) => MapEntry(key, '$value')), key, now())}';
      }
      final root = asObject(
        (await _get(
          url,
          parameters: signed ? null : parameters,
          cancelToken: cancelToken,
          reuse: reuse,
          anonymous: anonymous,
          includeBnut: includeBnut,
          extraHeaders: extraHeaders,
        )).data,
      );
      final code = sourceInt(root['code']);
      if (root['code'] is! num || code != 0) {
        if (signed && [-403, -352].contains(code)) _key = null;
        throw _apiError(code);
      }
      final data = asObject(root['data']);
      if (data['v_voucher'] != null) throw _apiError(-352);
      return data;
    }

    try {
      return await sendOnce();
    } on SourceException catch (failure) {
      if (signed &&
          !anonymous &&
          !_activated &&
          cancelToken?.isCancelled != true &&
          failure.kind == 'restricted' &&
          [-352, 412, -412].contains(failure.code)) {
        await _activateBuvid(cancelToken);
        _key = null;
        return sendOnce();
      }
      rethrow;
    }
  }

  Future<String> _getKey(CancelToken? cancelToken) async {
    if (_key != null && _keyUntil != null && now().isBefore(_keyUntil!)) {
      return _key!;
    }
    return _initialization.run('key:$_epoch', cancelToken, (token) async {
      final data = asObject(
        asObject(
          (await _get(
            '$_api/x/web-interface/nav',
            cancelToken: token,
            includeBnut: true,
          )).data,
        )['data'],
      );
      final images = asObject(data['wbi_img']);
      _key = wbiMixinKey(
        '${images['img_url'] ?? ''}',
        '${images['sub_url'] ?? ''}',
      );
      _keyUntil = now().add(const Duration(minutes: 45));
      return _key!;
    });
  }

  String _generateBuvid3() {
    final hex = md5
        .convert([for (var i = 0; i < 16; i++) _random.nextInt(256)])
        .toString()
        .toUpperCase();
    return 'XY${hex[2]}${hex[12]}${hex[22]}$hex';
  }

  Future<void> _ensureDeviceCookies(CancelToken? token) async {
    if (_cookie.contains('buvid3=')) return;
    try {
      await _ensureVisitor(token);
    } on SourceException catch (failure) {
      if (failure.kind == 'cancelled' || token?.isCancelled == true) rethrow;
      if (_visitor.isEmpty) {
        _visitor = 'buvid3=${_generateBuvid3()}';
        _bNut = '${now().millisecondsSinceEpoch ~/ 1000}';
        _visitorUntil = now().add(const Duration(hours: 6));
      }
    }
  }

  Future<void> _ensureVisitor(
    CancelToken? token, {
    bool anonymous = false,
  }) async {
    if ((!anonymous && _cookie.contains('buvid3=')) ||
        _visitor.isNotEmpty &&
            _visitorUntil != null &&
            now().isBefore(_visitorUntil!)) {
      return;
    }
    await _initialization.run('visitor:$_epoch', token, (owned) async {
      final value = await _request(
        '/x/frontend/finger/spi',
        {},
        cancelToken: owned,
        anonymous: true,
      );
      final three = value['b_3']?.toString() ?? '';
      final four = value['b_4']?.toString() ?? '';
      if ([three, four].any(
        (value) =>
            value.isEmpty ||
            value.length > 256 ||
            RegExp(r'[;\r\n]').hasMatch(value),
      )) {
        throw const SourceException('upstream', '匿名访问会话建立失败');
      }
      _visitor = 'buvid3=$three; buvid4=$four';
      _bNut = '${now().millisecondsSinceEpoch ~/ 1000}';
      _visitorUntil = now().add(const Duration(hours: 6));
    });
  }

  MediaEntry _video(Object? value) {
    final data = asObject(value);
    final bvid = '${data['bvid'] ?? ''}';
    if (!SourceRef(bvid).isValid) {
      throw const SourceException('upstream', '来源返回了无效视频');
    }
    final rawAuthor = data['author'];
    final author = asObject(rawAuthor);
    final owner = [
      asObject(data['owner']),
      asObject(data['upper']),
      author,
    ].firstWhere((item) => item.isNotEmpty, orElse: () => const {});
    final rawUploader =
        owner['name'] ??
        author['name'] ??
        (rawAuthor is String ? rawAuthor : null);
    final cid = sourceInt(data['cid'] ?? asObject(data['ugc'])['first_cid']);
    return MediaEntry(
      ref: SourceRef(bvid, cid: cid > 0 ? '$cid' : null),
      title: sourceText(data['title'] ?? data['music_title']),
      artwork: sourceImage(data['pic'] ?? data['cover']),
      uploader: sourceText(
        rawUploader is Map || rawUploader is List ? null : rawUploader,
      ),
      uploaderId: '${owner['mid'] ?? author['mid'] ?? data['mid'] ?? ''}',
      duration: _duration(data['duration']),
      aid: data['aid']?.toString(),
      artists: data['music_title'] != null && rawAuthor is String
          ? rawAuthor.split(',')
          : const [],
      playCount: sourceInt(data['play'] ?? asObject(data['stat'])['view']),
      publishedAt: sourceInt(data['pubdate'] ?? data['created']) > 0
          ? DateTime.fromMillisecondsSinceEpoch(
              sourceInt(data['pubdate'] ?? data['created']) * 1000,
            )
          : null,
      board: sourceInt(data['tid'] ?? data['typeid']) > 0
          ? sourceInt(data['tid'] ?? data['typeid'])
          : null,
      boardV2: sourceInt(data['tid_v2'] ?? data['tidv2']) > 0
          ? sourceInt(data['tid_v2'] ?? data['tidv2'])
          : null,
      tags: data['tag'] is String
          ? (data['tag'] as String)
                .split(',')
                .where((tag) => tag.isNotEmpty)
                .toList()
          : const [],
      boardName: data['tname'] is String ? sourceText(data['tname']) : null,
      boardNameV2: data['tname_v2'] is String
          ? sourceText(data['tname_v2'])
          : null,
    );
  }

  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) async {
    if (ref.provider != 'bilibili' || !ref.isValid) {
      throw const SourceException('invalid-input', '请输入有效的 BV 号或 B站视频链接');
    }
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '请求已取消');
    }
    final cached = fresh ? null : _metadata[ref.bvid];
    final video =
        cached ??
        await _metadataReads.run<MediaEntry>(
          '$_epoch:${ref.bvid}${fresh ? ':fresh:${++_distinctRead}' : ''}',
          cancelToken,
          (token) => _readMetadata(SourceRef(ref.bvid), token, fresh: fresh),
        );
    return video.selectPart(ref.cid ?? video.parts.first.ref.cid!);
  }

  Future<MediaEntry> _readMetadata(
    SourceRef ref,
    CancelToken token, {
    bool fresh = false,
  }) async {
    final data = await _request(
      '/x/web-interface/view',
      {'bvid': ref.bvid},
      cancelToken: token,
      reuse: !fresh,
    );
    if (data['bvid'] != ref.bvid) {
      throw const SourceException('upstream', '来源返回的视频身份与请求不一致');
    }
    final base = _video(data);
    final pages = asList(data['pages']);
    if (pages.length > 5000) {
      throw const SourceException('unsupported', '视频分 P 超过读取上限');
    }
    final parts = pages.map((raw) {
      final page = asObject(raw);
      final cid = '${page['cid'] ?? ''}';
      if (!SourceRef(ref.bvid, cid: cid).isValid) {
        throw const SourceException('upstream', '来源分 P 信息不完整');
      }
      return MediaEntry(
        ref: SourceRef(ref.bvid, cid: cid),
        title: pages.length > 1 ? sourceText(page['part']) : base.title,
        videoTitle: base.title,
        artwork: base.artwork,
        uploader: base.uploader,
        uploaderId: base.uploaderId,
        duration: _duration(page['duration']),
        aid: base.aid,
        artists: base.artists,
      );
    }).toList();
    if (parts.isEmpty) throw const SourceException('not-found', '视频没有可播放的分 P');
    final selected = ref.cid == null
        ? parts.first
        : parts.firstWhere(
            (entry) => entry.ref.cid == ref.cid,
            orElse: () =>
                throw const SourceException('not-found', '指定分 P 已不存在'),
          );
    final result = MediaEntry(
      ref: selected.ref,
      title: selected.title,
      videoTitle: selected.videoTitle,
      artwork: selected.artwork,
      uploader: selected.uploader,
      uploaderId: selected.uploaderId,
      duration: selected.duration,
      aid: selected.aid,
      parts: parts,
      artists: selected.artists,
      board: base.board,
      boardV2: base.boardV2,
      boardName: base.boardName,
      boardNameV2: base.boardNameV2,
      tags: base.tags,
      publishedAt: base.publishedAt,
      playCount: base.playCount,
    );
    while (_metadata.isNotEmpty &&
        (_metadata.length >= 128 ||
            _metadata.values.fold<int>(
                      0,
                      (count, item) => count + item.parts.length,
                    ) +
                    parts.length >
                8192)) {
      _metadata.remove(_metadata.keys.first);
    }
    _metadata[ref.bvid] = result;
    return result;
  }

  Future<MediaEntry> resolveInput(
    String input, {
    CancelToken? cancelToken,
  }) async {
    var raw = input.trim();
    var uri = Uri.tryParse(raw);
    if (uri != null &&
        uri.host == 'b23.tv' &&
        ['http', 'https'].contains(uri.scheme)) {
      final response = await http.get<dynamic>(
        uri.replace(scheme: 'https').toString(),
        options: Options(
          headers: {'User-Agent': sourceUserAgent},
          followRedirects: false,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
        ),
        cancelToken: cancelToken,
      );
      raw = response.headers.value('location') ?? raw;
      uri = Uri.tryParse(raw);
    }
    if (uri != null &&
        uri.hasAuthority &&
        ![
          'www.bilibili.com',
          'm.bilibili.com',
          'bilibili.com',
        ].contains(uri.host)) {
      throw const SourceException('invalid-input', '当前入口仅支持 B站视频链接或 BV 号');
    }
    final match = RegExp(r'BV[a-zA-Z0-9]{10}').firstMatch(raw);
    if (match == null) {
      throw const SourceException('invalid-input', '未找到有效 BV 号');
    }
    final entry = await metadata(
      SourceRef(match.group(0)!),
      cancelToken: cancelToken,
    );
    final page = int.tryParse(uri?.queryParameters['p'] ?? '1') ?? 1;
    if (page < 1 || page > entry.parts.length) {
      throw const SourceException('not-found', '链接指定的分 P 不存在');
    }
    if (page == 1) return entry;
    final part = entry.parts[page - 1];
    return MediaEntry(
      ref: part.ref,
      title: part.title,
      videoTitle: part.videoTitle,
      artwork: part.artwork,
      uploader: part.uploader,
      uploaderId: part.uploaderId,
      duration: part.duration,
      aid: part.aid,
      parts: entry.parts,
      artists: part.artists,
    );
  }

  Future<SourcePage<MediaEntry>> searchVideos(
    String query, {
    int page = 1,
    int pageSize = 30,
    String order = 'totalrank',
    bool musicOnly = true,
    CancelToken? cancelToken,
  }) async {
    if (query.trim().isEmpty ||
        query.length > 300 ||
        page < 1 ||
        ![20, 30, 50, 100].contains(pageSize) ||
        !['totalrank', 'click', 'stow', 'pubdate'].contains(order)) {
      throw const SourceException('invalid-input', '搜索条件无效');
    }
    await _ensureVisitor(cancelToken);
    final data = await _request(
      '/x/web-interface/wbi/search/type',
      {
        'search_type': 'video',
        'keyword': query,
        'page': page,
        'page_size': pageSize,
        'order': order,
        'tids': musicOnly ? 3 : 0,
        'platform': 'pc',
        'web_location': 1430654,
      },
      signed: true,
      includeBnut: true,
      extraHeaders: {
        'Origin': 'https://search.bilibili.com',
        'Referer':
            'https://search.bilibili.com/video?keyword=${Uri.encodeQueryComponent(query)}',
      },
      cancelToken: cancelToken,
    );
    final items = asList(data['result'])
        .where(
          (raw) =>
              ['video', null].contains(asObject(raw)['type']) &&
              SourceRef('${asObject(raw)['bvid']}').isValid,
        )
        .map(_video)
        .toList();
    return SourcePage(
      items,
      total: sourceInt(data['numResults']),
      page: page,
      pageSize: pageSize,
    );
  }

  Future<SourcePage<Creator>> searchUsers(
    String query, {
    int page = 1,
    bool fansFirst = false,
    CancelToken? cancelToken,
  }) async {
    if (query.trim().isEmpty ||
        query.length > 300 ||
        page < 1 ||
        page > 10000) {
      throw const SourceException('invalid-input', '用户搜索条件无效');
    }
    await _ensureVisitor(cancelToken);
    final data = await _request(
      '/x/web-interface/wbi/search/type',
      {
        'search_type': 'bili_user',
        'keyword': query,
        'page': page,
        'page_size': 30,
        'order': fansFirst ? 'fans' : '0',
        'platform': 'pc',
        'web_location': 1430654,
      },
      signed: true,
      includeBnut: true,
      extraHeaders: {
        'Origin': 'https://search.bilibili.com',
        'Referer':
            'https://search.bilibili.com/bili_user?keyword=${Uri.encodeQueryComponent(query)}',
      },
      cancelToken: cancelToken,
    );
    final items = asList(data['result']).map((value) {
      final row = asObject(value);
      return Creator(
        '${row['mid']}',
        sourceText(row['uname']),
        avatar: sourceImage(row['upic']),
        description: sourceText(row['usign']),
        fans: sourceInt(row['fans']),
      );
    }).toList();
    return SourcePage(items, total: sourceInt(data['numResults']), page: page);
  }

  Future<List<MediaEntry>> discover({CancelToken? cancelToken}) =>
      discoverBatch(batch: 1, cancelToken: cancelToken);

  /// Raw signed account homepage candidates. The consumer rechecks actual
  /// partitions before admitting music and owns display/preview history.
  Future<List<MediaEntry>> accountRecommendationBatch({
    required int batch,
    List<String> shownIds = const [],
    CancelToken? cancelToken,
  }) async {
    if (_cookie.isEmpty) {
      throw const SourceException('authentication', 'B站账号推荐需要登录');
    }
    if (batch < 1 ||
        shownIds.length > 60 ||
        shownIds.any((id) => !RegExp(r'^[1-9]\d{0,19}$').hasMatch(id))) {
      throw const SourceException('invalid-input', '账号推荐批次或已展示身份无效');
    }
    final index = (batch - 1) % 10000 + 1;
    await _ensureDeviceCookies(cancelToken);
    final data = await _request(
      '/x/web-interface/wbi/index/top/feed/rcmd',
      {
        'fresh_type': 4,
        'ps': 30,
        'fresh_idx': index,
        'fresh_idx_1h': index,
        'brush': index,
        'web_location': 1430650,
        if (shownIds.isNotEmpty)
          'last_showlist': shownIds.map((id) => 'av_$id').join(','),
      },
      signed: true,
      includeBnut: true,
      extraHeaders: const {
        'Origin': 'https://www.bilibili.com',
        'Referer': 'https://www.bilibili.com/',
      },
      cancelToken: cancelToken,
    );
    if (data['item'] is! List) {
      throw const SourceException('upstream', 'B站账号推荐缺少候选列表');
    }
    final entries = <String, MediaEntry>{};
    for (final raw in asList(data['item']).take(30)) {
      final row = asObject(raw);
      if (row['goto'] != 'av' ||
          row['business_info'] != null ||
          !SourceRef('${row['bvid']}').isValid) {
        continue;
      }
      final entry = _video({...row, 'aid': row['id'] ?? row['aid']});
      if (entry.title.isEmpty) {
        throw const SourceException('upstream', 'B站账号推荐缺少视频标题');
      }
      entries[entry.ref.bvid] = entry;
    }
    return entries.values.toList();
  }

  Future<List<MediaEntry>> discoverBatch({
    required int batch,
    CancelToken? cancelToken,
  }) async {
    if (batch < 1) throw const SourceException('invalid-input', '推荐批次无效');
    await _ensureVisitor(cancelToken, anonymous: true);
    final data = await _request(
      '/x/web-interface/region/feed/rcmd',
      {
        'display_id': (batch - 1) % 100 + 1,
        'request_cnt': 20,
        'from_region': 1003,
      },
      cancelToken: cancelToken,
      anonymous: true,
    );
    if (data['archives'] is! List) {
      throw const SourceException('upstream', 'B站匿名推荐缺少候选列表');
    }
    return asList(data['archives'])
        .take(20)
        .where((value) => SourceRef('${asObject(value)['bvid']}').isValid)
        .map(_video)
        .toList();
  }

  Future<List<MediaEntry>> hotChart({CancelToken? cancelToken}) async {
    final data = await _request('/x/centralization/interface/music/hot/rank', {
      'plat': 2,
    }, cancelToken: cancelToken);
    return asList(data['list'])
        .where((value) => SourceRef('${asObject(value)['bvid']}').isValid)
        .map(_video)
        .toList();
  }

  /// Fetch public Bilibili related video recommendations for a seed BV id.
  Future<List<MediaEntry>> relatedVideos(
    String bvid, {
    CancelToken? cancelToken,
  }) async {
    if (!SourceRef(bvid).isValid) {
      throw const SourceException('invalid-input', '视频身份无效');
    }
    await _ensureVisitor(cancelToken, anonymous: true);
    final root = asObject(
      (await _get(
        '$_api/x/web-interface/archive/related',
        parameters: {'bvid': bvid},
        cancelToken: cancelToken,
        anonymous: true,
      )).data,
    );
    final code = sourceInt(root['code']);
    if (root['code'] is! num || code != 0) {
      throw _apiError(code);
    }
    if (root['data'] is! List) {
      throw const SourceException('upstream', 'B站相关推荐缺少列表数据');
    }
    return asList(root['data'])
        .take(40)
        .where((value) => SourceRef('${asObject(value)['bvid']}').isValid)
        .map(_video)
        .toList();
  }

  Future<SourcePage<MediaEntry>> creatorVideos(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    await _ensureDeviceCookies(cancelToken);
    final data = await _request(
      '/x/space/wbi/arc/search',
      {
        'mid': mid,
        'pn': page,
        'ps': 30,
        'tid': 0,
        'order': 'pubdate',
        'platform': 'web',
        'web_location': '333.1387',
        'order_avoided': 'true',
        ..._dmImgParams(),
      },
      signed: true,
      includeBnut: true,
      extraHeaders: {
        'Origin': 'https://space.bilibili.com',
        'Referer': 'https://space.bilibili.com/$mid',
      },
      cancelToken: cancelToken,
    );
    return SourcePage(
      asList(asObject(data['list'])['vlist'])
          .where((value) => SourceRef('${asObject(value)['bvid']}').isValid)
          .map(_video)
          .toList(),
      total: sourceInt(asObject(data['page'])['count']),
      page: page,
    );
  }

  Future<List<MediaEntry>> season(
    String mid,
    String seasonId, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final data = await _request('/x/polymer/web-space/seasons_archives_list', {
      'mid': mid,
      'season_id': seasonId,
      'page_num': page,
      'page_size': 30,
      'sort_reverse': false,
    }, cancelToken: cancelToken);
    return asList(data['archives'])
        .where((value) => SourceRef('${asObject(value)['bvid']}').isValid)
        .map(_video)
        .toList();
  }

  Future<List<VideoCollection>> collections(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(mid)) {
      throw const SourceException('invalid-input', '作者身份无效');
    }
    final data = await _request('/x/polymer/web-space/seasons_series_list', {
      'mid': mid,
      'page_num': page,
      'page_size': 20,
    }, cancelToken: cancelToken);
    final lists = asObject(data['items_lists']);
    if (_collectionCounts.length >= 64) {
      _collectionCounts.remove(_collectionCounts.keys.first);
    }
    _collectionCounts['$mid:$page'] = sourceInt(
      asObject(data['page'])['total'],
    );
    return [
      for (final kind in ['season', 'series'])
        for (final raw in asList(
          lists[kind == 'season' ? 'seasons_list' : 'series_list'],
        ))
          (() {
            final meta = asObject(asObject(raw)['meta']);
            return VideoCollection(
              id: '${meta[kind == 'season' ? 'season_id' : 'series_id'] ?? ''}',
              creatorId: mid,
              title: sourceText(meta['name']),
              kind: kind,
              artwork: sourceImage(meta['cover']),
              count: sourceInt(meta['total']),
            );
          })(),
    ];
  }

  Future<SourcePage<VideoCollection>> collectionPage(
    String mid, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final items = await collections(mid, page: page, cancelToken: cancelToken);
    final total = _collectionCounts['$mid:$page'] ?? 0;
    return SourcePage(
      items,
      page: page,
      total: total,
      pageSize: 20,
      more: total > 0 ? total > page * 20 : items.length >= 20,
    );
  }

  Future<SourcePage<MediaEntry>> collectionVideos(
    VideoCollection collection, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (!['season', 'series'].contains(collection.kind)) {
      throw const SourceException('unsupported', '这个合集类型尚未启用');
    }
    if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(collection.id) ||
        !RegExp(r'^[1-9]\d{0,19}$').hasMatch(collection.creatorId)) {
      throw const SourceException('invalid-input', '合集身份无效');
    }
    final season = collection.kind == 'season';
    final data = await _request(
      season
          ? '/x/polymer/web-space/seasons_archives_list'
          : '/x/series/archives',
      season
          ? {
              'mid': collection.creatorId,
              'season_id': collection.id,
              'page_num': page,
              'page_size': 30,
            }
          : {
              'mid': collection.creatorId,
              'series_id': collection.id,
              'pn': page,
              'ps': 30,
              'only_normal': true,
              'sort': 'asc',
            },
      cancelToken: cancelToken,
    );
    final total = sourceInt(asObject(data['page'])['total']);
    return SourcePage(
      asList(data['archives']).map((raw) => _video(asObject(raw))).toList(),
      total: total > 0 ? total : collection.count,
      page: page,
    );
  }

  Future<SourcePage<SourceComment>> comments(
    MediaEntry entry, {
    int page = 1,
    bool newest = false,
    String? cursor,
    CancelToken? cancelToken,
  }) async {
    if (!entry.ref.isValid ||
        page < 1 ||
        page > 10000 ||
        page > 1 && cursor == null) {
      throw const SourceException('invalid-input', '请从已读取的上一页继续查看评论');
    }
    final continuation = cursor == null ? null : _commentCursors[cursor];
    if (cursor != null &&
        (continuation == null ||
            continuation.bvid != entry.ref.bvid ||
            continuation.newest != newest ||
            !continuation.until.isAfter(now()))) {
      throw const SourceException('invalid-input', '评论分页已失效，请从第一页重新读取');
    }
    final resolved = entry.aid == null
        ? await metadata(entry.ref, cancelToken: cancelToken)
        : entry;
    if (int.tryParse(resolved.aid ?? '') == null ||
        int.parse(resolved.aid!) <= 0) {
      throw const SourceException('upstream', '来源评论身份不完整');
    }
    if (continuation != null && continuation.aid != resolved.aid) {
      throw const SourceException('invalid-input', '评论身份已变化，请重新读取');
    }
    if (continuation != null && continuation.offset.startsWith('grpc:')) {
      final cursorNext = int.tryParse(continuation.offset.substring(5)) ?? 0;
      return _grpcCommentsPage(
        bvid: entry.ref.bvid,
        aid: resolved.aid!,
        newest: newest,
        page: page,
        cursorNext: cursorNext,
        cancelToken: cancelToken,
      );
    }
    Map<String, dynamic> data;
    await _ensureDeviceCookies(cancelToken);
    try {
      data = await _request(
        '/x/v2/reply/wbi/main',
        {
          'type': 1,
          'oid': resolved.aid,
          'mode': newest ? 2 : 3,
          'pagination_str': jsonEncode({'offset': continuation?.offset ?? ''}),
          'plat': 1,
          'web_location': '1315875',
        },
        signed: true,
        includeBnut: true,
        extraHeaders: {
          'Origin': 'https://www.bilibili.com',
          'Referer': 'https://www.bilibili.com/video/${entry.ref.bvid}',
        },
        cancelToken: cancelToken,
      );
    } on SourceException catch (failure) {
      if (failure.code == 12002) {
        throw const SourceException(
          'unavailable',
          '这个视频的评论区暂时不可用',
          code: 12002,
        );
      }
      if (_cookie.isEmpty &&
          page == 1 &&
          [-352, -403].contains(failure.code)) {
        try {
          return await _grpcCommentsPage(
            bvid: entry.ref.bvid,
            aid: resolved.aid!,
            newest: newest,
            page: page,
            cursorNext: 0,
            cancelToken: cancelToken,
          );
        } on SourceException catch (grpcFailure) {
          if (grpcFailure.kind == 'cancelled') rethrow;
          // Fall through and rethrow original error if gRPC fallback also fails.
        }
      }
      rethrow;
    }
    final paging = asObject(data['cursor']);
    final nextOffset = asObject(paging['pagination_reply'])['next_offset'];
    if (paging['all_count'] is! num ||
        paging['is_end'] is! bool ||
        paging['is_end'] == false &&
            (nextOffset is! String ||
                nextOffset.isEmpty ||
                nextOffset.length > 2048)) {
      throw const SourceException('upstream', '评论分页信息不完整，请重新读取');
    }
    final pinned = page == 1
        ? [
            ...asList(data['top_replies']),
            if (asObject(data['top'])['upper'] != null)
              asObject(data['top'])['upper'],
            if (asObject(data['top'])['admin'] != null)
              asObject(data['top'])['admin'],
          ]
        : <dynamic>[];
    final seen = <String>{};
    final items = <SourceComment>[];
    for (final raw in [...pinned, ...asList(data['replies'])]) {
      final comment = _comment(raw, pinned: pinned.contains(raw));
      if (seen.add(comment.id)) items.add(comment);
    }
    final allCount = sourceInt(paging['all_count']);
    // Unauthenticated web /x/v2/reply/wbi/main caps replies to 3 items and
    // marks is_end=true; fall back to Bilibili's gRPC MainList for full paging.
    if (_cookie.isEmpty &&
        page == 1 &&
        paging['is_end'] == true &&
        allCount > items.length) {
      try {
        return await _grpcCommentsPage(
          bvid: entry.ref.bvid,
          aid: resolved.aid!,
          newest: newest,
          page: page,
          cursorNext: 0,
          cancelToken: cancelToken,
        );
      } on SourceException catch (grpcFailure) {
        if (grpcFailure.kind == 'cancelled') rethrow;
      }
    }
    String? next;
    if (paging['is_end'] == false) {
      next = _registerCommentCursor(
        bvid: entry.ref.bvid,
        aid: resolved.aid!,
        newest: newest,
        offset: nextOffset as String,
      );
    }
    return SourcePage(
      items,
      total: allCount,
      page: page,
      pageSize: 20,
      more: next != null,
      nextCursor: next,
    );
  }

  String _registerCommentCursor({
    required String bvid,
    required String aid,
    required bool newest,
    required String offset,
  }) {
    _commentCursors.removeWhere((_, value) => !value.until.isAfter(now()));
    if (_commentCursors.length >= 128) {
      _commentCursors.remove(_commentCursors.keys.first);
    }
    final next = '$_epoch:comment:${++_distinctRead}';
    _commentCursors[next] = (
      bvid: bvid,
      aid: aid,
      newest: newest,
      offset: offset,
      until: now().add(const Duration(minutes: 10)),
    );
    return next;
  }

  Future<SourcePage<SourceComment>> _grpcCommentsPage({
    required String bvid,
    required String aid,
    required bool newest,
    required int page,
    required int cursorNext,
    CancelToken? cancelToken,
  }) async {
    final result = await fetchBilibiliMainCommentsGrpc(
      aid: aid,
      newest: newest,
      cursorNext: cursorNext,
      call: _grpcCall,
      cancelToken: cancelToken,
    );
    String? next;
    if (!result.isEnd && result.nextCursor > 0) {
      next = _registerCommentCursor(
        bvid: bvid,
        aid: aid,
        newest: newest,
        offset: 'grpc:${result.nextCursor}',
      );
    }
    return SourcePage(
      result.items,
      total: result.total,
      page: page,
      pageSize: 20,
      more: next != null,
      nextCursor: next,
    );
  }

  Future<List<AudioTrack>> tracks(
    SourceRef ref, {
    CancelToken? cancelToken,
  }) async {
    final entry = await metadata(ref, cancelToken: cancelToken);
    await _ensureDeviceCookies(cancelToken);
    final data = await _request(
      '/x/player/wbi/playurl',
      {
        'bvid': entry.ref.bvid,
        'cid': entry.ref.cid,
        'fnval': 4048,
        'fnver': 0,
        'fourk': 1,
        'qn': 80,
        'gaia_source': 'pre-load',
        'isGaiaAvoided': 'true',
        'web_location': '1315873',
        ..._dmImgParams(),
      },
      signed: true,
      includeBnut: true,
      extraHeaders: {
        'Origin': 'https://www.bilibili.com',
        'Referer': 'https://www.bilibili.com/video/${entry.ref.bvid}',
      },
      cancelToken: cancelToken,
    );
    final dash = asObject(data['dash']);
    final values = [
      ...asList(dash['audio']),
      if (asObject(dash['flac'])['audio'] != null)
        asObject(dash['flac'])['audio'],
      ...asList(asObject(dash['dolby'])['audio']),
    ];
    final tracks = values.map((raw) {
      final row = asObject(raw);
      final url = '${row['baseUrl'] ?? row['base_url'] ?? ''}';
      if (Uri.tryParse(url)?.scheme != 'https' ||
          !'${row['mimeType'] ?? row['mime_type']}'.startsWith('audio/')) {
        throw const SourceException('upstream', '来源没有返回有效音频地址');
      }
      int? optional(Object? value) =>
          sourceInt(value) > 0 ? sourceInt(value) : null;
      return AudioTrack(
        id: '${row['id']}',
        codec: '${row['codecs']}',
        mimeType: '${row['mimeType'] ?? row['mime_type']}',
        bitrate: sourceInt(row['bandwidth']),
        url: url,
        alternatives: asList(row['backupUrl'] ?? row['backup_url'])
            .map((value) => '$value')
            .where((value) => Uri.tryParse(value)?.scheme == 'https')
            .toList(),
        sampleRate: optional(row['audioSamplingRate'] ?? row['sampleRate']),
        bitDepth: optional(row['bitDepth']),
        channels: optional(row['channels']),
      );
    }).toList();
    if (tracks.isEmpty) {
      throw const SourceException('unsupported', '来源未提供独立音轨，可能需要登录或选择其他版本');
    }
    return tracks;
  }

  Future<PreparedAudio> prepare(
    SourceRef ref, {
    AudioQuality quality = AudioQuality.automatic,
    String? formatId,
    CancelToken? cancelToken,
    bool checkPrefix = false,
  }) async {
    final entry = await metadata(ref, cancelToken: cancelToken);
    final formats = await tracks(entry.ref, cancelToken: cancelToken);
    var track = selectAudioTrack(formats, quality, formatId: formatId);
    const headers = {
      'User-Agent': sourceUserAgent,
      'Referer': 'https://www.bilibili.com/',
    };
    if (checkPrefix) {
      track = await checkAudioPrefix(
        http,
        track,
        headers: headers,
        cancelToken: cancelToken,
      );
    }
    final deadline = int.tryParse(
      Uri.parse(track.url).queryParameters['deadline'] ?? '',
    );
    return PreparedAudio(
      entry,
      track,
      headers: headers,
      expiresAt: deadline != null
          ? DateTime.fromMillisecondsSinceEpoch(deadline * 1000)
          : null,
    );
  }

  Future<AccountInfo?> account({CancelToken? cancelToken}) async {
    if (_cookie.isEmpty) return null;
    final root = asObject(
      (await _get('$_api/x/web-interface/nav', cancelToken: cancelToken)).data,
    );
    if (root['code'] != 0) throw _apiError(sourceInt(root['code']));
    final data = asObject(root['data']);
    if (data['isLogin'] != true) return null;
    return AccountInfo(
      '${data['mid']}',
      sourceText(data['uname']),
      sourceImage(data['face']),
    );
  }

  Future<QrChallenge> beginQr({CancelToken? cancelToken}) async {
    final root = asObject(
      (await _get(
        'https://passport.bilibili.com/x/passport-login/web/qrcode/generate',
        cancelToken: cancelToken,
      )).data,
    );
    if (root['code'] != 0) throw _apiError(sourceInt(root['code']));
    final data = asObject(root['data']);
    return QrChallenge('${data['qrcode_key']}', '${data['url']}');
  }

  Future<QrPoll> pollQr(String key, {CancelToken? cancelToken}) async {
    final response = await _get(
      'https://passport.bilibili.com/x/passport-login/web/qrcode/poll',
      parameters: {'qrcode_key': key},
      cancelToken: cancelToken,
    );
    final root = asObject(response.data);
    if (root['code'] != 0) throw _apiError(sourceInt(root['code']));
    final data = asObject(root['data']);
    final code = sourceInt(data['code']);
    if (code == 86101) return const QrPoll('waiting');
    if (code == 86090) return const QrPoll('scanned');
    if (code == 86038) return const QrPoll('expired');
    if (code != 0) throw _apiError(code);
    final allowed = {
      'SESSDATA',
      'bili_jct',
      'DedeUserID',
      'DedeUserID__ckMd5',
      'sid',
      'buvid3',
      'buvid4',
      'b_nut',
    };
    final pairs = (response.headers['set-cookie'] ?? [])
        .map((line) => line.split(';').first)
        .where((pair) => allowed.contains(pair.split('=').first))
        .toList();
    if (!pairs.any((pair) => pair.startsWith('SESSDATA='))) {
      throw const SourceException(
        'authentication',
        '扫码已确认，但来源没有返回完整登录会话，请重新扫码',
      );
    }
    return QrPoll('success', cookie: pairs.join('; '));
  }

  Future<List<FavoriteFolder>> favoriteFolders(
    String mid, {
    CancelToken? cancelToken,
  }) async {
    final data = await _request('/x/v3/fav/folder/created/list-all', {
      'up_mid': mid,
    }, cancelToken: cancelToken);
    return asList(data['list']).map((raw) {
      final value = asObject(raw);
      return FavoriteFolder(
        '${value['id']}',
        sourceText(value['title']),
        sourceInt(value['media_count']),
        private: sourceInt(value['attr']) & 1 != 0,
      );
    }).toList();
  }

  Future<SourcePage<MediaEntry>> favoriteVideos(
    String folderId, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final data = await _request('/x/v3/fav/resource/list', {
      'media_id': folderId,
      'pn': page,
      'ps': 20,
      'order': 'mtime',
      'type': 0,
      'tid': 0,
      'platform': 'web',
    }, cancelToken: cancelToken);
    return SourcePage(
      asList(data['medias'])
          .where(
            (value) =>
                asObject(value)['type'] == 2 &&
                SourceRef('${asObject(value)['bvid']}').isValid,
          )
          .map(_video)
          .toList(),
      total: sourceInt(asObject(data['info'])['media_count']),
      page: page,
      pageSize: 20,
    );
  }

  Future<void> changeFavorite(
    String aid, {
    String? addFolder,
    String? removeFolder,
    CancelToken? cancelToken,
  }) async {
    if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(aid) ||
        addFolder == null && removeFolder == null ||
        [addFolder, removeFolder].whereType<String>().any(
          (id) => !RegExp(r'^[1-9]\d{0,19}$').hasMatch(id),
        )) {
      throw const SourceException('invalid-input', '收藏资源或收藏夹身份无效');
    }
    final csrf = RegExp(
      r'(?:^|;\s*)bili_jct=([^;]+)',
    ).firstMatch(_cookie)?.group(1);
    if (csrf == null) {
      throw const SourceException('authentication', '请先扫码登录 B站');
    }
    try {
      final response = await http.post<dynamic>(
        '$_api/x/v3/fav/resource/deal',
        data: {
          'rid': aid,
          'type': 2,
          'add_media_ids': addFolder ?? '',
          'del_media_ids': removeFolder ?? '',
          'csrf': csrf,
        },
        options: Options(
          headers: _headers(),
          contentType: Headers.formUrlEncodedContentType,
        ),
        cancelToken: cancelToken,
      );
      final root = asObject(response.data);
      if (root['code'] != 0) throw _apiError(sourceInt(root['code']));
    } on DioException {
      throw const SourceException('unknown-write', '远端操作结果尚未确认，请重新读取收藏夹核对后再操作');
    }
  }

  /// Read the complete raw resource scope before deriving any removal intent.
  /// Invalid and non-video resources are retained; page failures never yield a
  /// successful partial snapshot.
  Future<FavoriteSnapshot> favoriteSnapshot(
    String folderId, {
    String? accountId,
    CancelToken? cancelToken,
    int maxResources = 1000,
  }) async {
    if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(folderId) ||
        maxResources < 1 ||
        maxResources > 5000) {
      throw const SourceException('invalid-input', '收藏夹身份或读取范围无效');
    }
    final rows = <FavoriteResource>[];
    final seen = <String>{};
    int? total;
    for (var page = 1; page <= 100; page++) {
      final data = await _request(
        '/x/v3/fav/resource/list',
        {
          'media_id': folderId,
          'pn': page,
          'ps': 20,
          'order': 'mtime',
          'type': 0,
          'tid': 0,
          'platform': 'web',
        },
        cancelToken: cancelToken,
        reuse: false,
      );
      final info = asObject(data['info']);
      if ('${info['id']}' != folderId ||
          accountId != null &&
              '${asObject(info['upper'])['mid']}' != accountId ||
          info['media_count'] is! int ||
          (info['media_count'] as int) < 0 ||
          data['medias'] is! List &&
              !(data['medias'] == null && info['media_count'] == 0)) {
        throw const SourceException('upstream', '收藏夹身份、归属或分页数量无效，未生成删除差异');
      }
      final count = info['media_count'] as int;
      if (total != null && total != count) {
        throw const SourceException('conflict', '远端收藏夹在分页期间变化，请重新预览');
      }
      total = count;
      final medias = asList(data['medias']);
      for (final raw in medias) {
        final row = asObject(raw);
        final aid = '${row['id'] ?? ''}';
        if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(aid) || !seen.add(aid)) {
          throw const SourceException('upstream', '收藏夹分页身份缺失或重复，未生成删除差异');
        }
        final bv = '${row['bvid'] ?? ''}';
        rows.add(
          FavoriteResource(
            aid: aid,
            title: sourceText(row['title']),
            bvid: SourceRef(bv).isValid ? bv : null,
            available: sourceInt(row['attr']) & 9 == 0 && SourceRef(bv).isValid,
            video: sourceInt(row['type']) == 2,
          ),
        );
        if (rows.length > maxResources) {
          return FavoriteSnapshot(
            rows.take(maxResources).toList(),
            total: total,
            complete: false,
          );
        }
      }
      final more = data['has_more'];
      if (![true, false, 0, 1].contains(more)) {
        throw const SourceException('upstream', '收藏夹缺少分页完成信息');
      }
      if (more == false || more == 0) {
        return FavoriteSnapshot(
          rows,
          total: total,
          complete: rows.length == total,
        );
      }
      if (medias.isEmpty) throw const SourceException('upstream', '收藏夹分页提前结束');
    }
    return FavoriteSnapshot(rows, total: total ?? 0, complete: false);
  }

  Future<FavoriteFolder> createFavoriteFolder(
    String title, {
    bool private = true,
    CancelToken? cancelToken,
  }) async {
    if (title.trim().isEmpty || title.length > 20) {
      throw const SourceException('invalid-input', '收藏夹名称应为 1–20 个字符');
    }
    final csrf = RegExp(
      r'(?:^|;\s*)bili_jct=([^;]+)',
    ).firstMatch(_cookie)?.group(1);
    if (csrf == null) {
      throw const SourceException('authentication', '请先扫码登录 B站');
    }
    try {
      final response = await http.post<dynamic>(
        '$_api/x/v3/fav/folder/add',
        data: {'title': title.trim(), 'privacy': private ? 1 : 0, 'csrf': csrf},
        options: Options(
          headers: _headers(),
          contentType: Headers.formUrlEncodedContentType,
        ),
        cancelToken: cancelToken,
      );
      final root = asObject(response.data);
      if (root['code'] != 0) throw _apiError(sourceInt(root['code']));
      final data = asObject(root['data']);
      final id = '${data['id'] ?? ''}';
      if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(id)) {
        throw const SourceException('unknown-write', '新建收藏夹结果缺少身份，请先核对实际结果');
      }
      return FavoriteFolder(id, title.trim(), 0, private: private);
    } on DioException {
      throw const SourceException(
        'unknown-write',
        '新建收藏夹结果尚未确认，请先读取本次结果，不要重复新建',
      );
    }
  }
}
