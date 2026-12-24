part of 'youtube.dart';

class _YoutubeWebCursor {
  _YoutubeWebCursor({
    required this.ref,
    required this.context,
    required this.token,
    required this.page,
    required this.newest,
    this.rootId,
    this.apiKey,
  });
  final SourceRef ref;
  final Map<String, dynamic> context;
  final String token;
  final int page;
  final bool newest;
  final String? rootId, apiKey;
  final DateTime until = DateTime.now().add(const Duration(minutes: 10));
  SourcePage<SourceComment>? cached;
}

Map<String, dynamic> _ytMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<dynamic> _ytList(Object? value) => value is List ? value : [];
String _ytText(Object? value) {
  if (value is String) return value;
  final map = _ytMap(value);
  if (map['simpleText'] is String) return map['simpleText'] as String;
  if (map['content'] is String) return map['content'] as String;
  return _ytList(map['runs']).map((run) => _ytMap(run)['text'] ?? '').join();
}

Iterable<Map<String, dynamic>> _ytWalk(Object? root) sync* {
  final pending = <(Object?, int)>[(root, 0)];
  var visited = 0;
  while (pending.isNotEmpty) {
    final (value, depth) = pending.removeLast();
    if (++visited > 50000 || depth > 60) {
      throw const SourceException('budget', 'YouTube 资料结构超过读取上限');
    }
    if (value is Map) {
      final node = _ytMap(value);
      yield node;
      pending.addAll(
        node.values
            .where((v) => v is Map || v is List)
            .map((v) => (v, depth + 1)),
      );
    } else if (value is List) {
      pending.addAll(value.reversed.map((v) => (v, depth + 1)));
    }
  }
}

Map<String, dynamic>? _ytEmbedded(String html, RegExp prefix) {
  final match = prefix.firstMatch(html);
  if (match == null) return null;
  final start = html.indexOf('{', match.end);
  if (start < 0 || start - match.end > 10) return null;
  var depth = 0, quote = false, escape = false;
  for (var i = start; i < html.length; i++) {
    final char = html[i];
    if (quote) {
      if (escape) {
        escape = false;
      } else if (char == r'\') {
        escape = true;
      } else if (char == '"') {
        quote = false;
      }
    } else if (char == '"') {
      quote = true;
    } else if (char == '{') {
      depth++;
    } else if (char == '}' && --depth == 0) {
      try {
        return _ytMap(jsonDecode(html.substring(start, i + 1)));
      } on FormatException {
        throw const SourceException('upstream', 'YouTube 页面资料无法解析');
      }
    }
  }
  throw const SourceException('upstream', 'YouTube 页面资料不完整');
}

String? _ytToken(Object? value) {
  for (final node in _ytWalk(value)) {
    final command = _ytMap(node['continuationCommand']);
    if (command['token'] is String && (command['token'] as String).isNotEmpty) {
      return command['token'] as String;
    }
    final data = _ytMap(node['nextContinuationData']);
    if (data['continuation'] is String) return data['continuation'] as String;
  }
  return null;
}

int _ytCount(Object? value) {
  if (value is int) return value;
  final text = _ytText(value).replaceAll(',', '');
  final match = RegExp(
    r'(\d+(?:\.\d+)?)\s*([KMB万萬]?)',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) return 0;
  final factor = switch (match[2]!.toUpperCase()) {
    'K' => 1000,
    'M' => 1000000,
    'B' => 1000000000,
    '万' || '萬' => 10000,
    _ => 1,
  };
  return (double.parse(match[1]!) * factor).round();
}

String? _ytSortToken(Object? data, bool newest) {
  for (final node in _ytWalk(data)) {
    final menu = _ytMap(node['sortFilterSubMenuRenderer']);
    final choices = _ytList(menu['subMenuItems']);
    if (choices.length < 2) continue;
    final named = choices.where((raw) {
      final title = _ytText(_ytMap(raw)['title']).toLowerCase();
      return newest
          ? title.contains('newest') || title.contains('最新')
          : title.contains('top') || title.contains('热门');
    }).firstOrNull;
    final choice = _ytMap(named ?? choices[newest ? 1 : 0]);
    final token = _ytToken(choice['serviceEndpoint']);
    if (token != null) return token;
  }
  return null;
}

