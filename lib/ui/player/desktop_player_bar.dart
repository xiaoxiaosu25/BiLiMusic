import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../app_state.dart';
import '../actions.dart';
import '../desktop_player_layout.dart';
import '../theme.dart';
import '../widgets.dart';
import 'playback_action_controls.dart';
import 'playback_controls.dart';
import 'playback_seekbar.dart';

class DesktopPlayerBar extends StatelessWidget {
  const DesktopPlayerBar({
    super.key,
    required this.app,
    required this.actions,
    required this.onQueue,
    this.queueOpen = false,
    this.onSearch,
    this.onLyrics,
    this.onPlaying,
    this.immersive = false,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final bool queueOpen;
  final VoidCallback? onSearch;
  final VoidCallback? onLyrics;
  final VoidCallback? onPlaying;
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    final controls = PlaybackActionControls(
      app: app,
      actions: actions,
      onQueue: onQueue,
      onLyrics: onLyrics,
      immersive: immersive,
    );
    final player = app.playback;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final empty =
        player.committed == null &&
        player.queue.items.isEmpty &&
        !player.preparing;
    final flat = !immersive && app.bottomStyle == 'bar';
    final narrowScreen = isCompactScreen(context);
    final radius = BorderRadius.circular(flat ? 0 : 16);
    final height = flat || (immersive && narrowScreen) ? 104.0 : 88.0;
    final transportSize = immersive && !narrowScreen ? 48.0 : 44.0;
    final seekPreviewBottom =
        (height + transportSize + DesktopPlaybackSlider.height) / 2 + 6;
    final artwork = player.artwork;
    return DecoratedBox(
      key: const ValueKey('desktop-playback-controls'),
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: flat
            ? const []
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: theme.brightness == Brightness.dark ? .24 : .08,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
      ),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: colors.outline),
        ),
        clipBehavior: immersive ? Clip.antiAlias : Clip.none,
        child: SizedBox(
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              if (!immersive && artwork != null)
                IgnorePointer(
                  child: ClipRRect(
                    borderRadius: radius,
                    child: Stack(
                      children: [
                        Positioned(
                          top: -74,
                          bottom: -74,
                          left: 0,
                          width: 260,
                          child: AnimatedOpacity(
                            opacity: theme.brightness == Brightness.dark
                                ? player.playing
                                      ? .50
                                      : .24
                                : player.playing
                                ? .34
                                : .16,
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 800),
                            // Blur paints beyond its layout bounds. Cache the
                            // masked result in a small RepaintBoundary so bar
                            // rebuilds never re-run the blur filter.
                            child: RepaintBoundary(
                              child: ClipRect(
                                child: ShaderMask(
                                  blendMode: BlendMode.dstIn,
                                  shaderCallback: (rect) =>
                                      const LinearGradient(
                                        colors: [
                                          Colors.white,
                                          Color(0x40FFFFFF),
                                          Colors.transparent,
                                        ],
                                        stops: [0, .24, 1],
                                      ).createShader(rect),
                                  child: FittedBox(
                                    fit: BoxFit.cover,
                                    child: ImageFiltered(
                                      imageFilter: ui.ImageFilter.blur(
                                        sigmaX: 9,
                                        sigmaY: 9,
                                        tileMode: ui.TileMode.clamp,
                                      ),
                                      child: Artwork(
                                        artwork,
                                        key: ValueKey(artwork),
                                        size: 80,
                                        radius: 0,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: immersive
                      ? (narrowScreen ? 12 : 20)
                      : MediaQuery.sizeOf(context).width <= 1050
                      ? 16
                      : 24,
                  vertical: 0,
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final layout = DesktopPlayerLayout(
                      width: constraints.maxWidth,
                      immersive: immersive,
                      touch: narrowScreen,
                      hasComments: player.committed?.entry != null,
                      playSize: transportSize,
                    );
                    final toolSize = layout.iconSize;
                    final transport = PlaybackTransport(
                      app: app,
                      size: transportSize,
                      buttonSize: layout.transportButtonSize,
                      gap: layout.transportGap,
                    );
                    final volume = controls.volume(
                      context,
                      slide: layout.volumeSlider,
                      width: layout.volumeWidth,
                      iconSize: toolSize,
                    );
                    final queueLabel = queueOpen ? '关闭播放队列' : '打开播放队列';
                    final queue = IconButton(
                      tooltip: queueLabel,
                      style: playerIconStyle(
                        context,
                        size: toolSize,
                        selected: queueOpen,
                      ),
                      onPressed: onQueue,
                      isSelected: queueOpen,
                      icon: Icon(
                        PhosphorIconsRegular.queue,
                        semanticLabel: queueLabel,
                        size: 20,
                        color: queueOpen ? colors.secondary : null,
                      ),
                    );
                    final lyrics = IconButton(
                      tooltip: immersive ? '退出沉浸歌词' : '沉浸歌词',
                      style: playerIconStyle(context, size: toolSize),
                      onPressed: empty ? null : onLyrics,
                      icon: Text(
                        '词',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: immersive
                              ? colors.secondary
                              : empty
                              ? colors.onSurface.withValues(alpha: .38)
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    );
                    final favorite = controls.favorite(context, size: toolSize);
                    final options = controls.options(
                      context,
                      extras: layout.extras,
                      volumeSlider: layout.volumeSlider,
                      size: toolSize,
                      showVolume: layout.volume,
                      showQueue: layout.queue,
                      showFavorite: layout.favorite,
                      showComments: layout.comments,
                    );
                    final extraControls = [
                      controls.rate(size: toolSize),
                      IconButton(
                        tooltip: player.sleep.active
                            ? '睡眠定时 · ${PlaybackActionControls.sleepStatusShort(app)}'
                            : '睡眠定时',
                        style: playerIconStyle(context, size: toolSize),
                        onPressed: actions.sleep,
                        icon: Icon(
                          player.sleep.active
                              ? PhosphorIconsFill.moon
                              : PhosphorIconsRegular.moon,
                          size: 19,
                          color: player.sleep.active ? colors.secondary : null,
                        ),
                      ),
                    ];
                    if (immersive) {
                      return Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          MusicSeekbar(
                            app: app,
                            inline: true,
                            wideLabels: true,
                          ),
                          Transform.translate(
                            offset: const Offset(0, -3),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      PlaybackModeButton(app: app),
                                      if (layout.volume) volume,
                                      if (layout.extras) ...extraControls,
                                    ],
                                  ),
                                ),
                                transport,
                                Expanded(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      if (layout.queue) queue,
                                      if (layout.favorite) favorite,
                                      if (layout.comments)
                                        controls.comments(
                                          context,
                                          size: toolSize,
                                        ),
                                      lyrics,
                                      options,
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: empty
                              ? _playerEntry(
                                  context,
                                  tooltip: '搜索音乐',
                                  onPressed: onSearch,
                                  child: const Row(
                                    children: [
                                      SizedBox.square(
                                        dimension: 44,
                                        child: Icon(
                                          PhosphorIconsRegular.headphones,
                                          size: 22,
                                        ),
                                      ),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '选择一首音乐，开始聆听',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : Row(
                                  children: [
                                    Expanded(child: _nowPlaying(context)),
                                    if (layout.favorite) favorite,
                                  ],
                                ),
                        ),
                        SizedBox(width: layout.gap),
                        SizedBox(
                          width: layout.centerWidth,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    PlaybackModeButton(app: app),
                                    SizedBox(width: layout.transportGap),
                                    transport,
                                    SizedBox(
                                      width:
                                          layout.transportButtonSize +
                                          layout.transportGap,
                                    ),
                                  ],
                                ),
                              ),
                              MusicSeekbar(
                                app: app,
                                inline: true,
                                previewBottom: seekPreviewBottom,
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: layout.gap),
                        Expanded(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (layout.volume) volume,
                              if (layout.extras) ...extraControls,
                              if (layout.comments)
                                controls.comments(context, size: toolSize),
                              if (layout.queue) queue,
                              options,
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _nowPlaying(BuildContext context) {
    final player = app.playback;
    final theme = Theme.of(context);
    return _playerEntry(
      context,
      tooltip: '打开正在播放',
      onPressed: onPlaying ?? () => app.navigate(AppPage.player),
      child: Row(
        children: [
          Artwork(
            player.artwork,
            key: playingArtworkKey(app),
            size: MediaQuery.sizeOf(context).width <= 1050 ? 40 : 48,
            gaplessPlayback: true,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) => Text(
                    player.title,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: DefaultTextStyle.of(context).style.color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  player.artists.isNotEmpty
                      ? player.artists.join(' / ')
                      : player.committed?.entry?.uploader ?? '—',
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Color.lerp(
                      theme.colorScheme.onSurfaceVariant,
                      theme.colorScheme.onSurface,
                      .2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _playerEntry(
    BuildContext context, {
    required String tooltip,
    required VoidCallback? onPressed,
    required Widget child,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: TextButton(
        onPressed: onPressed,
        style:
            desktopControlFeedback(
              context,
              desktopButtonStyle(context),
              fillOnInteraction: false,
            ).copyWith(
              alignment: AlignmentDirectional.centerStart,
              padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              mouseCursor: WidgetStateMouseCursor.clickable,
              foregroundColor: WidgetStateProperty.fromMap({
                WidgetState.disabled: null,
                WidgetState.pressed: Color.lerp(
                  colors.secondary,
                  colors.onSurface,
                  .25,
                ),
                WidgetState.hovered: colors.secondary,
                WidgetState.any: colors.onSurface,
              }),
            ),
        child: child,
      ),
    );
  }
}
