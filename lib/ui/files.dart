import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../data/models.dart';

Future<Uint8List> readPickedFile(PlatformFile file, int maximumBytes) async {
  final length = file.lengthSync() ?? await file.length();
  if (length != null && length > maximumBytes) {
    throw const LibraryException('文件超过允许大小');
  }
  final collected = BytesBuilder(copy: false);
  await for (final chunk in file.readAsByteStream()) {
    if (collected.length + chunk.length > maximumBytes) {
      throw const LibraryException('文件超过允许大小');
    }
    collected.add(chunk);
  }
  return collected.takeBytes();
}
