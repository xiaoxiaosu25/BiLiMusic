part of '../app_state.dart';

class _SearchState {
  _SearchState(this._app);

  final AppState _app;

  String query = '';
  bool userSearch = false;
  String searchProvider = 'bilibili';
  bool musicOnly = true;
  String searchOrder = 'totalrank';
  bool fansFirst = false;
  bool? searchShowAllOverride;
  bool get searchShowAll =>
      searchShowAllOverride ?? !searchConfig.filterByDefault;
  set searchShowAll(bool value) => searchShowAllOverride = value;
  int searchPage = 1;

  Future<void> Function()? restoreDesktopSearch;
  bool _searchOrigin = false;

  final _search = SearchSession();
  Loadable<SourcePage<MediaEntry>> get videos => _search.videos;
  Loadable<SourcePage<Creator>> get users => _search.users;
  SearchIdentity _identity(String keyword) => (
    keyword: keyword,
    provider: searchProvider,
    users: userSearch,
    order: searchOrder,
    musicOnly: musicOnly,
    fansFirst: fansFirst,
    account: _app.accountGeneration,
  );
  SearchIdentity? get displayedSearch => _search.shown;
  bool get canPageSearch => _search.canPage(_identity(query));
  String? get previousSearchLabel => displayedSearch != null && !canPageSearch
      ? '当前仍显示${searchDescription(displayedSearch!)}，请重新搜索后翻页。'
      : null;

  Map<String, dynamic>? _searchConfigJson;
  SearchConfig _searchConfig = const SearchConfig();
  SearchConfig get searchConfig {
    final json = _app._preference<Map<String, dynamic>>(
      'searchConfig',
      const {},
    );
    if (!identical(_searchConfigJson, json)) {
      _searchConfigJson = json;
      SearchConfig next;
      try {
        next = SearchConfig.fromJson(json);
      } catch (_) {
        next = const SearchConfig();
      }
      // SQLite preference caches may be evicted by unrelated library writes.
      // Reuse the parsed rules (and current filtered rows) when unchanged.
      if (next.filterByDefault != _searchConfig.filterByDefault ||
          next.strictMatch != _searchConfig.strictMatch ||
          !mapEquals(next.partitions, _searchConfig.partitions) ||
          !mapEquals(next.versions, _searchConfig.versions) ||
          !listEquals(next.exclude, _searchConfig.exclude)) {
        _searchConfig = next;
      }
    }
    return _searchConfig;
  }

  SearchFilter? _resultsFilter;
  Expando<bool> _allowedEntries = Expando<bool>();
  SourcePage<MediaEntry>? _filteredPage;
  List<MediaEntry> _rawSearchResults = const [];
  List<MediaEntry> _filteredSearchResults = const [];

  void _refreshSearchResults() {
    final page = videos.data;
    final config = searchConfig;
    if (_resultsFilter?.query != query ||
        !identical(_resultsFilter?.config, config)) {
      _resultsFilter = SearchFilter(config, query);
      _allowedEntries = Expando<bool>();
      _filteredPage = null;
    } else if (identical(_filteredPage, page)) {
      return;
    }
    final filter = _resultsFilter!;
    _filteredPage = page;
    _rawSearchResults = List.unmodifiable(page?.items ?? const <MediaEntry>[]);
    _filteredSearchResults = List.unmodifiable(
      _rawSearchResults.where(
        (entry) => _allowedEntries[entry] ??= filter.allows(entry),
      ),
    );
  }

  List<MediaEntry> get filteredSearch {
    _refreshSearchResults();
    return _filteredSearchResults;
  }

  List<MediaEntry> get visibleSearch {
    _refreshSearchResults();
    return searchShowAll ? _rawSearchResults : _filteredSearchResults;
  }

  String? get hiddenSearchSummary {
    if (userSearch ||
        searchShowAll ||
        visibleSearch.isNotEmpty ||
        _rawSearchResults.isEmpty) {
      return null;
    }
    final reasons = <String>{};
    for (final entry in _rawSearchResults) {
      reasons.addAll(_resultsFilter!.reasons(entry));
      if (reasons.length >= 3) break;
    }
    return '已筛除 ${_rawSearchResults.length} 条，原因包括${reasons.take(3).join('、')}。';
  }

  final _searchView = _ViewNotifier();
  Listenable get searchView => _searchView;

  // The modal search has its own view. Keep the in-shell SearchPage and its
  // toolbar in sync if that page is the one being shown.
  void searchChanged({bool modalOnly = false}) {
    if (_app.closed) return;
    if (modalOnly && _app.page != AppPage.search) {
      _searchView.changed();
    } else {
      _app.changed();
    }
  }

  void openSearchCreator(Creator author) {
    _searchOrigin = true;
    _app.navigate(AppPage.creator, author: author);
    _searchOrigin = false;
  }

  void cancelSearch({bool notify = true, bool modalOnly = false}) {
    _search.cancel();
    if (notify) searchChanged(modalOnly: modalOnly);
  }

