part of '../app_state.dart';

class _LyricsState {
  _LyricsState(this._app);

  final AppState _app;

  bool floatingLyrics = false;
  bool floatingLocked = false;

  SavedLyrics? savedLyrics;
  final _lyricsView = _ViewNotifier();
  Listenable get lyricsView => _lyricsView;
  List<LyricCandidate> lyricCandidates = const [];
  void cacheLyricCandidates(List<LyricCandidate> candidates) {
    lyricCandidates = candidates;
    if (!_app.closed) _lyricsView.changed();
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

  double? _previewFontSize;

  double get lyricsFontSize =>
      _previewFontSize ??
      _app._preference<num>('lyricsFontSize', 28).toDouble().clamp(20, 40);
  bool get showTranslation => _app._preference('showTranslation', true);
  String get lyricsScript => _app._preference('lyricsScript', 'original');
  String get lyricsAlignment => _app._preference('lyricsAlignment', 'left');
  String get lyricsKaraokeMode =>
      _app._preference('lyricsKaraokeMode', 'smart');
  String get lyricsHighlightStyle =>
      _app._preference('lyricsHighlightStyle', 'glow');
  String get lyricsMotionStyle =>
      _app._preference('lyricsMotionStyle', 'fluid');
  bool get floatingDoubleLine => _app._preference('floatingDoubleLine', true);
  String get floatingColor => _app._preference('floatingColor', 'warm');
  int get floatingTextColor =>
      _app._preference<num>('floatingTextColor', 0xffffffff).toInt();
  int get floatingHighlightColor =>
      _app._preference<num>('floatingHighlightColor', 0xfff4cd87).toInt();
  double get floatingLyricsSize =>
      _app._preference<num>('floatingLyricsSize', 32).toDouble().clamp(18, 64);

  void previewFontSize(double value) {
    _previewFontSize = value;
    if (!_app.closed) _lyricsView.changed();
  }

  bool preferenceChanged(String key) {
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
      _lyricsView.changed();
      return true;
    }
    if (key == 'lyricsScript') {
      _applyLyricsScript();
      _lyricsView.changed();
      return true;
    }
    return false;
  }

  bool updateForLease(AudioLease? lease) {
    final refKey = lease?.entry?.ref.key;
    if (_app.closed || refKey == _lyricKey) return false;
    _lyricKey = refKey;
    cancelLookup();
    previewOffset = null;
    lyricCandidates = const [];
    _showSavedLyrics(refKey == null ? null : _app.library.lyrics(refKey));
    lyricsError = null;
    lyricsBusy = false;
    return true;
  }

  void startAutomaticLookup(AudioLease? lease) {
    if (lease?.entry != null &&
        lease?.item.localPath == null &&
        savedLyrics == null) {
      unawaited(findAutomaticLyrics(lease!.entry!));
    }
  }

  Future<void> findAutomaticLyrics(MediaEntry entry) async {
    if (_app.closed || _lyricKey != entry.ref.key) return;
    cancelLookup();
    final generation = _lyricsGeneration;
    final token = _lyricsToken = CancelToken();
    bool current() =>
        !_app.closed &&
        !token.isCancelled &&
        identical(token, _lyricsToken) &&
        generation == _lyricsGeneration &&
        _lyricKey == entry.ref.key;
    lyricsBusy = true;
    lyricsError = null;
    _app.changed();
    try {
      final version = _app.library.versionForRef(entry.ref);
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
      final found = await _app.lyricsClient.search(
        query,
        cancelToken: token,
        onResults: (partial) {
          if (current()) {
            cacheLyricCandidates(partial.candidates);
          }
        },
      );
      if (!current()) return;
      lyricCandidates = found.candidates;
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
          if (!current()) return;
          try {
            final body = await _app.lyricsClient.load(
              candidate,
              cancelToken: token,
            );
            if (!current()) return;
            if (body.instrumental) {
              sawInstrumental = true;
              continue;
            }
            if (savedLyrics == null && body.body.trim().isNotEmpty) {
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
      if (current() &&
          !(failure is DioException && CancelToken.isCancel(failure))) {
        lyricsError = readableError(failure);
      }
    } finally {
      if (current()) {
        _lyricsToken = null;
        lyricsBusy = false;
        _app.changed();
      }
    }
  }

  void clearLyrics(
    String refKey, {
    SavedLyrics? expected,
    bool compare = true,
  }) {
    if (refKey == _lyricKey) {
      cancelLookup();
    }
    _app.library.deleteLyrics(refKey, expected: expected, compare: compare);
    if (refKey == _lyricKey) {
      savedLyrics = null;
      _setRawLyricLines(const []);
      previewOffset = null;
      lyricsError = null;
    }
    _app.changed();
  }

  void _setRawLyricLines(List<LyricLine> lines) {
    _rawLyricLines = lines;
    lyricListIdentity = Object();
    _applyLyricsScript();
  }

  String? _loadingLyricsScript;

  void ensureLyricsScriptLoaded() {
    final script = lyricsScript;
    if (_app.closed ||
        script == 'original' ||
        LyricScriptConverter.isLoaded(script) ||
        _loadingLyricsScript == script) {
      return;
    }
    _loadingLyricsScript = script;
    unawaited(
      LyricScriptConverter.ensureLoaded(script).then((_) {
        if (_loadingLyricsScript == script) _loadingLyricsScript = null;
        if (_app.closed || lyricsScript != script) return;
        if (_rawLyricLines.isNotEmpty) {
          lyricLines = LyricScriptConverter.convertLines(
            _rawLyricLines,
            script,
          );
        }
        notifyView();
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
      cancelLookup();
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
    _app.library.saveLyrics(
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
    _app.changed();
  }

  void refreshLyrics() {
    final refKey = _app.playback.committed?.entry?.ref.key;
    _showSavedLyrics(refKey == null ? null : _app.library.lyrics(refKey));
    _app.changed();
  }

  void setPreviewOffset(int? value) {
    previewOffset = value;
    if (!_app.closed) _lyricsView.changed();
  }

  void _showSavedLyrics(SavedLyrics? value) {
    savedLyrics = value;
    _setRawLyricLines(
      value == null
          ? const []
          : parseLyrics(value.text, translation: value.translation),
    );
  }

  void clearFontSizePreview() => _previewFontSize = null;

  void notifyView() => _lyricsView.changed();

  void refreshAfterImport() {
    final key = _app.playback.committed?.entry?.ref.key;
    final imported = key == null ? null : _app.library.lyrics(key);
    if (imported != null) {
      cancelLookup();
      lyricsError = null;
    }
    previewOffset = null;
    _showSavedLyrics(imported);
    notifyView();
    _app.changed();
  }

  void cancelLookup() {
    ++_lyricsGeneration;
    _lyricsToken?.cancel();
    _lyricsToken = null;
    lyricsBusy = false;
  }

  void closeClient() => _app.lyricsClient.dispose();

  void dispose() => _lyricsView.dispose();
}
