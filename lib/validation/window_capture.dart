import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

Future<Uint8List> captureWindow(GlobalKey key) async {
  final binding = WidgetsBinding.instance;
  binding.scheduleFrame();
  await binding.endOfFrame.timeout(const Duration(seconds: 5));
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return encodePng(await boundary.toImage(pixelRatio: 1));
}

Future<Uint8List> encodePng(ui.Image image) async {
  try {
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image.dispose();
  }
}
