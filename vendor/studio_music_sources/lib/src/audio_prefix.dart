import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'contracts.dart';

SourceException? _restrictionOf(Object error) {
  const limitedKinds = {'restricted', 'rate-limited'};
  if (error is SourceException) {
    return limitedKinds.contains(error.kind) ? error : null;
  }
  if (error is DioException) {
    final inner = error.error;
    if (inner is SourceException && limitedKinds.contains(inner.kind)) {
      return inner;
    }
    final status = error.response?.statusCode;
    if (status == 412 || status == 429) {
      final wait = int.tryParse(
        error.response?.headers.value('retry-after') ?? '',
      );
      return SourceException(
        status == 429 ? 'rate-limited' : 'restricted',
        status == 429
            ? '来源请求过于频繁，请稍后再试'
            : 'B站请求被临时拦截（HTTP 412），请稍后重试',
        code: status,
        retryAfter: wait == null
            ? null
            : Duration(seconds: wait.clamp(1, 300)),
      );
    }
  }
  return null;
}

/// Bounded first-segment check, independent of a decoder or playback state.
/// Only alternate URLs for this exact format are eligible. This is not a claim
/// that the complete file will decode; the host must validate its actual open.
Future<AudioTrack> checkAudioPrefix(
  Dio http,
  AudioTrack track, {
  required Map<String, String> headers,
  CancelToken? cancelToken,
  Duration budget = const Duration(seconds: 12),
}) async {
  final endpoints = {track.url, ...track.alternatives}.take(3).toList();
  final clock = Stopwatch()..start();
  for (final (index, endpoint) in endpoints.indexed) {
    if (cancelToken?.isCancelled == true) {
      throw const SourceException('cancelled', '音轨检查已取消');
    }
    final remaining = budget - clock.elapsed;
    if (remaining <= Duration.zero) break;
    final token = CancelToken();
    unawaited(cancelToken?.whenCancel.then((_) => token.cancel()));
    try {
      await _check(
        http,
        endpoint,
        headers,
        token,
      ).timeout(remaining ~/ (endpoints.length - index));
      return AudioTrack(
        id: track.id,
        codec: track.codec,
        mimeType: track.mimeType,
        bitrate: track.bitrate,
        url: endpoint,
        alternatives: endpoints.where((value) => value != endpoint).toList(),
        sampleRate: track.sampleRate,
        bitDepth: track.bitDepth,
        channels: track.channels,
      );
    } catch (error) {
      if (cancelToken?.isCancelled == true) {
        throw const SourceException('cancelled', '音轨检查已取消');
      }
      // Rate limits and risk-control denials apply to the session or client, not
      // to one CDN mirror: never fan out to alternate CDNs after a 412/429.
      final limited = _restrictionOf(error);
      if (limited != null) throw limited;
    } finally {
      token.cancel();
    }
  }
  throw const SourceException('audio-check', '候选音轨前段未通过检查，保留原音轨；可重读或选择兼容优先');
}

Future<void> _check(
  Dio http,
  String url,
  Map<String, String> headers,
  CancelToken token,
) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.userInfo.isNotEmpty) {
    throw const SourceException('audio-check', '音轨地址无效');
  }
  final response = await http.get<ResponseBody>(
    url,
    options: Options(
      responseType: ResponseType.stream,
      headers: {...headers, 'Range': 'bytes=0-32767'},
      validateStatus: (code) => code == 200 || code == 206,
    ),
    cancelToken: token,
  );
  final type = response.headers.value('content-type')?.toLowerCase() ?? '';
  if (type.contains('text/') ||
      type.contains('json') ||
      type.contains('html')) {
    throw const SourceException('audio-check', '来源返回了错误页面');
  }
  if (response.statusCode == 206 &&
      !(response.headers.value('content-range') ?? '').startsWith('bytes 0-')) {
    throw const SourceException('audio-check', '音频前段范围不符');
  }
  final prefix = <int>[];
  await for (final chunk in response.data!.stream) {
    prefix.addAll(chunk.take(32768 - prefix.length));
    if (prefix.length >= 4096) break;
  }
  if (prefix.length < 32) throw const SourceException('audio-check', '音频前段不足');
  String text(int offset, int length) =>
      latin1.decode(prefix.sublist(offset, offset + length));
  final signature = text(0, 4);
  final mp4 = ['ftyp', 'styp'].contains(text(4, 4));
  final known =
      mp4 ||
      signature == 'fLaC' ||
      signature == 'OggS' ||
      signature == 'RIFF' && text(8, 4) == 'WAVE' ||
      prefix[0] == 0xff && prefix[1] & 0xe0 == 0xe0 ||
      text(0, 3) == 'ID3' ||
      prefix[0] == 0x1a &&
          prefix[1] == 0x45 &&
          prefix[2] == 0xdf &&
          prefix[3] == 0xa3;
  if (!known) throw const SourceException('audio-check', '来源未返回可识别的音频前段');
}