  List<String> get searchHistory {
    try {
      return List<String>.from(
        _app.library.preference<List<dynamic>>('searchHistory', const []),
      ).where((item) => item.trim().isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  void _recordSearchHistory(String keyword) {
    if (keyword.isEmpty) return;
    final list = searchHistory;
    if (list.isNotEmpty && list.first == keyword) return;
    list
      ..remove(keyword)
      ..insert(0, keyword);
    if (list.length > 20) list.removeRange(20, list.length);
    try {
      _app.library.setPreference('searchHistory', list);
    } catch (_) {}
  }

  void removeSearchHistory(String keyword, {bool modalOnly = false}) {
    final list = searchHistory..remove(keyword);
    try {
      _app.library.setPreference('searchHistory', list);
    } catch (_) {}
    searchChanged(modalOnly: modalOnly);
  }

  void clearSearchHistory({bool modalOnly = false}) {
    try {
      _app.library.setPreference('searchHistory', const <String>[]);
    } catch (_) {}
    searchChanged(modalOnly: modalOnly);
  }

  Future<void> retrySearch({bool navigateToPage = true}) {
    final failed = _search.failed;
    return search(
      query,
      pageNumber: failed?.page ?? 1,
      append: failed?.append ?? false,
      navigateToPage: navigateToPage,
    );
  }

  Future<void> search(
    String text, {
    int pageNumber = 1,
    bool navigateToPage = true,
    bool append = false,
    bool refresh = false,
  }) async {
    if (_app.closed) return;
    final keyword = text.trim();
    final changedQuery = query != keyword;
    if (append && (changedQuery || keyword.isEmpty || !canPageSearch)) return;
    if (pageNumber < 1 ||
        pageNumber > 1 &&
            displayedSearch != null &&
            _identity(keyword) != displayedSearch) {
      return;
    }
    final identity = _identity(keyword);
    query = keyword;
    if (changedQuery) searchShowAllOverride = null;
    if (navigateToPage) {
      _app.navigate(AppPage.search, record: _app.page != AppPage.search);
    }
    if (pageNumber == 1) _recordSearchHistory(keyword);
    await _search.request(
      identity: identity,
      number: pageNumber,
      append: append,
      refresh: refresh,
      source: _app.source,
      current: () => !_app.closed && identity == _identity(query),
      remember: _app._discovery._rememberCreator,
      notify: () {
        searchPage = _search.page;
        searchChanged(modalOnly: !navigateToPage);
      },
    );
  }

  Future<void> preferSearchResult(
    MediaEntry entry,
    String title, {
    List<String> artists = const [],
    CancelToken? cancelToken,
  }) async {
    if (title.trim().isEmpty || title.length > 512 || artists.length > 100) {
      throw const LibraryException('请输入适用歌名或搜索词');
    }
    final exact = !entry.ref.exact
        ? await _app.metadata(entry.ref, cancelToken: cancelToken)
        : entry;
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '保存已取消');
    }
    final preferred = _app.library.preference<List<dynamic>>(
      'searchPreferred',
      [],
    );
    final key = preferredKey(title, artists);
    preferred.removeWhere((value) => (value as Map)['key'] == key);
    if (preferred.length >= 500) preferred.removeAt(0);
    preferred.add({
      'key': key,
      'title': title.trim(),
      'artists': artists,
      'entry': exact.toJson(),
    });
    _app.setPreference('searchPreferred', preferred);
  }

  void clearPreferred(String key) {
    final rows = _app.library.preference<List<dynamic>>('searchPreferred', []);
    rows.removeWhere((row) => row is Map && row['key'] == key);
    _app.setPreference('searchPreferred', rows);
  }

  bool restore(_SearchLocation location) {
    query = location.query;
    userSearch = location.userSearch;
    searchProvider = location.searchProvider;
    musicOnly = location.musicOnly;
    fansFirst = location.fansFirst;
    searchOrder = location.order;
    searchShowAllOverride = location.showAll;
    final sameAccount = location.searchAccount == _app.accountGeneration;
    final restoredVideos = sameAccount && videos.restore(location.videos);
    final restoredUsers = sameAccount && users.restore(location.users);
    if (!sameAccount) {
      _search.reset();
    } else if (restoredUsers || restoredVideos) {
      _search.cancel();
      _search.shown = location.shown;
      _search.failed = location.failed;
    }
    searchPage = _search.page;
    _searchOrigin = location.searchOrigin;
    return userSearch
        ? restoredUsers && location.users.busy
        : restoredVideos && location.videos.busy;
  }

  void resume(_SearchLocation location, {required bool restart}) {
    if ((_app.page == AppPage.search || _searchOrigin) && restart) {
      unawaited(
        search(
          query,
          pageNumber: location.searchPage,
          append: location.searchAppend,
          navigateToPage: false,
        ),
      );
    }
    if (_searchOrigin) {
      _searchOrigin = false;
      unawaited(restoreDesktopSearch?.call());
    }
  }

  void resetForAccountChange() {
    _search.reset(clearCache: true);
    searchPage = 1;
  }

  void shutdown() {
    _search.reset(clearCache: true);
    _resultsFilter = null;
    _allowedEntries = Expando<bool>();
    _filteredPage = null;
    _rawSearchResults = const [];
    _filteredSearchResults = const [];
    restoreDesktopSearch = null;
  }

  void dispose() => _searchView.dispose();
}

class _SearchLocation {
  _SearchLocation(_SearchState app)
    : query = app.query,
      userSearch = app.userSearch,
      searchProvider = app.searchProvider,
      musicOnly = app.musicOnly,
      fansFirst = app.fansFirst,
      order = app.searchOrder,
      showAll = app.searchShowAllOverride,
      searchPage = app._search.requestedPage,
      searchAppend = app._search.appending,
      searchAccount = app._app.accountGeneration,
      shown = app.displayedSearch,
      failed = app._search.failed,
      searchOrigin = app._searchOrigin,
      videos = app.videos.snapshot(),
      users = app.users.snapshot();

  final String query, order, searchProvider;
  final bool userSearch, musicOnly, fansFirst, searchOrigin;
  final bool? showAll;
  final int searchPage;
  final int searchAccount;
  final bool searchAppend;
  final SearchIdentity? shown;
  final ({int page, bool append})? failed;
  final LoadSnapshot<SourcePage<MediaEntry>> videos;
  final LoadSnapshot<SourcePage<Creator>> users;
}
