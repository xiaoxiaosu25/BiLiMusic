import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'contracts.dart';

const _grpcHost = 'grpc.biliapi.net';
const _grpcUserAgent =
    'Dalvik/2.1.0 (Linux; U; Android 14; Pixel 8 Pro) 8.43.0 os/android model/Pixel 8 Pro mobi_app/android build/8430300 channel/master innerVer/8430300 osVer/14 network/2 grpc-java-cronet/1.36.1';

typedef GrpcUnaryCall =
    Future<Uint8List> Function(
      String path,
      Uint8List request, {
      CancelToken? cancelToken,
    });

/// Calls Bilibili's mobile gRPC `Reply/MainList` endpoint over HTTP/2 so
/// unauthenticated comment browsing supports full multi-page pagination.
Future<
  ({
    List<SourceComment> items,
    int total,
    int nextCursor,
    bool isEnd,
  })
>
fetchBilibiliMainCommentsGrpc({
  required String aid,
  required bool newest,
  required int cursorNext,
  GrpcUnaryCall? call,
  CancelToken? cancelToken,
}) async {
  final oid = int.tryParse(aid);
  if (oid == null || oid <= 0) {
    throw const SourceException('upstream', '来源评论身份不完整');
  }
  final mode = newest ? 2 : 3;
  final cursorReq = BytesBuilder(copy: false)
    ..add(_protoVarintField(1, cursorNext))
    ..add(_protoVarintField(4, mode));
  final request = BytesBuilder(copy: false)
    ..add(_protoVarintField(1, oid))
    ..add(_protoVarintField(2, 1))
    ..add(_protoBytesField(3, cursorReq.toBytes()))
    ..add(_protoVarintField(15, mode));

  final transport = call ?? _defaultGrpcUnaryCall;
  final payload = await transport(
    '/bilibili.main.community.reply.v1.Reply/MainList',
    request.toBytes(),
    cancelToken: cancelToken,
  );
  return parseMainListReply(payload, includePinned: cursorNext == 0);
}

({List<SourceComment> items, int total, int nextCursor, bool isEnd})
parseMainListReply(Uint8List payload, {bool includePinned = true}) {
  final topFields = _readProtoFields(payload);
  var nextCursor = 0;
  var isEnd = false;
  var total = 0;
  final pinnedRaw = <Uint8List>[];
  final replyRaw = <Uint8List>[];

  for (final field in topFields) {
    if (field.wireType != 2) continue;
    switch (field.number) {
      case 1:
        for (final cf in _readProtoFields(field.bytes)) {
          if (cf.wireType != 0) continue;
          if (cf.number == 1) nextCursor = cf.varint;
          if (cf.number == 4) isEnd = cf.varint != 0;
        }
      case 2:
        replyRaw.add(field.bytes);
      case 3:
        for (final sf in _readProtoFields(field.bytes)) {
          if (sf.wireType == 0 && sf.number == 16) {
            total = sf.varint;
          }
        }
      case 5: // upTop
      case 6: // adminTop
      case 7: // voteTop
      case 14: // topReplies
        if (includePinned) pinnedRaw.add(field.bytes);
    }
  }

  final seen = <String>{};
  final items = <SourceComment>[];
  for (final raw in pinnedRaw) {
    final parsed = _parseReplyInfo(raw, pinned: true);
    if (parsed != null && seen.add(parsed.id)) items.add(parsed);
  }
  for (final raw in replyRaw) {
    final parsed = _parseReplyInfo(raw, pinned: false);
    if (parsed != null && seen.add(parsed.id)) items.add(parsed);
  }
  if (items.isEmpty || nextCursor <= 0) {
    isEnd = true;
  }
  return (
    items: items,
    total: total > 0 ? total : items.length,
    nextCursor: nextCursor,
    isEnd: isEnd,
  );
}

