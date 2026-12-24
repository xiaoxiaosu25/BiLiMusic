import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:studio_lyrics/studio_lyrics.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import 'data/credentials.dart';
import 'data/library_store.dart';
import 'data/lyric_script.dart';
import 'data/models.dart';
import 'data/search_policy.dart';
import 'data/browse_models.dart';
import 'data/settings.dart';
import 'data/chart_discovery.dart';
import 'data/discovery_config.dart';
import 'data/discovery_draw.dart';
import 'data/discovery_requests.dart';
import 'data/follow_discovery.dart';
import 'data/playlist_discovery.dart';
import 'data/catalogue_policy.dart';
import 'data/favorite_sync.dart';
import 'playback/controller.dart';
import 'playback/models.dart';
import 'platform/diagnostics_log.dart';
import 'platform/pcm.dart';

part 'search_session.dart';

enum AppPage {
  discover,
  search,
  charts,
  playlistSquare,
  externalPlaylist,
  follows,
  library,
  favorites,
  playlist,
  songs,
  settings,
  creator,
  collection,
  player,
}

typedef LoadSnapshot<T> = ({T? data, String? error, bool busy, int generation});

class Loadable<T> {
  T? data;
  bool busy = false;
  String? error;
  int generation = 0;
  CancelToken? token;
  void cancel() {
    ++generation;
    token?.cancel();
    busy = false;
  }

  LoadSnapshot<T> snapshot() =>
      (data: data, error: error, busy: busy, generation: generation);
  bool restore(LoadSnapshot<T> snapshot) {
    // The same request may have completed while its page was in the history.
    if (generation == snapshot.generation) return false;
    cancel();
    data = snapshot.data;
    error = snapshot.error;
    return true;
  }
}

String readableError(Object failure) => failure is SourceException
    ? failure.message
    : failure is LibraryException
    ? failure.message
    : failure is LyricsException
    ? failure.message
    : failure is DioException
    ? '网络暂时无法连接，请稍后重试'
    : '操作未完成，请重试';

class AppState extends ChangeNotifier {
  AppState({
    required this.library,
    required this.playback,
    required this.source,
    required this.catalogues,
    required this.lyricsClient,
    required this.vault,
    required this.dataDirectory,
    this.starting = false,
    this.favoriteRemote,
  }) {
    playback.addListener(_playbackChanged);
    _queueEpoch = library.queueEpoch;
    startupWelcome = welcome;
  }
  final LibraryStore library;
  final PlaybackController playback;
  final BilibiliClient source;
  final CatalogueClient catalogues;
  final LyricsClient lyricsClient;
  final CredentialVault vault;
  final pcm = PlaybackPcm();
  final _pcmViews = <Object>{};
  bool _pcmUpdateScheduled = false;
  void setPcmView(Object owner, bool visible) {
    if (visible) {
      _pcmViews.add(owner);
    } else {
      _pcmViews.remove(owner);
    }
    _schedulePcmUpdate();
  }

  void _schedulePcmUpdate() {
    if (_pcmUpdateScheduled) return;
    _pcmUpdateScheduled = true;
    scheduleMicrotask(() {
      _pcmUpdateScheduled = false;
      _updatePcm();
    });
  }

  void _updatePcm() => unawaited(
    pcm.setActive(
      !_closed &&
          _pcmViews.isNotEmpty &&
          windowVisible &&
          playback.playing &&
          ['wave', 'halo'].contains(currentArtworkStyle),
    ),
  );
  Future<void> retryPcm() async {
    await pcm.setActive(false);
    _updatePcm();
  }

  final String dataDirectory;
  bool _remoteReady = false;
  Timer? _catalogueTimer;
  CancelToken? _catalogueToken;
  bool _catalogueWorking = false;
  CancelToken? _playbackArtworkToken;
  int _playbackArtworkGeneration = 0;
  final Map<String, String?> _playbackArtworkCache = {};
  Future<void> matchCatalogueForSong(String songId) async {
    if (_closed || _catalogueWorking) return;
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
      if (_closed ||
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
      refreshSong(songId);
    } catch (failure) {
      if (_closed ||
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
      changed();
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
    if (_closed || cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '请求已取消');
    }
    library.setCatalogueSelection(
      songId,
      record,
      expectedRevision: expectedRevision,
    );
    refreshSong(songId);
  }

  bool starting;
  late final WelcomeSettings startupWelcome;
  final ChangeNotifier _settingsView = ChangeNotifier();
  Listenable get settingsView => _settingsView;
  FavoriteSync? _favoriteSync;
  final FavoriteRemote? favoriteRemote;
  int _accountGeneration = 0;
  int _credentialRevision = 0;
  CancelToken? _accountToken;
  bool _restoringAccount = false;
  bool _savedAccountReadFailed = false;
  Future<void>? _accountRestore;
  Future<void> _credentialWrites = Future<void>.value();
  Future<void>? startupAccountVerification;
  bool get accountVerifying => _restoringAccount || _accountToken != null;
  int get accountGeneration => _accountGeneration;
  void _accountChanged() {
    ++_accountGeneration;
    _favoriteSync?.cancel();
    _search.reset(clearCache: true);
    searchPage = 1;
  }

  FavoriteSync get favoriteSync => _favoriteSync ??= FavoriteSync(
    library,
    favoriteRemote ??
        BilibiliFavoriteRemote(
          source,
          currentAccount: () => account?.id,
          currentGeneration: () => accountGeneration,
        ),
    onChanged: changed,
  );
  void finishStartup() {
    starting = false;
    changed();
  }

  bool sourceEnabled(String provider) => provider == 'bilibili';
  String? itemProvider(PlaybackItem item) {
    if (item.entry != null) return item.entry!.ref.provider;
    final song = item.songId == null
        ? null
        : library.song(library.resolveSongId(item.songId!));
    final versionId =
        item.explicitVersionId ??
        item.pinnedVersionId ??
        song?.defaultVersionId ??
        (song == null ? null : library.versions(song.id).firstOrNull?.id);
    return versionId == null
        ? item.catalogue?.directEntry?.ref.provider
        : library.version(versionId)?.ref.provider;
  }

  WelcomeSettings get welcome {
    try {
      return WelcomeSettings.fromJson(
        _preference<Map<String, dynamic>>(
          'welcome',
          const WelcomeSettings().toJson(),
        ),
      );
    } catch (_) {
      return const WelcomeSettings();
    }
  }

  Future<MediaEntry> metadata(
    SourceRef ref, {
    CancelToken? cancelToken,
    bool fresh = false,
  }) => source.metadata(ref, cancelToken: cancelToken, fresh: fresh);
  Future<List<AudioTrack>> sourceTracks(
    SourceRef ref, {
    CancelToken? cancelToken,
  }) => source.tracks(ref, cancelToken: cancelToken);
  Future<MediaEntry> resolveInput(String text, {CancelToken? cancelToken}) =>
      source.resolveInput(text, cancelToken: cancelToken);
  Future<SourcePage<MediaEntry>> searchVideos(
    String text, {
    int page = 1,
    String? provider,
    String order = 'totalrank',
    bool musicOnly = true,
    CancelToken? cancelToken,
  }) => source.searchVideos(
    text,
    page: page,
    order: order,
    musicOnly: musicOnly,
    cancelToken: cancelToken,
  );
  Future<SourcePage<MediaEntry>> authorVideos(
    Creator author, {
    int page = 1,
    CancelToken? cancelToken,
  }) {
    if (!sourceEnabled(author.provider)) {
      return Future.error(
        const SourceException('unsupported', '该作者来自当前不支持的来源'),
      );
    }
    return source.creatorVideos(
      author.id,
      page: page,
      cancelToken: cancelToken,
    );
  }

  Future<SourcePage<SourceComment>> sourceComments(
    MediaEntry entry, {
    bool newest = false,
    int page = 1,
    String? cursor,
    CancelToken? cancelToken,
  }) => source.comments(
    entry,
    newest: newest,
    page: page,
    cursor: cursor,
    cancelToken: cancelToken,
  );
  Future<SourcePage<SourceComment>> sourceCommentReplies(
    MediaEntry entry,
    String rootId, {
    int page = 1,
    String? cursor,
    CancelToken? cancelToken,
  }) => source.commentReplies(
    entry,
    rootId,
    page: page,
    cancelToken: cancelToken,
  );
  AppPage page = AppPage.discover;
  String? playlistId;
  Creator? creator;
  final Map<String, Creator> _knownCreators = <String, Creator>{};
  final Set<String> _creatorProfileReads = <String>{};
  static const _knownCreatorLimit = 200;
  VideoCollection? collection;
  String? collectionTitle;
  final List<_AppLocation> _history = [];
  final List<_AppLocation> _forward = [];
  bool get canBack => _history.isNotEmpty;
  bool get canForward => _forward.isNotEmpty;
  AppPage _beforePlayer = AppPage.discover;
  bool immersive = false;
  bool floatingLyrics = false;
  bool floatingLocked = false;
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
  Future<void> Function()? restoreDesktopSearch;
  bool _searchOrigin = false;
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
    account: accountGeneration,
  );
  SearchIdentity? get displayedSearch => _search.shown;
  bool get canPageSearch => _search.canPage(_identity(query));
  String? get previousSearchLabel => displayedSearch != null && !canPageSearch
      ? '当前仍显示${searchDescription(displayedSearch!)}，请重新搜索后翻页。'
      : null;
  final charts = Loadable<List<CatalogueSong>>();
  final playlistSquare = Loadable<SourcePage<CachedExternalPlaylist>>();
  final playlistCategories = Loadable<List<CataloguePlaylistCategory>>();
  final externalPlaylist = Loadable<CataloguePlaylistDetail>();
  final creatorVideos = Loadable<SourcePage<MediaEntry>>();
  final creatorCollections = Loadable<List<VideoCollection>>();
  final collectionVideos = Loadable<SourcePage<MediaEntry>>();
  final followUpdates = Loadable<List<MediaEntry>>();
  AccountInfo? account;
  String? accountError;
  String? globalError;
  SavedLyrics? savedLyrics;
  final ChangeNotifier _lyricsView = ChangeNotifier();
  Listenable get lyricsView => _lyricsView;
  List<LyricCandidate> lyricCandidates = const [];
  void cacheLyricCandidates(List<LyricCandidate> candidates) {
    lyricCandidates = candidates;
    if (!_closed) _lyricsView.notifyListeners();
  }

