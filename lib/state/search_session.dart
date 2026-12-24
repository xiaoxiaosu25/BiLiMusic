part of '../app_state.dart';

typedef SearchIdentity = ({
  String provider,
  String keyword,
  bool users,
  String order,
  bool musicOnly,
  bool fansFirst,
  int account,
});

typedef _PageKey = ({SearchIdentity identity, int page, int size});

String searchDescription(SearchIdentity key) {
  if (key.users) return key.fansFirst ? '用户 · 粉丝数排序' : '用户 · 综合排序';
  final order = switch (key.order) {
    'click' => '最多播放',
    'pubdate' => '最新发布',
    'stow' => '最多收藏',
    _ => '综合排序',
  };
  return '$order · ${key.musicOnly ? "音乐分区" : "全部分区"}';
}

class SearchSession {
  SearchSession({Duration Function()? now}) {
    final clock = Stopwatch()..start();
    _now = now ?? () => clock.elapsed;
  }
  static const maxPages = 32;
  static const lifetime = Duration(minutes: 2);
  late final Duration Function() _now;
  final videos = Loadable<SourcePage<MediaEntry>>();
  final users = Loadable<SourcePage<Creator>>();
  final _pages = <_PageKey, ({Duration saved, Object data})>{};
  SearchIdentity? shown;
  ({_PageKey key, bool append, Completer<void> done})? _active;
  ({int page, bool append})? failed;
  int get page =>
      shown?.users == true ? users.data?.page ?? 1 : videos.data?.page ?? 1;
  int get requestedPage => _active?.key.page ?? page;
  bool get appending => _active?.append ?? false;

  void cancel() {
    final active = _active;
    _active = null;
    videos.cancel();
    users.cancel();
    active?.done.complete();
  }

  void reset({bool clearCache = false}) {
    cancel();
    shown = null;
    failed = null;
    videos
      ..data = null
      ..error = null;
    users
      ..data = null
      ..error = null;
    if (clearCache) _pages.clear();
  }

  bool canPage(SearchIdentity current) => shown == current;

  Future<void> request({
    required SearchIdentity identity,
    required int number,
    required bool append,
    required bool refresh,
    required BilibiliClient source,
    required bool Function() current,
    required VoidCallback notify,
    required void Function(Creator) remember,
  }) {
    const size = 30;
    final key = (identity: identity, page: number, size: size);
    final active = _active;
    if (active != null && active.key == key && active.append == append) {
      return active.done.future;
    }
    final same = shown == identity;
    final more = identity.users ? users.data?.hasMore : videos.data?.hasMore;
    if (number < 1 ||
        append &&
            (!same || active != null || more != true || number != page + 1) ||
        number > 1 && shown != null && !same) {
      return Future.value();
    }
    if (identity.keyword.isEmpty ||
        shown?.keyword != identity.keyword ||
        shown?.users != identity.users ||
        shown?.account != identity.account) {
      reset();
    } else {
      cancel();
    }
    if (identity.keyword.isEmpty) {
      notify();
      return Future.value();
    }
    failed = null;
    final done = Completer<void>();
    _active = (key: key, append: append, done: done);
    if (refresh) {
      _pages.removeWhere((item, _) => item.identity == identity);
    }
    final cached = _pages.remove(key);
    final hit = cached != null && _now() - cached.saved < lifetime;
    if (hit) _pages[key] = cached;
    Future<void> load<T>(
      Loadable<SourcePage<T>> resource,
      Future<SourcePage<T>> Function(CancelToken) fetch,
      String Function(T) id,
    ) async {
      final previous = append ? resource.data : null;
      final generation = resource.generation;
      final token = resource.token = CancelToken();
      bool valid() =>
          _active?.done == done &&
          !token.isCancelled &&
          resource.generation == generation &&
          current();
      resource.error = null;
      resource.busy = !hit;
      if (!hit) notify();
      try {
        if (!valid()) return;
        final next = hit ? cached.data as SourcePage<T> : await fetch(token);
        if (!valid()) return;
        if (next.page != number ||
            next.pageSize <= 0 ||
            previous != null && previous.pageSize != next.pageSize) {
          throw const SourceException('page', '返回页与请求不一致，请重新加载');
        }
        final seen = <String>{};
        final items = <T>[if (previous != null) ...previous.items];
        seen.addAll(items.map(id));
        for (final item in next.items) {
          if (seen.add(id(item))) items.add(item);
        }
        final progressed = items.length > (previous?.items.length ?? 0);
        final merged = SourcePage<T>(
          List.unmodifiable(items),
          page: next.page,
          total: next.total,
          pageSize: next.pageSize,
          more: progressed ? next.more : false,
          nextCursor: next.nextCursor,
        );
        if (!hit) {
          if (_pages.length >= maxPages) _pages.remove(_pages.keys.first);
          _pages[key] = (
            saved: _now(),
            data: SourcePage<T>(
              List.unmodifiable(next.items),
              page: next.page,
              total: next.total,
              pageSize: next.pageSize,
              more: next.more,
              nextCursor: next.nextCursor,
            ),
          );
        }
        shown = identity;
        resource.data = merged;
        if (identity.users) {
          for (final creator in next.items.cast<Creator>()) {
            remember(creator);
          }
        }
      } catch (failure) {
        if (!valid() ||
            failure is SourceException && failure.kind == 'cancelled' ||
            failure is DioException && CancelToken.isCancel(failure)) {
          return;
        }
        failed = (page: number, append: append);
        resource.error = shown != null && !same
            ? '${searchDescription(identity)}加载失败，当前仍为${searchDescription(shown!)}。点击重试加载新条件。'
            : readableError(failure);
      } finally {
        if (_active?.done == done) {
          _active = null;
          resource.busy = false;
          resource.token = null;
          done.complete();
          notify();
        }
      }
    }

    if (identity.users) {
      unawaited(
        load(
          users,
          (token) => source.searchUsers(
            identity.keyword,
            page: number,
            fansFirst: identity.fansFirst,
            cancelToken: token,
          ),
          (creator) => creator.key,
        ),
      );
    } else {
      unawaited(
        load(
          videos,
          (token) => source.searchVideos(
            identity.keyword,
            page: number,
            pageSize: size,
            order: identity.order,
            musicOnly: identity.musicOnly,
            cancelToken: token,
          ),
          (entry) => entry.ref.key,
        ),
      );
    }
    return done.future;
  }
}
