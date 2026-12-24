import 'dart:convert';

import 'discovery_config.dart';
import 'models.dart';

const defaultResumePlaybackEnabled = true;
const defaultResumePlaybackThresholdSeconds = 10;
const minResumePlaybackThresholdSeconds = 0;
const maxResumePlaybackThresholdSeconds = 300;

bool automaticDark(DateTime local, bool systemDark) =>
    systemDark || local.hour >= 18 || local.hour < 6;

class WelcomeSettings {
  const WelcomeSettings({
    this.background = 'builtin',
    this.image,
    this.x = 50,
    this.y = 50,
    this.mobileX = 16,
    this.mobileY = 50,
    this.shade = 8,
    this.position = 'right',
  });
  final String background, position;
  final String? image;
  final double x, y, mobileX, mobileY, shade;
  WelcomeSettings copyWith({
    String? background,
    String? image,
    bool clearImage = false,
    double? x,
    double? y,
    double? shade,
  }) => WelcomeSettings(
    background: background ?? this.background,
    image: clearImage ? null : image ?? this.image,
    x: x ?? this.x,
    y: y ?? this.y,
    mobileX: mobileX,
    mobileY: mobileY,
    shade: shade ?? this.shade,
    position: position,
  );
  Map<String, dynamic> toJson({bool includeImage = true}) => {
    'background': background,
    'desktopFocus': {'x': x, 'y': y},
    'mobileFocus': {'x': mobileX, 'y': mobileY},
    'shade': shade,
    'position': position,
    if (includeImage && image != null) 'image': image,
  };
  factory WelcomeSettings.fromJson(Map<String, dynamic> value) {
    validateWelcome(value);
    return WelcomeSettings(
      background: value['background'] as String,
      image: value['image'] as String?,
      x: (value['desktopFocus']['x'] as num).toDouble(),
      y: (value['desktopFocus']['y'] as num).toDouble(),
      mobileX: (value['mobileFocus']['x'] as num).toDouble(),
      mobileY: (value['mobileFocus']['y'] as num).toDouble(),
      shade: (value['shade'] as num).toDouble(),
      position: value['position'] as String,
    );
  }
}

void validateWelcome(Map<String, dynamic> value) {
  if (!['builtin', 'custom', 'plain'].contains(value['background']) ||
      !['left', 'center', 'right'].contains(value['position'])) {
    throw const LibraryException('欢迎页背景或位置无效');
  }
  for (final key in ['desktopFocus', 'mobileFocus']) {
    final focus = value[key];
    if (focus is! Map) throw const LibraryException('欢迎图缺少构图设置');
    for (final axis in ['x', 'y']) {
      final n = focus[axis];
      if (n is! num || !n.isFinite || n < 0 || n > 100) {
        throw const LibraryException('构图焦点应为 0–100%');
      }
    }
  }
  final shade = value['shade'];
  if (shade is! num || !shade.isFinite || shade < 0 || shade > 70) {
    throw const LibraryException('背景遮罩应为 0–70%');
  }
  final image = value['image'];
  if (value['background'] == 'custom' && image == null) {
    throw const LibraryException('请先选择自定义欢迎图');
  }
  if (image != null) {
    if (image is! String ||
        !RegExp(r'^data:image/(png|jpeg|webp);base64,').hasMatch(image) ||
        image.length > 4 * 1024 * 1024) {
      throw const LibraryException('欢迎图格式无效或超过 3 MiB');
    }
    try {
      if (base64Decode(image.substring(image.indexOf(',') + 1)).length >
          3 * 1024 * 1024) {
        throw const LibraryException('欢迎图超过 3 MiB');
      }
    } on FormatException {
      throw const LibraryException('欢迎图编码无效');
    }
  }
}

void validatePreference(String key, Object? value) {
  const choices = {
    'palette': ['paper', 'mint', 'ocean', 'plum'],
    'themeMode': ['system', 'light', 'dark'],
    'artworkStyle': ['record', 'square', 'circle', 'wave', 'halo'],
    'bottomStyle': ['island', 'bar'],
    'quality': ['automatic', 'compatible', 'dataSaver'],
    'lyricsScript': ['original', 'simplified', 'traditional'],
    'lyricsAlignment': ['left', 'center'],
    'lyricsKaraokeMode': ['smart', 'exact', 'off'],
    'lyricsHighlightStyle': ['glow', 'accent'],
    'lyricsMotionStyle': ['fluid', 'calm'],
  };
  if (choices.containsKey(key) && !choices[key]!.contains(value)) {
    throw const LibraryException('设置选项值无效');
  }
  if ([
        'showTranslation',
        'closeToTray',
        'floatingLyricsEnabled',
        'floatingDoubleLine',
        'resumePlaybackEnabled',
      ].contains(key) &&
      value is! bool) {
    throw const LibraryException('开关设置值无效');
  }
  if (key == 'resumePlaybackThresholdSeconds') {
    if (value is! int ||
        value < minResumePlaybackThresholdSeconds ||
        value > maxResumePlaybackThresholdSeconds) {
      throw const LibraryException(
        '断点续播位置阈值应为 $minResumePlaybackThresholdSeconds–$maxResumePlaybackThresholdSeconds 秒',
      );
    }
  }
  if (key == 'playbackPositions') {
    if (value is! Map || value['items'] is! Map) {
      throw const LibraryException('断点续播记录格式无效');
    }
  }
  if (['lyricsFontSize', 'floatingLyricsSize'].contains(key)) {
    final min = key == 'lyricsFontSize' ? 20 : 18,
        max = key == 'lyricsFontSize' ? 40 : 64;
    if (value is! num || !value.isFinite || value < min || value > max) {
      throw LibraryException('字号应为 $min–$max');
    }
  }
  if (['floatingTextColor', 'floatingHighlightColor'].contains(key) &&
      (value is! int || value < 0 || value > 0xffffffff)) {
    throw const LibraryException('歌词颜色值无效');
  }
  if (key == 'welcome') {
    if (value is! Map<String, dynamic>) {
      throw const LibraryException('欢迎页设置格式无效');
    }
    validateWelcome(value);
  }
  if (key == 'searchHistory') {
    if (value is! List || value.any((item) => item is! String)) {
      throw const LibraryException('搜索历史格式无效');
    }
  }
  if (key == 'discoveryConfig') {
    validateDiscoveryConfig(value);
  }
}