  List<LyricLine> _rawLyricLines = const [];
  List<LyricLine> lyricLines = const [];
  Object lyricListIdentity = Object();
  bool lyricsBusy = false;
  String? lyricsError;
  int? previewOffset;
  int get lyricsOffset => previewOffset ?? savedLyrics?.offsetMs ?? 0;
  String? _lyricKey;
  int _lyricsGeneration = 0;
  CancelToken? _lyricsToken;
  bool _closed = false;
  bool get closed => _closed;
  final Map<String, Object?> _viewPreferences = {};
  double? _previewFontSize;
  T _preference<T>(String key, T fallback) {
    if (_closed) return _viewPreferences[key] as T? ?? fallback;
    final value = library.preference<T>(key, fallback);
    _viewPreferences[key] = value;
    return value;
  }

  final Map<String, String> capabilities = {};
  final Map<String, LibraryViewState> libraryViews = {};
  LibraryViewState libraryView(String id) =>
      libraryViews.putIfAbsent(id, LibraryViewState.new);
  String get palette => _preference('palette', 'paper');
  String get themeMode => _preference('themeMode', 'system');
  static const artworkStyles = ['record', 'square', 'circle', 'wave', 'halo'];
  static String normalizeArtworkStyle(String style) =>
      artworkStyles.contains(style) ? style : 'record';

  /// 默认封面样式（配置项，持久化）。播放页点击封面只改 [currentArtworkStyle]。
  String get artworkStyle => _preference('artworkStyle', 'record');

  String? _sessionArtworkStyle;

  /// 当前播放页实际使用的封面样式：临时切换优先，否则使用默认样式。
  String get currentArtworkStyle =>
      normalizeArtworkStyle(_sessionArtworkStyle ?? artworkStyle);

  bool get hasTemporaryArtworkStyle =>
      _sessionArtworkStyle != null &&
      normalizeArtworkStyle(_sessionArtworkStyle!) !=
          normalizeArtworkStyle(artworkStyle);

  /// 播放页点击封面：只在当前会话内切换样式，不改默认配置，切歌后仍保留。
  void switchArtworkStyle(String style) {
    if (_closed) return;
    final next = normalizeArtworkStyle(style);
    final nextSession = next == normalizeArtworkStyle(artworkStyle)
        ? null
        : next;
    if (_sessionArtworkStyle == nextSession) return;
    _sessionArtworkStyle = nextSession;
    _updatePcm();
    changed();
  }

  /// 放弃临时切换，回到默认封面样式。
  void resetArtworkStyle() {
    if (_closed || _sessionArtworkStyle == null) return;
    _sessionArtworkStyle = null;
    _updatePcm();
    changed();
  }

