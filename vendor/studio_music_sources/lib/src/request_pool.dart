import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'contracts.dart';

/// Dio may report cancellation before its adapter's fetch has settled.
/// Keep that owned adapter work accounted until the actual future finishes.
class TrackedHttpAdapter implements HttpClientAdapter {
  TrackedHttpAdapter(this.delegate);
  final HttpClientAdapter delegate;
  final _pending = <Object, Future<void>>{};
  int get activeReads => _pending.length;
  static const marker = 'studioPhysicalRead';
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) {
    final key = options.extra[marker] ?? Object();
    final result = delegate.fetch(options, body, cancelFuture);
    late Future<void> finished;
    finished = result
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          _pending.remove(key);
        });
    _pending[key] = finished;
    return result;
  }

  Future<void> settle(Object key) async {
    await _pending[key];
  }

  Future<void> settleAll() async {
    await Future.wait(_pending.values.toList());
  }

  @override
  void close({bool force = false}) => delegate.close(force: force);
}

class _Request {
  final token = CancelToken();
  final result = Completer<Object?>();
  Future<void> finished = Future.value();
  int waiters = 0;
}

/// Bounded in-flight reads. The final cancellation waits for physical cleanup.
/// Keys belong to one client/session; successful results are not retained here.
class RequestPool {
  final _requests = <String, _Request>{};
  final _finishing = <Future<void>>{};
  bool _closed = false;
  int get active => _requests.length;

  Future<T> run<T>(
    String key,
    CancelToken? caller,
    Future<T> Function(CancelToken) read,
  ) async {
    if (_closed || caller?.isCancelled == true) {
      throw const SourceException('cancelled', '请求已取消');
    }
    var shared = _requests[key];
    if (shared == null) {
      if (_finishing.length >= 64) {
        throw const SourceException('busy', '来源请求繁忙，请稍后重试');
      }
      shared = _Request();
      _requests[key] = shared;
      final owned = shared;
      owned.finished = Future<T>.sync(() => read(owned.token))
          .then<void>(
            (value) => owned.result.complete(value),
            onError: (Object failure, StackTrace stack) =>
                owned.result.completeError(failure, stack),
          )
          .whenComplete(() {
            if (identical(_requests[key], owned)) _requests.remove(key);
            _finishing.remove(owned.finished);
          });
      _finishing.add(owned.finished);
    }
    final owned = shared;
    owned.waiters++;
    var attached = true;
    final cancelled = Completer<Object?>();
    caller?.whenCancel.then((_) async {
      if (!attached) return;
      attached = false;
      owned.waiters--;
      if (owned.waiters == 0) {
        if (identical(_requests[key], owned)) _requests.remove(key);
        owned.token.cancel();
        await owned.finished;
      }
      cancelled.completeError(const SourceException('cancelled', '请求已取消'));
    });
    try {
      return await Future.any([owned.result.future, cancelled.future]) as T;
    } finally {
      if (attached) {
        attached = false;
        owned.waiters--;
      }
    }
  }

  void cancelAll() {
    for (final request in _requests.values) {
      request.token.cancel();
    }
    _requests.clear();
  }

  Future<void> close() async {
    _closed = true;
    final pending = _finishing.toList();
    cancelAll();
    await Future.wait(pending);
  }
}
