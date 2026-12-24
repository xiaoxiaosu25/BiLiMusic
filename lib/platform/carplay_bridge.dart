import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'media_browse_provider.dart';

/// Bridges iOS CarPlay native Swift `CarPlaySceneDelegate` with [AppState] and
/// [MediaBrowseProvider] over a shared [MethodChannel].
class CarPlayBridge {
  CarPlayBridge._(this._app, this._channel)
    : _provider = MediaBrowseProvider(_app);

  static const channelName = 'bilimusic/carplay';
  static const _defaultChannel = MethodChannel(channelName);

  static CarPlayBridge? _active;

  final AppState _app;
  final MethodChannel _channel;
  final MediaBrowseProvider _provider;

  bool _attached = false;
  bool _connected = false;
  int _lastLibraryRevision = -1;
  int _lastQueueRevision = -1;
  String? _lastQueueCurrentId;
  String? _lastNowPlayingSignature;
  Timer? _libraryDebounce;

  bool get connected => _connected;

  static Future<bool> attach(
    AppState app, {
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting bool forceEnable = false,
  }) async {
    if (!forceEnable && !Platform.isIOS) return false;
    await detach(_active?._app);
    final bridge = CarPlayBridge._(app, channel ?? _defaultChannel);
    _active = bridge;
    await bridge._start();
    return true;
  }

  static Future<void> detach([AppState? app]) async {
    final active = _active;
    if (active == null) return;
    if (app != null && !identical(active._app, app)) return;
    _active = null;
    await active._stop();
  }

  Future<void> _start() async {
    if (_attached) return;
    _attached = true;
    _lastLibraryRevision = _safeLibraryRevision();
    _lastQueueRevision = _app.playback.queueContentsRevision;
    _lastQueueCurrentId = _app.playback.queue.currentId;
    _channel.setMethodCallHandler(_handleNativeCall);
    _app.addListener(_onAppChanged);
    _app.playback.addListener(_onPlaybackChanged);
    _app.reportCapability('CarPlay', '已就绪 · 连接支持 CarPlay 的车机后自动启用');
    await _invokeNative('notifyReady', _provider.nowPlayingState().toMap());
  }

  Future<void> _stop() async {
    if (!_attached) return;
    _attached = false;
    _libraryDebounce?.cancel();
    _libraryDebounce = null;
    _app.removeListener(_onAppChanged);
    _app.playback.removeListener(_onPlaybackChanged);
    _channel.setMethodCallHandler(null);
    _connected = false;
  }

  int _safeLibraryRevision() {
    try {
      return _app.closed ? _lastLibraryRevision : _app.library.revision;
    } catch (_) {
      return _lastLibraryRevision;
    }
  }

  void _onAppChanged() {
    if (!_attached || _app.closed) return;
    final revision = _safeLibraryRevision();
    if (revision != _lastLibraryRevision) {
      _lastLibraryRevision = revision;
      if (_connected) {
        _libraryDebounce?.cancel();
        _libraryDebounce = Timer(const Duration(milliseconds: 350), () {
          if (_attached && _connected && !_app.closed) {
            unawaited(_invokeNative('refreshLibrary'));
          }
        });
      }
    }
    _pushNowPlayingIfNeeded();
  }

  void _onPlaybackChanged() {
    if (!_attached || _app.closed) return;
    final queueRev = _app.playback.queueContentsRevision;
    final currentId = _app.playback.queue.currentId;
    if (queueRev != _lastQueueRevision || currentId != _lastQueueCurrentId) {
      _lastQueueRevision = queueRev;
      _lastQueueCurrentId = currentId;
      if (_connected) {
        unawaited(_invokeNative('refreshQueue'));
      }
    }
    _pushNowPlayingIfNeeded();
  }

  void _pushNowPlayingIfNeeded() {
    final state = _provider.nowPlayingState();
    final signature =
        '${state.hasItem}|${state.isPlaying}|${state.isFavorite}|${state.canFavorite}|${state.playMode.name}|${state.queueCount}|${state.title ?? ''}';
    if (signature == _lastNowPlayingSignature) return;
    _lastNowPlayingSignature = signature;
    if (_connected) {
      unawaited(_invokeNative('updateNowPlayingControls', state.toMap()));
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_app.closed) return null;
    final args = call.arguments is Map
        ? Map<String, Object?>.from(call.arguments as Map)
        : const <String, Object?>{};
    switch (call.method) {
      case 'sceneConnected':
        _connected = true;
        _lastNowPlayingSignature = null;
        _app.reportCapability('CarPlay', '已连接车机 · 支持车载浏览与正在播放控制');
        return _provider.nowPlayingState().toMap();
      case 'sceneDisconnected':
        _connected = false;
        _libraryDebounce?.cancel();
        _app.reportCapability('CarPlay', '已就绪 · 连接支持 CarPlay 的车机后自动启用');
        return true;
      case 'protectedDataAvailable':
        await _app.retrySavedAccount();
        return true;
      case 'getRootTabs':
        return _provider.rootTabs();
      case 'getItems':
        final tab = args['tab'] as String? ?? '';
        final containerId = args['containerId'] as String?;
        final limit =
            (args['limit'] as num?)?.toInt() ??
            MediaBrowseProvider.defaultItemLimit;
        final items = await _provider.loadItems(
          tab: tab,
          containerId: containerId,
          limit: limit,
        );
        return items.map((item) => item.toMap()).toList(growable: false);
      case 'play':
        final tab = args['tab'] as String? ?? '';
        final containerId = args['containerId'] as String?;
        final itemId = args['itemId'] as String?;
        final index = (args['index'] as num?)?.toInt();
        final shuffle = args['shuffle'] == true;
        try {
          final ok = await _provider.play(
            tab: tab,
            containerId: containerId,
            itemId: itemId,
            index: index,
            shuffle: shuffle,
          );
          return {
            'ok': ok,
            if (!ok && _app.playback.error != null)
              'error': _app.playback.error,
          };
        } catch (failure) {
          return {'ok': false, 'error': readableError(failure)};
        }
      case 'getNowPlayingState':
        return _provider.nowPlayingState().toMap();
      case 'toggleFavorite':
        final state = await _provider.toggleCurrentFavorite();
        _pushNowPlayingIfNeeded();
        return state.toMap();
      case 'cyclePlayMode':
        final state = _provider.cyclePlayMode();
        _pushNowPlayingIfNeeded();
        return state.toMap();
      case 'resolveArtwork':
        final url = args['url'] as String? ?? '';
        return await _provider.resolveArtworkFile(url);
      default:
        throw MissingPluginException('Unknown CarPlay method: ${call.method}');
    }
  }

  Future<void> _invokeNative(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Expected when running outside iOS or before the CarPlay native plugin attaches.
    } catch (_) {
      // Non-fatal: CarPlay notifications must never interrupt playback.
    }
  }
}