extension _YoutubeWeb on YoutubeClient {
  Future<Object?> _webRequest(
    String url,
    CancelToken token, {
    Object? body,
  }) async {
    try {
      final response = await http.request<String>(
        url,
        data: body,
        cancelToken: token,
        options: Options(
          method: body == null ? 'GET' : 'POST',
          responseType: ResponseType.plain,
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36',
            'Accept-Language': 'en-US,en;q=0.9',
            if (body != null) 'Content-Type': 'application/json',
          },
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 10),
        ),
      );
      final text = response.data ?? '';
      if (text.length > 8 * 1024 * 1024) {
        throw const SourceException('budget', 'YouTube 页面超过读取上限');
      }
      return body == null ? text : jsonDecode(text);
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const SourceException('cancelled', 'YouTube 读取已取消');
      }
      final code = error.response?.statusCode;
      throw SourceException(
        code == 429
            ? 'rate-limited'
            : [401, 403].contains(code)
            ? 'authentication'
            : 'network',
        code == null
            ? 'YouTube 目录或评论读取失败，可重试'
            : 'YouTube 目录或评论读取失败（HTTP $code）',
        code: code,
      );
    } on FormatException {
      throw const SourceException('upstream', 'YouTube 目录或评论返回无效资料');
    }
  }

  Future<
    ({Map<String, dynamic> data, Map<String, dynamic> context, String? apiKey})
  >
  _webPage(String url, CancelToken token) async {
    final html = await _webRequest(url, token) as String;
    final data = _ytEmbedded(html, RegExp(r'(?:var\s+)?ytInitialData\s*='));
    final config = <String, dynamic>{};
    for (final match in RegExp(r'ytcfg\.set\(').allMatches(html)) {
      config.addAll(
        _ytEmbedded(html.substring(match.start), RegExp(r'ytcfg\.set\(')) ?? {},
      );
      if (config['INNERTUBE_CONTEXT'] is Map) break;
    }
    if (data == null) {
      throw const SourceException('upstream', 'YouTube 页面没有可读取的公开目录或评论');
    }
    final context = _ytMap(config['INNERTUBE_CONTEXT']);
    if (context.isEmpty) {
      throw const SourceException('upstream', 'YouTube 页面缺少匿名读取会话');
    }
    return (
      data: data,
      context: context,
      apiKey: config['INNERTUBE_API_KEY'] as String?,
    );
  }

  String _storeCursor(_YoutubeWebCursor value) {
    _webCursors.removeWhere((_, item) => !item.until.isAfter(DateTime.now()));
    while (_webCursors.length >= 128) {
      _webCursors.remove(_webCursors.keys.first);
    }
    final key = 'youtube-page-${++_webSerial}';
    _webCursors[key] = value;
    return key;
  }

  _YoutubeWebCursor _cursor(
    SourceRef ref,
    String? cursor,
    int page, {
    bool? newest,
    String? rootId,
  }) {
    final value = _webCursors[cursor];
    if (value == null ||
        !value.until.isAfter(DateTime.now()) ||
        value.ref != ref ||
        value.page != page ||
        newest != null && value.newest != newest ||
        value.rootId != rootId) {
      throw const SourceException('stale-cursor', '评论分页已失效或属于其它视频，请从首页重新读取');
    }
    return value;
  }

  Future<Map<String, dynamic>> _continue(
    _YoutubeWebCursor cursor,
    CancelToken token,
  ) async => _ytMap(
    await _webRequest(
      'https://www.youtube.com/youtubei/v1/next?prettyPrint=false${cursor.apiKey == null ? '' : '&key=${Uri.encodeQueryComponent(cursor.apiKey!)}'}',
      token,
      body: {'context': cursor.context, 'continuation': cursor.token},
    ),
  );

  List<dynamic> _continuationItems(Map<String, dynamic> data) {
    final result = <dynamic>[];
    var valid = false;
    for (final field in [
      'onResponseReceivedEndpoints',
      'onResponseReceivedActions',
    ]) {
      for (final raw in _ytList(data[field])) {
        final action = _ytMap(raw);
        for (final kind in [
          'appendContinuationItemsAction',
          'reloadContinuationItemsCommand',
        ]) {
          final items = _ytMap(action[kind])['continuationItems'];
          if (items is List) {
            valid = true;
            result.addAll(items);
          }
        }
      }
    }
    if (result.isEmpty) {
      for (final node in _ytWalk(data['continuationContents'])) {
        if (node['contents'] is List) {
          valid = true;
          result.addAll(_ytList(node['contents']));
        }
      }
    }
    if (!valid) {
      throw const SourceException('upstream', 'YouTube 评论分页资料不完整，请重试');
    }
    return result;
  }

  SourcePage<SourceComment> _commentsPage(
    Map<String, dynamic> data,
    _YoutubeWebCursor context,
  ) {
    final entities = <String, Map<String, dynamic>>{};
    for (final node in _ytWalk(data['frameworkUpdates'])) {
      final payload = _ytMap(node['commentEntityPayload']);
      if (payload['key'] is String) {
        entities[payload['key'] as String] = payload;
      }
    }
    SourceComment? parse(Object? raw, {Object? replies}) {
      final node = _ytMap(raw);
      final legacy = _ytMap(node['commentRenderer']);
      final rawView = _ytMap(node['commentViewModel']);
      final view = rawView['commentViewModel'] is Map
          ? _ytMap(rawView['commentViewModel'])
          : rawView;
      final entity = entities[view['commentKey']] ?? {};
      final properties = _ytMap(entity['properties']),
          author = _ytMap(entity['author']),
          toolbar = _ytMap(entity['toolbar']);
      final id =
          legacy['commentId'] ?? properties['commentId'] ?? view['commentId'];
      final text = legacy.isNotEmpty
          ? _ytText(legacy['contentText'])
          : _ytText(properties['content']);
      if (id is! String || id.isEmpty || id.length > 256) return null;
      final replyToken = _ytToken(replies);
      final root = replyToken == null
          ? null
          : _storeCursor(
              _YoutubeWebCursor(
                ref: context.ref,
                context: context.context,
                token: replyToken,
                page: 1,
                newest: context.newest,
                rootId: id,
                apiKey: context.apiKey,
              ),
            );
      final count = _ytCount(legacy['replyCount'] ?? toolbar['replyCount']);
      return SourceComment(
        id,
        legacy.isNotEmpty
            ? _ytText(legacy['authorText'])
            : _ytText(author['displayName']),
        text,
        publishedText: _ytText(
          legacy['publishedTimeText'] ?? properties['publishedTime'],
        ),
        likes: _ytCount(legacy['voteCount'] ?? toolbar['likeCountNotliked']),
        avatar: legacy.isNotEmpty
            ? _ytMap(
                    _ytList(
                      _ytMap(legacy['authorThumbnail'])['thumbnails'],
                    ).lastOrNull,
                  )['url']
                  as String?
            : author['avatarThumbnailUrl'] as String?,
        authorId: legacy.isNotEmpty
            ? _ytMap(
                    _ytMap(legacy['authorEndpoint'])['browseEndpoint'],
                  )['browseId']
                  as String?
            : author['channelId'] as String?,
        replyCount: count > 0
            ? count
            : replyToken == null
            ? 0
            : 1,
        replyCursor: root,
        pinned:
            legacy['pinnedCommentBadge'] != null ||
            entity['pinnedState'] == 'PINNED',
      );
    }

    final items = _continuationItems(data);
    final comments = <String, SourceComment>{};
    String? token;
    for (final raw in items) {
      final node = _ytMap(raw),
          thread = _ytMap(_ytMap(raw)['commentThreadRenderer']);
      if (thread.isNotEmpty) {
        final comment = parse(
          thread['comment'] ?? {'commentViewModel': thread['commentViewModel']},
          replies: thread['replies'],
        );
        if (comment != null) comments[comment.id] = comment;
      } else if (node['commentRenderer'] != null ||
          node['commentViewModel'] != null) {
        final comment = parse(node);
        if (comment != null) comments[comment.id] = comment;
      } else if (node['continuationItemRenderer'] != null) {
        token = _ytToken(node);
      }
    }
    if (items.any(
          (raw) =>
              _ytMap(raw)['commentThreadRenderer'] != null ||
              _ytMap(raw)['commentViewModel'] != null ||
              _ytMap(raw)['commentRenderer'] != null,
        ) &&
        comments.isEmpty) {
      throw const SourceException('upstream', 'YouTube 评论身份或正文结构已变化，请重试');
    }
    if (comments.length > 100) {
      throw const SourceException('budget', 'YouTube 单页评论超过读取上限');
    }
    final next = token == null
        ? null
        : _storeCursor(
            _YoutubeWebCursor(
              ref: context.ref,
              context: context.context,
              token: token,
              page: context.page + 1,
              newest: context.newest,
              rootId: context.rootId,
              apiKey: context.apiKey,
            ),
          );
    return SourcePage(
      comments.values.toList(),
      page: context.page,
      pageSize: 20,
      more: token != null,
      nextCursor: next,
    );
  }

  Future<SourcePage<SourceComment>> _webComments(
    SourceRef ref, {
    required bool newest,
    required int page,
    String? cursor,
    required CancelToken token,
  }) async {
    _validate(ref);
    if (page < 1 || page > 100) {
      throw const SourceException('budget', '评论最多读取100页，请重新读取');
    }
    if (page > 1) {
      final context = _cursor(ref, cursor, page, newest: newest);
      return _readCommentCursor(context, token);
    }
    final initial = await _webPage(
      'https://www.youtube.com/watch?v=${ref.id}&hl=en',
      token,
    );
    String? continuation;
    for (final node in _ytWalk(initial.data)) {
      if (node['sectionIdentifier'] == 'comment-item-section' ||
          node['targetId'] == 'comments-section') {
        continuation = _ytToken(node);
        if (continuation != null) break;
      }
    }
    // Current watch pages put sorting in the initial header, while older
    // layouts return it with the first continuation. Do not silently read the
    // default popular feed when the caller requested newest.
    final initialSort = _ytSortToken(initial.data, newest);
    continuation = initialSort ?? continuation;
    if (continuation == null) {
      return const SourcePage([], pageSize: 20, more: false);
    }
    var context = _YoutubeWebCursor(
      ref: ref,
      context: initial.context,
      token: continuation,
      page: 1,
      newest: newest,
      apiKey: initial.apiKey,
    );
    var response = await _continue(context, token);
    final sorted = initialSort == null ? _ytSortToken(response, newest) : null;
    if (sorted != null) {
      context = _YoutubeWebCursor(
        ref: ref,
        context: initial.context,
        token: sorted,
        page: 1,
        newest: newest,
        apiKey: initial.apiKey,
      );
      response = await _continue(context, token);
    } else if (newest && initialSort == null) {
      throw const SourceException('upstream', 'YouTube 最新评论的排序入口已变化，请重试');
    }
    if (token.isCancelled) throw const SourceException('cancelled', '评论读取已取消');
    return _commentsPage(response, context);
  }

  Future<SourcePage<SourceComment>> _webReplies(
    SourceRef ref,
    String rootId, {
    required int page,
    String? cursor,
    required CancelToken token,
  }) async {
    _validate(ref);
    if (page < 1 || page > 100 || rootId.isEmpty) {
      throw const SourceException('invalid-input', '评论回复身份或页码无效');
    }
    final context = _cursor(ref, cursor, page, rootId: rootId);
    return _readCommentCursor(context, token);
  }

  Future<SourcePage<SourceComment>> _readCommentCursor(
    _YoutubeWebCursor context,
    CancelToken token,
  ) async {
    if (context.cached != null) return context.cached!;
    final response = await _continue(context, token);
    if (token.isCancelled) {
      throw const SourceException('cancelled', '评论读取已取消');
    }
    return context.cached = _commentsPage(response, context);
  }

  Future<List<VideoCollection>> _musicCatalogue(
    String region,
    CancelToken token,
  ) async {
    if (!const [
      'HK',
      'TW',
      'SG',
      'MY',
      'US',
      'GB',
      'AU',
      'JP',
      'KR',
      'IN',
    ].contains(region)) {
      throw const SourceException('invalid-input', 'YouTube 音乐地区无效');
    }
    final initial = await _webPage(
      'https://www.youtube.com/channel/UC-9-kyTW8ZkZNDHQJ6FgpwQ?gl=$region&hl=zh-CN',
      token,
    );
    final playlists = <String, VideoCollection>{};
    for (final node in _ytWalk(initial.data)) {
      final lockup = _ytMap(node['lockupViewModel']);
      final renderer = _ytMap(node['playlistRenderer']);
      final id = lockup['contentId'] ?? renderer['playlistId'];
      final title = lockup.isNotEmpty
          ? _ytText(
              _ytMap(
                _ytMap(lockup['metadata'])['lockupMetadataViewModel'],
              )['title'],
            )
          : _ytText(renderer['title']);
      if (id is! String ||
          !RegExp(r'^[\w-]{10,100}$').hasMatch(id) ||
          title.isEmpty) {
        continue;
      }
      if (lockup.isNotEmpty &&
          !const [
            'LOCKUP_CONTENT_TYPE_STATION',
            'LOCKUP_CONTENT_TYPE_PLAYLIST',
            'LOCKUP_CONTENT_TYPE_ALBUM',
          ].contains(lockup['contentType'])) {
        continue;
      }
      playlists[id] = VideoCollection(
        id: id,
        creatorId: 'UC-9-kyTW8ZkZNDHQJ6FgpwQ',
        title: title,
        kind: 'youtube-playlist',
        provider: 'youtube',
      );
      if (playlists.length >= 120) break;
    }
    if (playlists.isEmpty) {
      throw const SourceException(
        'region',
        '当前地区的 YouTube 音乐栏目没有公开歌单，可更换地区或重试',
      );
    }
    return playlists.values.toList();
  }
}
