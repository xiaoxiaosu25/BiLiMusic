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

part 'state/search_session.dart';
part 'state/search_state.dart';
part 'state/discovery_state.dart';
part 'state/account_state.dart';
part 'state/lyrics_state.dart';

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

class _ViewNotifier extends ChangeNotifier {
  void changed() => notifyListeners();
}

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
  CancelToken? _playbackArtworkToken;
  int _playbackArtworkGeneration = 0;
  final Map<String, String?> _playbackArtworkCache = {};
  Future<void> matchCatalogueForSong(String songId) =>
      _discovery.matchCatalogueForSong(songId);
  Future<void> adoptCatalogueForSong(
    String songId,
    String id, {
    required int expectedRevision,
    CancelToken? cancelToken,
  }) => _discovery.adoptCatalogueForSong(
    songId,
    id,
    expectedRevision: expectedRevision,
    cancelToken: cancelToken,
  );

  bool starting;
  late final WelcomeSettings startupWelcome;
  final _settingsView = _ViewNotifier();
  Listenable get settingsView => _settingsView;
  late final _accountState = _AccountState(this);
  final FavoriteRemote? favoriteRemote;

  Future<void>? get startupAccountVerification =>
      _accountState.startupAccountVerification;
  set startupAccountVerification(Future<void>? value) =>
      _accountState.startupAccountVerification = value;
  bool get accountVerifying => _accountState.accountVerifying;
  int get accountGeneration => _accountState.accountGeneration;
  FavoriteSync get favoriteSync => _accountState.favoriteSync;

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
  late final _discovery = _DiscoveryState(this);
  AppPage page = AppPage.discover;
  String? playlistId;
  Creator? get creator => _discovery.creator;
  set creator(Creator? value) => _discovery.creator = value;
  VideoCollection? get collection => _discovery.collection;
  set collection(VideoCollection? value) => _discovery.collection = value;
  String? get collectionTitle => _discovery.collectionTitle;
  set collectionTitle(String? value) => _discovery.collectionTitle = value;

  final List<_AppLocation> _history = [];
  final List<_AppLocation> _forward = [];
  bool get canBack => _history.isNotEmpty;
  bool get canForward => _forward.isNotEmpty;
  AppPage _beforePlayer = AppPage.discover;
  bool immersive = false;
  bool get floatingLyrics => _lyricsState.floatingLyrics;
  set floatingLyrics(bool value) => _lyricsState.floatingLyrics = value;
  bool get floatingLocked => _lyricsState.floatingLocked;
  set floatingLocked(bool value) => _lyricsState.floatingLocked = value;
  String get query => _searchState.query;
  set query(String value) => _searchState.query = value;
  bool get userSearch => _searchState.userSearch;
  set userSearch(bool value) => _searchState.userSearch = value;
  String get searchProvider => _searchState.searchProvider;
  set searchProvider(String value) => _searchState.searchProvider = value;
  bool get musicOnly => _searchState.musicOnly;
  set musicOnly(bool value) => _searchState.musicOnly = value;
  String get searchOrder => _searchState.searchOrder;
  set searchOrder(String value) => _searchState.searchOrder = value;
  bool get fansFirst => _searchState.fansFirst;
  set fansFirst(bool value) => _searchState.fansFirst = value;
  bool? get searchShowAllOverride => _searchState.searchShowAllOverride;
  set searchShowAllOverride(bool? value) =>
      _searchState.searchShowAllOverride = value;
  bool get searchShowAll => _searchState.searchShowAll;
  set searchShowAll(bool value) => _searchState.searchShowAll = value;
  int get searchPage => _searchState.searchPage;
  set searchPage(int value) => _searchState.searchPage = value;
  String get chartPeriod => _discovery.chartPeriod;
  set chartPeriod(String value) => _discovery.chartPeriod = value;
  MusicChart? get chartDetails => _discovery.chartDetails;
  set chartDetails(MusicChart? value) => _discovery.chartDetails = value;
  int get chartPage => _discovery.chartPage;
  set chartPage(int value) => _discovery.chartPage = value;
  int get chartPageSize => _discovery.chartPageSize;
  set chartPageSize(int value) => _discovery.chartPageSize = value;
  Map<String, MusicChart> get chartCache => _discovery.chartCache;
  String? get chartCacheIssue => _discovery.chartCacheIssue;
  set chartCacheIssue(String? value) => _discovery.chartCacheIssue = value;
  List<ChartPick> get chartPicks => _discovery.chartPicks;
  set chartPicks(List<ChartPick> value) => _discovery.chartPicks = value;
  String? get chartDiscoveryIssue => _discovery.chartDiscoveryIssue;
  set chartDiscoveryIssue(String? value) =>
      _discovery.chartDiscoveryIssue = value;
  int get creatorCollectionsPage => _discovery.creatorCollectionsPage;
  set creatorCollectionsPage(int value) =>
      _discovery.creatorCollectionsPage = value;
  int get creatorCollectionsTotal => _discovery.creatorCollectionsTotal;
  set creatorCollectionsTotal(int value) =>
      _discovery.creatorCollectionsTotal = value;
  bool get creatorCollectionsMore => _discovery.creatorCollectionsMore;
  set creatorCollectionsMore(bool value) =>
      _discovery.creatorCollectionsMore = value;
  String? get followUpdateIssue => _discovery.followUpdateIssue;
  set followUpdateIssue(String? value) => _discovery.followUpdateIssue = value;
  String? get followDiscoveryIssue => _discovery.followDiscoveryIssue;
  set followDiscoveryIssue(String? value) =>
      _discovery.followDiscoveryIssue = value;
  Map<String, BrowseViewState> get browseViews => _discovery.browseViews;
  SourceImportPreview? get publicPreview => _discovery.publicPreview;
  set publicPreview(SourceImportPreview? value) =>
      _discovery.publicPreview = value;
  BrowseViewState browseView(String key) => _discovery.browseView(key);
  bool get chartDiscoveryBusy => _discovery.chartDiscoveryBusy;
  bool get canDrawChartPicks => _discovery.canDrawChartPicks;
  List<Creator> get follows => _discovery.follows;
  List<MediaEntry> get followPicks => _discovery.followPicks;
  bool get canDrawFollowPicks => _discovery.canDrawFollowPicks;

  Future<void> Function()? get restoreDesktopSearch =>
      _searchState.restoreDesktopSearch;
  set restoreDesktopSearch(Future<void> Function()? value) =>
      _searchState.restoreDesktopSearch = value;
  String get discoverTab => _discovery.discoverTab;
  set discoverTab(String value) => _discovery.discoverTab = value;
  String get chartProvider => _discovery.chartProvider;
  set chartProvider(String value) => _discovery.chartProvider = value;
  String get chartKind => _discovery.chartKind;
  set chartKind(String value) => _discovery.chartKind = value;
  String get playlistSquareProvider => _discovery.playlistSquareProvider;
  set playlistSquareProvider(String value) =>
      _discovery.playlistSquareProvider = value;
  String get playlistSquareMode => _discovery.playlistSquareMode;
  set playlistSquareMode(String value) => _discovery.playlistSquareMode = value;
  String get playlistSquareCategory => _discovery.playlistSquareCategory;
  set playlistSquareCategory(String value) =>
      _discovery.playlistSquareCategory = value;
  String get playlistSquareCategoryName =>
      _discovery.playlistSquareCategoryName;
  set playlistSquareCategoryName(String value) =>
      _discovery.playlistSquareCategoryName = value;
  String get playlistSquareQuery => _discovery.playlistSquareQuery;
  set playlistSquareQuery(String value) =>
      _discovery.playlistSquareQuery = value;
  bool get playlistSquareRemoteSearch => _discovery.playlistSquareRemoteSearch;
  set playlistSquareRemoteSearch(bool value) =>
      _discovery.playlistSquareRemoteSearch = value;
  String get discoverySettingsTab => _discovery.discoverySettingsTab;
  set discoverySettingsTab(String value) =>
      _discovery.discoverySettingsTab = value;
  ExternalPlaylistRef? get externalPlaylistRef =>
      _discovery.externalPlaylistRef;
  set externalPlaylistRef(ExternalPlaylistRef? value) =>
      _discovery.externalPlaylistRef = value;
  CataloguePlaylistSummary? get externalPlaylistPreview =>
      _discovery.externalPlaylistPreview;
  set externalPlaylistPreview(CataloguePlaylistSummary? value) =>
      _discovery.externalPlaylistPreview = value;
  String? get externalPlaylistOrigin => _discovery.externalPlaylistOrigin;
  set externalPlaylistOrigin(String? value) =>
      _discovery.externalPlaylistOrigin = value;
  String? get playlistHarvestNotice => _discovery.playlistHarvestNotice;
  set playlistHarvestNotice(String? value) =>
      _discovery.playlistHarvestNotice = value;
  bool get playlistHarvestBusy => _discovery.playlistHarvestBusy;

  late final _searchState = _SearchState(this);
  Loadable<SourcePage<MediaEntry>> get videos => _searchState.videos;
  Loadable<SourcePage<Creator>> get users => _searchState.users;
  SearchIdentity? get displayedSearch => _searchState.displayedSearch;
  bool get canPageSearch => _searchState.canPageSearch;
  String? get previousSearchLabel => _searchState.previousSearchLabel;
  Loadable<List<CatalogueSong>> get charts => _discovery.charts;
  Loadable<SourcePage<CachedExternalPlaylist>> get playlistSquare =>
      _discovery.playlistSquare;
  Loadable<List<CataloguePlaylistCategory>> get playlistCategories =>
      _discovery.playlistCategories;
  Loadable<CataloguePlaylistDetail> get externalPlaylist =>
      _discovery.externalPlaylist;
  Loadable<SourcePage<MediaEntry>> get creatorVideos =>
      _discovery.creatorVideos;
  Loadable<List<VideoCollection>> get creatorCollections =>
      _discovery.creatorCollections;
  Loadable<SourcePage<MediaEntry>> get collectionVideos =>
      _discovery.collectionVideos;
  Loadable<List<MediaEntry>> get followUpdates => _discovery.followUpdates;

  AccountInfo? get account => _accountState.account;
  set account(AccountInfo? value) => _accountState.account = value;
  String? get accountError => _accountState.accountError;
  set accountError(String? value) => _accountState.accountError = value;
  String? globalError;

  late final _lyricsState = _LyricsState(this);
  SavedLyrics? get savedLyrics => _lyricsState.savedLyrics;
  set savedLyrics(SavedLyrics? value) => _lyricsState.savedLyrics = value;
  List<LyricCandidate> get lyricCandidates => _lyricsState.lyricCandidates;
  set lyricCandidates(List<LyricCandidate> value) =>
      _lyricsState.lyricCandidates = value;
  List<LyricLine> get lyricLines => _lyricsState.lyricLines;
  set lyricLines(List<LyricLine> value) => _lyricsState.lyricLines = value;
  Object get lyricListIdentity => _lyricsState.lyricListIdentity;
  set lyricListIdentity(Object value) => _lyricsState.lyricListIdentity = value;
  bool get lyricsBusy => _lyricsState.lyricsBusy;
  set lyricsBusy(bool value) => _lyricsState.lyricsBusy = value;
  String? get lyricsError => _lyricsState.lyricsError;
  set lyricsError(String? value) => _lyricsState.lyricsError = value;
  int? get previewOffset => _lyricsState.previewOffset;
  set previewOffset(int? value) => _lyricsState.previewOffset = value;
  int get lyricsOffset => _lyricsState.lyricsOffset;
  Listenable get lyricsView => _lyricsState.lyricsView;
  void cacheLyricCandidates(List<LyricCandidate> candidates) =>
      _lyricsState.cacheLyricCandidates(candidates);

  bool _closed = false;
  bool get closed => _closed;
  final Map<String, Object?> _viewPreferences = {};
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
  SearchConfig get searchConfig => _searchState.searchConfig;

  void setDiscoveryConfig(DiscoveryConfig next) =>
      _discovery.setDiscoveryConfig(next);
  void openDiscoverySettings({String tab = 'charts'}) =>
      _discovery.openDiscoverySettings(tab: tab);
  DiscoveryConfig get discoveryConfig => _discovery.discoveryConfig;

  List<MediaEntry> get filteredSearch => _searchState.filteredSearch;
  List<MediaEntry> get visibleSearch => _searchState.visibleSearch;
  String? get hiddenSearchSummary => _searchState.hiddenSearchSummary;

  double get lyricsFontSize => _lyricsState.lyricsFontSize;
  bool get showTranslation => _lyricsState.showTranslation;
  String get lyricsScript => _lyricsState.lyricsScript;
  String get lyricsAlignment => _lyricsState.lyricsAlignment;
  String get lyricsKaraokeMode => _lyricsState.lyricsKaraokeMode;
  String get lyricsHighlightStyle => _lyricsState.lyricsHighlightStyle;
  String get lyricsMotionStyle => _lyricsState.lyricsMotionStyle;
  bool get floatingDoubleLine => _lyricsState.floatingDoubleLine;
  String get floatingColor => _lyricsState.floatingColor;
  int get floatingTextColor => _lyricsState.floatingTextColor;
  int get floatingHighlightColor => _lyricsState.floatingHighlightColor;
  double get floatingLyricsSize => _lyricsState.floatingLyricsSize;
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

  void previewFontSize(double value) => _lyricsState.previewFontSize(value);

  void changed() {
    if (!_closed) notifyListeners();
  }

  Listenable get searchView => _searchState.searchView;
  void searchChanged({bool modalOnly = false}) =>
      _searchState.searchChanged(modalOnly: modalOnly);

  void setPreference(String key, Object? value) {
    if (_closed) return;
    if (key == 'lyricsFontSize') _lyricsState.clearFontSizePreview();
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
    if (_lyricsState.preferenceChanged(key)) return;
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
        _accountState.cancelFavoriteSync();
        _discovery.cancelCatalogueMatch();
        _lyricsState.cancelLookup();
        ++_playbackArtworkGeneration;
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
      _discovery.refreshAfterImport();
      _lyricsState.refreshAfterImport();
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
    library.invalidatePreferences();
    _lyricsState.clearFontSizePreview();
    _sessionArtworkStyle = null;
    playback.reloadPreferences();
    _updatePcm();
    _discovery.reloadSettings();
    _lyricsState._applyLyricsScript();
    _settingsView.notifyListeners();
    _lyricsState.notifyView();
    changed();
  }

  void reportCapability(String name, String status) {
    if (capabilities[name] == status || _closed) return;
    capabilities[name] = status;
    changed();
  }

  Future<void> initialize({bool loadRemote = true}) async {
    _discovery.restoreCaches();
    _restoreQueue();
    ensureLyricsScriptLoaded();
    _discovery.prepareInitialView();
    if (!loadRemote) return;
    _remoteReady = true;
    _accountState.startRestore();
    _discovery.startRemote();
  }

  Future<void> retrySavedAccount() => _accountState.retrySavedAccount();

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
      _recordLocation();
    }
    _discovery.leavePage(target);
    page = target;
    if (playlist != null) playlistId = playlist;
    if (resolved != null) _discovery._setCreator(resolved);
    changed();
    _discovery.enterPage(target, resolved);
  }

  void _recordLocation() {
    _history.add(_location());
    if (_history.length > 80) _history.removeAt(0);
    _forward.clear();
  }

  void _openBrowsePage(AppPage target, {required bool record}) {
    if (record) _recordLocation();
    _discovery.leavePage(target);
    page = target;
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
    _discovery.leavePage(location.page);
    page = location.page;
    playlistId = location.playlist;
    final resumeSearch = _searchState.restore(location.search);
    final browse = _discovery.restore(location.discovery);
    changed();
    _searchState.resume(location.search, restart: resumeSearch);
    _discovery.resume(location.discovery, browse);
  }

  void openSearchCreator(Creator author) =>
      _searchState.openSearchCreator(author);

  Future<SourceImportPreview> previewPublicList(
    PublicListRef reference, {
    bool expandParts = false,
    CancelToken? cancelToken,
  }) => _discovery.previewPublicList(
    reference,
    expandParts: expandParts,
    cancelToken: cancelToken,
  );
  Future<SourceImportResult> commitPublicList(
    SourceImportPreview preview,
    Set<int> selected, {
    String? playlistId,
    bool favorite = false,
    String? newPlaylistName,
    String duplicatePolicy = 'allow',
    bool allowPartial = false,
    CancelToken? cancelToken,
  }) => _discovery.commitPublicList(
    preview,
    selected,
    playlistId: playlistId,
    favorite: favorite,
    newPlaylistName: newPlaylistName,
    duplicatePolicy: duplicatePolicy,
    allowPartial: allowPartial,
    cancelToken: cancelToken,
  );

  Future<void> preferSearchResult(
    MediaEntry entry,
    String title, {
    List<String> artists = const [],
    CancelToken? cancelToken,
  }) => _searchState.preferSearchResult(
    entry,
    title,
    artists: artists,
    cancelToken: cancelToken,
  );

  void clearPreferred(String key) => _searchState.clearPreferred(key);

  Creator resolveCreator(Creator author) => _discovery.resolveCreator(author);

  void cancelSearch({bool notify = true, bool modalOnly = false}) =>
      _searchState.cancelSearch(notify: notify, modalOnly: modalOnly);
  List<String> get searchHistory => _searchState.searchHistory;
  void removeSearchHistory(String keyword, {bool modalOnly = false}) =>
      _searchState.removeSearchHistory(keyword, modalOnly: modalOnly);
  void clearSearchHistory({bool modalOnly = false}) =>
      _searchState.clearSearchHistory(modalOnly: modalOnly);
  Future<void> retrySearch({bool navigateToPage = true}) =>
      _searchState.retrySearch(navigateToPage: navigateToPage);
  Future<void> search(
    String text, {
    int pageNumber = 1,
    bool navigateToPage = true,
    bool append = false,
    bool refresh = false,
  }) => _searchState.search(
    text,
    pageNumber: pageNumber,
    navigateToPage: navigateToPage,
    append: append,
    refresh: refresh,
  );

  MusicChart? cachedChartFor(
    String provider,
    String kind, [
    String period = 'latest',
  ]) => _discovery.cachedChartFor(provider, kind, period);
  void drawChartPicks() => _discovery.drawChartPicks();
  Future<void> refreshDiscoveryCharts() => _discovery.refreshDiscoveryCharts();
  Future<void> loadCharts({
    bool clear = false,
    bool force = false,
    bool onlyIfStale = false,
  }) => _discovery.loadCharts(
    clear: clear,
    force: force,
    onlyIfStale: onlyIfStale,
  );
  void favoriteCatalogue(CatalogueSong song) =>
      _discovery.favoriteCatalogue(song);
  Future<void> loadCreator(
    Creator author, {
    int pageNumber = 1,
    bool append = false,
  }) => _discovery.loadCreator(author, pageNumber: pageNumber, append: append);
  Future<void> loadCollections(
    Creator author, {
    int pageNumber = 1,
    bool append = false,
  }) => _discovery.loadCollections(
    author,
    pageNumber: pageNumber,
    append: append,
  );
  void selectDiscoverTab(String tab) => _discovery.selectDiscoverTab(tab);
  Future<void> loadPlaylistCategories(String provider, {bool force = false}) =>
      _discovery.loadPlaylistCategories(provider, force: force);
  void configurePlaylistSquare({
    String? provider,
    String? mode,
    String? category,
    String? categoryName,
    String? query,
    bool remoteSearch = false,
  }) => _discovery.configurePlaylistSquare(
    provider: provider,
    mode: mode,
    category: category,
    categoryName: categoryName,
    query: query,
    remoteSearch: remoteSearch,
  );
  void searchPlaylistSquareLocal(String rawQuery) =>
      _discovery.searchPlaylistSquareLocal(rawQuery);
  Future<void> drawRandomPlaylists({bool harvest = true}) =>
      _discovery.drawRandomPlaylists(harvest: harvest);
  Future<void> loadPlaylistSquare({
    bool clear = false,
    bool append = false,
    bool onlyIfEmpty = false,
  }) => _discovery.loadPlaylistSquare(
    clear: clear,
    append: append,
    onlyIfEmpty: onlyIfEmpty,
  );
  Future<int> harvestNextPlaylistSeed({bool manual = false}) =>
      _discovery.harvestNextPlaylistSeed(manual: manual);
  bool isExternalPlaylistBookmarked(String key) =>
      _discovery.isExternalPlaylistBookmarked(key);
  void toggleExternalPlaylistBookmark(
    CataloguePlaylistSummary summary, {
    String? origin,
  }) => _discovery.toggleExternalPlaylistBookmark(summary, origin: origin);
  Future<void> openExternalPlaylist(
    ExternalPlaylistRef ref, {
    CataloguePlaylistSummary? preview,
    String? origin,
    bool record = true,
  }) => _discovery.openExternalPlaylist(
    ref,
    preview: preview,
    origin: origin,
    record: record,
  );
  Future<void> openExternalPlaylistInput(
    String input, {
    CancelToken? cancelToken,
  }) => _discovery.openExternalPlaylistInput(input, cancelToken: cancelToken);
  Future<void> loadMoreExternalPlaylistSongs() =>
      _discovery.loadMoreExternalPlaylistSongs();
  ({int added, int skipped, String? playlistId}) importExternalPlaylistSongs(
    List<CatalogueSong> songs, {
    String? playlistId,
    String? newPlaylistName,
    bool favorite = false,
    String duplicatePolicy = 'skip',
  }) => _discovery.importExternalPlaylistSongs(
    songs,
    playlistId: playlistId,
    newPlaylistName: newPlaylistName,
    favorite: favorite,
    duplicatePolicy: duplicatePolicy,
  );
  Future<void> openCollection(
    VideoCollection value, {
    int pageNumber = 1,
    bool append = false,
  }) =>
      _discovery.openCollection(value, pageNumber: pageNumber, append: append);
  void setFollow(Creator author, bool enabled) =>
      _discovery.setFollow(author, enabled);
  void selectFollowTab(String tab) => _discovery.selectFollowTab(tab);
  void drawFollowPicks() => _discovery.drawFollowPicks();
  Future<void> loadFollowUpdates({bool onlyIfNeeded = false}) =>
      _discovery.loadFollowUpdates(onlyIfNeeded: onlyIfNeeded);
  int get cachedPlaylistCount => _discovery.cachedPlaylistCount;
  int get totalCachedPlaylistCount => _discovery.totalCachedPlaylistCount;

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

  Future<void> checkAccount({bool keepAccountOnFailure = false}) =>
      _accountState.checkAccount(keepAccountOnFailure: keepAccountOnFailure);
  Future<void> acceptCookie(String value) => _accountState.acceptCookie(value);
  Future<void> logout() => _accountState.logout();

  void _playbackChanged() {
    _checkpointPlaybackChange();
    _updatePcm();
    final lease = playback.committed;
    if (!_lyricsState.updateForLease(lease)) return;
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
    _lyricsState.startAutomaticLookup(lease);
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

  Future<void> findAutomaticLyrics(MediaEntry entry) =>
      _lyricsState.findAutomaticLyrics(entry);
  void clearLyrics(
    String refKey, {
    SavedLyrics? expected,
    bool compare = true,
  }) => _lyricsState.clearLyrics(refKey, expected: expected, compare: compare);
  void ensureLyricsScriptLoaded() => _lyricsState.ensureLyricsScriptLoaded();
  void saveLyrics(
    String refKey,
    String text, {
    String? translation,
    String provider = '用户导入',
    bool automatic = false,
    String? candidateId,
    SavedLyrics? expected,
    bool compare = false,
  }) => _lyricsState.saveLyrics(
    refKey,
    text,
    translation: translation,
    provider: provider,
    automatic: automatic,
    candidateId: candidateId,
    expected: expected,
    compare: compare,
  );

  void refreshLyrics() => _lyricsState.refreshLyrics();
  void setPreviewOffset(int? value) => _lyricsState.setPreviewOffset(value);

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
    _lyricsState.cancelLookup();
    ++_playbackArtworkGeneration;
    _discovery.shutdown();
    _accountState.cancelPending();
    _playbackArtworkToken?.cancel();
    _searchState.shutdown();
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
      closeOwned(_accountState.close),
    ]);
    await closeOwned(source.close);
    try {
      catalogues.dispose();
    } catch (failure) {
      closeFailure ??= failure;
    }
    try {
      _lyricsState.closeClient();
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
    _searchState.dispose();
    _lyricsState.dispose();
    _settingsView.dispose();
    super.dispose();
  }
}

class _AppLocation {
  _AppLocation(AppState app)
    : page = app.page,
      playlist = app.playlistId,
      search = _SearchLocation(app._searchState),
      discovery = _DiscoveryLocation(app._discovery);

  final AppPage page;
  final String? playlist;
  final _SearchLocation search;
  final _DiscoveryLocation discovery;
}
