part of '../app_state.dart';

class _AccountState {
  _AccountState(this._app);

  final AppState _app;

  FavoriteSync? _favoriteSync;
  int _accountGeneration = 0;
  int _credentialRevision = 0;
  CancelToken? _accountToken;
  bool _restoringAccount = false;
  bool _savedAccountReadFailed = false;
  Future<void>? _accountRestore;
  Future<void>? _credentialWrites;
  Future<void>? startupAccountVerification;
  bool get accountVerifying => _restoringAccount || _accountToken != null;
  int get accountGeneration => _accountGeneration;
  void _accountChanged() {
    ++_accountGeneration;
    cancelFavoriteSync();
    _app._searchState.resetForAccountChange();
  }

  FavoriteSync get favoriteSync => _favoriteSync ??= FavoriteSync(
    _app.library,
    _app.favoriteRemote ??
        BilibiliFavoriteRemote(
          _app.source,
          currentAccount: () => account?.id,
          currentGeneration: () => accountGeneration,
        ),
    onChanged: _app.changed,
  );

  AccountInfo? account;
  String? accountError;

  Future<void> _startSavedAccountRestore() =>
      _accountRestore ??= _restoreSavedAccount().whenComplete(() {
        _accountRestore = null;
      });

  Future<void> retrySavedAccount() async {
    if (_app.closed || !_app._remoteReady) return;
    final revision = _credentialRevision;
    await _accountRestore;
    if (!_app.closed &&
        revision == _credentialRevision &&
        _savedAccountReadFailed) {
      await _startSavedAccountRestore();
    }
  }

  Future<void> _restoreSavedAccount() async {
    final revision = _credentialRevision;
    _restoringAccount = true;
    try {
      final cookie = await _app.vault.readBilibili();
      if (_app.closed || revision != _credentialRevision) return;
      if (_savedAccountReadFailed) accountError = null;
      _savedAccountReadFailed = false;
      if (cookie != null && cookie.isNotEmpty) {
        _app.source.setAccountCookie(cookie);
        await checkAccount();
      }
    } catch (_) {
      if (!_app.closed && revision == _credentialRevision) {
        _savedAccountReadFailed = true;
        accountError = '系统凭据存储暂时不可用，匿名功能仍可使用';
      }
    } finally {
      if (!_app.closed && revision == _credentialRevision) {
        _restoringAccount = false;
        _app.changed();
      }
    }
  }

  Future<void> checkAccount({bool keepAccountOnFailure = false}) async {
    if (_app.closed) return;
    _accountToken?.cancel();
    final token = _accountToken = CancelToken();
    final generation = accountGeneration;
    bool current() =>
        !_app.closed &&
        generation == accountGeneration &&
        identical(token, _accountToken);
    _app.changed();
    try {
      final result = await boundedDiscoveryRead(
        token,
        const Duration(seconds: 12),
        (request) => _app.source.account(cancelToken: request),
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
      if (!_app.closed && identical(_accountToken, token)) {
        _accountToken = null;
        _app.changed();
      }
    }
  }

  Future<void> acceptCookie(String value) async {
    if (_app.closed) return;
    final revision = _beginCredentialChange();
    await _writeCredential(() => _app.vault.saveBilibili(value));
    if (_app.closed || revision != _credentialRevision) return;
    _app.source.setAccountCookie(value);
    await checkAccount();
  }

  Future<void> logout() async {
    if (_app.closed) return;
    _beginCredentialChange();
    await _writeCredential(_app.vault.clearBilibili);
  }

  int _beginCredentialChange() {
    final revision = ++_credentialRevision;
    _restoringAccount = false;
    _savedAccountReadFailed = false;
    _accountToken?.cancel();
    _accountToken = null;
    _accountChanged();
    _app.source.setAccountCookie('');
    account = null;
    accountError = null;
    _app.changed();
    return revision;
  }

  Future<void> _writeCredential(Future<void> Function() action) {
    final write = (_credentialWrites ?? Future<void>.value()).then(
      (_) => action(),
    );
    late final Future<void> settled;
    void release() {
      if (identical(_credentialWrites, settled)) _credentialWrites = null;
    }

    settled = write.then<void>(
      (_) => release(),
      onError: (Object _, StackTrace _) => release(),
    );
    _credentialWrites = settled;
    return write;
  }

  void startRestore() {
    startupAccountVerification = _startSavedAccountRestore();
  }

  void cancelFavoriteSync() => _favoriteSync?.cancel();

  void cancelPending() {
    ++_credentialRevision;
    _restoringAccount = false;
    _accountToken?.cancel();
    _accountToken = null;
    cancelFavoriteSync();
  }

  Future<void> close() async {
    await Future.wait<void>([
      ?_credentialWrites,
      if (_favoriteSync != null) _favoriteSync!.close(),
    ]);
  }
}
