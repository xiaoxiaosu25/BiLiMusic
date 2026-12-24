import 'package:studio_music_sources/studio_music_sources.dart';

bool isBilibiliImageHost(String host) =>
    host == 'bilibili.com' ||
    host.endsWith('.bilibili.com') ||
    host == 'hdslb.com' ||
    host.endsWith('.hdslb.com') ||
    host == 'biliimg.com' ||
    host.endsWith('.biliimg.com');

bool isNeteaseHost(String host) =>
    host == 'music.163.com' ||
    host.endsWith('.163.com') ||
    host == 'music.126.net' ||
    host.endsWith('.music.126.net');

const _artworkPixelBuckets = <int>[120, 200, 300, 400, 600, 800, 1080];

const _httpsArtworkDomains = <String>[
  'hdslb.com',
  'biliimg.com',
  'bilibili.com',
  'gtimg.cn',
  'qq.com',
  'music.126.net',
  '126.net',
  'mzstatic.com',
  'douyinpic.com',
  'douyin.com',
  'ytimg.com',
  'ggpht.com',
  'googleusercontent.com',
];

bool _supportsHttpsArtwork(String host) => _httpsArtworkDomains.any(
  (domain) => host == domain || host.endsWith('.$domain'),
);

/// Picks a bounded decode width from the logical display size and device pixel
/// ratio so low-DPI desktops do not over-decode tiny thumbnails while high-DPI
/// phones still get sharp large covers.
int artworkTargetPixels(double displaySize, {double devicePixelRatio = 1.0}) {
  final dpr = devicePixelRatio.isFinite && devicePixelRatio > 0
      ? devicePixelRatio.clamp(1.0, 3.0)
      : 1.0;
  if (!displaySize.isFinite || displaySize <= 0) {
    return _artworkPixelBuckets.first;
  }
  final needed = (displaySize * dpr).round();
  if (needed <= 0) return _artworkPixelBuckets.first;
  for (final bucket in _artworkPixelBuckets) {
    if (needed <= bucket) return bucket;
  }
  return _artworkPixelBuckets.last;
}

/// Normalizes remote artwork URLs and requests bounded thumbnails for large CDNs.
String? sizedArtworkUrl(String? raw, {int pixelSize = 200}) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.startsWith('data:')) return trimmed;
  var uri = Uri.tryParse(trimmed);
  if (uri == null || !['http', 'https'].contains(uri.scheme.toLowerCase())) {
    return trimmed;
  }
  final host = uri.host.toLowerCase();
  if (uri.scheme.toLowerCase() == 'http' && _supportsHttpsArtwork(host)) {
    uri = uri.replace(scheme: 'https');
  }
  if (pixelSize <= 0) return uri.toString();
  if (host == 'music.126.net' || host.endsWith('.music.126.net')) {
    return uri
        .replace(
          queryParameters: {
            ...uri.queryParameters,
            'param': '${pixelSize}y$pixelSize',
          },
        )
        .toString();
  }
  if ((host == 'hdslb.com' ||
          host.endsWith('.hdslb.com') ||
          host == 'biliimg.com' ||
          host.endsWith('.biliimg.com')) &&
      uri.path.startsWith('/bfs/')) {
    return _sizedBilibiliUrl(uri.toString(), pixelSize);
  }
  if (host == 'y.gtimg.cn' || host.endsWith('.gtimg.cn')) {
    return _sizedQqUrl(uri, pixelSize);
  }
  if (host == 'mzstatic.com' || host.endsWith('.mzstatic.com')) {
    return _sizedAppleUrl(uri, pixelSize);
  }
  if (host == 'douyinpic.com' || host.endsWith('.douyinpic.com')) {
    return _sizedSodaUrl(uri, pixelSize);
  }
  return uri.toString();
}

String _sizedBilibiliUrl(String url, int pixelSize) {
  final hashIndex = url.indexOf('#');
  final withoutFragment = hashIndex >= 0 ? url.substring(0, hashIndex) : url;
  final fragment = hashIndex >= 0 ? url.substring(hashIndex) : '';
  final queryIndex = withoutFragment.indexOf('?');
  final base = queryIndex >= 0
      ? withoutFragment.substring(0, queryIndex)
      : withoutFragment;
  final query = queryIndex >= 0 ? withoutFragment.substring(queryIndex) : '';
  final at = base.lastIndexOf('@');
  final clean = at >= 0 ? base.substring(0, at) : base;
  return '$clean@${pixelSize}w_${pixelSize}h_1c.webp$query$fragment';
}

String _sizedQqUrl(Uri uri, int pixelSize) {
  // QQ Music only serves a few fixed thumbnail widths (300/500/800).
  final qqSize = pixelSize <= 300
      ? 300
      : pixelSize <= 500
      ? 500
      : 800;
  final pattern = RegExp(r'R\d+x\d+M000');
  if (!pattern.hasMatch(uri.path)) return uri.toString();
  final path = uri.path.replaceFirst(pattern, 'R${qqSize}x${qqSize}M000');
  return uri.replace(path: path).toString();
}

String _sizedAppleUrl(Uri uri, int pixelSize) {
  final segments = uri.pathSegments;
  if (segments.isEmpty) return uri.toString();
  final last = segments.last;
  final match = RegExp(r'^(\d+)x(\d+)(\D.*)$').firstMatch(last);
  if (match == null) return uri.toString();
  final updated = '${pixelSize}x$pixelSize${match.group(3)}';
  if (updated == last) return uri.toString();
  return uri
      .replace(
        pathSegments: [...segments.sublist(0, segments.length - 1), updated],
      )
      .toString();
}

String _sizedSodaUrl(Uri uri, int pixelSize) {
  final pattern = RegExp(r'resize:\d+:\d+');
  final url = uri.toString();
  if (!pattern.hasMatch(url)) return url;
  return url.replaceFirst(pattern, 'resize:$pixelSize:$pixelSize');
}

Map<String, String> artworkRequestHeaders(String? url) {
  final host = url == null ? '' : (Uri.tryParse(url)?.host.toLowerCase() ?? '');
  return {
    'User-Agent': sourceUserAgent,
    if (isBilibiliImageHost(host))
      'Referer': 'https://www.bilibili.com/'
    else if (isNeteaseHost(host))
      'Referer': 'https://music.163.com/',
  };
}
