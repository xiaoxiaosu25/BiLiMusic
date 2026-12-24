import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../data/artwork_cache.dart';
import '../../data/artwork_url.dart';
import '../artwork_image.dart';
import '../theme.dart';

/// Pre-bakes a blurred cover backdrop into a tiny GPU-resident [ui.Image]
/// (64x64) so the playback page renders a soft static backdrop with zero
/// per-frame offscreen blur passes.
class _AmbientBackdropCache {
  static const int _basePx = 64;
  static const int _maxEntries = 6;
  static final Map<String, ui.Image> _cache = {};

  static ImageProvider? providerFor(String? url) {
    if (url == null || url.isEmpty) return null;
    try {
      final targetPixels = artworkTargetPixels(80, devicePixelRatio: 2.5);
      if (url.startsWith('data:image/')) {
        return ResizeImage.resizeIfNeeded(
          targetPixels,
          null,
          MemoryImage(dataArtworkBytes(url)),
        );
      }
      final displayUrl = sizedArtworkUrl(url, pixelSize: targetPixels) ?? url;
      return ResizeImage.resizeIfNeeded(
        targetPixels,
        null,
        ArtworkNetworkImage(
          displayUrl,
          headers: artworkRequestHeaders(displayUrl),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  static ui.Image? getCached(String url) {
    final existing = _cache.remove(url);
    if (existing == null) return null;
    _cache[url] = existing;
    return existing.clone();
  }

  static ui.Image bakeSync(String url, ui.Image source) {
    final cached = getCached(url);
    if (cached != null) return cached;

    final base = _bakeBase(source);
    _cache[url] = base;
    while (_cache.length > _maxEntries) {
      final oldestKey = _cache.keys.first;
      _cache.remove(oldestKey)?.dispose();
    }
    return base.clone();
  }

  static ui.Image _bakeBase(ui.Image source) {
    const dim = _basePx;
    const size = Size(dim * 1.0, dim * 1.0);
    const rect = Rect.fromLTWH(0, 0, dim * 1.0, dim * 1.0);
    final sourceSize = Size(source.width.toDouble(), source.height.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, sourceSize, size);
    final src = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & sourceSize,
    );
    final dst = Alignment.center.inscribe(fitted.destination, rect);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, rect);
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: 6.5,
        sigmaY: 6.5,
        tileMode: ui.TileMode.clamp,
      );
    canvas.drawImageRect(source, src, dst, paint);
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(dim, dim);
    } finally {
      picture.dispose();
    }
  }
}

class _BakedBackdropImage extends StatefulWidget {
  const _BakedBackdropImage({
    super.key,
    required this.image,
    required this.opacity,
  });

  final ui.Image image;
  final double opacity;

  @override
  State<_BakedBackdropImage> createState() => _BakedBackdropImageState();
}

class _BakedBackdropImageState extends State<_BakedBackdropImage> {
  late ui.Image _image;

  @override
  void initState() {
    super.initState();
    _image = widget.image.clone();
  }

  @override
  void didUpdateWidget(covariant _BakedBackdropImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.image, widget.image)) {
      _image.dispose();
      _image = widget.image.clone();
    }
  }

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: Transform.scale(
      scale: 1.24,
      child: RawImage(
        image: _image,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        opacity: AlwaysStoppedAnimation<double>(widget.opacity),
      ),
    ),
  );
}

class FluidAmbientBackground extends StatefulWidget {
  const FluidAmbientBackground({
    super.key,
    required this.app,
    required this.artwork,
    this.immersive = false,
    this.mobile = false,
  });

  final AppState app;
  final String? artwork;
  final bool immersive;
  final bool mobile;

  @override
  State<FluidAmbientBackground> createState() => _FluidAmbientBackgroundState();
}

class _FluidAmbientBackgroundState extends State<FluidAmbientBackground> {
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  String? _requestedUrl;
  String? _backdropUrl;
  ui.Image? _backdrop;

