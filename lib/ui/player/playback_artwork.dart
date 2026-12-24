import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../app_state.dart';
import '../../platform/pcm.dart';
import '../theme.dart';
import '../widgets.dart';
import 'playback_controls.dart';

part 'spectrum_painter.dart';
part 'vinyl_painters.dart';

class PlaybackArtwork extends StatefulWidget {
  const PlaybackArtwork({
    super.key,
    required this.app,
    this.maximum = 360,
    this.allowTapSwitch = true,
    this.allowSpectrum = true,
    this.showStyleChip = false,
  });
  final AppState app;
  final double maximum;
  final bool allowTapSwitch;
  final bool allowSpectrum;
  final bool showStyleChip;
  @override
  State<PlaybackArtwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<PlaybackArtwork>
    with TickerProviderStateMixin {
  static const _styleNames = {
    'record': '唱片',
    'square': '方形封面',
    'circle': '圆形封面',
    'wave': '音波',
    'halo': '音环',
  };
  static const _modes = ['record', 'square', 'circle', 'wave', 'halo'];

  late final AnimationController rotation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );
  late final AnimationController _visualizer = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  )..addListener(_checkSpectrumDecay);
  late final AnimationController _styleToast = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  );
  late Listenable _spectrumRepaint = Listenable.merge([
    widget.app.pcm,
    _visualizer,
  ]);
  final List<double> _smoothedLevels = List<double>.filled(48, 0.04);
  Animation<double>? _routeAnimation;
  bool _wantsRotation = false;
  bool _wantsVisualizer = false;
  bool _lastPlaying = false;
  String _lastStyle = 'record';
  String? _toastLabel;

  bool get _nativePcmAllowed => widget.allowSpectrum && Platform.isWindows;
  bool get _routeSettled =>
      _routeAnimation == null ||
      _routeAnimation!.status == AnimationStatus.completed;

  void _syncAnimations() {
    if (_wantsRotation && _routeSettled) {
      if (!rotation.isAnimating) rotation.repeat();
    } else {
      rotation.stop(canceled: false);
    }
    if (_wantsVisualizer && _routeSettled) {
      if (!_visualizer.isAnimating) _visualizer.repeat();
    } else {
      _visualizer.stop(canceled: false);
    }
  }

  void _onRouteStatusChanged(AnimationStatus _) => _syncAnimations();

  void _checkSpectrumDecay() {
    if (_lastPlaying || !['wave', 'halo'].contains(_lastStyle)) return;
    if (_smoothedLevels.every((v) => v <= 0.045)) {
      _smoothedLevels.fillRange(0, _smoothedLevels.length, 0.04);
      _wantsVisualizer = false;
      _visualizer.stop(canceled: false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextRoute = ModalRoute.of(context)?.animation;
    if (_routeAnimation != nextRoute) {
      _routeAnimation?.removeStatusListener(_onRouteStatusChanged);
      _routeAnimation = nextRoute;
      _routeAnimation?.addStatusListener(_onRouteStatusChanged);
      _syncAnimations();
    }
    widget.app.setPcmView(
      this,
      _nativePcmAllowed && TickerMode.valuesOf(context).enabled,
    );
  }

  @override
  void didUpdateWidget(covariant PlaybackArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != widget.app) {
      oldWidget.app.setPcmView(this, false);
      _spectrumRepaint = Listenable.merge([widget.app.pcm, _visualizer]);
    }
    widget.app.setPcmView(
      this,
      _nativePcmAllowed && TickerMode.valuesOf(context).enabled,
    );
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatusChanged);
    widget.app.setPcmView(this, false);
    _visualizer.removeListener(_checkSpectrumDecay);
    rotation.dispose();
    _visualizer.dispose();
    _styleToast.dispose();
    super.dispose();
  }

  void _cycleStyle(String current) {
    final next = _modes[(_modes.indexOf(current) + 1) % _modes.length];
    mobileHapticSelection();
    widget.app.switchArtworkStyle(next);
    final label = _styleNames[next] ?? next;
    setState(
      () => _toastLabel = widget.app.hasTemporaryArtworkStyle
          ? '$label · 临时'
          : label,
    );
    _styleToast.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final rawStyle = app.currentArtworkStyle;
    final style = _modes.contains(rawStyle) ? rawStyle : 'record';
    final defaultStyle = AppState.normalizeArtworkStyle(app.artworkStyle);
    final temporary = app.hasTemporaryArtworkStyle;
    final playing = app.playback.playing;
    final tickerOn = TickerMode.valuesOf(context).enabled;
    final dpr = MediaQuery.devicePixelRatioOf(context);

    _lastPlaying = playing;
    _lastStyle = style;
    final spectrumStyle = ['wave', 'halo'].contains(style);
    final needsDecay =
        !playing && spectrumStyle && _smoothedLevels.any((v) => v > 0.045);
    _wantsRotation =
        playing && ['record', 'circle', 'halo'].contains(style) && tickerOn;
    _wantsVisualizer =
        (playing && ['wave', 'halo', 'circle'].contains(style) || needsDecay) &&
        tickerOn &&
        widget.allowSpectrum;
    if (!_wantsVisualizer && !playing && spectrumStyle) {
      _smoothedLevels.fillRange(0, _smoothedLevels.length, 0.04);
    }
    _syncAnimations();

    final next = _modes[(_modes.indexOf(style) + 1) % _modes.length];
    final artworkUrl = app.playback.artwork;

    return LayoutBuilder(
      builder: (context, constraints) {
        final chipReserve = widget.showStyleChip && widget.allowTapSwitch
            ? 44.0
            : 0.0;
        final availableHeight = math.max(
          0.0,
          constraints.maxHeight - chipReserve,
        );
        final size = math
            .min(
              widget.maximum,
              math.min(
                constraints.maxWidth * (widget.allowTapSwitch ? 0.86 : 0.94),
                availableHeight,
              ),
            )
            .clamp(0.0, 460.0)
            .toDouble();

        Widget visual;
        if (style == 'record') {
          final discSize = size * 0.94;
          final labelSize = discSize * 0.48;
          final vinylCacheWidth = (discSize * 1.06 * dpr).round().clamp(
            256,
            768,
          );
          final disc = RepaintBoundary(
            child: SizedBox(
              width: discSize,
              height: discSize,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: ClipOval(
                      child: Transform.scale(
                        scale: 1.06,
                        child: Image.asset(
                          'assets/vinyl-black-red.webp',
                          fit: BoxFit.contain,
                          cacheWidth: vinylCacheWidth,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        painter: _VinylGroovesPainter(isDark: isDark),
                      ),
                    ),
                  ),
                  if (labelSize > 6) _VinylLabel(size: labelSize),
                ],
              ),
            ),
          );
          final shadowSpread = playing ? 36.0 : 22.0;
          final shadowDim = discSize + shadowSpread * 2;
          visual = SizedBox.square(
            dimension: size,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Positioned(
                  top: (size - shadowDim) / 2 + (playing ? 16 : 10),
                  left: (size - shadowDim) / 2,
                  width: shadowDim,
                  height: shadowDim,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            Colors.black.withValues(
                              alpha: playing ? 0.36 : 0.22,
                            ),
                            Colors.black.withValues(
                              alpha: playing ? 0.20 : 0.11,
                            ),
                            Colors.transparent,
                          ],
                          stops: const [0.58, 0.78, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: discSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      RepaintBoundary(
                        child: AnimatedBuilder(
                          animation: rotation,
                          child: disc,
                          builder: (_, child) => Transform.rotate(
                            angle: rotation.value * math.pi * 2,
                            child: child,
                          ),
                        ),
                      ),
                      // Stationary vinyl sheen + rim highlight keep the black
                      // disc crisp on dark themes and make spin unmistakable.
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: _VinylSheenPainter(isDark: isDark),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (size >= 110)
                  Positioned(
                    top: -size * 0.03,
                    right: size * 0.01,
                    child: IgnorePointer(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: playing ? 1.0 : 0.0),
                        duration: const Duration(milliseconds: 420),
                        curve: Curves.easeOutBack,
                        builder: (_, engaged, _) => CustomPaint(
                          size: Size(size * 0.34, size * 0.48),
                          painter: _VinylTonearmPainter(
                            engaged: engaged,
                            metallic: isDark
                                ? const Color(0xFFE3DDD4)
                                : const Color(0xFF524D48),
                            accent: colors.secondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        } else if (['wave', 'halo'].contains(style)) {
          final isHalo = style == 'halo';
          final centerSize = size * 0.48;
          visual = RepaintBoundary(
            child: SizedBox.square(
              dimension: size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        painter: _SpectrumPainter(
                          repaint: _spectrumRepaint,
                          pcm: app.pcm,
                          pulse: _visualizer,
                          smoothed: _smoothedLevels,
                          halo: isHalo,
                          playing: playing,
                          useNativePcm: _nativePcmAllowed,
                          rate: app.playback.rate,
                          volume: app.playback.volume,
                          positionMs: () =>
                              app.playback.position.inMilliseconds,
                          primaryColor: colors.secondary,
                          secondaryColor: colors.onSurface.withValues(
                            alpha: isDark ? 0.85 : 0.72,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (isHalo && size > 0) ...[
                    IgnorePointer(
                      child: SizedBox.square(
                        dimension: centerSize + (playing ? 44 : 24),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                colors.secondary.withValues(
                                  alpha: playing ? 0.26 : 0.10,
                                ),
                                Colors.transparent,
                              ],
                              stops: const [0.55, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                    RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: rotation,
                        builder: (_, child) => Transform.rotate(
                          angle: rotation.value * math.pi * 2,
                          child: child,
                        ),
                        child: RepaintBoundary(
                          child: artworkUrl != null && artworkUrl.isNotEmpty
                              ? Artwork(
                                  artworkUrl,
                                  key: playingArtworkKey(app),
                                  size: centerSize,
                                  radius: centerSize / 2,
                                  label: '正在播放的歌曲封面',
                                  gaplessPlayback: true,
                                )
                              : _VinylLabel(size: centerSize),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        } else if (style == 'circle') {
          final artDim = size * 0.90;
          final shadowDim = artDim + (playing ? 56.0 : 34.0);
          visual = SizedBox.square(
            dimension: size,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _visualizer,
                    child: Container(
                      width: artDim + 18,
                      height: artDim + 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colors.secondary.withValues(
                            alpha: playing ? 0.28 : 0.08,
                          ),
                          width: 1.5,
                        ),
                        gradient: RadialGradient(
                          colors: [
                            colors.secondary.withValues(
                              alpha: playing ? 0.14 : 0.03,
                            ),
                            Colors.transparent,
                          ],
                          stops: const [0.72, 1.0],
                        ),
                      ),
                    ),
                    builder: (_, child) {
                      final wave = playing
                          ? (0.5 +
                                0.5 * math.sin(_visualizer.value * math.pi * 6))
                          : 0.0;
                      return Transform.scale(
                        scale: 0.97 + wave * 0.05,
                        child: child,
                      );
                    },
                  ),
                ),
                Positioned(
                  top: (size - shadowDim) / 2 + (playing ? 14 : 8),
                  left: (size - shadowDim) / 2,
                  width: shadowDim,
                  height: shadowDim,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            Colors.black.withValues(
                              alpha: playing ? 0.26 : 0.16,
                            ),
                            Colors.transparent,
                          ],
                          stops: const [0.58, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: rotation,
                    builder: (_, child) => Transform.rotate(
                      angle: rotation.value * math.pi * 2,
                      child: child,
                    ),
                    child: RepaintBoundary(
                      child: Artwork(
                        artworkUrl,
                        size: artDim,
                        radius: artDim / 2,
                        label: '正在播放的歌曲封面',
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        } else {
          visual = AnimatedScale(
            scale: playing ? 1.0 : 0.88,
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutBack,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: playing ? 0.32 : 0.16,
                    ),
                    blurRadius: playing ? 38 : 18,
                    offset: Offset(0, playing ? 18 : 8),
                  ),
                  BoxShadow(
                    color: colors.secondary.withValues(
                      alpha: playing ? 0.18 : 0.04,
                    ),
                    blurRadius: playing ? 44 : 16,
                    spreadRadius: playing ? 2 : 0,
                  ),
                ],
              ),
              child: Artwork(
                artworkUrl,
                size: size,
                radius: 18,
                label: '正在播放的歌曲封面',
                gaplessPlayback: true,
              ),
            ),
          );
        }

        final visualKey = ['record', 'wave'].contains(style)
            ? ValueKey<Object?>(style)
            : ValueKey<Object?>((style, artworkUrl));

        final animatedVisual = AnimatedSwitcher(
          duration: const Duration(milliseconds: 360),
          switchInCurve: Curves.linear,
          switchOutCurve: Curves.linear,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: const Interval(0.0, 0.78, curve: Curves.easeOut),
            ),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.86, end: 1.0).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
              ),
              child: child,
            ),
          ),
          child: KeyedSubtree(key: visualKey, child: visual),
        );

        final switchable = widget.allowTapSwitch
            ? Semantics(
                button: true,
                label: temporary
                    ? '封面样式：${_styleNames[style]}（临时，默认：${_styleNames[defaultStyle]}），点击切换为${_styleNames[next]}'
                    : '封面样式：${_styleNames[style]}，点击切换为${_styleNames[next]}',
                child: InkWell(
                  key: const ValueKey('playing-artwork-switch'),
                  borderRadius: BorderRadius.circular(
                    style == 'square' ? 18 : size / 2,
                  ),
                  splashColor: colors.secondary.withValues(alpha: 0.12),
                  highlightColor: Colors.transparent,
                  onTap: () => _cycleStyle(style),
                  child: animatedVisual,
                ),
              )
            : Semantics(image: true, label: '正在播放的歌曲封面', child: animatedVisual);

        final stage = Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            switchable,
            if (_nativePcmAllowed && ['wave', 'halo'].contains(style))
              Positioned(
                bottom: 6,
                left: 8,
                right: 8,
                child: ListenableBuilder(
                  listenable: app.pcm,
                  builder: (context, _) {
                    final error = app.pcm.error;
                    if (error == null) return const SizedBox.shrink();
                    return Center(
                      child: Material(
                        color: colors.surfaceContainerHigh.withValues(
                          alpha: 0.90,
                        ),
                        shape: StadiumBorder(
                          side: BorderSide(color: colors.outlineVariant),
                        ),
                        child: TextButton(
                          key: const ValueKey('pcm-error-retry'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                          ),
                          onPressed: app.retryPcm,
                          child: Text(
                            '$error · 重试',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (_toastLabel != null)
              Positioned(
                bottom: 8,
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _styleToast,
                    builder: (context, child) {
                      final t = _styleToast.value;
                      final double opacity;
                      if (t <= 0 || t >= 1) {
                        opacity = 0;
                      } else if (t < 0.14) {
                        opacity = t / 0.14;
                      } else if (t > 0.76) {
                        opacity = (1 - t) / 0.24;
                      } else {
                        opacity = 1;
                      }
                      if (opacity <= 0.01) return const SizedBox.shrink();
                      return Opacity(
                        opacity: opacity.clamp(0.0, 1.0),
                        child: child,
                      );
                    },
                    child: Container(
                      key: const ValueKey('artwork-style-toast'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: colors.inverseSurface.withValues(alpha: 0.86),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _toastLabel!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onInverseSurface,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );

        if (!widget.showStyleChip || !widget.allowTapSwitch) {
          return stage;
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            stage,
            const SizedBox(height: 12),
            Tooltip(
              message: temporary
                  ? '临时样式，默认：${_styleNames[defaultStyle]}；点击切换为${_styleNames[next]}'
                  : '点击切换为${_styleNames[next]}',
              child: Material(
                color: context.musicSoftSurface.withValues(alpha: 0.72),
                shape: StadiumBorder(
                  side: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.75),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('playing-artwork-style-chip'),
                  onTap: () => _cycleStyle(style),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          switch (style) {
                            'record' => PhosphorIconsRegular.vinylRecord,
                            'wave' => PhosphorIconsRegular.waveform,
                            'halo' => PhosphorIconsRegular.disc,
                            'circle' => PhosphorIconsRegular.circle,
                            _ => PhosphorIconsRegular.square,
                          },
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          temporary
                              ? '${_styleNames[style] ?? '唱片'} · 临时'
                              : _styleNames[style] ?? '唱片',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: temporary
                                ? colors.secondary
                                : colors.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
