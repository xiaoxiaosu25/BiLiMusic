part of '../app_state.dart';

class _DiscoveryState {
  _DiscoveryState(this._app);

  final AppState _app;
  AppPage get page => _app.page;
  LibraryStore get library => _app.library;
  BilibiliClient get source => _app.source;
  CatalogueClient get catalogues => _app.catalogues;

  Timer? _catalogueTimer;
  CancelToken? _catalogueToken;
  bool _catalogueWorking = false;

  Future<void> matchCatalogueForSong(String songId) async {
    if (_app.closed || _catalogueWorking) return;
    final song = library.song(songId);
    if (song == null ||
        ['matched', 'disabled'].contains(song.desktopCatalog?['state'])) {
      return;
    }
    _catalogueWorking = true;
    final token = _catalogueToken = CancelToken();
    final stamp = library.catalogueFingerprint(songId);
    try {
      final query = catalogueQuery(song, versions: library.versions(songId));
      CatalogueSong? match;
      var state = 'review';
      if (query != null) {
        final text = [query.title, ...query.artists].join(' ');
        var candidates = await catalogues.searchNeteasePage(
          text,
          cancelToken: token,
        );
        final records = <String, CatalogueSong>{
          for (final record in candidates.items) record.id: record,
        };
        var page = 1;
        while (candidates.hasMore && page < 5 && !token.isCancelled) {
          candidates = await catalogues.searchNeteasePage(
            text,
            page: ++page,
            cancelToken: token,
          );
          records.addAll({
            for (final record in candidates.items) record.id: record,
          });
        }
        // For large result sets (>5 pages), match against the top ranked pages
        // rather than discarding valid primary releases due to covers/remixes.
        match = clearCatalogueMatch(query, records.values.toList());
        state = records.isEmpty ? 'not-found' : 'review';
        if (match != null) {
          final record = await catalogues.neteaseRecord(
            match.id,
            cancelToken: token,
          );
          match = record.artwork != null && record.artwork!.isNotEmpty
              ? clearCatalogueMatch(query, [record])
              : null;
        }
      }
      if (_app.closed ||
          token.isCancelled ||
          library.catalogueFingerprint(songId) != stamp) {
        return;
      }
      library.setCatalogueSelection(
        songId,
        match,
        expectedRevision: library.revision,
        automatic: true,
        state: state,
      );
      _app.refreshSong(songId);
    } catch (failure) {
      if (_app.closed ||
          token.isCancelled ||
          library.catalogueFingerprint(songId) != stamp) {
        return;
      }
      library.setCatalogueSelection(
        songId,
        null,
        expectedRevision: library.revision,
        state: 'error',
        issue: failure is SourceException ? failure.kind : 'upstream',
      );
      _app.changed();
    } finally {
      if (identical(_catalogueToken, token)) _catalogueToken = null;
      _catalogueWorking = false;
    }
  }

