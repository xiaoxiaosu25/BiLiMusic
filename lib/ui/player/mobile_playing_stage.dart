import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_lyrics/studio_lyrics.dart';

import '../../app_state.dart';
import '../actions.dart';
import '../lyrics_pane.dart';
import '../playback_dialogs.dart';
import '../theme.dart';
import 'mobile_playing_gestures.dart';
import 'playback_action_controls.dart';
import 'playback_artwork.dart';
import 'playback_backdrop.dart';
import 'playback_controls.dart';
import 'playback_seekbar.dart';

class MobilePlayingStage extends StatelessWidget {
  const MobilePlayingStage({
    super.key,
    required this.app,
    required this.actions,
    required this.onQueue,
    required this.viewport,
    required this.controls,
    required this.status,
    this.onClose,
    this.windowControls,
  });

  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final BoxConstraints viewport;
  final PlaybackActionControls controls;
  final String status;
  final VoidCallback? onClose;
  final Widget? windowControls;

  static String _mobileSourceContext(AppState app) {
    final player = app.playback;
    final current = player.queue.current;
    final item = current?.value ?? player.committed?.item;
    final entry = player.committed?.entry ?? item?.entry;
    final groupTitle = current?.groupTitle?.trim();
    if (groupTitle != null && groupTitle.isNotEmpty) {
      if (current?.groupId != null) return '来自视频 · $groupTitle';
      if (groupTitle.contains('榜')) return '来自榜单 · $groupTitle';
      if (groupTitle.contains('关注')) return '来自关注 · $groupTitle';
      return '来自列表 · $groupTitle';
    }
    final memberId = item?.playlistMemberId;
    if (memberId != null && memberId.isNotEmpty) {
      final playlistName = app.library.playlistNameForMember(memberId);
      if (playlistName != null && playlistName.isNotEmpty) {
        return '来自歌单 · $playlistName';
      }
    }
    final catalogue = item?.catalogue;
    if (catalogue != null) {
      final providerName = switch (catalogue.provider) {
        'netease' => '网易云',
        'qq' => 'QQ音乐',
        'kugou' => '酷狗',
        'kuwo' => '酷我',
        'apple' => 'Apple Music',
        'bilibili' => 'B站',
        _ => catalogue.provider,
      };
      return '来自榜单 · $providerName';
    }
    final uploader = entry?.uploader?.trim();
    if (uploader != null && uploader.isNotEmpty) {
      return 'UP 主 · $uploader';
    }
    if (entry != null) {
      return entry.ref.provider == 'youtube' ? '来自 YouTube' : '来自 B站';
    }
    return '当前队列';
  }

  @override
  Widget build(BuildContext context) {
    final player = app.playback;
    final entry = player.committed?.entry;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lyricsMode = app.immersive;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final minLandscapeWidth = textScale > 1.25 ? 620.0 : 560.0;
    final landscape =
        viewport.maxHeight <= 520 &&
        viewport.maxWidth >= minLandscapeWidth &&
        viewport.maxWidth > viewport.maxHeight * 1.15;
    final shortPortrait = !landscape && viewport.maxHeight <= 560;
    final favorite = entry != null && app.library.isSourceFavorite(entry.ref);
    final sourceContext = _mobileSourceContext(app);
    final playingSongId =
        player.committed?.item.songId ??
        (entry == null ? null : app.library.versionForRef(entry.ref)?.songId);
    final versionCount = playingSongId == null
        ? 0
        : app.library.versions(playingSongId).length;
    final rateActive = (player.rate - 1.0).abs() > 0.001;
    final closePlaying = onClose ?? app.back;

    void handleDismiss() {
      if (lyricsMode) {
        app.immersive = false;
        app.changed();
      } else {
        closePlaying();
      }
    }

    void openTrackDetails() {
      if (player.committed == null && player.title.isEmpty) return;
      unawaited(
        showMobileTrackDetailsSheet(
          context,
          app,
          actions,
          onNavigateAway: onClose,
        ),
      );
    }

    Widget mobileTool({
      required String label,
      required IconData icon,
      required VoidCallback? onTap,
      bool active = false,
    }) => Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: active ? colors.secondary : colors.onSurfaceVariant,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: active ? colors.secondary : colors.onSurfaceVariant,
                    fontWeight: active ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final partOrVersionLabel = entry == null
        ? null
        : entry.parts.length > 1
        ? '分 P · ${entry.parts.length}'
        : versionCount > 1
        ? '版本 · $versionCount'
        : entry.ref.provider == 'youtube'
        ? 'YouTube'
        : 'B站来源';

    final statusPills = ListenableBuilder(
      listenable: Listenable.merge([player, player.sleepProgress]),
      builder: (context, _) {
        final sleepActive = player.sleep.active;
        final currentRateActive = (player.rate - 1.0).abs() > 0.001;
        return Wrap(
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            if (player.committed != null && !player.preparing)
              _MobileMetaPill(
                key: const ValueKey('playing-current-quality'),
                label: compactQualityBadge(player.committed!.track),
                onTap: actions.quality,
              ),
            if (entry != null && partOrVersionLabel != null)
              _MobileMetaPill(
                key: const ValueKey('playing-source'),
                icon: entry.parts.length > 1
                    ? PhosphorIconsRegular.listNumbers
                    : PhosphorIconsRegular.television,
                label: partOrVersionLabel,
                onTap: () => actions.actSource('parts', entry),
              ),
            if (currentRateActive)
              _MobileMetaPill(
                key: const ValueKey('playing-rate-pill'),
                icon: PhosphorIconsRegular.speedometer,
                label: PlaybackActionControls.formatRateLabel(player.rate),
                highlighted: true,
                onTap: () => controls.pickMobileRate(context),
              ),
            if (sleepActive)
              _MobileMetaPill(
                key: const ValueKey('playing-sleep-pill'),
                icon: PhosphorIconsFill.moon,
                label: PlaybackActionControls.sleepStatusShort(app),
                highlighted: true,
                onTap: actions.sleep,
              ),
          ],
        );
      },
    );