SourceComment? _parseReplyInfo(Uint8List data, {required bool pinned}) {
  var id = '';
  var authorId = '';
  var author = '';
  String? avatar;
  var likes = 0;
  var ctime = 0;
  var replyCount = 0;
  var text = '';
  String? publishedText;
  final children = <SourceComment>[];

  for (final field in _readProtoFields(data)) {
    switch (field.number) {
      case 1 when field.wireType == 2 && children.length < 3:
        final child = _parseReplyInfo(field.bytes, pinned: false);
        if (child != null) children.add(child);
      case 2 when field.wireType == 0:
        if (field.varint > 0) id = '${field.varint}';
      case 5 when field.wireType == 0:
        if (field.varint > 0) authorId = '${field.varint}';
      case 9 when field.wireType == 0:
        likes = field.varint;
      case 10 when field.wireType == 0:
        ctime = field.varint;
      case 11 when field.wireType == 0:
        replyCount = field.varint;
      case 12 when field.wireType == 2:
        for (final cf in _readProtoFields(field.bytes)) {
          if (cf.number == 1 && cf.wireType == 2) {
            text = utf8.decode(cf.bytes, allowMalformed: true);
          }
        }
      case 13 when field.wireType == 2:
        for (final mf in _readProtoFields(field.bytes)) {
          if (mf.wireType != 2) continue;
          if (mf.number == 2) {
            author = utf8.decode(mf.bytes, allowMalformed: true);
          } else if (mf.number == 4) {
            final face = utf8.decode(mf.bytes, allowMalformed: true).trim();
            if (face.startsWith('http://') || face.startsWith('https://')) {
              avatar = face;
            }
          }
        }
      case 14 when field.wireType == 2:
        for (final rf in _readProtoFields(field.bytes)) {
          if (rf.number == 23 && rf.wireType == 2) {
            final desc = utf8.decode(rf.bytes, allowMalformed: true).trim();
            if (desc.isNotEmpty) publishedText = desc;
          }
        }
    }
  }
  if (!RegExp(r'^[1-9]\d{0,19}$').hasMatch(id)) return null;
  return SourceComment(
    id,
    author,
    text,
    likes: likes,
    replyCount: replyCount,
    pinned: pinned,
    authorId: authorId.isEmpty ? null : authorId,
    avatar: avatar,
    publishedAt: ctime > 0
        ? DateTime.fromMillisecondsSinceEpoch(ctime * 1000)
        : null,
    publishedText: publishedText,
    children: children,
  );
}

Uint8List _protoVarint(int value) {
  final out = BytesBuilder(copy: false);
  var v = BigInt.from(value).toUnsigned(64);
  while (v >= BigInt.from(0x80)) {
    out.addByte((v & BigInt.from(0x7f)).toInt() | 0x80);
    v >>= 7;
  }
  out.addByte(v.toInt());
  return out.toBytes();
}

Uint8List _protoVarintField(int number, int value) {
  final out = BytesBuilder(copy: false)
    ..add(_protoVarint((number << 3) | 0))
    ..add(_protoVarint(value));
  return out.toBytes();
}

Uint8List _protoBytesField(int number, Uint8List value) {
  final out = BytesBuilder(copy: false)
    ..add(_protoVarint((number << 3) | 2))
    ..add(_protoVarint(value.length))
    ..add(value);
  return out.toBytes();
}

List<({int number, int wireType, int varint, Uint8List bytes})> _readProtoFields(
  Uint8List data,
) {
  final fields = <({int number, int wireType, int varint, Uint8List bytes})>[];
  var offset = 0;
  while (offset < data.length) {
    final (tag, next1) = _readVarint(data, offset);
    offset = next1;
    final number = tag >> 3;
    final wireType = tag & 7;
    if (wireType == 0) {
      final (value, next2) = _readVarint(data, offset);
      offset = next2;
      fields.add((
        number: number,
        wireType: wireType,
        varint: value,
        bytes: Uint8List(0),
      ));
    } else if (wireType == 2) {
      final (length, next2) = _readVarint(data, offset);
      offset = next2;
      if (length < 0 || offset + length > data.length) break;
      fields.add((
        number: number,
        wireType: wireType,
        varint: 0,
        bytes: Uint8List.sublistView(data, offset, offset + length),
      ));
      offset += length;
    } else if (wireType == 1) {
      if (offset + 8 > data.length) break;
      offset += 8;
    } else if (wireType == 5) {
      if (offset + 4 > data.length) break;
      offset += 4;
    } else {
      break;
    }
  }
  return fields;
}

(int, int) _readVarint(Uint8List data, int offset) {
  var result = 0;
  var shift = 0;
  while (offset < data.length) {
    final byte = data[offset++];
    result |= (byte & 0x7f) << shift;
    if ((byte & 0x80) == 0) return (result, offset);
    shift += 7;
    if (shift >= 63) {
      while (offset < data.length && (data[offset++] & 0x80) != 0) {}
      return (result, offset);
    }
  }
  return (result, offset);
}