  Future<void> adoptCatalogueForSong(
    String songId,
    String id, {
    required int expectedRevision,
    CancelToken? cancelToken,
  }) async {
    if (library.revision != expectedRevision) {
      throw const LibraryException('资料已变化，请重新核对目录；草稿仍保留');
    }
    final record = await catalogues.neteaseRecord(id, cancelToken: cancelToken);
    if (_app.closed || cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '请求已取消');
    }
    library.setCatalogueSelection(
      songId,
      record,
      expectedRevision: expectedRevision,
    );
    _app.refreshSong(songId);
  }

  Creator? creator;
  final Map<String, Creator> _knownCreators = <String, Creator>{};
  final _creatorProfileReads = <String, CancelToken>{};
  static const _knownCreatorLimit = 200;
  VideoCollection? collection;
  String? collectionTitle;

  String chartPeriod = 'latest';
  MusicChart? chartDetails;
  int chartPage = 1;
  int chartPageSize = 30;
  final chartCache = <String, MusicChart>{};
  String? chartCacheIssue;
  final _discoveryRandom = Random();
  CancelToken? _chartRefreshToken;
  List<ChartPick> chartPicks = const [];
  bool get chartDiscoveryBusy => _chartRefreshToken != null;
  bool get canDrawChartPicks => _discoveryCharts.isNotEmpty;
  String? chartDiscoveryIssue;
  int creatorCollectionsPage = 1;
  int _creatorPage = 1;
  int _creatorCollectionsRequestedPage = 1;
  int _collectionPage = 1;
  int creatorCollectionsTotal = 0;
  bool creatorCollectionsMore = false;
  String? followUpdateIssue;
  String? followDiscoveryIssue;
  Set<(String, String)>? _followUpdateAuthors;
  DateTime? _followUpdatedAt;
  int _followsRevision = -1;
  List<Creator> _followsCache = const [];

  /// Followed authors cached per library revision so widget builds do not run
  /// a synchronous SQLite query each time.
  List<Creator> get follows {
    final revision = library.revision;
    if (revision != _followsRevision) {
      _followsCache = List.unmodifiable(library.follows());
      _followsRevision = revision;
    }
    return _followsCache;
  }

  Map<(String, String), List<MediaEntry>> _followPosts = const {};
  List<MediaEntry> _followCandidates = const [];
  List<MediaEntry> _followPicks = const [];
  List<MediaEntry> get followPicks => _followPicks;
  bool get canDrawFollowPicks => _followCandidates.isNotEmpty;
  final browseViews = <String, BrowseViewState>{};
  BrowseViewState browseView(String key) =>
      browseViews.putIfAbsent(key, BrowseViewState.new);
  SourceImportPreview? publicPreview;

  String discoverTab = 'featured';
  String chartProvider = 'netease';
  String chartKind = 'hot';
  String playlistSquareProvider = 'all';
  String playlistSquareMode = 'random';
  String playlistSquareCategory = '';
  String playlistSquareCategoryName = '';
  String playlistSquareQuery = '';
  bool playlistSquareRemoteSearch = false;
  String discoverySettingsTab = 'charts';
  ExternalPlaylistRef? externalPlaylistRef;
  CataloguePlaylistSummary? externalPlaylistPreview;
  String? externalPlaylistOrigin;
  final Map<String, List<CataloguePlaylistCategory>> _playlistCategoryCache =
      {};
  CancelToken? _playlistHarvestToken;
  bool get playlistHarvestBusy => _playlistHarvestToken != null;
  String? playlistHarvestNotice;

  final charts = Loadable<List<CatalogueSong>>();
  final playlistSquare = Loadable<SourcePage<CachedExternalPlaylist>>();
  final playlistCategories = Loadable<List<CataloguePlaylistCategory>>();
  final externalPlaylist = Loadable<CataloguePlaylistDetail>();
  final creatorVideos = Loadable<SourcePage<MediaEntry>>();
  final creatorCollections = Loadable<List<VideoCollection>>();
  final collectionVideos = Loadable<SourcePage<MediaEntry>>();
  final followUpdates = Loadable<List<MediaEntry>>();

  Map<String, dynamic>? _discoveryConfigJson;
  DiscoveryConfig _discoveryConfig = DiscoveryConfig.defaults();
  DiscoveryConfig get discoveryConfig {
    final json = _app._preference<Map<String, dynamic>>(
      'discoveryConfig',
      const {},
    );
    if (!identical(_discoveryConfigJson, json)) {
      _discoveryConfigJson = json;
      DiscoveryConfig next;
      try {
        next = DiscoveryConfig.fromJson(json);
      } catch (_) {
        next = DiscoveryConfig.defaults();
      }
      if (next != _discoveryConfig) {
        _discoveryConfig = next;
      }
    }
    return _discoveryConfig;
  }

  void setDiscoveryConfig(DiscoveryConfig next) {
    if (_app.closed) return;
    final previous = discoveryConfig;
    final encoded = next.toJson();
    library.setPreference('discoveryConfig', encoded);
    _app._viewPreferences['discoveryConfig'] = encoded;
    _discoveryConfigJson = encoded;
    _discoveryConfig = next;
    _reconcileDiscoveryState(previous: previous, reloadActive: true);
    _app._settingsView.changed();
    _app.changed();
  }

  void openDiscoverySettings({String tab = 'charts'}) {
    discoverySettingsTab = tab == 'playlists' ? 'playlists' : 'charts';
    browseView('settings').tab = 'discovery';
    _app.navigate(AppPage.settings);
  }

  void _reconcileDiscoveryState({
    DiscoveryConfig? previous,
    required bool reloadActive,
  }) {
    final config = discoveryConfig;

    // 1. Reconcile charts state
    if (!config.chartsEnabled && page == AppPage.charts) {
      _app.page = AppPage.discover;
    }
    final defaultChart = config.defaultChartSelection;
    var chartSelectionChanged = false;
    if (defaultChart != null &&
        chartChoices.containsKey(chartProvider) &&
        !config.isChartEnabled(chartProvider, chartKind)) {
      charts.cancel();
      charts.error = null;
      chartProvider = defaultChart.provider;
      chartKind = defaultChart.kind;
      chartPeriod = 'latest';
      chartPage = 1;
      chartDetails =
          chartCache[_chartKey(chartProvider, chartKind, chartPeriod)];
      charts.data = chartDetails?.songs;
      chartSelectionChanged = true;
    } else if (defaultChart == null) {
      charts.cancel();
      charts.error = null;
      chartDetails = null;
      charts.data = null;
    }

    // Reconcile discover chart picks when enabled charts change.
    if (previous != null) {
      final enabledPairs = {
        for (final p in config.enabledChartPlatforms)
          for (final k in p.enabledKindIds) '${p.id}:$k',
      };
      final previousPairs = {
        for (final p in previous.enabledChartPlatforms)
          for (final k in p.enabledKindIds) '${p.id}:$k',
      };
      if (!config.showDiscoverChartPicks ||
          !setEquals(enabledPairs, previousPairs)) {
        _chartRefreshToken?.cancel();
        _chartRefreshToken = null;
      }
      if (!setEquals(enabledPairs, previousPairs)) {
        final removedAny = previousPairs.difference(enabledPairs).isNotEmpty;
        if (removedAny) {
          if (config.showDiscoverChartPicks && canDrawChartPicks) {
            drawChartPicks();
          } else {
            chartPicks = const [];
            try {
              library.setPreference('chartDiscoveryBatch', const []);
            } catch (_) {}
            if (config.showDiscoverChartPicks && _app._remoteReady) {
              unawaited(refreshDiscoveryCharts());
            }
          }
        } else if (config.showDiscoverChartPicks && chartPicks.isEmpty) {
          if (canDrawChartPicks) {
            drawChartPicks();
          } else if (_app._remoteReady) {
            unawaited(refreshDiscoveryCharts());
          }
        }
      } else if (!previous.showDiscoverChartPicks &&
          config.showDiscoverChartPicks) {
        if (chartPicks.isEmpty && canDrawChartPicks) {
          drawChartPicks();
        } else if (_app._remoteReady) {
          unawaited(refreshDiscoveryCharts());
        }
      }
    }

    // 2. Reconcile playlist square state
    if (!config.playlistSquareEnabled) {
      if (page == AppPage.playlistSquare) {
        _app.page = AppPage.discover;
      }
      if (discoverTab == 'playlists') {
        discoverTab = 'featured';
      }
    }
    final visibleProviders = config.visiblePlaylistProviderIds;
    var playlistSelectionChanged = false;
    if (visibleProviders.isEmpty) {
      playlistSquare
        ..cancel()
        ..data = null
        ..error = null;
      playlistCategories
        ..cancel()
        ..data = null
        ..error = null;
    } else {
      final currentModes = config.visiblePlaylistModesFor(
        playlistSquareProvider,
      );
      if (!visibleProviders.contains(playlistSquareProvider) ||
          (currentModes.isEmpty && config.hasAnyVisiblePlaylistMode)) {
        final fallback =
            config.defaultPlaylistProvider ?? visibleProviders.first;
        if (fallback != playlistSquareProvider) {
          playlistSquareProvider = fallback;
          playlistSquareCategory = '';
          playlistSquareCategoryName = '';
          playlistSelectionChanged = true;
        }
      }
      final visibleModes = config.visiblePlaylistModesFor(
        playlistSquareProvider,
      );
      if (visibleModes.isNotEmpty &&
          !visibleModes.contains(playlistSquareMode)) {
        playlistSquareMode = visibleModes.first;
        playlistSelectionChanged = true;
      } else if (visibleModes.isEmpty) {
        playlistSelectionChanged = true;
      }
    }
    if (previous != null) {
      final realChanged = !listEquals(
        previous.enabledRealPlaylistProviders,
        config.enabledRealPlaylistProviders,
      );
      if (realChanged && playlistSquareProvider == 'all') {
        playlistSelectionChanged = true;
      }
    }

    if (playlistSelectionChanged) {
      playlistSquare
        ..cancel()
        ..data = null
        ..error = null;
      playlistCategories
        ..cancel()
        ..data = null
        ..error = null;
    }

    if (reloadActive) {
      if (chartSelectionChanged &&
          page == AppPage.charts &&
          defaultChart != null) {
        unawaited(loadCharts(clear: true, onlyIfStale: true));
      }
      final viewingPlaylists =
          page == AppPage.playlistSquare ||
          (page == AppPage.discover && discoverTab == 'playlists');
      if (playlistSelectionChanged &&
          viewingPlaylists &&
          visibleProviders.isNotEmpty &&
          config.visiblePlaylistModesFor(playlistSquareProvider).isNotEmpty) {
        if (playlistSquareProvider != 'all') {
          unawaited(loadPlaylistCategories(playlistSquareProvider));
        }
        unawaited(loadPlaylistSquare(clear: true));
      }
    }
  }

  Future<SourceImportPreview> previewPublicList(
    PublicListRef reference, {
    bool expandParts = false,
    CancelToken? cancelToken,
  }) async {
    final revision = library.revision;
    final preview = await source.previewPublicList(
      reference,
      expandParts: expandParts,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '读取已取消');
    }
    final seen = <String>{}, duplicates = <int>{};
    for (final (index, row) in preview.rows.indexed) {
      final key = row.entry == null
          ? null
          : library.versionForRef(row.entry!.ref)?.songId ?? row.entry!.ref.key;
      if (key != null && !seen.add(key)) {
        duplicates.add(index);
      }
    }
    return SourceImportPreview(
      source: preview,
      revision: revision,
      duplicateRows: duplicates,
    );
  }

  Future<SourceImportResult> commitPublicList(
    SourceImportPreview preview,
    Set<int> selected, {
    String? playlistId,
    bool favorite = false,
    String? newPlaylistName,
    String duplicatePolicy = 'allow',
    bool allowPartial = false,
    CancelToken? cancelToken,
  }) async {
    if (library.revision != preview.revision) {
      throw const LibraryException('资料在预览后发生变化，请重新预览');
    }
    if (selected.isEmpty ||
        selected.length > 500 ||
        selected.any(
          (index) =>
              index < 0 ||
              index >= preview.source.rows.length ||
              preview.source.rows[index].entry == null,
        )) {
      throw const LibraryException('请选择已预览的确切来源');
    }
    if ((preview.source.incomplete ||
            preview.source.rows.any((row) => row.error != null)) &&
        !allowPartial) {
      throw const LibraryException('请确认本次仅添加选中的可用项');
    }
    final entries = <MediaEntry>[], failures = <PublicListRow>[];
    final checked = <String, Future<MediaEntry>>{};
    for (final index in selected.toList()..sort()) {
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '添加已取消');
      }
      final row = preview.source.rows[index],
          entry = preview.source.rows[index].entry!;
      try {
        final full = await checked.putIfAbsent(
          '${entry.ref.provider}:${entry.ref.id}',
          () => _app.metadata(
            SourceRef(entry.ref.bvid),
            fresh: true,
            cancelToken: cancelToken,
          ),
        );
        final exact = full.selectPart(entry.ref.cid!, includeParts: false);
        if (exact.ref != entry.ref) {
          throw const SourceException('not-found', '预览的分 P 已变化');
        }
        entries.add(exact);
      } on SourceException catch (failure) {
        if (!allowPartial ||
            !['not-found', 'unsupported'].contains(failure.kind)) {
          rethrow;
        }
        failures.add(
          PublicListRow(
            ordinal: row.ordinal,
            title: row.title,
            ref: row.ref,
            error: failure,
          ),
        );
      }
    }
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '添加已取消');
    }
    final summary = library.addSourcesChecked(
      entries,
      expectedRevision: preview.revision,
      playlistId: playlistId,
      newPlaylistName: newPlaylistName,
      favorite: favorite,
      duplicatePolicy: duplicatePolicy,
    );
    _app.changed();
    return SourceImportResult(summary.$1, summary.$2, failures);
  }

  void _setCreator(Creator? author) {
    if (creator?.key != author?.key) {
      _creatorPage = 1;
      _creatorCollectionsRequestedPage = 1;
      creatorCollectionsPage = 1;
      creatorCollectionsTotal = 0;
      creatorCollectionsMore = false;
      creatorVideos
        ..cancel()
        ..data = null
        ..error = null;
      creatorCollections
        ..cancel()
        ..data = null
        ..error = null;
    }
    creator = author;
  }

  Creator _mergeCreator(Creator incoming, Creator? fallback) {
    if (fallback == null) return incoming;
    String nonEmpty(String? value) => value == null ? '' : value.trim();
    final name = incoming.name.trim();
    final fallbackName = fallback.name.trim();
    final placeholderName =
        name.isEmpty || name == '作者' || name == 'UP ${incoming.id}';
    final incomingAvatar = nonEmpty(incoming.avatar);
    final incomingDescription = nonEmpty(incoming.description);
    return Creator(
      incoming.id,
      placeholderName && fallbackName.isNotEmpty
          ? fallback.name
          : incoming.name,
      avatar: incomingAvatar.isNotEmpty ? incoming.avatar : fallback.avatar,
      description: incomingDescription.isNotEmpty
          ? incoming.description
          : fallback.description,
      fans: incoming.fans > 0 ? incoming.fans : fallback.fans,
      provider: incoming.provider,
    );
  }

  void _rememberCreator(Creator creator) {
    if (creator.id.isEmpty) return;
    final merged = _mergeCreator(creator, _knownCreators[creator.key]);
    _knownCreators.remove(creator.key);
    _knownCreators[creator.key] = merged;
    while (_knownCreators.length > _knownCreatorLimit) {
      _knownCreators.remove(_knownCreators.keys.first);
    }
  }

  /// Fills missing author fields from stored follows, user search results and
  /// recently seen creators without dropping data from the incoming object.
  Creator resolveCreator(Creator author) {
    var resolved = _mergeCreator(author, _knownCreators[author.key]);
    for (final candidate in _app.users.data?.items ?? const <Creator>[]) {
      if (candidate.key == author.key) {
        resolved = _mergeCreator(resolved, candidate);
        break;
      }
    }
    final stored = library.follow(author.key);
    if (stored != null) resolved = _mergeCreator(resolved, stored);
    _rememberCreator(resolved);
    return resolved;
  }

  bool _needsCreatorProfile(Creator author) {
    if (author.provider != 'bilibili' || !_app.sourceEnabled(author.provider)) {
      return false;
    }
    final name = author.name.trim();
    return (author.avatar == null || author.avatar!.trim().isEmpty) &&
        name.isNotEmpty &&
        name != '作者' &&
        name != 'UP ${author.id}';
  }

  Future<void> _resolveCreatorProfile(Creator author) async {
    if (_app.closed || !_needsCreatorProfile(author)) return;
    if (_creatorProfileReads.containsKey(author.key)) return;
    final token = _creatorProfileReads[author.key] = CancelToken();
    try {
      final page = await source.searchUsers(author.name, cancelToken: token);
      final match = page.items
          .where(
            (candidate) =>
                candidate.key == author.key &&
                candidate.avatar != null &&
                candidate.avatar!.trim().isNotEmpty,
          )
          .firstOrNull;
      if (match == null || token.isCancelled || _app.closed) return;
      _rememberCreator(match);
      var updated = false;
      if (creator?.key == author.key) {
        final merged = _mergeCreator(creator!, match);
        if (merged.avatar != creator!.avatar ||
            merged.description != creator!.description ||
            merged.fans != creator!.fans) {
          creator = merged;
          updated = true;
        }
      }
      final stored = library.follow(author.key);
      if (stored != null) {
        final merged = _mergeCreator(stored, match);
        if (merged.avatar != stored.avatar ||
            merged.description != stored.description ||
            merged.fans != stored.fans) {
          library.setFollow(merged, true);
          _rememberCreator(merged);
          updated = true;
        }
      }
      if (updated) _app.changed();
    } catch (_) {
      // Profile backfill is best-effort; keep existing author information.
    } finally {
      _creatorProfileReads.remove(author.key);
    }
  }

  Future<void> _backfillMissingFollowAvatars() async {
    if (_app.closed || !_app._remoteReady) return;
    final missing = follows.where(_needsCreatorProfile).take(10).toList();
    for (final author in missing) {
      if (_app.closed) return;
      await _resolveCreatorProfile(author);
    }
  }

  void _loadCreatorPage(Creator author) {
    unawaited(loadCreator(author));
    unawaited(loadCollections(author));
  }

  Future<void> _load<T>(
    Loadable<T> resource,
    Future<T> Function(CancelToken token) fetch, {
    bool clear = false,
    VoidCallback? onLoaded,
    VoidCallback? notify,
  }) async {
    final update = notify ?? _app.changed;
    resource.cancel();
    final generation = resource.generation;
    final token = resource.token = CancelToken();
    resource.busy = true;
    resource.error = null;
    if (clear) resource.data = null;
    update();
    try {
      final data = await fetch(token);
      if (!_app.closed &&
          !token.isCancelled &&
          resource.generation == generation) {
        resource.data = data;
        onLoaded?.call();
      }
    } catch (failure) {
      if (!_app.closed &&
          resource.generation == generation &&
          !token.isCancelled &&
          !(failure is SourceException && failure.kind == 'cancelled') &&
          !(failure is DioException && CancelToken.isCancel(failure))) {
        resource.error = readableError(failure);
      }
    } finally {
      if (!_app.closed && resource.generation == generation) {
        resource.busy = false;
        update();
      }
    }
  }

  String _chartKey(String provider, String kind, String period) =>
      '$provider:$kind:${provider == 'bilibili' ? period : 'latest'}';

  MusicChart? cachedChartFor(
    String provider,
    String kind, [
    String period = 'latest',
  ]) => chartCache[_chartKey(provider, kind, period)];

  bool _completeChart(MusicChart chart) =>
      !chart.partial && chart.songs.isNotEmpty;

  bool _chartIsFresh(MusicChart? chart) =>
      chart != null &&
      _completeChart(chart) &&
      (chart.refreshAfter?.isAfter(DateTime.now()) ?? false);

  Iterable<MusicChart> get _discoveryCharts => [
    for (final platform in discoveryConfig.enabledChartPlatforms)
      for (final kind in platform.enabledKindIds)
        ?chartCache[_chartKey(platform.id, kind, 'latest')],
  ].where(_completeChart);

  void _restoreChartDraw() {
    final saved = library.preference<List<dynamic>>('chartDiscoveryBatch', []);
    final config = discoveryConfig;
    final enabledProviders = config.enabledChartPlatformIds.toSet();
    final enabledTitlesByProvider = <String, Set<String>>{};
    for (final platform in config.enabledChartPlatforms) {
      final titles = <String>{};
      var allCached = true;
      for (final kind in platform.enabledKindIds) {
        final chart = chartCache[_chartKey(platform.id, kind, 'latest')];
        if (chart != null && _completeChart(chart)) {
          titles.add(chart.title);
        } else {
          allCached = false;
        }
      }
      if (allCached && titles.isNotEmpty) {
        enabledTitlesByProvider[platform.id] = titles;
      }
    }
    try {
      chartPicks = saved
          .map(
            (item) =>
                ChartPick.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .where((item) {
            final provider = item.song.provider;
            if (!chartChoices.containsKey(provider) ||
                !enabledProviders.contains(provider)) {
              return false;
            }
            final allowedTitles = enabledTitlesByProvider[provider];
            if (allowedTitles != null && item.appearances.isNotEmpty) {
              return item.appearances.any(
                (entry) => allowedTitles.contains(entry.title),
              );
            }
            return true;
          })
          .toList();
    } catch (_) {
      chartPicks = const [];
    }
  }

  void drawChartPicks() {
    if (_app.closed) return;
    try {
      final now = DateTime.now();
      final picks = drawFromCharts(
        _discoveryCharts,
        library.chartDrawHistory(),
        random: _discoveryRandom,
        now: now,
      );
      if (picks.isEmpty) return;
      library.saveChartDraw(picks, now);
      chartPicks = picks;
      chartDiscoveryIssue = null;
    } catch (_) {
      chartDiscoveryIssue = '无法保存本次抽取，请重试。';
    }
    _app.changed();
  }

  Future<void> refreshDiscoveryCharts() async {
    if (_app.closed || chartDiscoveryBusy) return;
    final config = discoveryConfig;
    if (!config.showDiscoverChartPicks) return;
    final due = [
      for (final platform in config.enabledChartPlatforms)
        for (final kind in platform.enabledKindIds)
          if (!_chartIsFresh(
            chartCache[_chartKey(platform.id, kind, 'latest')],
          ))
            (provider: platform.id, kind: kind),
    ];
    if (chartPicks.isEmpty && canDrawChartPicks) drawChartPicks();
    if (due.isEmpty) return;
    final token = _chartRefreshToken = CancelToken();
    chartDiscoveryIssue = null;
    _app.changed();
    try {
      await runDiscoveryReads(due, token, (chart) async {
        try {
          final wasUsable = canDrawChartPicks;
          await boundedDiscoveryRead(
            token,
            const Duration(seconds: 12),
            (request) => _readChartSnapshot(
              chart.provider,
              chart.kind,
              'latest',
              request,
            ),
          );
          if (!_app.closed &&
              !token.isCancelled &&
              !wasUsable &&
              canDrawChartPicks) {
            // The user can already draw from available charts. The automatic
            // first draw still combines the ranks from the whole refresh.
            _app.changed();
          }
        } catch (_) {
          // Saved and successfully fetched charts remain available.
        }
      });
      if (_app.closed || token.isCancelled) return;
      if (!canDrawChartPicks) {
        chartDiscoveryIssue = '暂时没有可用榜单，请重试。';
      } else if (chartPicks.isEmpty) {
        drawChartPicks();
      }
    } finally {
      if (identical(_chartRefreshToken, token)) {
        _chartRefreshToken = null;
        _app.changed();
      }
    }
  }

  Future<MusicChart> _readChartSnapshot(
    String provider,
    String kind,
    String period,
    CancelToken token, {
    bool force = false,
    bool useCache = false,
  }) async {
    final raw = provider == 'bilibili'
        ? await source.musicChart(
            period: period,
            force: force,
            useCache: useCache,
            cancelToken: token,
          )
        : await catalogues.chart(provider, kind: kind, cancelToken: token);
    if (_app.closed || token.isCancelled) {
      throw const SourceException('cancelled', '请求已取消');
    }
    if (raw.songs.isEmpty) {
      throw const SourceException('upstream', '榜单未返回歌曲');
    }
    final result = _normalizeChart(raw);
    final key = _chartKey(provider, kind, period);
    final previous = chartCache[key];
    final update = result.updatedAt;
    if (previous != null &&
        _completeChart(previous) &&
        (result.partial ||
            previous.fetchedAt.isAfter(result.fetchedAt) ||
            (update != null && previous.updatedAt?.isAfter(update) == true))) {
      return previous;
    }
    if (result.partial) {
      return chartCache[key] = result;
    }
    try {
      library.saveChartSnapshot(key, result);
    } catch (_) {
      throw const LibraryException('无法保存新的榜单，请重试');
    }
    return chartCache[key] = result;
  }

  Future<void> loadCharts({
    bool clear = false,
    bool force = false,
    bool onlyIfStale = false,
  }) async {
    final provider = chartProvider, kind = chartKind, period = chartPeriod;
    final key = _chartKey(provider, kind, period);
    final cached = chartCache[key];
    final missingRemoteArtwork =
        provider != 'bilibili' &&
        cached != null &&
        ((['netease', 'qq'].contains(provider) &&
                (cached.artwork == null || cached.artwork!.isEmpty)) ||
            (['netease', 'qq', 'apple'].contains(provider) &&
                cached.songs.isNotEmpty &&
                cached.songs.any(
                  (song) => song.artwork == null || song.artwork!.isEmpty,
                )));
    final fresh =
        !force &&
        onlyIfStale &&
        cached != null &&
        !missingRemoteArtwork &&
        ((provider == 'bilibili' && period != 'latest') ||
            _chartIsFresh(cached));
    if (fresh) {
      charts.cancel();
      chartDetails = cached;
      charts.data = cached.songs;
      charts.error = null;
      chartCacheIssue = null;
      _constrainChartPage(cached.songs.length);
      _saveChartView(provider, kind);
      _app.changed();
      return;
    }
    if (clear || (cached != null && !identical(chartDetails, cached))) {
      charts.cancel();
      chartDetails = cached;
      charts.data = chartDetails?.songs;
      if (clear) chartPage = 1;
    }
    await _load(charts, (token) async {
      final result = await _readChartSnapshot(
        provider,
        kind,
        period,
        token,
        force: force,
        useCache: onlyIfStale,
      );
      if (_app.closed ||
          token.isCancelled ||
          key != _chartKey(chartProvider, chartKind, chartPeriod)) {
        throw const SourceException('cancelled', '请求已取消');
      }
      chartDetails = result;
      _constrainChartPage(result.songs.length);
      _saveChartView(provider, kind);
      return result.songs;
    });
    if (provider == chartProvider &&
        period == chartPeriod &&
        charts.error != null &&
        chartDetails?.provider == 'bilibili' &&
        chartDetails?.period != null) {
      chartPeriod = chartDetails!.period!.id;
      _app.changed();
    }
  }

  void _saveChartView(String provider, String kind) {
    chartCacheIssue = null;
    if (!(chartChoices[provider]?.containsKey(kind) ?? false)) return;
    try {
      library.setPreference('chartView', {'provider': provider, 'kind': kind});
    } catch (_) {
      chartCacheIssue = '榜单已读取，但浏览位置暂时无法保存。';
    }
  }

  void _constrainChartPage(int songCount) {
    final pages = (songCount + chartPageSize - 1) ~/ chartPageSize;
    chartPage = chartPage.clamp(1, pages < 1 ? 1 : pages);
  }

  MusicChart _normalizeChart(MusicChart chart) {
    if (chart.provider != 'bilibili') return chart;
    return MusicChart(
      provider: chart.provider,
      title: chart.title,
      artwork: chart.artwork,
      songs: [
        for (final song in chart.songs)
          CatalogueSong(
            id: song.id,
            provider: song.provider,
            title: song.title,
            artists: song.artists,
            artwork: song.artwork,
            duration: song.duration,
            rank: song.rank,
            album: song.album,
            sourceUrl: song.sourceUrl,
          ),
      ],
      sourceUrl: chart.sourceUrl,
      fetchedAt: chart.fetchedAt,
      updatedAt: chart.updatedAt,
      refreshAfter: chart.refreshAfter,
      updateFrequency: chart.updateFrequency,
      period: chart.period,
      periods: chart.periods,
      partial: chart.partial,
    );
  }

  String _legacyChartKind(String provider, String kind) =>
      provider == 'qq' || provider == 'apple' ? 'hot' : kind;

  void _restoreChartCache() {
    chartCache.addAll(library.readChartSnapshots());
    final legacy = library.preference<Map<String, dynamic>>('chartCache', {});
    if (legacy['version'] == 1 && legacy['charts'] is Map) {
      for (final entry in (legacy['charts'] as Map).entries) {
        try {
          final parts = (entry.key as String).split(':');
          if (parts.length != 3) continue;
          final provider = parts[0];
          final kind = _legacyChartKind(provider, parts[1]);
          if (!(chartChoices[provider]?.containsKey(kind) ?? false)) continue;
          final key = _chartKey(provider, kind, 'latest');
          final raw = Map<String, dynamic>.from(entry.value as Map);
          if (provider == 'qq' ||
              (provider == 'apple' && (raw['songs'] as List).length < 100)) {
            raw['partial'] = true;
          }
          final chart = MusicChart.fromJson(raw);
          if (chart.songs.isEmpty || chart.provider != provider) continue;
          final saved = chartCache[key];
          if (saved != null) {
            // Earlier migration code could copy the partial chart verbatim.
            if (_completeChart(saved) &&
                chart.partial &&
                !saved.fetchedAt.isAtSameMomentAs(chart.fetchedAt)) {
              continue;
            }
            if (saved.partial == chart.partial &&
                !chart.fetchedAt.isAfter(saved.fetchedAt)) {
              continue;
            }
          }
          chartCache[key] = chart;
          if (!chart.partial) library.saveChartSnapshot(key, chart);
        } catch (_) {
          // A damaged record must not block the other saved charts.
        }
      }
    }
    final legacyView = legacy['view'] is Map ? legacy['view'] as Map : const {};
    final view = library.preference<Map<String, dynamic>>('chartView', {});
    final provider = view['provider'] ?? legacyView['provider'];
    final legacyKind = legacyView['kind'];
    final kind =
        view['kind'] ??
        (provider is String && legacyKind is String
            ? _legacyChartKind(provider, legacyKind)
            : null);
    if (provider is String &&
        kind is String &&
        discoveryConfig.isChartEnabled(provider, kind)) {
      chartProvider = provider;
      chartKind = kind;
    } else {
      final fallback = discoveryConfig.defaultChartSelection;
      if (fallback != null) {
        chartProvider = fallback.provider;
        chartKind = fallback.kind;
      }
    }
    chartPeriod = 'latest';
    chartDetails = chartCache[_chartKey(chartProvider, chartKind, chartPeriod)];
    charts.data = chartDetails?.songs;
  }

  void favoriteCatalogue(CatalogueSong song) {
    library.toggleCatalogueFavorite(song);
    _app.changed();
  }

  Future<void> loadCreator(
    Creator author, {
    int pageNumber = 1,
    bool append = false,
  }) async {
    if (creator?.key != author.key) return;
    _creatorPage = pageNumber;
    final previous = append && pageNumber > 1 ? creatorVideos.data : null;
    await _load(creatorVideos, (token) async {
      final next = await _app.authorVideos(
        author,
        page: pageNumber,
        cancelToken: token,
      );
      if (previous == null) return next;
      return SourcePage(
        [...previous.items, ...next.items],
        total: next.total,
        page: next.page,
        pageSize: next.pageSize,
        more: next.more,
        nextCursor: next.nextCursor,
      );
    });
  }

  Future<void> loadCollections(
    Creator author, {
    int pageNumber = 1,
    bool append = false,
  }) async {
    if (creator?.key != author.key) return;
    _creatorCollectionsRequestedPage = pageNumber;
    final previous = append && pageNumber > 1 ? creatorCollections.data : null;
    await _load(creatorCollections, (token) async {
      if (!_app.sourceEnabled(author.provider)) {
        throw const SourceException('unsupported', '该作者来自当前不支持的来源');
      }
      final result = await source.collectionPage(
        author.id,
        page: pageNumber,
        cancelToken: token,
      );
      if (token.isCancelled) throw const SourceException('cancelled', '请求已取消');
      creatorCollectionsPage = result.page;
      creatorCollectionsTotal = result.total;
      creatorCollectionsMore = result.hasMore;
      if (previous == null) return result.items;
      return [...previous, ...result.items];
    });
  }

  void selectDiscoverTab(String tab) {
    final normalized = tab == 'playlists' ? 'playlists' : 'featured';
    if (normalized == 'playlists' && !discoveryConfig.playlistSquareEnabled) {
      return;
    }
    if (discoverTab == normalized) return;
    discoverTab = normalized;
    _app.changed();
    if (normalized == 'playlists') {
      final config = discoveryConfig;
      if (config.visiblePlaylistProviderIds.contains(playlistSquareProvider)) {
        if (playlistSquareProvider != 'all') {
          unawaited(loadPlaylistCategories(playlistSquareProvider));
        }
        if (config.visiblePlaylistModesFor(playlistSquareProvider).isNotEmpty) {
          unawaited(loadPlaylistSquare(onlyIfEmpty: true));
        }
      }
    }
  }

  int get cachedPlaylistCount {
    final enabledReal = discoveryConfig.enabledRealPlaylistProviders;
    if (enabledReal.isEmpty) return 0;
    if (playlistSquareProvider != 'all' &&
        !enabledReal.contains(playlistSquareProvider)) {
      return 0;
    }
    return library.externalPlaylistCount(
      provider: playlistSquareProvider,
      providers: playlistSquareProvider == 'all' ? enabledReal : null,
    );
  }

  int get totalCachedPlaylistCount => library.externalPlaylistCount(
    providers: discoveryConfig.enabledRealPlaylistProviders,
  );

  Future<void> loadPlaylistCategories(
    String provider, {
    bool force = false,
  }) async {
    if (provider == 'all' ||
        !discoveryConfig.enabledRealPlaylistProviders.contains(provider)) {
      playlistCategories
        ..cancel()
        ..data = const []
        ..error = null;
      _app.changed();
      return;
    }
    final cached = _playlistCategoryCache[provider];
    if (!force && cached != null) {
      playlistCategories.data = cached;
      playlistCategories.error = null;
      playlistCategories.busy = false;
      _app.changed();
      return;
    }
    await _load(playlistCategories, (token) async {
      final items = await catalogues.playlistCategories(
        provider,
        cancelToken: token,
      );
      _playlistCategoryCache[provider] = items;
      return items;
    }, clear: true);
  }

  void configurePlaylistSquare({
    String? provider,
    String? mode,
    String? category,
    String? categoryName,
    String? query,
    bool remoteSearch = false,
  }) {
    final providerChanged =
        provider != null && provider != playlistSquareProvider;
    if (provider != null) {
      playlistSquareProvider = provider;
      if (providerChanged) {
        playlistSquareCategory = '';
        playlistSquareCategoryName = '';
        final supportedModes = discoveryConfig.visiblePlaylistModesFor(
          provider,
        );
        if (supportedModes.isNotEmpty &&
            !supportedModes.contains(playlistSquareMode)) {
          playlistSquareMode = supportedModes.contains('hot')
              ? 'hot'
              : supportedModes.first;
        }
      }
    }
    if (mode != null) {
      final supportedModes = discoveryConfig.visiblePlaylistModesFor(
        playlistSquareProvider,
      );
      if (supportedModes.isEmpty || supportedModes.contains(mode)) {
        playlistSquareMode = mode;
      }
    }
    if (category != null) {
      playlistSquareCategory = category;
      playlistSquareCategoryName =
          categoryName ??
          (category.isEmpty || category == '全部' || category == '10000000'
              ? ''
              : category);
      if (category.isNotEmpty &&
          category != '全部' &&
          category != '10000000' &&
          (playlistSquareMode == 'recommend' ||
              playlistSquareMode == 'random')) {
        final supported = discoveryConfig.visiblePlaylistModesFor(
          playlistSquareProvider,
        );
        final categoryMode = supported.contains('hot')
            ? 'hot'
            : supported
                  .where(
                    (m) =>
                        m != 'recommend' && m != 'random' && m != 'bookmarked',
                  )
                  .firstOrNull;
        if (categoryMode != null) {
          playlistSquareMode = categoryMode;
        }
      }
    }
    if (query != null) {
      playlistSquareQuery = query.trim();
      playlistSquareRemoteSearch =
          remoteSearch && playlistSquareQuery.isNotEmpty;
    } else if (remoteSearch) {
      playlistSquareRemoteSearch = playlistSquareQuery.isNotEmpty;
    }
    _app.changed();
    final visibleProviders = discoveryConfig.visiblePlaylistProviderIds;
    if (providerChanged &&
        playlistSquareProvider != 'all' &&
        visibleProviders.contains(playlistSquareProvider)) {
      unawaited(loadPlaylistCategories(playlistSquareProvider));
    }
    if (visibleProviders.contains(playlistSquareProvider) &&
        discoveryConfig
            .visiblePlaylistModesFor(playlistSquareProvider)
            .isNotEmpty) {
      unawaited(loadPlaylistSquare(clear: true));
    }
  }

  void searchPlaylistSquareLocal(String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed == playlistSquareQuery && !playlistSquareRemoteSearch) return;
    playlistSquareQuery = trimmed;
    playlistSquareRemoteSearch = false;
    if (trimmed.isEmpty) {
      _app.changed();
      unawaited(loadPlaylistSquare(clear: false));
      return;
    }
    final local = library.queryExternalPlaylists(
      provider: playlistSquareProvider,
      providers: playlistSquareProvider == 'all'
          ? discoveryConfig.enabledRealPlaylistProviders
          : null,
      query: trimmed,
      limit: 60,
    );
    playlistSquare
      ..cancel()
      ..error = null
      ..data = SourcePage(
        local,
        total: local.length,
        page: 1,
        pageSize: 60,
        more: false,
      );
    _app.changed();
  }

  Future<void> drawRandomPlaylists({bool harvest = true}) async {
    final supported = discoveryConfig.visiblePlaylistModesFor(
      playlistSquareProvider,
    );
    if (!supported.contains('random')) return;
    playlistSquareMode = 'random';
    playlistSquareQuery = '';
    playlistSquareRemoteSearch = false;
    final enabledReal = discoveryConfig.enabledRealPlaylistProviders;
    if (enabledReal.isEmpty) {
      playlistSquare
        ..cancel()
        ..error = null
        ..data = const SourcePage(
          [],
          total: 0,
          page: 1,
          pageSize: 24,
          more: false,
        );
      _app.changed();
      return;
    }
    final pool = library.queryExternalPlaylists(
      provider: playlistSquareProvider,
      providers: playlistSquareProvider == 'all' ? enabledReal : null,
      tag: playlistSquareCategoryName.isEmpty
          ? null
          : playlistSquareCategoryName,
      limit: 400,
    );
    if (pool.isNotEmpty) {
      final now = DateTime.now();
      final picks = drawExternalPlaylists(
        pool,
        library.playlistDrawHistory(),
        random: Random(),
        now: now,
        count: 24,
      );
      library.recordPlaylistDraw(picks, now);
      playlistSquare
        ..cancel()
        ..error = null
        ..data = SourcePage(
          picks,
          total: pool.length,
          page: 1,
          pageSize: 24,
          more: false,
        );
      _app.changed();
      if (harvest) {
        unawaited(harvestNextPlaylistSeed());
      }
      return;
    }
    await loadPlaylistSquare(clear: true);
  }

  Future<void> loadPlaylistSquare({
    bool clear = false,
    bool append = false,
    bool onlyIfEmpty = false,
  }) async {
    if (onlyIfEmpty &&
        (playlistSquare.busy ||
            (playlistSquare.data != null &&
                playlistSquare.data!.items.isNotEmpty))) {
      return;
    }
    final previous = !clear && append ? playlistSquare.data : null;
    if (append &&
        (previous == null || !previous.hasMore || playlistSquare.busy)) {
      return;
    }

    final provider = playlistSquareProvider;
    final mode = playlistSquareMode;
    final category = playlistSquareCategory;
    final categoryName = playlistSquareCategoryName;
    final query = playlistSquareQuery.trim();
    final enabledReal = discoveryConfig.enabledRealPlaylistProviders;
    if (enabledReal.isEmpty) {
      playlistSquare
        ..cancel()
        ..error = null
        ..data = const SourcePage(
          [],
          total: 0,
          page: 1,
          pageSize: 24,
          more: false,
        );
      _app.changed();
      return;
    }

    // 1. Bookmarked external playlists — pure local read.
    if (query.isEmpty && mode == 'bookmarked') {
      final saved = library.queryExternalPlaylists(
        provider: provider,
        providers: provider == 'all' ? enabledReal : null,
        onlyBookmarked: true,
        limit: 200,
      );
      playlistSquare
        ..cancel()
        ..error = null
        ..data = SourcePage(
          saved,
          total: saved.length,
          page: 1,
          pageSize: 200,
          more: false,
        );
      _app.changed();
      return;
    }

    // 2. Local instant search (when user hasn't triggered remote search).
    if (query.isNotEmpty && !playlistSquareRemoteSearch) {
      final local = library.queryExternalPlaylists(
        provider: provider,
        providers: provider == 'all' ? enabledReal : null,
        query: query,
        limit: 60,
      );
      playlistSquare
        ..cancel()
        ..error = null
        ..data = SourcePage(
          local,
          total: local.length,
          page: 1,
          pageSize: 60,
          more: false,
        );
      _app.changed();
      return;
    }

    // 3. Random draw mode — draw instantly from SQLite pool, bootstrap 2 seeds if empty.
    if (query.isEmpty && mode == 'random') {
      final pool = library.queryExternalPlaylists(
        provider: provider,
        providers: provider == 'all' ? enabledReal : null,
        tag: categoryName.isEmpty ? null : categoryName,
        limit: 400,
      );
      if (pool.isNotEmpty) {
        final now = DateTime.now();
        final picks = drawExternalPlaylists(
          pool,
          library.playlistDrawHistory(),
          random: Random(),
          now: now,
          count: 24,
        );
        library.recordPlaylistDraw(picks, now);
        playlistSquare
          ..cancel()
          ..error = null
          ..data = SourcePage(
            picks,
            total: pool.length,
            page: 1,
            pageSize: 24,
            more: false,
          );
        _app.changed();
        unawaited(harvestNextPlaylistSeed());
        return;
      }
      // Empty pool on first visit: fetch initial recommendation seeds gently.
      await _load(playlistSquare, (token) async {
        final now = DateTime.now();
        final targetProviders = provider == 'all' ? enabledReal : [provider];
        final collected = <CachedExternalPlaylist>[];
        SourceException? firstFailure;
        for (final target in targetProviders) {
          try {
            final page = await catalogues.playlists(
              target,
              mode: 'recommend',
              page: 1,
              pageSize: 24,
              cancelToken: token,
            );
            if (_app.closed || token.isCancelled) {
              throw const SourceException('cancelled', '请求已取消');
            }
            final origin = formatPlaylistOrigin(target, mode: 'recommend');
            final quality = qualityTierForMode('recommend');
            final batch = [
              for (final item in page.items)
                CachedExternalPlaylist(
                  summary: item,
                  origin: origin,
                  quality: quality,
                  fetchedAt: now,
                ),
            ];
            library.upsertExternalPlaylists(batch);
            collected.addAll(batch);
          } on SourceException catch (failure) {
            if (_app.closed ||
                token.isCancelled ||
                failure.kind == 'cancelled') {
              rethrow;
            }
            firstFailure ??= failure;
          }
        }
        if (_app.closed || token.isCancelled) {
          throw const SourceException('cancelled', '请求已取消');
        }
        if (collected.isEmpty && firstFailure != null) throw firstFailure;
        final freshPool = library.queryExternalPlaylists(
          provider: provider,
          providers: provider == 'all' ? enabledReal : null,
          limit: 400,
        );
        final picks = drawExternalPlaylists(
          freshPool.isNotEmpty ? freshPool : collected,
          library.playlistDrawHistory(),
          random: Random(),
          now: now,
          count: 24,
        );
        library.recordPlaylistDraw(picks, now);
        return SourcePage(
          picks,
          total: freshPool.length,
          page: 1,
          pageSize: 24,
          more: false,
        );
      }, clear: clear);
      return;
    }

    // 4. Online search (supports 'all' across Netease + QQ or single provider).
    final nextPage = previous == null ? 1 : previous.page + 1;
    final cursor = previous?.nextCursor;
    if (query.isNotEmpty && playlistSquareRemoteSearch) {
      await _load(playlistSquare, (token) async {
        final now = DateTime.now();
        final targets = provider == 'all' ? enabledReal : [provider];
        final fetched = <CachedExternalPlaylist>[];
        var anyMore = false;
        var total = 0;
        SourceException? firstFailure;
        for (final target in targets) {
          try {
            final page = await catalogues.searchPlaylists(
              target,
              query,
              page: nextPage,
              pageSize: targets.length > 1 ? 12 : 24,
              cancelToken: token,
            );
            if (_app.closed || token.isCancelled) {
              throw const SourceException('cancelled', '请求已取消');
            }
            anyMore = anyMore || page.hasMore;
            total += page.total;
            final origin = formatPlaylistOrigin(target, fromSearch: true);
            final batch = [
              for (final item in page.items)
                CachedExternalPlaylist(
                  summary: item,
                  origin: origin,
                  quality: qualityTierForMode('hot', fromSearch: true),
                  fetchedAt: now,
                ),
            ];
            library.upsertExternalPlaylists(batch);
            fetched.addAll([
              for (final item in batch)
                library.externalPlaylist(item.key) ?? item,
            ]);
          } on SourceException catch (failure) {
            if (_app.closed ||
                token.isCancelled ||
                failure.kind == 'cancelled') {
              rethrow;
            }
            firstFailure ??= failure;
          }
        }
        if (_app.closed || token.isCancelled) {
          throw const SourceException('cancelled', '请求已取消');
        }
        if (fetched.isEmpty && firstFailure != null) {
          final localFallback = library.queryExternalPlaylists(
            provider: provider,
            providers: provider == 'all' ? enabledReal : null,
            query: query,
            limit: 60,
          );
          if (localFallback.isNotEmpty) {
            return SourcePage(
              localFallback,
              total: localFallback.length,
              page: 1,
              pageSize: 60,
              more: false,
            );
          }
          throw firstFailure;
        }
        final base = previous?.items ?? const <CachedExternalPlaylist>[];
        final seen = {for (final item in base) item.key};
        final merged = [
          ...base,
          for (final item in fetched)
            if (seen.add(item.key)) item,
        ];
        return SourcePage(
          merged,
          total: max(total, merged.length),
          page: nextPage,
          pageSize: 24,
          more: anyMore,
        );
      }, clear: clear);
      return;
    }

    // 5. Direct online feed (All / Netease / QQ × recommend / hot / highquality / new).
    await _load(playlistSquare, (token) async {
      final now = DateTime.now();
      if (provider == 'all') {
        final targets = mode == 'highquality'
            ? [if (enabledReal.contains('netease')) 'netease']
            : mode == 'new'
            ? [if (enabledReal.contains('qq')) 'qq']
            : enabledReal;
        final fetched = <CachedExternalPlaylist>[];
        var anyMore = false;
        var total = 0;
        String? nextCursor;
        SourceException? firstFailure;
        for (final target in targets) {
          try {
            final page = await catalogues.playlists(
              target,
              mode: mode,
              category: '',
              page: nextPage,
              pageSize: targets.length > 1 ? 12 : 24,
              cursor: targets.length == 1 ? cursor : null,
              cancelToken: token,
            );
            if (_app.closed || token.isCancelled) {
              throw const SourceException('cancelled', '请求已取消');
            }
            anyMore = anyMore || page.hasMore;
            total += page.total;
            if (targets.length == 1) nextCursor = page.nextCursor;
            final origin = formatPlaylistOrigin(target, mode: mode);
            final quality = qualityTierForMode(mode);
            final batch = [
              for (final item in page.items)
                CachedExternalPlaylist(
                  summary: item,
                  origin: origin,
                  quality: quality,
                  fetchedAt: now,
                ),
            ];
            library.upsertExternalPlaylists(batch);
            fetched.addAll([
              for (final item in batch)
                library.externalPlaylist(item.key) ?? item,
            ]);
          } on SourceException catch (failure) {
            if (_app.closed ||
                token.isCancelled ||
                failure.kind == 'cancelled') {
              rethrow;
            }
            firstFailure ??= failure;
          }
        }
        if (_app.closed || token.isCancelled) {
          throw const SourceException('cancelled', '请求已取消');
        }
        if (fetched.isEmpty && firstFailure != null) throw firstFailure;
        final base = previous?.items ?? const <CachedExternalPlaylist>[];
        final seen = {for (final item in base) item.key};
        final merged = [
          ...base,
          for (final item in fetched)
            if (seen.add(item.key)) item,
        ];
        return SourcePage(
          merged,
          total: max(total, merged.length),
          page: nextPage,
          pageSize: 24,
          more: anyMore,
          nextCursor: nextCursor,
        );
      }

      final page = await catalogues.playlists(
        provider,
        mode: mode,
        category: category,
        page: nextPage,
        cursor: cursor,
        cancelToken: token,
      );
      if (_app.closed || token.isCancelled) {
        throw const SourceException('cancelled', '请求已取消');
      }
      final origin = formatPlaylistOrigin(
        provider,
        mode: mode,
        categoryName: categoryName.isEmpty ? category : categoryName,
      );
      final quality = qualityTierForMode(mode);
      final batch = [
        for (final item in page.items)
          CachedExternalPlaylist(
            summary: item,
            origin: origin,
            quality: quality,
            fetchedAt: now,
          ),
      ];
      library.upsertExternalPlaylists(batch);
      final cachedBatch = [
        for (final item in batch) library.externalPlaylist(item.key) ?? item,
      ];
      if (previous == null) {
        return SourcePage(
          cachedBatch,
          total: page.total,
          page: page.page,
          pageSize: page.pageSize,
          more: page.more,
          nextCursor: page.nextCursor,
        );
      }
      final seen = {for (final item in previous.items) item.key};
      final merged = [
        ...previous.items,
        for (final item in cachedBatch)
          if (seen.add(item.key)) item,
      ];
      return SourcePage(
        merged,
        total: page.total,
        page: page.page,
        pageSize: page.pageSize,
        more: page.more,
        nextCursor: page.nextCursor,
      );
    }, clear: clear);
  }

  /// Gently fetches ONE lightweight playlist-square page to gradually grow the
  /// local search & random-draw pool without bursting upstream APIs.
  Future<int> harvestNextPlaylistSeed({bool manual = false}) async {
    if (_app.closed || _playlistHarvestToken != null) return 0;
    final now = DateTime.now();
    final meta = library.harvestState('global');
    final backoffUntil = meta['backoffUntil'] as int? ?? 0;
    if (now.millisecondsSinceEpoch < backoffUntil) {
      if (manual) {
        playlistHarvestNotice = '来源刚刚限流，稍后再自动补给';
        _app.changed();
      }
      return 0;
    }
    final lastAt = meta['lastAt'] as int? ?? 0;
    if (!manual && now.millisecondsSinceEpoch - lastAt < 20000) {
      return 0;
    }
    final today = '${now.year}-${now.month}-${now.day}';
    final dailyCount = meta['day'] == today ? (meta['count'] as int? ?? 0) : 0;
    if (!manual && dailyCount >= 24) return 0;

    final enabledReal = discoveryConfig.enabledRealPlaylistProviders.toSet();
    final eligibleSeeds = [
      for (final seed in playlistHarvestSeeds)
        if (enabledReal.contains(seed.provider)) seed,
    ];
    if (eligibleSeeds.isEmpty) return 0;
    final seedIndex = (meta['seedIndex'] as int? ?? 0) % eligibleSeeds.length;
    final seed = eligibleSeeds[seedIndex];
    final seedState = library.harvestState('seed:${seed.id}');
    final page = max(1, seedState['page'] as int? ?? 1);
    final cursor = seedState['cursor'] as String?;

    final token = _playlistHarvestToken = CancelToken();
    if (manual) {
      playlistHarvestNotice = '正在补充 ${seed.originLabel}…';
      _app.changed();
    }
    try {
      final fetched = await catalogues.playlists(
        seed.provider,
        mode: seed.mode,
        category: seed.category,
        page: page,
        pageSize: 24,
        cursor: cursor,
        cancelToken: token,
      );
      if (token.isCancelled || _app.closed) return 0;
      final before = library.externalPlaylistCount();
      final batch = [
        for (final item in fetched.items)
          CachedExternalPlaylist(
            summary: item,
            origin: seed.originLabel,
            quality: seed.quality,
            fetchedAt: now,
          ),
      ];
      library.upsertExternalPlaylists(batch);
      final added = max(0, library.externalPlaylistCount() - before);
      final nextPage = fetched.hasMore && page < seed.maxPages ? page + 1 : 1;
      library.saveHarvestState('seed:${seed.id}', {
        'page': nextPage,
        'cursor': nextPage == 1 ? null : fetched.nextCursor,
        'updatedAt': now.millisecondsSinceEpoch,
      });
      library.saveHarvestState('global', {
        'seedIndex': (seedIndex + 1) % eligibleSeeds.length,
        'lastAt': now.millisecondsSinceEpoch,
        'day': today,
        'count': dailyCount + 1,
        'backoffUntil': 0,
      });
      if (manual) {
        playlistHarvestNotice = added > 0
            ? '已从「${seed.originLabel}」新收录 $added 张歌单'
            : '已刷新「${seed.originLabel}」（共收录 $totalCachedPlaylistCount 张）';
      }
      return added;
    } on SourceException catch (failure) {
      if (_app.closed) return 0;
      if (failure.kind == 'rate-limited') {
        library.saveHarvestState('global', {
          ...meta,
          'backoffUntil': now
              .add(const Duration(hours: 6))
              .millisecondsSinceEpoch,
        });
        if (manual) playlistHarvestNotice = '来源请求较频繁，已暂停补给';
      } else if (manual && failure.kind != 'cancelled') {
        playlistHarvestNotice = failure.message;
      }
      return 0;
    } catch (_) {
      return 0;
    } finally {
      if (identical(_playlistHarvestToken, token)) {
        _playlistHarvestToken = null;
      }
      if (!_app.closed) _app.changed();
    }
  }

  bool isExternalPlaylistBookmarked(String key) =>
      library.externalPlaylist(key)?.bookmarked ?? false;

  void toggleExternalPlaylistBookmark(
    CataloguePlaylistSummary summary, {
    String? origin,
  }) {
    final existing = library.externalPlaylist(summary.key);
    final nextBookmarked = !(existing?.bookmarked ?? false);
    if (existing == null) {
      library.upsertExternalPlaylists([
        CachedExternalPlaylist(
          summary: summary,
          origin:
              origin ??
              formatPlaylistOrigin(summary.provider, mode: 'recommend'),
          quality: 2,
          bookmarked: nextBookmarked,
          fetchedAt: DateTime.now(),
        ),
      ]);
    } else {
      library.setExternalPlaylistBookmarked(summary.key, nextBookmarked);
    }
    final current = playlistSquare.data;
    if (current != null) {
      final updated = [
        for (final item in current.items)
          if (item.key == summary.key)
            item.copyWith(bookmarked: nextBookmarked)
          else
            item,
      ];
      playlistSquare.data = SourcePage(
        playlistSquareMode == 'bookmarked' && !nextBookmarked
            ? updated.where((item) => item.bookmarked).toList()
            : updated,
        total: current.total,
        page: current.page,
        pageSize: current.pageSize,
        more: current.more,
        nextCursor: current.nextCursor,
      );
    }
    _app.changed();
  }

  Future<void> openExternalPlaylist(
    ExternalPlaylistRef ref, {
    CataloguePlaylistSummary? preview,
    String? origin,
    bool record = true,
  }) async {
    final clear = externalPlaylistRef?.key != ref.key;
    final cached = library.externalPlaylist(ref.key);
    final resolvedOrigin =
        origin ??
        cached?.origin ??
        (clear ? null : externalPlaylistOrigin) ??
        formatPlaylistOrigin(ref.provider, fromShare: true);
    _app._openBrowsePage(
      AppPage.externalPlaylist,
      record: record && (page != AppPage.externalPlaylist || clear),
    );
    externalPlaylistRef = ref;
    externalPlaylistPreview =
        preview ?? cached?.summary ?? (clear ? null : externalPlaylistPreview);
    externalPlaylistOrigin = resolvedOrigin;
    _app.changed();
    await _load(
      externalPlaylist,
      (token) => catalogues.playlistDetail(ref, cancelToken: token),
      clear: clear,
      onLoaded: () {
        final detail = externalPlaylist.data;
        if (detail == null) return;
        final now = DateTime.now();
        externalPlaylistPreview = detail.summary;
        library.upsertExternalPlaylists([
          CachedExternalPlaylist(
            summary: detail.summary,
            origin: resolvedOrigin,
            quality: max(cached?.quality ?? 0, 1),
            bookmarked: cached?.bookmarked ?? false,
            fetchedAt: now,
            lastOpenedAt: now,
          ),
        ]);
        library.markExternalPlaylistOpened(detail.summary.key, now);
      },
    );
  }

  Future<void> openExternalPlaylistInput(
    String input, {
    CancelToken? cancelToken,
  }) async {
    final ref = await catalogues.resolveExternalPlaylist(
      input,
      cancelToken: cancelToken,
    );
    await openExternalPlaylist(
      ref,
      origin: formatPlaylistOrigin(ref.provider, fromShare: true),
    );
  }

  Future<void> loadMoreExternalPlaylistSongs() async {
    final current = externalPlaylist.data;
    if (current == null || !current.hasMore || externalPlaylist.busy) return;
    await _load(
      externalPlaylist,
      (token) => catalogues.playlistMoreSongs(current, cancelToken: token),
      clear: false,
    );
  }

  ({int added, int skipped, String? playlistId}) importExternalPlaylistSongs(
    List<CatalogueSong> songs, {
    String? playlistId,
    String? newPlaylistName,
    bool favorite = false,
    String duplicatePolicy = 'skip',
  }) {
    final result = library.addCatalogueSongsChecked(
      songs,
      playlistId: playlistId,
      newPlaylistName: newPlaylistName,
      favorite: favorite,
      duplicatePolicy: duplicatePolicy,
    );
    _app.changed();
    return result;
  }

  Future<void> openCollection(
    VideoCollection value, {
    int pageNumber = 1,
    bool append = false,
  }) {
    final clear = collection?.key != value.key;
    _app._openBrowsePage(
      AppPage.collection,
      record: page != AppPage.collection || clear,
    );
    collection = value;
    _collectionPage = pageNumber;
    final previous = !clear && append && pageNumber > 1
        ? collectionVideos.data
        : null;
    return _load(collectionVideos, (token) async {
      final next = await source.collectionVideos(
        value,
        page: pageNumber,
        cancelToken: token,
      );
      if (previous == null) return next;
      return SourcePage(
        [...previous.items, ...next.items],
        total: next.total,
        page: next.page,
        pageSize: next.pageSize,
        more: next.more,
        nextCursor: next.nextCursor,
      );
    }, clear: clear);
  }

  void setFollow(Creator author, bool enabled) {
    final resolved = resolveCreator(author);
    library.setFollow(resolved, enabled);
    if (enabled) {
      _rememberCreator(resolved);
      if (_needsCreatorProfile(resolved)) {
        unawaited(_resolveCreatorProfile(resolved));
      }
    }
    if (!enabled) {
      final key = (resolved.provider, resolved.id);
      bool keep(MediaEntry entry) =>
          (entry.ref.provider, entry.uploaderId) != key;
      _followPicks = _followPicks.where(keep).toList();
      _followCandidates = _followCandidates.where(keep).toList();
      if (_followUpdateAuthors?.contains(key) ?? false) {
        _followUpdateAuthors = null;
        if (followUpdates.busy) followUpdates.cancel();
      }
    }
    _loadVisibleFollowUpdates();
    _app.changed();
  }

  void selectFollowTab(String tab) {
    final view = browseView('follows');
    if (view.tab == tab) return;
    view
      ..tab = tab
      ..page = 1;
    if (tab == 'updates') unawaited(loadFollowUpdates(onlyIfNeeded: true));
    unawaited(_backfillMissingFollowAvatars());
    _app.changed();
  }

  void _loadVisibleFollowUpdates() {
    if ((_app._remoteReady && page == AppPage.discover) ||
        (page == AppPage.follows && browseView('follows').tab == 'updates')) {
      unawaited(loadFollowUpdates(onlyIfNeeded: true));
    }
  }

  List<Creator> _followAuthors() => follows
      .where((author) => _app.sourceEnabled(author.provider))
      .take(100)
      .toList();

  void _restoreFollowDraw() {
    final saved = library.preference<List<dynamic>>('followDiscoveryBatch', []);
    final authors = _followAuthors()
        .map((author) => (author.provider, author.id))
        .toSet();
    try {
      _followPicks = saved
          .map(
            (item) =>
                MediaEntry.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .where(
            (entry) => authors.contains((entry.ref.provider, entry.uploaderId)),
          )
          .toList();
    } catch (_) {
      _followPicks = const [];
    }
  }

  void drawFollowPicks() {
    if (_app.closed || !canDrawFollowPicks) return;
    _drawFollowPicks();
    _app.changed();
  }

  void _drawFollowPicks() {
    if (_followCandidates.isEmpty) return;
    try {
      final now = DateTime.now();
      final picks = drawDiscoveryBatch(
        _followCandidates,
        library.followDrawHistory(),
        keyOf: followPickKey,
        random: _discoveryRandom,
        now: now,
      );
      library.saveFollowDraw(picks, now);
      _followPicks = picks;
      followDiscoveryIssue = null;
    } catch (_) {
      followDiscoveryIssue = '无法保存本次抽取，请重试。';
    }
  }

  Future<List<MediaEntry>> _classifyFollowCandidates(
    Iterable<MediaEntry> entries,
    CancelToken token,
  ) async {
    final music = {
      for (final entry in entries.where(isMusicUpload))
        followPickKey(entry): entry,
    };
    final unchecked = <String, MediaEntry>{};
    for (final entry in entries) {
      final key = followPickKey(entry);
      if (entry.board == null &&
          entry.boardV2 == null &&
          !music.containsKey(key)) {
        unchecked.putIfAbsent(key, () => entry);
        if (unchecked.length == 24) break;
      }
    }
    if (unchecked.isEmpty || token.isCancelled) return music.values.toList();

    final lookup = CancelToken();
    final deadline = Timer(const Duration(seconds: 8), lookup.cancel);
    unawaited(token.whenCancel.then((_) => lookup.cancel()));
    final pending = unchecked.entries.toList();
    try {
      await runDiscoveryReads(pending, lookup, (candidate) async {
        try {
          final sourceRef = candidate.value.ref.provider == 'bilibili'
              ? SourceRef(candidate.value.ref.bvid)
              : candidate.value.ref;
          final details = await boundedDiscoveryRead(
            lookup,
            const Duration(seconds: 4),
            (request) => _app.metadata(sourceRef, cancelToken: request),
          );
          if (!lookup.isCancelled && isMusicUpload(details)) {
            music[candidate.key] = candidate.value;
          }
        } catch (_) {
          // Preserve the timeline when classification is unavailable.
        }
      });
    } finally {
      deadline.cancel();
    }
    return music.values.toList();
  }

  Future<void> loadFollowUpdates({bool onlyIfNeeded = false}) async {
    if (_app.closed) return;
    final authors = _followAuthors();
    final authorKeys = authors
        .map((author) => (author.provider, author.id))
        .toSet();
    bool stillFollowed(MediaEntry entry) =>
        authorKeys.contains((entry.ref.provider, entry.uploaderId));
    final sameAuthors = setEquals(_followUpdateAuthors, authorKeys);
    if (onlyIfNeeded &&
        sameAuthors &&
        (followUpdates.busy ||
            (_followUpdatedAt != null &&
                DateTime.now().difference(_followUpdatedAt!) <
                    const Duration(minutes: 5)))) {
      return;
    }
    _followUpdateAuthors = authorKeys;
    followUpdateIssue = null;
    if (authors.isEmpty) {
      _followPosts = const {};
      _followCandidates = const [];
      _followPicks = const [];
      followDiscoveryIssue = null;
      followUpdates
        ..cancel()
        ..data = const []
        ..error = null;
      _followUpdatedAt = DateTime.now();
      _app.changed();
      return;
    }
    if (!sameAuthors) {
      _followPicks = _followPicks.where(stillFollowed).toList();
      _followCandidates = _followCandidates.where(stillFollowed).toList();
      followUpdates.data = followUpdates.data?.where(stillFollowed).toList();
    }
    final previous = _followPosts;
    final posts = <(String, String), List<MediaEntry>>{};
    final errors = <String>[];
    var candidates = const <MediaEntry>[];
    await _load(
      followUpdates,
      (token) async {
        await runDiscoveryReads(authors, token, (author) async {
          final key = (author.provider, author.id);
          try {
            posts[key] = (await boundedDiscoveryRead(
              token,
              const Duration(seconds: 8),
              (request) => _app.authorVideos(author, cancelToken: request),
            )).items;
          } catch (failure) {
            if (token.isCancelled ||
                failure is SourceException && failure.kind == 'cancelled' ||
                failure is DioException && CancelToken.isCancel(failure)) {
              rethrow;
            }
            errors.add('${author.name}：${readableError(failure)}');
            posts[key] = previous[key] ?? const [];
          }
        });
        if (token.isCancelled) throw token.cancelError!;
        final unique = <String, MediaEntry>{
          for (final author in authors)
            for (final item
                in posts[(author.provider, author.id)] ?? const <MediaEntry>[])
              item.ref.key: item,
        }.values.toList();
        if (unique.isEmpty && errors.isNotEmpty) {
          throw SourceException('network', '关注动态读取失败。${errors.first}');
        }
        unique.sort(
          (a, b) => (b.publishedAt ?? DateTime(1970)).compareTo(
            a.publishedAt ?? DateTime(1970),
          ),
        );
        final recent = unique.take(300).toList();
        followUpdates.data = recent;
        _followPosts = posts;
        _followCandidates = unique
            .where(stillFollowed)
            .where(isMusicUpload)
            .toList();
        if (_followPicks.isEmpty) _drawFollowPicks();
        _app.changed();
        candidates = await _classifyFollowCandidates(
          unique.where(stillFollowed),
          token,
        );
        return recent;
      },
      onLoaded: () {
        _followPosts = posts;
        _followCandidates = candidates;
        _followUpdatedAt = DateTime.now();
        followUpdateIssue = errors.isEmpty ? null : '${errors.join('、')} 暂未更新。';
        if (_followPicks.isEmpty) _drawFollowPicks();
      },
    );
  }

  void enterPage(AppPage target, Creator? resolved) {
    if (target == AppPage.charts &&
        !charts.busy &&
        discoveryConfig.hasEnabledCharts) {
      unawaited(loadCharts(onlyIfStale: true));
    }
    if (target == AppPage.playlistSquare &&
        discoveryConfig.visiblePlaylistProviderIds.contains(
          playlistSquareProvider,
        )) {
      if (playlistSquareProvider != 'all') {
        unawaited(loadPlaylistCategories(playlistSquareProvider));
      }
      if (discoveryConfig
          .visiblePlaylistModesFor(playlistSquareProvider)
          .isNotEmpty) {
        unawaited(loadPlaylistSquare(onlyIfEmpty: true));
      }
    }
    if (target == AppPage.discover && _app._remoteReady) {
      if (discoveryConfig.showDiscoverChartPicks) {
        unawaited(refreshDiscoveryCharts());
      }
      if (discoverTab == 'playlists' &&
          discoveryConfig.hasVisiblePlaylistSquare &&
          discoveryConfig.visiblePlaylistProviderIds.contains(
            playlistSquareProvider,
          )) {
        if (playlistSquareProvider != 'all') {
          unawaited(loadPlaylistCategories(playlistSquareProvider));
        }
        if (discoveryConfig
            .visiblePlaylistModesFor(playlistSquareProvider)
            .isNotEmpty) {
          unawaited(loadPlaylistSquare(onlyIfEmpty: true));
        }
      }
    }
    if (target == AppPage.creator && resolved != null) {
      _loadCreatorPage(resolved);
      if (_needsCreatorProfile(resolved)) {
        unawaited(_resolveCreatorProfile(resolved));
      }
    }
    _loadVisibleFollowUpdates();
    if (target == AppPage.follows) {
      unawaited(_backfillMissingFollowAvatars());
    }
  }

  void leavePage(AppPage next) {
    if (page == next) return;
    if (page == AppPage.discover) {
      _chartRefreshToken?.cancel();
      _chartRefreshToken = null;
    }
    if ((page == AppPage.discover || page == AppPage.follows) &&
        next != AppPage.discover &&
        next != AppPage.follows &&
        followUpdates.busy) {
      followUpdates.cancel();
      _followUpdatedAt = null;
    }
  }

  _DiscoveryRestore restore(_DiscoveryLocation location) {
    creator = location.creator;
    collection = location.collection;
    if (creator != null) creator = resolveCreator(creator!);
    final restoredCreatorVideos = creatorVideos.restore(location.creatorVideos);
    final restoredCollections = creatorCollections.restore(
      location.creatorCollections,
    );
    _creatorPage = location.creatorPage;
    _creatorCollectionsRequestedPage = location.collectionsRequestedPage;
    if (restoredCollections) {
      creatorCollectionsPage = location.collectionsPage;
      creatorCollectionsTotal = location.collectionsTotal;
      creatorCollectionsMore = location.collectionsMore;
    }
    chartProvider = location.chartProvider;
    chartKind = location.chartKind;
    chartPeriod = location.chartPeriod;
    chartPage = location.chartPage;
    chartPageSize = location.chartPageSize;
    final restoredCharts = charts.restore(location.charts);
    if (restoredCharts) chartDetails = location.chart;
    if (charts.data != null) _constrainChartPage(charts.data!.length);
    if (chartProvider == 'bilibili' &&
        charts.error != null &&
        chartDetails?.provider == 'bilibili' &&
        chartDetails?.period != null) {
      chartPeriod = chartDetails!.period!.id;
    }
    final restoredCollectionVideos = collectionVideos.restore(
      location.collectionVideos,
    );
    _collectionPage = location.collectionPage;
    discoverTab = location.discoverTab;
    playlistSquareProvider = location.playlistSquareProvider;
    playlistSquareMode = location.playlistSquareMode;
    playlistSquareCategory = location.playlistSquareCategory;
    playlistSquareCategoryName = location.playlistSquareCategoryName;
    playlistSquareQuery = location.playlistSquareQuery;
    playlistSquareRemoteSearch = location.playlistSquareRemoteSearch;
    final restoredPlaylistSquare = playlistSquare.restore(
      location.playlistSquare,
    );
    if (restoredPlaylistSquare &&
        playlistSquare.data != null &&
        !playlistSquare.busy) {
      final restored = playlistSquare.data!;
      if (playlistSquareMode == 'bookmarked' &&
          playlistSquareQuery.trim().isEmpty) {
        final saved = library.queryExternalPlaylists(
          provider: playlistSquareProvider,
          providers: playlistSquareProvider == 'all'
              ? discoveryConfig.enabledRealPlaylistProviders
              : null,
          onlyBookmarked: true,
          limit: 200,
        );
        playlistSquare.data = SourcePage(
          saved,
          total: saved.length,
          page: 1,
          pageSize: 200,
          more: false,
        );
      } else {
        final refreshed = [
          for (final item in restored.items)
            item.copyWith(
              bookmarked:
                  library.externalPlaylist(item.key)?.bookmarked ?? false,
            ),
        ];
        playlistSquare.data = SourcePage(
          refreshed,
          total: restored.total,
          page: restored.page,
          pageSize: restored.pageSize,
          more: restored.more,
          nextCursor: restored.nextCursor,
        );
      }
    }
    externalPlaylistRef = location.externalPlaylistRef;
    externalPlaylistPreview = location.externalPlaylistPreview;
    externalPlaylistOrigin = location.externalPlaylistOrigin;
    final restoredExternalPlaylist = externalPlaylist.restore(
      location.externalPlaylist,
    );
    _reconcileDiscoveryState(reloadActive: false);
    if (playlistSquareProvider == 'all' && playlistSquare.data != null) {
      final enabledReal = discoveryConfig.enabledRealPlaylistProviders.toSet();
      if (playlistSquare.data!.items.any(
        (item) => !enabledReal.contains(item.provider),
      )) {
        playlistSquare
          ..cancel()
          ..data = null
          ..error = null;
      }
    }
    return (
      restoredCreatorVideos: restoredCreatorVideos,
      restoredCollections: restoredCollections,
      restoredCharts: restoredCharts,
      restoredCollectionVideos: restoredCollectionVideos,
      restoredPlaylistSquare: restoredPlaylistSquare,
      restoredExternalPlaylist: restoredExternalPlaylist,
    );
  }

  void resume(_DiscoveryLocation location, _DiscoveryRestore restored) {
    if (page == AppPage.creator && creator != null) {
      if (restored.restoredCreatorVideos && location.creatorVideos.busy ||
          !creatorVideos.busy &&
              creatorVideos.data == null &&
              creatorVideos.error == null) {
        unawaited(loadCreator(creator!, pageNumber: _creatorPage));
      }
      if (restored.restoredCollections && location.creatorCollections.busy ||
          !creatorCollections.busy &&
              creatorCollections.data == null &&
              creatorCollections.error == null) {
        unawaited(
          loadCollections(
            creator!,
            pageNumber: _creatorCollectionsRequestedPage,
          ),
        );
      }
    }
    if (page == AppPage.charts &&
        discoveryConfig.chartsEnabled &&
        discoveryConfig.hasEnabledCharts &&
        (restored.restoredCharts && location.charts.busy ||
            !charts.busy && charts.data == null && charts.error == null)) {
      unawaited(loadCharts());
    }
    if (page == AppPage.collection &&
        collection != null &&
        (restored.restoredCollectionVideos && location.collectionVideos.busy ||
            !collectionVideos.busy &&
                collectionVideos.data == null &&
                collectionVideos.error == null)) {
      unawaited(openCollection(collection!, pageNumber: _collectionPage));
    }
    if (page == AppPage.playlistSquare &&
        discoveryConfig.playlistSquareEnabled &&
        discoveryConfig.visiblePlaylistProviderIds.contains(
          playlistSquareProvider,
        ) &&
        discoveryConfig
            .visiblePlaylistModesFor(playlistSquareProvider)
            .isNotEmpty &&
        (restored.restoredPlaylistSquare && location.playlistSquare.busy ||
            !playlistSquare.busy &&
                playlistSquare.data == null &&
                playlistSquare.error == null)) {
      if (playlistSquareProvider != 'all') {
        unawaited(loadPlaylistCategories(playlistSquareProvider));
      }
      unawaited(loadPlaylistSquare());
    }
    if (page == AppPage.externalPlaylist &&
        externalPlaylistRef != null &&
        (restored.restoredExternalPlaylist && location.externalPlaylist.busy ||
            !externalPlaylist.busy &&
                externalPlaylist.data == null &&
                externalPlaylist.error == null)) {
      unawaited(
        openExternalPlaylist(
          externalPlaylistRef!,
          preview: externalPlaylistPreview,
          origin: externalPlaylistOrigin,
          record: false,
        ),
      );
    }
    if (page == AppPage.follows) {
      unawaited(_backfillMissingFollowAvatars());
    }
    if (page == AppPage.creator &&
        creator != null &&
        _needsCreatorProfile(creator!)) {
      unawaited(_resolveCreatorProfile(creator!));
    }
    _loadVisibleFollowUpdates();
  }

  void restoreCaches() {
    _restoreChartCache();
    _restoreChartDraw();
    _restoreFollowDraw();
  }

  void prepareInitialView() {
    final config = discoveryConfig;
    final initialProvider = config.defaultPlaylistProvider;
    if (initialProvider != null) {
      playlistSquareProvider = initialProvider;
      final initialModes = config.visiblePlaylistModesFor(
        playlistSquareProvider,
      );
      if (initialModes.isNotEmpty) {
        playlistSquareMode = initialModes.first;
      }
    }
    _reconcileDiscoveryState(reloadActive: false);
    if (config.showDiscoverChartPicks &&
        chartPicks.isEmpty &&
        canDrawChartPicks) {
      drawChartPicks();
    }
  }

  void startRemote() {
    unawaited(
      Future<void>(() {
        if (_app.closed) return;
        if (page == AppPage.discover &&
            discoveryConfig.showDiscoverChartPicks) {
          unawaited(refreshDiscoveryCharts());
        }
        _loadVisibleFollowUpdates();
      }),
    );
    _catalogueTimer?.cancel();
    _catalogueTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_app.closed && !_catalogueWorking && !_app.accountVerifying) {
        final candidate = library.nextCatalogueCandidate();
        if (candidate != null) unawaited(matchCatalogueForSong(candidate.id));
      }
    });
  }

  void reloadSettings() {
    final previous = _discoveryConfig;
    _discoveryConfigJson = null;
    _reconcileDiscoveryState(previous: previous, reloadActive: false);
  }

  void refreshAfterImport() {
    final authorKeys = _followAuthors()
        .map((author) => (author.provider, author.id))
        .toSet();
    bool stillFollowed(MediaEntry entry) =>
        authorKeys.contains((entry.ref.provider, entry.uploaderId));
    _followPicks = _followPicks.where(stillFollowed).toList();
    if (_followUpdateAuthors == null ||
        setEquals(_followUpdateAuthors, authorKeys)) {
      return;
    }
    followUpdates.cancel();
    followUpdates.data = followUpdates.data?.where(stillFollowed).toList();
    followUpdates.error = null;
    followUpdateIssue = null;
    followDiscoveryIssue = null;
    _followUpdateAuthors = null;
    _followUpdatedAt = null;
    _followCandidates = _followCandidates.where(stillFollowed).toList();
    _followPosts = {
      for (final key in _followPosts.keys.where(authorKeys.contains))
        key: _followPosts[key]!,
    };
    _loadVisibleFollowUpdates();
  }

  void cancelCatalogueMatch() => _catalogueToken?.cancel();

  void shutdown() {
    _catalogueTimer?.cancel();
    _catalogueTimer = null;
    cancelCatalogueMatch();
    _chartRefreshToken?.cancel();
    _chartRefreshToken = null;
    _playlistHarvestToken?.cancel();
    _playlistHarvestToken = null;
    for (final token in _creatorProfileReads.values) {
      token.cancel();
    }
    _creatorProfileReads.clear();
    for (final resource in <Loadable<Object>>[
      charts,
      playlistSquare,
      playlistCategories,
      externalPlaylist,
      creatorVideos,
      creatorCollections,
      collectionVideos,
      followUpdates,
    ]) {
      resource.cancel();
    }
  }
}

