import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_lyrics/studio_lyrics.dart';

import '../../app_state.dart';
import '../actions.dart';
import '../lyrics_pane.dart';
import '../playback_dialogs.dart';
import '../theme.dart';
import 'bottom_player.dart';
import 'mobile_playing_stage.dart';
import 'playback_action_controls.dart';
import 'playback_artwork.dart';
import 'playback_backdrop.dart';
import 'playback_controls.dart';
import 'playback_seekbar.dart';

class PlayingPage extends StatelessWidget {
  const PlayingPage({
    super.key,
    required this.app,
    required this.actions,
    required this.onQueue,
    this.onClose,
    this.onLyrics,
    this.windowControls,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final VoidCallback? onClose;
  final VoidCallback? onLyrics;
  final Widget? windowControls;
  Widget _controls(BuildContext context) {
    final player = app.playback;
    final entry = player.committed?.entry;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MusicSeekbar(app: app, labels: true),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            PlaybackModeButton(app: app),
            IconButton(
              tooltip: '上一首',
              onPressed: player.previous,
              icon: const Icon(PhosphorIconsFill.skipBack, size: 28),
            ),
            const SizedBox(width: 12),
            PlayButton(app: app, size: 64),
            const SizedBox(width: 12),
            IconButton(
              tooltip: '下一首',
              onPressed: player.next,
              icon: const Icon(PhosphorIconsFill.skipForward, size: 28),
            ),
            IconButton(
              tooltip: entry != null && app.library.isSourceFavorite(entry.ref)
                  ? '取消收藏'
                  : '收藏歌曲',
              onPressed: entry == null
                  ? null
                  : () => actions.perform(() => app.toggleFavorite(entry)),
              icon: Icon(
                entry != null && app.library.isSourceFavorite(entry.ref)
                    ? PhosphorIconsFill.heart
                    : PhosphorIconsRegular.heart,
                color: entry != null && app.library.isSourceFavorite(entry.ref)
                    ? Theme.of(context).colorScheme.secondary
                    : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            IconButton(
              tooltip: '后退 10 秒',
              onPressed: () =>
                  player.seek(player.position - const Duration(seconds: 10)),
              icon: const Icon(PhosphorIconsRegular.rewind, size: 20),
            ),
            IconButton(
              tooltip: '前进 10 秒',
              onPressed: () =>
                  player.seek(player.position + const Duration(seconds: 10)),
              icon: const Icon(PhosphorIconsRegular.fastForward, size: 20),
            ),
            TextButton(
              onPressed: actions.quality,
              child: Text(player.committed?.track?.label ?? '音质'),
            ),
            IconButton(
              tooltip: '睡眠定时',
              onPressed: actions.sleep,
              icon: Icon(
                PhosphorIconsRegular.moon,
                color: player.sleep.active
                    ? Theme.of(context).colorScheme.secondary
                    : null,
              ),
            ),
            IconButton(
              tooltip: '播放队列',
              onPressed: onQueue,
              icon: const Icon(PhosphorIconsRegular.queue),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!app.immersive || isCompactScreen(context)) {
      return _NormalPlayingStage(
        app: app,
        actions: actions,
        onQueue: onQueue,
        onClose: onClose,
        onLyrics: onLyrics,
        windowControls: windowControls,
      );
    }
    final player = app.playback;
    final entry = player.committed?.entry;
    final width = MediaQuery.sizeOf(context).width;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: app.immersive ? '退出沉浸歌词' : '返回浏览',
                autofocus: onClose != null,
                onPressed:
                    onClose ??
                    () {
                      if (app.immersive) {
                        app.immersive = false;
                        app.changed();
                      } else {
                        app.back();
                      }
                    },
                icon: const Icon(PhosphorIconsRegular.caretDown),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  app.immersive ? player.title : '正在播放',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '选择歌词',
                onPressed: actions.lyrics,
                icon: const Icon(PhosphorIconsRegular.textAlignLeft),
              ),
              IconButton(
                tooltip: app.immersive ? '回到封面' : '沉浸歌词',
                onPressed:
                    onLyrics ??
                    () {
                      app.immersive = !app.immersive;
                      app.changed();
                    },
                icon: Icon(
                  app.immersive
                      ? PhosphorIconsRegular.disc
                      : PhosphorIconsRegular.textAlignLeft,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: width < 760 ? 24 : 48),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final twoColumns = constraints.maxWidth >= 750;
                final artwork = Center(
                  child: PlaybackArtwork(
                    app: app,
                    maximum: math.min(360, constraints.maxHeight * 0.75),
                  ),
                );
                final details = Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      player.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontSize: 32),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      player.artists.isNotEmpty
                          ? player.artists.join(' / ')
                          : entry?.uploader ?? '从搜索、发现或歌库选择歌曲',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    if (entry != null)
                      TextButton.icon(
                        onPressed: () => actions.actSource('parts', entry),
                        icon: const Icon(
                          PhosphorIconsRegular.playCircle,
                          size: 18,
                        ),
                        label: const Text('B站来源与分 P'),
                      ),
                    const SizedBox(height: 24),
                    if (app.lyricLines.isNotEmpty)
                      ListenableBuilder(
                        listenable: Listenable.merge([
                          player.progress,
                          app.lyricsView,
                        ]),
                        builder: (context, _) {
                          final index = activeLyricLine(
                            app.lyricLines,
                            player.position,
                            app.lyricsOffset,
                          );
                          return index < 0
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Text(
                                    app.lyricLines[index].text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyLarge,
                                  ),
                                );
                        },
                      ),
                    _controls(context),
                  ],
                );
                if (app.immersive) {
                  final pane = LyricsPane(app: app, onChoose: actions.lyrics);
                  if (twoColumns) {
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1280),
                        child: Row(
                          children: [
                            Expanded(flex: 4, child: artwork),
                            const SizedBox(width: 64),
                            Expanded(flex: 6, child: pane),
                          ],
                        ),
                      ),
                    );
                  }
                  return pane;
                }
                if (twoColumns) {
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Row(
                        children: [
                          Expanded(child: artwork),
                          const SizedBox(width: 64),
                          Expanded(
                            child: SingleChildScrollView(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 24,
                                ),
                                child: details,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return SingleChildScrollView(
                  child: Column(
                    children: [
                      SizedBox(
                        height: math.min(320, constraints.maxHeight * 0.5),
                        child: artwork,
                      ),
                      const SizedBox(height: 24),
                      details,
                      const SizedBox(height: 24),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
        if (app.immersive)
          Padding(
            padding: EdgeInsets.fromLTRB(
              width < 760 ? 0 : 32,
              0,
              width < 760 ? 0 : 32,
              width < 760 ? 0 : 16,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: BottomPlayer(
                app: app,
                actions: actions,
                onQueue: onQueue,
                mobile: width < 760,
              ),
            ),
          ),
      ],
    );
  }
}

class _NormalPlayingStage extends StatelessWidget {
  const _NormalPlayingStage({
    required this.app,
    required this.actions,
    required this.onQueue,
    this.onClose,
    this.onLyrics,
    this.windowControls,
  });
  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final VoidCallback? onClose;
  final VoidCallback? onLyrics;
  final Widget? windowControls;

  @override
  Widget build(BuildContext context) {
    final player = app.playback;
    final theme = Theme.of(context);
    final controls = PlaybackActionControls(
      app: app,
      actions: actions,
      onQueue: onQueue,
      onLyrics: onLyrics,
    );
    final lyrics =
        onLyrics ??
        () {
          app.immersive = true;
          app.changed();
        };
    return LayoutBuilder(
      builder: (context, viewport) {
        final compact = isCompactScreen(context);
        final useMobileStage =
            compact || (!isDesktopPlatform && viewport.maxHeight <= 520);
        final short = viewport.maxHeight <= 660;
        final spacing = short ? 8.0 : 24.0;
        final entry = player.committed?.entry;
        final status = player.preparing
            ? '正在准备'
            : player.buffering
            ? '正在缓冲'
            : player.playing
            ? '正在播放'
            : player.hasActiveAudio
            ? '已暂停'
            : '已停止';
        if (useMobileStage) {
          return MobilePlayingStage(
            app: app,
            actions: actions,
            onQueue: onQueue,
            onClose: onClose,
            windowControls: windowControls,
            viewport: viewport,
            controls: controls,
            status: status,
          );
        }
        final details = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        PhosphorIconsFill.circle,
                        size: 6,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(status, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
                if (player.committed != null && !player.preparing)
                  TextButton(
                    key: const ValueKey('playing-current-quality'),
                    style: desktopButtonStyle(context),
                    onPressed: actions.quality,
                    child: Text(
                      player.committed!.track == null
                          ? 'PCM'
                          : audioTrackDescription(player.committed!.track!),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              player.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: short ? 20 : 28,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              player.artists.isEmpty ? '歌手未提供' : player.artists.join(' / '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(width: 88),
                Expanded(
                  child: Center(
                    child: entry == null
                        ? const SizedBox(height: 36)
                        : TextButton.icon(
                            key: const ValueKey('playing-source'),
                            style: desktopButtonStyle(context),
                            onPressed: () => actions.actSource('parts', entry),
                            icon: const Icon(
                              PhosphorIconsRegular.television,
                              size: 15,
                            ),
                            label: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('来源 · B站'),
                                SizedBox(width: 5),
                                Icon(
                                  PhosphorIconsRegular.arrowSquareOut,
                                  size: 12,
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
                SizedBox(
                  width: 88,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '沉浸歌词',
                        style: desktopIconStyle(size: 44),
                        onPressed: lyrics,
                        icon: const Text(
                          '词',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      controls.options(
                        context,
                        extras: true,
                        volumeSlider: true,
                        size: 44,
                        showVolume: !short,
                        showQueue: true,
                        showFavorite: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: spacing),
            MusicSeekbar(app: app, labels: true),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                PlaybackModeButton(app: app),
                const SizedBox(width: 16),
                PlaybackTransport(
                  app: app,
                  size: short && viewport.maxHeight <= 500 ? 52 : 72,
                  gap: 8,
                ),
                const SizedBox(width: 16),
                controls.favorite(context),
              ],
            ),
            SizedBox(height: spacing),
            if (!short) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  controls.volume(
                    context,
                    slide: true,
                    width: 220,
                    iconSize: 36,
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 42,
                    child: Text(
                      player.volume == 0
                          ? '静音'
                          : '${(player.volume * 100).round()}%',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
              SizedBox(height: spacing),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '后退 10 秒',
                  style: desktopIconStyle(),
                  onPressed: () => player.seek(
                    player.position - const Duration(seconds: 10),
                  ),
                  icon: const Icon(PhosphorIconsRegular.rewind, size: 20),
                ),
                IconButton(
                  tooltip: '前进 10 秒',
                  style: desktopIconStyle(),
                  onPressed: () => player.seek(
                    player.position + const Duration(seconds: 10),
                  ),
                  icon: const Icon(PhosphorIconsRegular.fastForward, size: 20),
                ),
                controls.rate(),
                IconButton(
                  tooltip: player.sleep.active
                      ? '睡眠定时 · ${PlaybackActionControls.sleepStatusShort(app)}'
                      : '睡眠定时',
                  style: desktopIconStyle(),
                  onPressed: actions.sleep,
                  icon: Icon(
                    player.sleep.active
                        ? PhosphorIconsFill.moon
                        : PhosphorIconsRegular.moon,
                    size: 20,
                    color: player.sleep.active
                        ? theme.colorScheme.secondary
                        : null,
                  ),
                ),
                IconButton(
                  tooltip: '播放队列',
                  style: desktopIconStyle(),
                  onPressed: onQueue,
                  icon: const Icon(PhosphorIconsRegular.queue, size: 20),
                ),
                if (entry != null) controls.comments(context),
              ],
            ),
          ],
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            FluidAmbientBackground(
              app: app,
              artwork: player.artwork,
              immersive: false,
              mobile: false,
            ),
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 140, 16),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '返回浏览',
                        style: desktopIconStyle(size: 40),
                        onPressed: onClose ?? app.back,
                        icon: const Icon(
                          PhosphorIconsRegular.arrowLeft,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text('正在播放', style: theme.textTheme.titleLarge),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          '${player.queue.items.length} 首音乐 · 慢听',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                    child: LayoutBuilder(
                      builder: (context, area) {
                        final sideBySide = area.maxWidth > 750;
                        final art = Center(
                          child: PlaybackArtwork(
                            app: app,
                            maximum: sideBySide ? (short ? 304 : 360) : 240,
                            showStyleChip: sideBySide && !short,
                          ),
                        );
                        if (!sideBySide) {
                          return SingleChildScrollView(
                            child: Column(
                              children: [
                                SizedBox(
                                  height: math.min(240, area.maxHeight * .38),
                                  child: art,
                                ),
                                const SizedBox(height: 12),
                                details,
                              ],
                            ),
                          );
                        }
                        final gap = area.maxWidth < 1099 ? 48.0 : 96.0;
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1120),
                            child: Row(
                              children: [
                                Expanded(child: art),
                                SizedBox(width: gap),
                                SizedBox(
                                  width: math.min(
                                    520,
                                    (area.maxWidth - gap) * .56,
                                  ),
                                  child: SingleChildScrollView(child: details),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
            if (windowControls != null)
              Positioned(top: 0, left: 360, right: 0, child: windowControls!),
          ],
        );
      },
    );
  }
}