  String get bottomStyle => _preference('bottomStyle', 'island');
  Map<String, dynamic>? _searchConfigJson;
  SearchConfig _searchConfig = const SearchConfig();
  SearchConfig get searchConfig {
    final json = _preference<Map<String, dynamic>>('searchConfig', const {});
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

  Map<String, dynamic>? _discoveryConfigJson;
  DiscoveryConfig _discoveryConfig = DiscoveryConfig.defaults();
  DiscoveryConfig get discoveryConfig {
    final json = _preference<Map<String, dynamic>>('discoveryConfig', const {});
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
    if (_closed) return;
    final previous = discoveryConfig;
    final encoded = next.toJson();
    library.setPreference('discoveryConfig', encoded);
    _viewPreferences['discoveryConfig'] = encoded;
    _discoveryConfigJson = encoded;
    _discoveryConfig = next;
    _reconcileDiscoveryState(previous: previous, reloadActive: true);
    _settingsView.notifyListeners();
    changed();
  }

  void openDiscoverySettings({String tab = 'charts'}) {
    discoverySettingsTab = tab == 'playlists' ? 'playlists' : 'charts';
    browseView('settings').tab = 'discovery';
    navigate(AppPage.settings);
  }

  void _reconcileDiscoveryState({
    DiscoveryConfig? previous,
    required bool reloadActive,
  }) {
    final config = discoveryConfig;

    // 1. Reconcile charts state
    if (!config.chartsEnabled && page == AppPage.charts) {
      page = AppPage.discover;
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

    // Reconcile discover chart picks when enabled charts changed.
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
            if (config.showDiscoverChartPicks && _remoteReady) {
              unawaited(refreshDiscoveryCharts());
            }
          }
        } else if (config.showDiscoverChartPicks && chartPicks.isEmpty) {
          if (canDrawChartPicks) {
            drawChartPicks();
          } else if (_remoteReady) {
            unawaited(refreshDiscoveryCharts());
          }
        }
      } else if (!previous.showDiscoverChartPicks &&
          config.showDiscoverChartPicks) {
        if (chartPicks.isEmpty && canDrawChartPicks) {
          drawChartPicks();
        } else if (_remoteReady) {
          unawaited(refreshDiscoveryCharts());
        }
      }
    }

    // 2. Reconcile playlist square state
    if (!config.playlistSquareEnabled) {
      if (page == AppPage.playlistSquare) {
        page = AppPage.discover;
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

  double get lyricsFontSize =>
      _previewFontSize ??
      _preference<num>('lyricsFontSize', 28).toDouble().clamp(20, 40);
  bool get showTranslation => _preference('showTranslation', true);
  String get lyricsScript => _preference('lyricsScript', 'original');
  String get lyricsAlignment => _preference('lyricsAlignment', 'left');
  String get lyricsKaraokeMode => _preference('lyricsKaraokeMode', 'smart');
  String get lyricsHighlightStyle =>
      _preference('lyricsHighlightStyle', 'glow');
  String get lyricsMotionStyle => _preference('lyricsMotionStyle', 'fluid');
  bool get floatingDoubleLine => _preference('floatingDoubleLine', true);
  String get floatingColor => _preference('floatingColor', 'warm');
  int get floatingTextColor =>
      _preference<num>('floatingTextColor', 0xffffffff).toInt();
  int get floatingHighlightColor =>
      _preference<num>('floatingHighlightColor', 0xfff4cd87).toInt();
  double get floatingLyricsSize =>
      _preference<num>('floatingLyricsSize', 32).toDouble().clamp(18, 64);
  bool _windowVisible = true;
  bool get windowVisible => _windowVisible;
  set windowVisible(bool value) {
    _windowVisible = value;
    _updatePcm();
  }

  Future<void> Function()? openFloatingSettings;
  bool get closeToTray => _preference('closeToTray', false);
  bool get resumePlaybackEnabled =>
      _preference('resumePlaybackEnabled', defaultResumePlaybackEnabled);
  int get resumePlaybackThresholdSeconds =>
      _preference<num>(
        'resumePlaybackThresholdSeconds',
        defaultResumePlaybackThresholdSeconds,
      ).toInt().clamp(
        minResumePlaybackThresholdSeconds,
        maxResumePlaybackThresholdSeconds,
      );
  void clearResumePositions() {
    if (_closed) return;
    playback.clearResumePositions();
    _settingsView.notifyListeners();
  }

  void previewFontSize(double value) {
    _previewFontSize = value;
    if (!_closed) _lyricsView.notifyListeners();
  }

  void changed() {
    if (!_closed) notifyListeners();
  }

  final ChangeNotifier _searchView = ChangeNotifier();
  Listenable get searchView => _searchView;

  // The modal search has its own view. Keep the in-shell SearchPage and its
  // toolbar in sync if that page is the one being shown.
  void searchChanged({bool modalOnly = false}) {
    if (_closed) return;
    if (modalOnly && page != AppPage.search) {
      _searchView.notifyListeners();
    } else {
      changed();
    }
  }

  void setPreference(String key, Object? value) {
    if (_closed) return;
    if (key == 'lyricsFontSize') _previewFontSize = null;
    library.setPreference(key, value);
    _viewPreferences[key] = value;
    if (key == 'artworkStyle') {
      _sessionArtworkStyle = null;
      _updatePcm();
    }
    if (key == 'resumePlaybackEnabled' ||
        key == 'resumePlaybackThresholdSeconds') {
      playback.syncResumeSettings();
    }
    _settingsView.notifyListeners();
    if ([
      'lyricsFontSize',
      'showTranslation',
      'lyricsAlignment',
      'lyricsKaraokeMode',
      'lyricsHighlightStyle',
      'lyricsMotionStyle',
      'floatingLyricsSize',
      'floatingDoubleLine',
      'floatingTextColor',
      'floatingHighlightColor',
    ].contains(key)) {
      _lyricsView.notifyListeners();
      return;
    }
    if (key == 'lyricsScript') {
      _applyLyricsScript();
      _lyricsView.notifyListeners();
      return;
    }
    if ([
      'welcome',
      'quality',
      'closeToTray',
      'resumePlaybackEnabled',
      'resumePlaybackThresholdSeconds',
    ].contains(key)) {
      return;
    }
    changed();
  }

  void saveWelcome(WelcomeSettings draft, Object? expected) {
    library.comparePreference('welcome', expected, draft.toJson());
    _viewPreferences['welcome'] = draft.toJson();
    _settingsView.notifyListeners();
  }

  late int _queueEpoch;
  Timer? _queueSaveTimer;
  ({int revision, int contents, String? id, PlayMode mode, bool grouped})?
  _savedQueueState;
  int _checkedMediaRevision = 0;
  bool _checkedPlayingIntent = false;
  bool _restoringQueue = false;
  bool _readSavedQueue = false;
  bool _importing = false;
  bool _replacementPending = false;
  bool needsImportReload = false;
  int? _failedStopRevision;

  Future<void> importBackup(ImportPreview plan) async {
    if (_closed || _importing || needsImportReload) {
      throw const LibraryException('请先完成当前导入或重新加载资料');
    }
    _importing = true;
    _replacementPending = plan.replace;
    if (plan.replace) {
      _queueSaveTimer?.cancel();
      _queueSaveTimer = null;
    }
    try {
      await library.commitImport(plan);
      if (_closed) return;
      if (plan.replace) {
        _favoriteSync?.cancel();
        _catalogueToken?.cancel();
        ++_lyricsGeneration;
        ++_playbackArtworkGeneration;
        _lyricsToken?.cancel();
        _playbackArtworkToken?.cancel();
        _playbackArtworkCache.clear();
        final clearing = playback.clear();
        playback.reloadPreferences(notify: false);
        _queueEpoch = library.queueEpoch;
        // The transaction already removed the checkpoint for this empty queue.
        // Only subsequent queue changes should create a new one.
        _savedQueueState = _queueState;
        _failedStopRevision = playback.preparationRevision;
        try {
          await clearing;
          _failedStopRevision = null;
        } catch (failure) {
          // The import is durable. Retry native cleanup only, never the write.
          globalError = '资料已导入，播放器清理失败，${readableError(failure)}';
        }
      }
      _applyImportedState();
    } finally {
      _replacementPending = false;
      _importing = false;
      if (plan.replace) _checkpointPlaybackChange();
    }
  }

  void _applyImportedState() {
    if (_closed) return;
    needsImportReload = _failedStopRevision != null;
    try {
      reloadSettings();
      refreshLyrics();
    } catch (_) {
      needsImportReload = true;
    }
    if (needsImportReload && _failedStopRevision == null) {
      globalError = '资料已导入，播放器或设置未能重新加载，请在备份页重载或重启应用';
    }
    changed();
  }

  Future<void> reloadAfterImport() async {
    if (_closed || _importing || !needsImportReload) return;
    _importing = true;
    try {
      if (_failedStopRevision == playback.preparationRevision) {
        try {
          await playback.stop();
        } catch (_) {
          _failedStopRevision = playback.preparationRevision;
          return;
        }
      }
      _failedStopRevision = null;
      globalError = null;
      _applyImportedState();
    } finally {
      _importing = false;
    }
  }

  void reloadSettings() {
    if (_closed) return;
    final previousDiscovery = _discoveryConfig;
    library.invalidatePreferences();
    _discoveryConfigJson = null;
    _previewFontSize = null;
    _sessionArtworkStyle = null;
    playback.reloadPreferences();
    _updatePcm();
    _reconcileDiscoveryState(previous: previousDiscovery, reloadActive: false);
    _applyLyricsScript();
    _settingsView.notifyListeners();
    _lyricsView.notifyListeners();
    changed();
  }

  void reportCapability(String name, String status) {
    if (capabilities[name] == status || _closed) return;
    capabilities[name] = status;
    changed();
  }

  Future<void> initialize({bool loadRemote = true}) async {
    _restoreChartCache();
    _restoreChartDraw();
    _restoreFollowDraw();
    _restoreQueue();
    ensureLyricsScriptLoaded();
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
    if (!loadRemote) return;
    _remoteReady = true;
    startupAccountVerification = _startSavedAccountRestore();
    unawaited(
      Future<void>(() {
        if (_closed) return;
        if (page == AppPage.discover &&
            discoveryConfig.showDiscoverChartPicks) {
          unawaited(refreshDiscoveryCharts());
        }
        _loadVisibleFollowUpdates();
      }),
    );
    _catalogueTimer?.cancel();
    _catalogueTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_closed && !_catalogueWorking && !accountVerifying) {
        final candidate = library.nextCatalogueCandidate();
        if (candidate != null) unawaited(matchCatalogueForSong(candidate.id));
      }
    });
  }

  Future<void> _startSavedAccountRestore() =>
      _accountRestore ??= _restoreSavedAccount().whenComplete(() {
        _accountRestore = null;
      });

  Future<void> retrySavedAccount() async {
    if (_closed || !_remoteReady) return;
    final revision = _credentialRevision;
    await _accountRestore;
    if (!_closed &&
        revision == _credentialRevision &&
        _savedAccountReadFailed) {
      await _startSavedAccountRestore();
    }
  }

  Future<void> _restoreSavedAccount() async {
    final revision = _credentialRevision;
    _restoringAccount = true;
    try {
      final cookie = await vault.readBilibili();
      if (_closed || revision != _credentialRevision) return;
      if (_savedAccountReadFailed) accountError = null;
      _savedAccountReadFailed = false;
      if (cookie != null && cookie.isNotEmpty) {
        source.setAccountCookie(cookie);
        await checkAccount();
      }
    } catch (_) {
      if (!_closed && revision == _credentialRevision) {
        _savedAccountReadFailed = true;
        accountError = '系统凭据存储暂时不可用，匿名功能仍可使用';
      }
    } finally {
      if (!_closed && revision == _credentialRevision) {
        _restoringAccount = false;
        changed();
      }
    }
  }

  void navigate(
    AppPage target, {
    String? playlist,
    Creator? author,
    bool record = true,
  }) {
    if (target == AppPage.charts && !discoveryConfig.chartsEnabled) return;
    if (target == AppPage.playlistSquare &&
        !discoveryConfig.playlistSquareEnabled) {
      return;
    }
    final resolved = author == null ? null : resolveCreator(author);
    if (target == AppPage.player && page != AppPage.player) {
      _beforePlayer = page;
    }
    if (record &&
        (page != target ||
            target == AppPage.playlist &&
                playlist != null &&
                playlistId != playlist ||
            target == AppPage.creator &&
                resolved != null &&
                creator?.key != resolved.key)) {
      _history.add(_location());
      if (_history.length > 80) _history.removeAt(0);
      _forward.clear();
    }
    _leaveDiscoveryPage(target);
    page = target;
    if (playlist != null) playlistId = playlist;
    if (resolved != null) _setCreator(resolved);
    changed();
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
    if (target == AppPage.discover && _remoteReady) {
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

  void _leaveDiscoveryPage(AppPage next) {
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

  void back() {
    if (immersive) {
      immersive = false;
      changed();
      return;
    }
    if (_history.isEmpty) {
      if (page == AppPage.player) navigate(_beforePlayer, record: false);
      return;
    }
    _forward.add(_location());
    _restoreLocation(_history.removeLast());
  }

  void forward() {
    if (_forward.isEmpty) return;
    _history.add(_location());
    _restoreLocation(_forward.removeLast());
  }

  _AppLocation _location() => _AppLocation(this);

  void _restoreLocation(_AppLocation location) {
    _leaveDiscoveryPage(location.page);
    page = location.page;
    playlistId = location.playlist;
    creator = location.creator;
    collection = location.collection;
    query = location.query;
    userSearch = location.userSearch;
    searchProvider = location.searchProvider;
    musicOnly = location.musicOnly;
    fansFirst = location.fansFirst;
    searchOrder = location.order;
    searchShowAllOverride = location.showAll;
    final sameAccount = location.searchAccount == accountGeneration;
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
    _searchOrigin = location.searchOrigin;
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
    changed();
    if ((page == AppPage.search || _searchOrigin) &&
        (userSearch
            ? restoredUsers && location.users.busy
            : restoredVideos && location.videos.busy)) {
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
    if (page == AppPage.creator && creator != null) {
      if (restoredCreatorVideos && location.creatorVideos.busy ||
          !creatorVideos.busy &&
              creatorVideos.data == null &&
              creatorVideos.error == null) {
        unawaited(loadCreator(creator!, pageNumber: _creatorPage));
      }
      if (restoredCollections && location.creatorCollections.busy ||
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
        (restoredCharts && location.charts.busy ||
            !charts.busy && charts.data == null && charts.error == null)) {
      unawaited(loadCharts());
    }
    if (page == AppPage.collection &&
        collection != null &&
        (restoredCollectionVideos && location.collectionVideos.busy ||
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
        (restoredPlaylistSquare && location.playlistSquare.busy ||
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
        (restoredExternalPlaylist && location.externalPlaylist.busy ||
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

  void openSearchCreator(Creator author) {
    _searchOrigin = true;
    navigate(AppPage.creator, author: author);
    _searchOrigin = false;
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
          () => metadata(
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
    changed();
    return SourceImportResult(summary.$1, summary.$2, failures);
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
        ? await metadata(entry.ref, cancelToken: cancelToken)
        : entry;
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '保存已取消');
    }
    final preferred = library.preference<List<dynamic>>('searchPreferred', []);
    final key = preferredKey(title, artists);
    preferred.removeWhere((value) => (value as Map)['key'] == key);
    if (preferred.length >= 500) preferred.removeAt(0);
    preferred.add({
      'key': key,
      'title': title.trim(),
      'artists': artists,
      'entry': exact.toJson(),
    });
    setPreference('searchPreferred', preferred);
  }

  void clearPreferred(String key) {
    final rows = library.preference<List<dynamic>>('searchPreferred', []);
    rows.removeWhere((row) => row is Map && row['key'] == key);
    setPreference('searchPreferred', rows);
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
    for (final candidate in users.data?.items ?? const <Creator>[]) {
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
    if (author.provider != 'bilibili' || !sourceEnabled(author.provider)) {
      return false;
    }
    final name = author.name.trim();
    return (author.avatar == null || author.avatar!.trim().isEmpty) &&
        name.isNotEmpty &&
        name != '作者' &&
        name != 'UP ${author.id}';
  }

  Future<void> _resolveCreatorProfile(Creator author) async {
    if (_closed || !_needsCreatorProfile(author)) return;
    if (!_creatorProfileReads.add(author.key)) return;
    try {
      final page = await source.searchUsers(
        author.name,
        cancelToken: CancelToken(),
      );
      final match = page.items
          .where(
            (candidate) =>
                candidate.key == author.key &&
                candidate.avatar != null &&
                candidate.avatar!.trim().isNotEmpty,
          )
          .firstOrNull;
      if (match == null || _closed) return;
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
      if (updated) changed();
    } catch (_) {
      // Profile backfill is best-effort; keep existing author information.
    } finally {
      _creatorProfileReads.remove(author.key);
    }
  }

  Future<void> _backfillMissingFollowAvatars() async {
    if (_closed || !_remoteReady) return;
    final missing = follows.where(_needsCreatorProfile).take(10).toList();
    for (final author in missing) {
      if (_closed) return;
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
    final update = notify ?? changed;
    resource.cancel();
    final generation = resource.generation;
    final token = resource.token = CancelToken();
    resource.busy = true;
    resource.error = null;
    if (clear) resource.data = null;
    update();
    try {
      final data = await fetch(token);
      if (!_closed && !token.isCancelled && resource.generation == generation) {
        resource.data = data;
        onLoaded?.call();
      }
    } catch (failure) {
      if (!_closed &&
          resource.generation == generation &&
          !token.isCancelled &&
          !(failure is SourceException && failure.kind == 'cancelled') &&
          !(failure is DioException && CancelToken.isCancel(failure))) {
        resource.error = readableError(failure);
      }
    } finally {
      if (!_closed && resource.generation == generation) {
        resource.busy = false;
        update();
      }
    }
  }

  void cancelSearch({bool notify = true, bool modalOnly = false}) {
    _search.cancel();
    if (notify) searchChanged(modalOnly: modalOnly);
  }

  List<String> get searchHistory {
    try {
      return List<String>.from(
        library.preference<List<dynamic>>('searchHistory', const []),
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
      library.setPreference('searchHistory', list);
    } catch (_) {}
  }

  void removeSearchHistory(String keyword, {bool modalOnly = false}) {
    final list = searchHistory..remove(keyword);
    try {
      library.setPreference('searchHistory', list);
    } catch (_) {}
    searchChanged(modalOnly: modalOnly);
  }

  void clearSearchHistory({bool modalOnly = false}) {
    try {
      library.setPreference('searchHistory', const <String>[]);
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
    if (_closed) return;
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
      navigate(AppPage.search, record: page != AppPage.search);
    }
    if (pageNumber == 1) _recordSearchHistory(keyword);
    await _search.request(
      identity: identity,
      number: pageNumber,
      append: append,
      refresh: refresh,
      source: source,
      current: () => !_closed && identity == _identity(query),
      remember: _rememberCreator,
      notify: () {
        searchPage = _search.page;
        searchChanged(modalOnly: !navigateToPage);
      },
    );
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
    if (_closed) return;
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
    changed();
  }

  Future<void> refreshDiscoveryCharts() async {
    if (_closed || chartDiscoveryBusy) return;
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
    changed();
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
          if (!_closed &&
              !token.isCancelled &&
              !wasUsable &&
              canDrawChartPicks) {
            // The user can already draw from available charts. The automatic
            // first draw still combines the ranks from the whole refresh.
            changed();
          }
        } catch (_) {
          // Saved and successfully fetched charts remain available.
        }
      });
      if (_closed || token.isCancelled) return;
      if (!canDrawChartPicks) {
        chartDiscoveryIssue = '暂时没有可用榜单，请重试。';
      } else if (chartPicks.isEmpty) {
        drawChartPicks();
      }
    } finally {
      if (identical(_chartRefreshToken, token)) {
        _chartRefreshToken = null;
        changed();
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
    if (_closed || token.isCancelled) {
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
      changed();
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
      if (_closed ||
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
      changed();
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
    changed();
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
      final next = await authorVideos(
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
      if (!sourceEnabled(author.provider)) {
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
    changed();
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
      changed();
      return;
    }
    final cached = _playlistCategoryCache[provider];
    if (!force && cached != null) {
      playlistCategories.data = cached;
      playlistCategories.error = null;
      playlistCategories.busy = false;
      changed();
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
    changed();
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
      changed();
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
    changed();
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
      changed();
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
      changed();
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
      changed();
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
      changed();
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
      changed();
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
        changed();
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
            if (_closed || token.isCancelled) {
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
            if (_closed || token.isCancelled || failure.kind == 'cancelled') {
              rethrow;
            }
            firstFailure ??= failure;
          }
        }
        if (_closed || token.isCancelled) {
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
            if (_closed || token.isCancelled) {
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
            if (_closed || token.isCancelled || failure.kind == 'cancelled') {
              rethrow;
            }
            firstFailure ??= failure;
          }
        }
        if (_closed || token.isCancelled) {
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
            if (_closed || token.isCancelled) {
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
            if (_closed || token.isCancelled || failure.kind == 'cancelled') {
              rethrow;
            }
            firstFailure ??= failure;
          }
        }
        if (_closed || token.isCancelled) {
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
      if (_closed || token.isCancelled) {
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
    if (_closed || _playlistHarvestToken != null) return 0;
    final now = DateTime.now();
    final meta = library.harvestState('global');
    final backoffUntil = meta['backoffUntil'] as int? ?? 0;
    if (now.millisecondsSinceEpoch < backoffUntil) {
      if (manual) {
        playlistHarvestNotice = '来源刚刚限流，稍后再自动补给';
        changed();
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
      changed();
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
      if (token.isCancelled || _closed) return 0;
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
      if (_closed) return 0;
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
      if (!_closed) changed();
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
    changed();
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
    if (record && (page != AppPage.externalPlaylist || clear)) {
      _history.add(_location());
      if (_history.length > 80) _history.removeAt(0);
      _forward.clear();
    }
    page = AppPage.externalPlaylist;
    externalPlaylistRef = ref;
    externalPlaylistPreview =
        preview ?? cached?.summary ?? (clear ? null : externalPlaylistPreview);
    externalPlaylistOrigin = resolvedOrigin;
    changed();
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
    changed();
    return result;
  }

  Future<void> openCollection(
    VideoCollection value, {
    int pageNumber = 1,
    bool append = false,
  }) {
    final clear = collection?.key != value.key;
    if (page != AppPage.collection || clear) {
      _history.add(_location());
      if (_history.length > 80) _history.removeAt(0);
      _forward.clear();
    }
    page = AppPage.collection;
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
    changed();
  }

  void selectFollowTab(String tab) {
    final view = browseView('follows');
    if (view.tab == tab) return;
    view
      ..tab = tab
      ..page = 1;
    if (tab == 'updates') unawaited(loadFollowUpdates(onlyIfNeeded: true));
    unawaited(_backfillMissingFollowAvatars());
    changed();
  }

  void _loadVisibleFollowUpdates() {
    if ((_remoteReady && page == AppPage.discover) ||
        (page == AppPage.follows && browseView('follows').tab == 'updates')) {
      unawaited(loadFollowUpdates(onlyIfNeeded: true));
    }
  }

  List<Creator> _followAuthors() => follows
      .where((author) => sourceEnabled(author.provider))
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
    if (_closed || !canDrawFollowPicks) return;
    _drawFollowPicks();
    changed();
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
            (request) => metadata(sourceRef, cancelToken: request),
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
    if (_closed) return;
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
      changed();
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
              (request) => authorVideos(author, cancelToken: request),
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
        changed();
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

  Future<LibrarySong> saveEntry(
    MediaEntry entry, {
    String? targetSongId,
    bool favorite = false,
  }) async {
    final exact = !entry.ref.exact ? await metadata(entry.ref) : entry;
    final result = library.saveSource(
      exact,
      targetSongId: targetSongId,
      favorite: favorite,
    );
    changed();
    return result;
  }

  Future<void> toggleFavorite(MediaEntry entry) async {
    final exact = !entry.ref.exact ? await metadata(entry.ref) : entry;
    final known = library.versionForRef(exact.ref);
    if (known == null) {
      library.saveSource(exact, favorite: true);
    } else {
      library.setFavorite(known.songId, !library.isFavorite(known.songId));
    }
    changed();
  }

  bool canQueueRow(LibraryRow row) {
    final version = row.chosenVersion;
    return version == null
        ? row.member?.pinnedVersionId == null
        : sourceEnabled(version.provider);
  }

  PlaybackItem rowItem(LibraryRow row) => songItem(
    row.song,
    pinnedVersionId: row.member?.pinnedVersionId,
    playlistMemberId: row.member?.id,
  );

  PlaybackItem songItem(
    LibrarySong song, {
    String? pinnedVersionId,
    String? explicitVersionId,
    String? playlistMemberId,
  }) => PlaybackItem(
    title: song.title,
    artists: song.artists,
    artwork: song.artwork,
    songId: song.id,
    pinnedVersionId: pinnedVersionId,
    explicitVersionId: explicitVersionId,
    playlistMemberId: playlistMemberId,
    catalogue: library.catalogueForSong(song.id),
  );
  void refreshSong(String songId) {
    final song = library.song(songId);
    if (song == null) return;
    for (final item in playback.queue.items) {
      if (item.value.songId == songId) {
        playback.updateQueueItem(
          item.id,
          songItem(
            song,
            pinnedVersionId: item.value.pinnedVersionId,
            explicitVersionId: item.value.explicitVersionId,
            playlistMemberId: item.value.playlistMemberId,
          ),
        );
      }
    }
    final lease = playback.committed;
    if (lease?.entry != null &&
        library.versionForRef(lease!.entry!.ref)?.songId == songId) {
      playback.committed = AudioLease(
        item: lease.item.songId == songId
            ? songItem(
                song,
                pinnedVersionId: lease.item.pinnedVersionId,
                explicitVersionId: lease.item.explicitVersionId,
                playlistMemberId: lease.item.playlistMemberId,
              )
            : lease.item,
        uri: lease.uri,
        headers: lease.headers,
        entry: lease.entry!.withTitle(
          song.title,
          singers: song.artists,
          artwork: song.artwork,
        ),
        track: lease.track,
        expiresAt: lease.expiresAt,
        quality: lease.quality,
        selectedFormatId: lease.selectedFormatId,
        inferred: lease.inferred,
      );
    }
    changed();
  }

  Future<void> checkAccount({bool keepAccountOnFailure = false}) async {
    if (_closed) return;
    _accountToken?.cancel();
    final token = _accountToken = CancelToken();
    final generation = accountGeneration;
    bool current() =>
        !_closed &&
        generation == accountGeneration &&
        identical(token, _accountToken);
    changed();
    try {
      final result = await boundedDiscoveryRead(
        token,
        const Duration(seconds: 12),
        (request) => source.account(cancelToken: request),
      );
      if (!current()) return;
      if (result == null || result.id != account?.id) _accountChanged();
      account = result;
      accountError = null;
    } catch (failure) {
      if (!current()) return;
      if (!keepAccountOnFailure ||
          failure is SourceException && failure.kind == 'authentication') {
        account = null;
        _accountChanged();
      }
      accountError = readableError(failure);
    } finally {
      if (!_closed && identical(_accountToken, token)) {
        _accountToken = null;
        changed();
      }
    }
  }

  Future<void> acceptCookie(String value) async {
    final revision = _beginCredentialChange();
    await _writeCredential(() => vault.saveBilibili(value));
    if (_closed || revision != _credentialRevision) return;
    source.setAccountCookie(value);
    await checkAccount();
  }

  Future<void> logout() async {
    _beginCredentialChange();
    await _writeCredential(vault.clearBilibili);
  }

  int _beginCredentialChange() {
    final revision = ++_credentialRevision;
    _restoringAccount = false;
    _savedAccountReadFailed = false;
    _accountToken?.cancel();
    _accountToken = null;
    _accountChanged();
    source.setAccountCookie('');
    account = null;
    accountError = null;
    changed();
    return revision;
  }

  Future<void> _writeCredential(Future<void> Function() action) {
    final write = _credentialWrites.then((_) => action());
    _credentialWrites = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  void _playbackChanged() {
    _checkpointPlaybackChange();
    _updatePcm();
    final lease = playback.committed;
    final refKey = lease?.entry?.ref.key;
    if (_closed || refKey == _lyricKey) return;
    _lyricKey = refKey;
    ++_lyricsGeneration;
    _lyricsToken?.cancel();
    previewOffset = null;
    lyricCandidates = const [];
    savedLyrics = refKey == null ? null : library.lyrics(refKey);
    _setRawLyricLines(
      savedLyrics == null
          ? const []
          : parseLyrics(
              savedLyrics!.text,
              translation: savedLyrics!.translation,
            ),
    );
    lyricsError = null;
    lyricsBusy = false;
    if (lease != null &&
        !lease.inferred &&
        !playback.auditioning &&
        lease.entry != null &&
        lease.item.catalogue != null) {
      try {
        library.selectCatalogueSource(
          lease.item.catalogue!,
          lease.entry!,
          makeDefault: false,
        );
      } catch (failure) {
        globalError = readableError(failure);
      }
    }
    changed();
    if (lease?.entry != null &&
        lease?.item.localPath == null &&
        savedLyrics == null) {
      unawaited(findAutomaticLyrics(lease!.entry!));
    }
    if (_remoteReady && lease?.entry != null && lease?.item.localPath == null) {
      unawaited(matchPlaybackArtwork(lease!));
    }
  }

  Future<void> matchPlaybackArtwork(AudioLease lease) async {
    final entry = lease.entry;
    if (_closed || entry == null || lease.item.localPath != null) return;
    final refKey = entry.ref.key;
    final generation = ++_playbackArtworkGeneration;
    _playbackArtworkToken?.cancel();
    final token = _playbackArtworkToken = CancelToken();

    bool stale() =>
        _closed ||
        token.isCancelled ||
        generation != _playbackArtworkGeneration ||
        playback.committed?.entry?.ref.key != refKey;

    final songId =
        lease.item.songId ?? library.versionForRef(entry.ref)?.songId;
    if (songId != null) {
      final song = library.song(songId);
      if (song == null ||
          song.fieldProtected('artwork') ||
          song.desktopCatalog?['state'] == 'disabled') {
        return;
      }
      if (song.displayCatalogue?.artwork != null &&
          song.displayCatalogue!.artwork!.isNotEmpty) {
        return;
      }
      if (!['matched', 'disabled'].contains(song.desktopCatalog?['state'])) {
        await matchCatalogueForSong(songId);
        if (stale()) return;
        final updated = library.song(songId);
        if (updated == null ||
            updated.fieldProtected('artwork') ||
            updated.desktopCatalog?['state'] == 'disabled' ||
            (updated.displayCatalogue?.artwork?.isNotEmpty ?? false)) {
          return;
        }
      }
    }

    final catalogue = lease.item.catalogue;
    if (catalogue != null &&
        catalogue.provider != 'bilibili' &&
        catalogue.artwork != null &&
        catalogue.artwork!.isNotEmpty) {
      return;
    }

    if (_playbackArtworkCache.containsKey(refKey)) {
      final cached = _playbackArtworkCache[refKey];
      if (cached != null && !stale()) {
        playback.updateArtworkForRef(refKey, cached);
      }
      return;
    }

    final queries = playbackCoverQueries(
      entry.title,
      entry.artists,
      uploader: entry.uploader,
    );
    if (queries.isEmpty) {
      _cachePlaybackArtwork(refKey, null);
      return;
    }

    try {
      for (final query in queries) {
        if (stale()) return;
        final text = [query.title, ...query.artists].join(' ');
        final found = await catalogues.searchNeteaseDetailedPage(
          text,
          page: 1,
          cancelToken: token,
        );
        if (stale()) return;
        final matched = pickPlaybackCoverMatch(query, found.items);
        if (matched?.artwork != null && matched!.artwork!.isNotEmpty) {
          _cachePlaybackArtwork(refKey, matched.artwork);
          playback.updateArtworkForRef(refKey, matched.artwork!);
          return;
        }
      }
      _cachePlaybackArtwork(refKey, null);
    } catch (_) {
      // Standard cover enrichment is best-effort and never interrupts playback.
    }
  }

  void _cachePlaybackArtwork(String refKey, String? artwork) {
    _playbackArtworkCache[refKey] = artwork;
    if (_playbackArtworkCache.length > 200) {
      _playbackArtworkCache.remove(_playbackArtworkCache.keys.first);
    }
  }

  Future<void> findAutomaticLyrics(MediaEntry entry) async {
    final generation = ++_lyricsGeneration;
    _lyricsToken?.cancel();
    final token = _lyricsToken = CancelToken();
    lyricsBusy = true;
    lyricsError = null;
    changed();
    try {
      final version = library.versionForRef(entry.ref);
      final artists = version?.kind == 'cover'
          ? (version!.performers.isNotEmpty
                ? version.performers
                : (version.entry?.artists ?? entry.artists))
          : entry.artists;
      final baseQuery = lyricQuery(
        entry.title,
        artists: artists,
        durationSeconds: entry.duration.inMilliseconds / 1000,
      );
      final rawTitle = entry.videoTitle ?? entry.title;
      var queryTitle = baseQuery.title;
      if ((version?.kind == 'live' ||
              RegExp(
                r'\blive\b|现场',
                caseSensitive: false,
              ).hasMatch(rawTitle)) &&
          !RegExp(r'\blive\b|现场', caseSensitive: false).hasMatch(queryTitle)) {
        queryTitle = '$queryTitle (Live)';
      } else if ((version?.kind == 'remix' ||
              RegExp(
                r'\bremix\b|混音',
                caseSensitive: false,
              ).hasMatch(rawTitle)) &&
          !RegExp(r'\bremix\b|混音', caseSensitive: false).hasMatch(queryTitle)) {
        queryTitle = '$queryTitle (Remix)';
      }
      final query = LyricQuery(
        queryTitle,
        artist: baseQuery.artist,
        durationSeconds: baseQuery.durationSeconds,
      );
      final canAutoMatch =
          version?.kind != 'cover' ||
          version!.performers.isNotEmpty ||
          (version.entry?.artists.isNotEmpty ?? false);
      final found = await lyricsClient.search(
        query,
        cancelToken: token,
        onResults: (partial) {
          if (!_closed &&
              generation == _lyricsGeneration &&
              _lyricKey == entry.ref.key) {
            cacheLyricCandidates(partial.candidates);
          }
        },
      );
      if (!_closed &&
          generation == _lyricsGeneration &&
          _lyricKey == entry.ref.key) {
        lyricCandidates = found.candidates;
      }
      final reliable = canAutoMatch
          ? automaticLyricCandidates(found.candidates, query)
          : const <LyricCandidate>[];
      final ambiguous = isAmbiguousAutomaticMatch(
        reliable,
        query,
        hasProviderIssue: found.errors.isNotEmpty,
      );
      if (reliable.isNotEmpty && !ambiguous) {
        var sawInstrumental = false;
        Object? lastCandidateError;
        for (final candidate in reliable.take(3)) {
          try {
            final body = await lyricsClient.load(candidate, cancelToken: token);
            if (body.instrumental) {
              sawInstrumental = true;
              continue;
            }
            if (!_closed &&
                generation == _lyricsGeneration &&
                _lyricKey == entry.ref.key &&
                savedLyrics == null &&
                body.body.trim().isNotEmpty) {
              saveLyrics(
                entry.ref.key,
                body.body,
                translation: body.translation,
                provider: body.provider,
                candidateId: body.id,
                automatic: true,
              );
              lastCandidateError = null;
              break;
            }
          } on DioException catch (failure) {
            if (CancelToken.isCancel(failure)) rethrow;
            lastCandidateError = failure;
          } on LyricsException catch (failure) {
            lastCandidateError = failure;
          }
        }
        if (lastCandidateError != null &&
            savedLyrics == null &&
            !sawInstrumental &&
            found.errors.isNotEmpty) {
          throw lastCandidateError;
        }
      } else if (found.errors.isNotEmpty && found.candidates.isEmpty) {
        throw const LyricsException('歌词来源暂时无法读取，可重试或导入');
      }
    } catch (failure) {
      if (!_closed &&
          generation == _lyricsGeneration &&
          !(failure is DioException && CancelToken.isCancel(failure))) {
        lyricsError = readableError(failure);
      }
    } finally {
      if (!_closed && generation == _lyricsGeneration) {
        lyricsBusy = false;
        changed();
      }
    }
  }

  void clearLyrics(
    String refKey, {
    SavedLyrics? expected,
    bool compare = true,
  }) {
    if (refKey == _lyricKey) {
      ++_lyricsGeneration;
      _lyricsToken?.cancel();
      lyricsBusy = false;
    }
    library.deleteLyrics(refKey, expected: expected, compare: compare);
    if (refKey == _lyricKey) {
      savedLyrics = null;
      _setRawLyricLines(const []);
      previewOffset = null;
      lyricsError = null;
    }
    changed();
  }

  void _setRawLyricLines(List<LyricLine> lines) {
    _rawLyricLines = lines;
    lyricListIdentity = Object();
    _applyLyricsScript();
  }

  String? _loadingLyricsScript;

  void ensureLyricsScriptLoaded() {
    final script = lyricsScript;
    if (_closed ||
        script == 'original' ||
        LyricScriptConverter.isLoaded(script) ||
        _loadingLyricsScript == script) {
      return;
    }
    _loadingLyricsScript = script;
    unawaited(
      LyricScriptConverter.ensureLoaded(script).then((_) {
        if (_loadingLyricsScript == script) _loadingLyricsScript = null;
        if (_closed || lyricsScript != script) return;
        if (_rawLyricLines.isNotEmpty) {
          lyricLines = LyricScriptConverter.convertLines(
            _rawLyricLines,
            script,
          );
        }
        _lyricsView.notifyListeners();
      }),
    );
  }

  void _applyLyricsScript() {
    final script = lyricsScript;
    if (script == 'original') {
      lyricLines = _rawLyricLines;
      return;
    }
    if (LyricScriptConverter.isLoaded(script)) {
      lyricLines = _rawLyricLines.isEmpty
          ? _rawLyricLines
          : LyricScriptConverter.convertLines(_rawLyricLines, script);
      return;
    }
    lyricLines = _rawLyricLines;
    ensureLyricsScriptLoaded();
  }

  void saveLyrics(
    String refKey,
    String text, {
    String? translation,
    String provider = '用户导入',
    bool automatic = false,
    String? candidateId,
    SavedLyrics? expected,
    bool compare = false,
  }) {
    if (!automatic && refKey == _lyricKey) {
      ++_lyricsGeneration;
      _lyricsToken?.cancel();
      lyricsBusy = false;
    }
    final value = SavedLyrics(
      refKey: refKey,
      text: text,
      translation: translation,
      provider: provider,
      candidateId: candidateId,
      offsetMs:
          expected != null &&
              expected.text == text &&
              expected.translation == translation
          ? expected.offsetMs
          : 0,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    library.saveLyrics(
      value,
      expected: expected,
      compare: compare || automatic,
    );
    if (refKey == _lyricKey) {
      savedLyrics = value;
      _setRawLyricLines(parseLyrics(text, translation: translation));
      previewOffset = null;
      lyricsError = null;
    }
    changed();
  }

  void refreshLyrics() {
    final refKey = playback.committed?.entry?.ref.key;
    savedLyrics = refKey == null ? null : library.lyrics(refKey);
    _setRawLyricLines(
      savedLyrics == null
          ? const []
          : parseLyrics(
              savedLyrics!.text,
              translation: savedLyrics!.translation,
            ),
    );
    changed();
  }

  void setPreviewOffset(int? value) {
    previewOffset = value;
    if (!_closed) _lyricsView.notifyListeners();
  }

  ({int revision, int contents, String? id, PlayMode mode, bool grouped})
  get _queueState => (
    revision: playback.queueRevision,
    contents: playback.queueContentsRevision,
    id: playback.queue.currentId,
    mode: playback.queue.mode,
    grouped: playback.queue.groupShuffle,
  );

  void _checkpointPlaybackChange() {
    if (_closed || _replacementPending || _restoringQueue) return;
    final selected =
        !playback.preparing &&
        playback.hasActiveAudio &&
        _checkedMediaRevision != playback.mediaRevision;
    final paused = _checkedPlayingIntent && !playback.wantsPlaying;
    if (!playback.preparing) _checkedMediaRevision = playback.mediaRevision;
    _checkedPlayingIntent = playback.wantsPlaying;
    if (selected || paused) {
      checkpointQueue(persistPosition: paused);
    } else if (_queueState != _savedQueueState &&
        (_savedQueueState != null ||
            playback.queueRevision > 0 ||
            playback.queue.items.isNotEmpty)) {
      _queueSaveTimer ??= Timer(const Duration(milliseconds: 250), () {
        _queueSaveTimer = null;
        checkpointQueue(persistPosition: false);
      });
    }
  }

  void checkpointQueue({bool persistPosition = true}) {
    try {
      saveQueue(persistPosition: persistPosition);
    } catch (failure) {
      unawaited(
        DiagnosticsLog(dataDirectory)
            .write('queue-checkpoint-failed', failure: failure),
      );
      globalError = '播放队列保存失败，${readableError(failure)}';
      changed();
    }
  }

  void saveQueue({bool persistPosition = true}) {
    if (_closed || _replacementPending) return;
    // Native visibility events can arrive before initialize has read SQLite.
    if (!_readSavedQueue && playback.queueRevision == 0) return;
    _queueSaveTimer?.cancel();
    _queueSaveTimer = null;
    final state = _queueState;
    if (persistPosition && library.queueEpoch == _queueEpoch) {
      playback.persistResumePosition(force: true);
    }
    if (_savedQueueState == state) return;
    final items = playback.queue.items
        .where((item) => item.value.localPath == null)
        .map((item) {
          final value = item.value;
          return {
            'id': item.id,
            'title': value.title,
            'artists': value.artists,
            'artwork': value.artwork,
            'entry': value.entry?.toJson(),
            'songId': value.songId,
            'pinnedVersionId': value.pinnedVersionId,
            'playlistMemberId': value.playlistMemberId,
            'explicitVersionId': value.explicitVersionId,
            'groupId': item.groupId,
            'groupTitle': item.groupTitle,
            if (value.catalogue != null)
              'catalogue': {
                'id': value.catalogue!.id,
                'provider': value.catalogue!.provider,
                'title': value.catalogue!.title,
                'artists': value.catalogue!.artists,
                'artwork': value.catalogue!.artwork,
                'durationSeconds': value.catalogue!.duration?.inSeconds,
              },
          };
        })
        .toList();
    library.saveQueueIfCurrent(_queueEpoch, {
      'version': 1,
      'items': items,
      'current': playback.queue.currentId,
      'mode': playback.queue.mode.name,
      'groupShuffle': playback.queue.groupShuffle,
      'playlistPlan': ?playback.savePlaylistPlan(
        items.map((item) => item['id'] as String).toSet(),
      ),
    });
    _savedQueueState = state;
  }

  void _restoreQueue() {
    _restoringQueue = true;
    try {
      final value = library.preference<Map<String, dynamic>?>('queue', null);
      if (value == null ||
          value['version'] != 1 ||
          (value['items'] as List).length > PlaybackQueue.maxEntries) {
        return;
      }
      final entries = (value['items'] as List).map((raw) {
        final item = Map<String, dynamic>.from(raw as Map);
        final chart = item['catalogue'] as Map?;
        return QueueEntry<PlaybackItem>(
          id: item['id'] as String,
          groupId: item['groupId'] as String?,
          groupTitle: item['groupTitle'] as String?,
          value: PlaybackItem(
            title: item['title'] as String,
            artists: (item['artists'] as List? ?? []).cast<String>(),
            artwork: item['artwork'] as String?,
            songId: item['songId'] as String?,
            pinnedVersionId: item['pinnedVersionId'] as String?,
            playlistMemberId: item['playlistMemberId'] as String?,
            explicitVersionId: item['explicitVersionId'] as String?,
            entry: item['entry'] == null
                ? null
                : MediaEntry.fromJson(
                    Map<String, dynamic>.from(item['entry'] as Map),
                  ),
            catalogue: chart == null
                ? null
                : CatalogueSong(
                    id: chart['id'] as String,
                    provider: chart['provider'] as String,
                    title: chart['title'] as String,
                    artists: (chart['artists'] as List? ?? []).cast<String>(),
                    artwork: chart['artwork'] as String?,
                    duration: chart['durationSeconds'] == null
                        ? null
                        : Duration(seconds: chart['durationSeconds'] as int),
                  ),
          ),
        );
      }).toList();
      final current = value['current'];
      final grouped = value['groupShuffle'];
      final plan = value['playlistPlan'];
      final planRestored = playback.restoreQueue(
        entries,
        current: current is String ? current : null,
        mode: PlayMode.values.firstWhere(
          (mode) => mode.name == value['mode'],
          orElse: () => PlayMode.sequence,
        ),
        groupShuffle: grouped is bool ? grouped : true,
        playlistPlan: plan is Map ? plan : null,
      );
      if (!planRestored || plan != null && plan is! Map) {
        globalError = '上次的连续播放计划无法恢复，已保留活动队列';
      }
      _savedQueueState = _queueState;
    } catch (_) {
      globalError = '上次播放队列无法恢复，歌库资料仍可使用';
    } finally {
      _restoringQueue = false;
      _readSavedQueue = true;
    }
  }

  Future<void> shutdown({bool persistQueue = true}) async {
    if (_closed) return;
    Object? closeFailure;
    if (persistQueue) {
      try {
        saveQueue();
      } catch (failure) {
        closeFailure = failure;
      }
    }
    _closed = true;
    _queueSaveTimer?.cancel();
    _queueSaveTimer = null;
    ++_lyricsGeneration;
    ++_playbackArtworkGeneration;
    _catalogueTimer?.cancel();
    _chartRefreshToken?.cancel();
    _accountToken?.cancel();
    _playlistHarvestToken?.cancel();
    _catalogueToken?.cancel();
    _playbackArtworkToken?.cancel();
    _lyricsToken?.cancel();
    _favoriteSync?.cancel();
    _search.reset(clearCache: true);
    for (final resource in <dynamic>[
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
    playback.removeListener(_playbackChanged);
    // Begin owned shutdowns together. An in-flight remote write may need a
    // readback; it must not delay cancelling playback timers and native work.
    Future<void> closeOwned(Future<void> Function() action) async {
      try {
        await action();
      } catch (failure) {
        closeFailure ??= failure;
      }
    }

    await Future.wait<void>([
      closeOwned(playback.shutdown),
      closeOwned(pcm.close),
      if (_favoriteSync != null) closeOwned(_favoriteSync!.close),
    ]);
    await closeOwned(source.close);
    try {
      catalogues.dispose();
    } catch (failure) {
      closeFailure ??= failure;
    }
    try {
      lyricsClient.dispose();
    } catch (failure) {
      closeFailure ??= failure;
    }
    try {
      library.close();
    } catch (failure) {
      closeFailure ??= failure;
    }
    if (closeFailure != null) throw closeFailure!;
  }

  @override
  void dispose() {
    _searchView.dispose();
    super.dispose();
  }
}

class _AppLocation {
  _AppLocation(AppState app)
    : page = app.page,
      playlist = app.playlistId,
      creator = app.creator,
      collection = app.collection,
      query = app.query,
      userSearch = app.userSearch,
      searchProvider = app.searchProvider,
      musicOnly = app.musicOnly,
      fansFirst = app.fansFirst,
      order = app.searchOrder,
      showAll = app.searchShowAllOverride,
      searchPage = app._search.requestedPage,
      searchAppend = app._search.appending,
      searchAccount = app.accountGeneration,
      shown = app.displayedSearch,
      failed = app._search.failed,
      searchOrigin = app._searchOrigin,
      videos = app.videos.snapshot(),
      users = app.users.snapshot(),
      creatorVideos = app.creatorVideos.snapshot(),
      creatorCollections = app.creatorCollections.snapshot(),
      collectionVideos = app.collectionVideos.snapshot(),
      collectionPage = app._collectionPage,
      creatorPage = app._creatorPage,
      collectionsRequestedPage = app._creatorCollectionsRequestedPage,
      collectionsPage = app.creatorCollectionsPage,
      collectionsTotal = app.creatorCollectionsTotal,
      collectionsMore = app.creatorCollectionsMore,
      chartProvider = app.chartProvider,
      chartKind = app.chartKind,
      chartPeriod = app.chartPeriod,
      chartPage = app.chartPage,
      chartPageSize = app.chartPageSize,
      chart = app.chartDetails,
      charts = app.charts.snapshot(),
      discoverTab = app.discoverTab,
      playlistSquareProvider = app.playlistSquareProvider,
      playlistSquareMode = app.playlistSquareMode,
      playlistSquareCategory = app.playlistSquareCategory,
      playlistSquareCategoryName = app.playlistSquareCategoryName,
      playlistSquareQuery = app.playlistSquareQuery,
      playlistSquareRemoteSearch = app.playlistSquareRemoteSearch,
      playlistSquare = app.playlistSquare.snapshot(),
      externalPlaylistRef = app.externalPlaylistRef,
      externalPlaylistPreview = app.externalPlaylistPreview,
      externalPlaylistOrigin = app.externalPlaylistOrigin,
      externalPlaylist = app.externalPlaylist.snapshot();
  final AppPage page;
  final String? playlist;
  final Creator? creator;
  final VideoCollection? collection;
  final String query, order, searchProvider;
  final bool userSearch, musicOnly, fansFirst, searchOrigin;
  final bool? showAll;
  final int searchPage;
  final int searchAccount;
  final bool searchAppend;
  final SearchIdentity? shown;
  final ({int page, bool append})? failed;
  final LoadSnapshot<SourcePage<MediaEntry>> videos,
      creatorVideos,
      collectionVideos;
  final LoadSnapshot<SourcePage<Creator>> users;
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