    final songMetadata = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: InkWell(
                key: const ValueKey('playing-title'),
                borderRadius: BorderRadius.circular(10),
                onTap: player.title.isEmpty ? null : openTrackDetails,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        player.title,
                        maxLines: landscape ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: landscape ? 18 : 22,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        player.artists.isNotEmpty
                            ? player.artists.join(' / ')
                            : entry?.uploader ?? '歌手未提供',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              key: const ValueKey('playing-favorite'),
              style: playerIconStyle(context, size: 48),
              tooltip: favorite ? '取消收藏' : '收藏歌曲',
              isSelected: favorite,
              onPressed: entry == null
                  ? null
                  : () {
                      mobileHapticLight();
                      actions.perform(() => app.toggleFavorite(entry));
                    },
              icon: Icon(
                favorite ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                color: favorite ? colors.secondary : null,
                size: 24,
              ),
            ),
          ],
        ),
        if (!landscape || rateActive || player.sleep.active) ...[
          const SizedBox(height: 8),
          statusPills,
        ],
      ],
    );

    final controlPanel = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MusicSeekbar(app: app, labels: true),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final transportRow = Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                PlaybackModeButton(app: app),
                PlaybackTransport(
                  app: app,
                  size: landscape || shortPortrait ? 52 : 62,
                  gap: landscape
                      ? 8
                      : shortPortrait
                      ? 10
                      : 14,
                ),
                IconButton(
                  style: playerIconStyle(context, size: 48),
                  tooltip: '加入歌单',
                  onPressed: entry == null
                      ? null
                      : () {
                          mobileHapticSelection();
                          actions.addSourceToPlaylist(entry);
                        },
                  icon: const Icon(PhosphorIconsRegular.playlist, size: 22),
                ),
              ],
            );
            final minWidth = landscape || shortPortrait ? 260.0 : 282.0;
            if (constraints.maxWidth < minWidth) {
              return SizedBox(
                width: constraints.maxWidth,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(width: minWidth, child: transportRow),
                ),
              );
            }
            return transportRow;
          },
        ),
        SizedBox(height: landscape || shortPortrait ? 4 : 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            mobileTool(
              label: lyricsMode ? '封面' : '歌词',
              icon: lyricsMode
                  ? PhosphorIconsRegular.disc
                  : PhosphorIconsRegular.textAlignLeft,
              active: lyricsMode,
              onTap: () {
                mobileHapticSelection();
                app.immersive = !app.immersive;
                app.changed();
              },
            ),
            mobileTool(
              label: '定时',
              icon: player.sleep.active
                  ? PhosphorIconsFill.moon
                  : PhosphorIconsRegular.moon,
              active: player.sleep.active,
              onTap: actions.sleep,
            ),
            if (entry != null)
              mobileTool(
                label: '评论',
                icon: PhosphorIconsRegular.chatCircleText,
                onTap: actions.playingComments,
              ),
            mobileTool(
              label: '队列 (${player.queue.items.length})',
              icon: PhosphorIconsRegular.queue,
              onTap: onQueue,
            ),
          ],
        ),
      ],
    );

    final lyricsArea = LyricsPane(app: app, onChoose: actions.lyrics);

    final headerBar = Column(
      children: [
        if (!landscape) ...[
          const SizedBox(height: 6),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: colors.onSurfaceVariant.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
          child: Row(
            children: [
              IconButton(
                tooltip: lyricsMode ? '回到封面' : '返回浏览',
                style: desktopIconStyle(size: 48),
                onPressed: handleDismiss,
                icon: const Icon(PhosphorIconsRegular.caretDown, size: 22),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: lyricsMode
                    ? InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: player.title.isEmpty ? null : openTrackDetails,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                player.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium,
                              ),
                              Text(
                                player.artists.isEmpty
                                    ? status
                                    : player.artists.join(' / '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      )
                    : Center(
                        child: InkWell(
                          key: const ValueKey('playing-source-context'),
                          borderRadius: BorderRadius.circular(16),
                          onTap:
                              player.committed == null && player.title.isEmpty
                              ? null
                              : openTrackDetails,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    sourceContext,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: .2,
                                    ),
                                  ),
                                ),
                                if (player.committed != null) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    PhosphorIconsRegular.caretRight,
                                    size: 12,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 4),
              controls.options(
                context,
                extras: true,
                volumeSlider: false,
                size: 48,
                showVolume: false,
                showQueue: true,
                showFavorite: true,
                showComments: entry != null,
                onNavigateAway: onClose,
              ),
            ],
          ),
        ),
      ],
    );

    final background = FluidAmbientBackground(
      app: app,
      artwork: player.artwork,
      immersive: lyricsMode,
      mobile: true,
    );

    return MobileDismissibleStage(
      key: const ValueKey('mobile-playing-dismissible'),
      allowBodyDrag: !lyricsMode,
      resetOnDismiss: lyricsMode,
      onDismiss: handleDismiss,
      background: background,
      header: Column(
        mainAxisSize: MainAxisSize.min,
        children: [?windowControls, headerBar],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
        child: landscape
            ? Row(
                children: [
                  Expanded(
                    child: lyricsMode
                        ? lyricsArea
                        : LayoutBuilder(
                            builder: (context, area) {
                              final artMax = math.max(
                                96.0,
                                math.min(
                                  240.0,
                                  math.min(area.maxWidth, area.maxHeight),
                                ),
                              );
                              return Center(
                                child: PlaybackArtwork(
                                  app: app,
                                  maximum: artMax,
                                  allowTapSwitch: true,
                                  allowSpectrum: true,
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          songMetadata,
                          const SizedBox(height: 8),
                          controlPanel,
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  Expanded(
                    child: MobilePlayingPager(
                      immersive: lyricsMode,
                      onPageChanged: (isLyrics) {
                        if (app.immersive != isLyrics) {
                          app.immersive = isLyrics;
                          app.changed();
                        }
                      },
                      coverPage: LayoutBuilder(
                        builder: (context, area) {
                          final textScale =
                              MediaQuery.textScalerOf(context).scale(14) / 14;
                          final needsScroll =
                              area.maxHeight < 340 || textScale > 1.25;
                          final maxArt = math.min(
                            276.0,
                            math.min(
                              area.maxWidth * 0.78,
                              math.max(128.0, area.maxHeight * 0.50),
                            ),
                          );
                          final lyricPreview = _MobileLyricPreview(
                            app: app,
                            onTap: () {
                              mobileHapticSelection();
                              app.immersive = true;
                              app.changed();
                            },
                          );
                          if (needsScroll) {
                            return SingleChildScrollView(
                              physics: const ClampingScrollPhysics(),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SizedBox(
                                    height: maxArt,
                                    child: Center(
                                      child: PlaybackArtwork(
                                        app: app,
                                        maximum: maxArt,
                                        allowTapSwitch: true,
                                        allowSpectrum: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  songMetadata,
                                  const SizedBox(height: 10),
                                  lyricPreview,
                                ],
                              ),
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Center(
                                  child: PlaybackArtwork(
                                    app: app,
                                    maximum: maxArt,
                                    allowTapSwitch: true,
                                    allowSpectrum: true,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              songMetadata,
                              const SizedBox(height: 8),
                              lyricPreview,
                            ],
                          );
                        },
                      ),
                      lyricsPage: lyricsArea,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final active in [!lyricsMode, lyricsMode])
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: active ? 16 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: active
                                ? colors.secondary
                                : colors.outlineVariant,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  controlPanel,
                ],
              ),
      ),
    );
  }
}

class _MobileMetaPill extends StatelessWidget {
  const _MobileMetaPill({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.highlighted = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = highlighted ? colors.secondary : colors.onSurfaceVariant;
    return Material(
      color: highlighted
          ? colors.secondaryContainer
          : context.musicSoftSurface.withValues(alpha: .85),
      shape: StadiumBorder(
        side: BorderSide(
          color: highlighted
              ? colors.secondary.withValues(alpha: .42)
              : colors.outlineVariant.withValues(alpha: .8),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: foreground),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: foreground,
                    fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileLyricPreview extends StatelessWidget {
  const _MobileLyricPreview({required this.app, required this.onTap});

  final AppState app;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.playback.progress, app.lyricsView]),
    builder: (context, _) {
      final lines = app.lyricLines;
      if (lines.isEmpty) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final active = activeLyricLine(
        lines,
        app.playback.position,
        app.lyricsOffset,
      );
      final index = active < 0 ? 0 : active;
      final current = lines[index];
      final primary = current.text.trim().isEmpty ? '♪' : current.text.trim();
      String? secondary;
      if (app.showTranslation &&
          current.translation != null &&
          current.translation!.trim().isNotEmpty) {
        secondary = current.translation!.trim();
      } else if (index + 1 < lines.length) {
        final next = lines[index + 1].text.trim();
        if (next.isNotEmpty) secondary = next;
      }
      final disableMotion = MediaQuery.disableAnimationsOf(context);
      return Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('playing-lyric-preview'),
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: AnimatedSwitcher(
                duration: disableMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previousChildren, ?currentChild],
                ),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.22),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: Column(
                  key: ValueKey((index, primary, secondary)),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      primary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                    if (secondary != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        secondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