Future<Uint8List> _defaultGrpcUnaryCall(
  String path,
  Uint8List request, {
  CancelToken? cancelToken,
}) async {
  if (cancelToken?.isCancelled == true) {
    throw const SourceException('cancelled', '请求已取消');
  }
  final SecureSocket socket;
  try {
    socket = await SecureSocket.connect(
      _grpcHost,
      443,
      supportedProtocols: const ['h2'],
      timeout: const Duration(seconds: 8),
    );
  } on SourceException {
    rethrow;
  } on TimeoutException {
    throw const SourceException('timeout', '连接评论服务超时');
  } catch (err) {
    throw SourceException('network', '连接评论服务失败：$err');
  }
  if (cancelToken?.isCancelled == true) {
    socket.destroy();
    throw const SourceException('cancelled', '请求已取消');
  }

  final completer = Completer<Uint8List>();
  StreamSubscription<Uint8List>? subscription;

  void abort([Object? error]) {
    if (!completer.isCompleted) {
      completer.completeError(
        error ?? const SourceException('network', '评论服务连接中断'),
      );
    }
  }

  final cancelSub = cancelToken?.whenCancel.then((_) {
    socket.destroy();
    abort(const SourceException('cancelled', '请求已取消'));
  });
  unawaited(cancelSub);

  try {
    // HTTP/2 connection preface + initial SETTINGS (INITIAL_WINDOW_SIZE=4MB)
    final settings = ByteData(12)
      ..setUint16(0, 2) // ENABLE_PUSH
      ..setUint32(2, 0)
      ..setUint16(6, 4) // INITIAL_WINDOW_SIZE
      ..setUint32(8, 4194304);
    final windowInc = ByteData(4)..setUint32(0, 4128769);

    socket.add(ascii.encode('PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n'));
    socket.add(_h2Frame(4, 0, 0, settings.buffer.asUint8List()));
    socket.add(_h2Frame(8, 0, 0, windowInc.buffer.asUint8List()));

    // HPACK header block without Huffman encoding for gRPC unary POST
    final headerBlock = BytesBuilder(copy: false)
      ..addByte(0x83) // :method = POST
      ..addByte(0x87) // :scheme = https
      ..add(_hpackIndexedName(4, path)) // :path
      ..add(_hpackIndexedName(1, _grpcHost)) // :authority
      ..add(_hpackIndexedName(31, 'application/grpc')) // content-type
      ..add(_hpackLiteral('te', 'trailers'))
      ..add(_hpackIndexedName(58, _grpcUserAgent)) // user-agent
      ..add(_hpackLiteral('x-bili-mid', '0'));
    socket.add(_h2Frame(1, 0x04, 1, headerBlock.toBytes())); // END_HEADERS

    final grpcFrame = Uint8List(5 + request.length);
    grpcFrame[0] = 0;
    ByteData.sublistView(grpcFrame).setUint32(1, request.length);
    grpcFrame.setRange(5, grpcFrame.length, request);
    socket.add(_h2Frame(0, 0x01, 1, grpcFrame)); // END_STREAM
    await socket.flush();

    final buffer = BytesBuilder(copy: false);
    final dataChunks = BytesBuilder(copy: false);
    var streamEnded = false;

    subscription = socket.listen(
      (chunk) {
        try {
          buffer.add(chunk);
          var bytes = buffer.takeBytes();
          var pos = 0;
          while (pos + 9 <= bytes.length) {
            final len =
                (bytes[pos] << 16) | (bytes[pos + 1] << 8) | bytes[pos + 2];
            if (pos + 9 + len > bytes.length) break;
            final type = bytes[pos + 3];
            final flags = bytes[pos + 4];
            final streamId =
                ((bytes[pos + 5] & 0x7f) << 24) |
                (bytes[pos + 6] << 16) |
                (bytes[pos + 7] << 8) |
                bytes[pos + 8];
            final framePayload = Uint8List.sublistView(
              bytes,
              pos + 9,
              pos + 9 + len,
            );
            pos += 9 + len;

            if (type == 4 && (flags & 0x01) == 0) {
              socket.add(_h2Frame(4, 0x01, 0, Uint8List(0)));
            } else if (type == 6 && (flags & 0x01) == 0) {
              socket.add(_h2Frame(6, 0x01, 0, framePayload));
            } else if (type == 0 && streamId == 1) {
              dataChunks.add(framePayload);
              if (framePayload.isNotEmpty) {
                final inc = ByteData(4)..setUint32(0, framePayload.length);
                final incBytes = inc.buffer.asUint8List();
                socket.add(_h2Frame(8, 0, 0, incBytes));
                socket.add(_h2Frame(8, 0, 1, incBytes));
              }
              if ((flags & 0x01) != 0) streamEnded = true;
            } else if (type == 1 && streamId == 1) {
              if ((flags & 0x01) != 0) streamEnded = true;
            } else if (type == 3 && streamId == 1) {
              abort(const SourceException('upstream', '评论服务拒绝了请求'));
              return;
            } else if (type == 7 && !streamEnded) {
              abort(const SourceException('upstream', '评论连接已关闭'));
              return;
            }
          }
          if (pos < bytes.length) {
            buffer.add(Uint8List.sublistView(bytes, pos));
          }
          if (streamEnded && !completer.isCompleted) {
            final body = dataChunks.takeBytes();
            if (body.length < 5) {
              abort(const SourceException('upstream', '评论响应不完整'));
              return;
            }
            final compressed = body[0];
            final msgLen = ByteData.sublistView(body).getUint32(1);
            if (body.length < 5 + msgLen) {
              abort(const SourceException('upstream', '评论消息体不完整'));
              return;
            }
            final rawMsg = Uint8List.sublistView(body, 5, 5 + msgLen);
            final decoded = compressed == 1
                ? Uint8List.fromList(gzip.decode(rawMsg))
                : rawMsg;
            completer.complete(decoded);
          }
        } catch (err) {
          abort(
            err is SourceException
                ? err
                : SourceException('upstream', '解析评论响应失败：$err'),
          );
        }
      },
      onError: (Object err) => abort(SourceException('network', '评论网络异常：$err')),
      onDone: () {
        if (!completer.isCompleted) {
          abort(const SourceException('network', '评论响应提前结束'));
        }
      },
      cancelOnError: true,
    );

    return await completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw const SourceException('timeout', '读取评论超时'),
    );
  } on SourceException {
    rethrow;
  } catch (err) {
    throw SourceException('network', '评论服务请求失败：$err');
  } finally {
    try {
      await subscription?.cancel();
    } catch (_) {}
    socket.destroy();
  }
}