  void _clearStream() {
    if (_imageStream != null && _imageListener != null) {
      _imageStream!.removeListener(_imageListener!);
    }
    _imageStream = null;
    _imageListener = null;
  }

  void _replaceBackdrop(String? url, ui.Image? next) {
    final prev = _backdrop;
    _backdrop = next;
    _backdropUrl = url;
    prev?.dispose();
  }

  void _resolveArtwork(String? url, {required bool allowSetState}) {
    final normalized = (url == null || url.isEmpty) ? null : url;
    if (normalized == _requestedUrl) return;
    _requestedUrl = normalized;
    _clearStream();

    if (normalized == null) {
      _replaceBackdrop(null, null);
      if (allowSetState && mounted) setState(() {});
      return;
    }

    final cached = _AmbientBackdropCache.getCached(normalized);
    if (cached != null) {
      _replaceBackdrop(normalized, cached);
      if (allowSetState && mounted) setState(() {});
      return;
    }

    final provider = _AmbientBackdropCache.providerFor(normalized);
    if (provider == null) {
      _replaceBackdrop(null, null);
      if (allowSetState && mounted) setState(() {});
      return;
    }

    var resolvingSync = true;
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (ImageInfo info, bool syncCall) {
        try {
          if (!mounted || _requestedUrl != normalized) return;
          final baked = _AmbientBackdropCache.bakeSync(normalized, info.image);
          _replaceBackdrop(normalized, baked);
          if ((!syncCall || allowSetState) && mounted) {
            setState(() {});
          }
        } finally {
          info.dispose();
        }
      },
      onError: (Object _, StackTrace? _) {
        if (!mounted || _requestedUrl != normalized) return;
        _replaceBackdrop(null, null);
        if ((!resolvingSync || allowSetState) && mounted) setState(() {});
      },
    );
    _imageStream = stream;
    _imageListener = listener;
    try {
      stream.addListener(listener);
    } finally {
      resolvingSync = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _resolveArtwork(widget.artwork, allowSetState: false);
  }

  @override
  void didUpdateWidget(covariant FluidAmbientBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artwork != widget.artwork) {
      _resolveArtwork(widget.artwork, allowSetState: false);
    }
  }

  @override
  void dispose() {
    _clearStream();
    _replaceBackdrop(null, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final baseOpacity = isDark ? 0.30 : 0.20;
    final backdrop = _backdrop;

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: context.musicBackground),
        if (widget.artwork != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 500),
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    fit: StackFit.expand,
                    children: [...previousChildren, ?currentChild],
                  ),
                  child: backdrop == null
                      ? const SizedBox.expand(key: ValueKey('empty'))
                      : _BakedBackdropImage(
                          key: ValueKey(_backdropUrl),
                          image: backdrop,
                          opacity: baseOpacity,
                        ),
                ),
              ),
            ),
          ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: widget.immersive
                    ? const Alignment(-0.25, -0.35)
                    : const Alignment(0, -0.35),
                radius: 1.18,
                colors: [
                  colors.secondary.withValues(
                    alpha: isDark
                        ? (widget.immersive ? 0.20 : 0.15)
                        : (widget.immersive ? 0.12 : 0.09),
                  ),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: widget.mobile
                    ? [
                        context.musicBackground.withValues(
                          alpha: isDark
                              ? (widget.immersive ? 0.32 : 0.36)
                              : (widget.immersive ? 0.48 : 0.54),
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark
                              ? (widget.immersive ? 0.20 : 0.18)
                              : (widget.immersive ? 0.34 : 0.32),
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.72 : 0.78,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.94 : 0.96,
                        ),
                      ]
                    : [
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.34 : 0.42,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.24 : 0.34,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.50 : 0.58,
                        ),
                        context.musicBackground.withValues(
                          alpha: isDark ? 0.86 : 0.88,
                        ),
                      ],
                stops: const [0, 0.35, 0.74, 1],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