typedef _DiscoveryRestore = ({
  bool restoredCreatorVideos,
  bool restoredCollections,
  bool restoredCharts,
  bool restoredCollectionVideos,
  bool restoredPlaylistSquare,
  bool restoredExternalPlaylist,
});

class _DiscoveryLocation {
  _DiscoveryLocation(_DiscoveryState state)
    : creator = state.creator,
      collection = state.collection,
      creatorVideos = state.creatorVideos.snapshot(),
      creatorCollections = state.creatorCollections.snapshot(),
      collectionVideos = state.collectionVideos.snapshot(),
      collectionPage = state._collectionPage,
      creatorPage = state._creatorPage,
      collectionsRequestedPage = state._creatorCollectionsRequestedPage,
      collectionsPage = state.creatorCollectionsPage,
      collectionsTotal = state.creatorCollectionsTotal,
      collectionsMore = state.creatorCollectionsMore,
      chartProvider = state.chartProvider,
      chartKind = state.chartKind,
      chartPeriod = state.chartPeriod,
      chartPage = state.chartPage,
      chartPageSize = state.chartPageSize,
      chart = state.chartDetails,
      charts = state.charts.snapshot(),
      discoverTab = state.discoverTab,
      playlistSquareProvider = state.playlistSquareProvider,
      playlistSquareMode = state.playlistSquareMode,
      playlistSquareCategory = state.playlistSquareCategory,
      playlistSquareCategoryName = state.playlistSquareCategoryName,
      playlistSquareQuery = state.playlistSquareQuery,
      playlistSquareRemoteSearch = state.playlistSquareRemoteSearch,
      playlistSquare = state.playlistSquare.snapshot(),
      externalPlaylistRef = state.externalPlaylistRef,
      externalPlaylistPreview = state.externalPlaylistPreview,
      externalPlaylistOrigin = state.externalPlaylistOrigin,
      externalPlaylist = state.externalPlaylist.snapshot();
  final Creator? creator;
  final VideoCollection? collection;
  final LoadSnapshot<SourcePage<MediaEntry>> creatorVideos, collectionVideos;
  final LoadSnapshot<List<VideoCollection>> creatorCollections;
  final String discoverTab,
      playlistSquareProvider,
      playlistSquareMode,
      playlistSquareCategory,
      playlistSquareCategoryName,
      playlistSquareQuery;
  final bool playlistSquareRemoteSearch;
  final LoadSnapshot<SourcePage<CachedExternalPlaylist>> playlistSquare;
  final ExternalPlaylistRef? externalPlaylistRef;
  final CataloguePlaylistSummary? externalPlaylistPreview;
  final String? externalPlaylistOrigin;
  final LoadSnapshot<CataloguePlaylistDetail> externalPlaylist;
  final int collectionsPage,
      collectionsTotal,
      collectionsRequestedPage,
      creatorPage,
      collectionPage,
      chartPage,
      chartPageSize;
  final bool collectionsMore;
  final String chartProvider, chartKind, chartPeriod;
  final MusicChart? chart;
  final LoadSnapshot<List<CatalogueSong>> charts;
}