Uint8List _h2Frame(int type, int flags, int streamId, Uint8List payload) {
  final frame = Uint8List(9 + payload.length);
  final len = payload.length;
  frame[0] = (len >> 16) & 0xff;
  frame[1] = (len >> 8) & 0xff;
  frame[2] = len & 0xff;
  frame[3] = type;
  frame[4] = flags;
  frame[5] = (streamId >> 24) & 0x7f;
  frame[6] = (streamId >> 16) & 0xff;
  frame[7] = (streamId >> 8) & 0xff;
  frame[8] = streamId & 0xff;
  frame.setRange(9, frame.length, payload);
  return frame;
}

Uint8List _hpackInt(int prefixBits, int prefixMask, int value) {
  final maxPrefix = (1 << prefixBits) - 1;
  if (value < maxPrefix) {
    return Uint8List.fromList([prefixMask | value]);
  }
  final out = BytesBuilder(copy: false)..addByte(prefixMask | maxPrefix);
  var rem = value - maxPrefix;
  while (rem >= 128) {
    out.addByte((rem & 0x7f) | 0x80);
    rem >>= 7;
  }
  out.addByte(rem);
  return out.toBytes();
}

Uint8List _hpackStr(String value) {
  final bytes = utf8.encode(value);
  return (BytesBuilder(copy: false)
        ..add(_hpackInt(7, 0x00, bytes.length))
        ..add(bytes))
      .toBytes();
}

Uint8List _hpackIndexedName(int index, String value) =>
    (BytesBuilder(copy: false)
          ..add(_hpackInt(4, 0x00, index))
          ..add(_hpackStr(value)))
        .toBytes();

Uint8List _hpackLiteral(String name, String value) => (BytesBuilder(copy: false)
      ..addByte(0x00)
      ..add(_hpackStr(name))
      ..add(_hpackStr(value)))
    .toBytes();
