import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../app_state.dart';

import 'package:studio_music_sources/studio_music_sources.dart';

import '../actions.dart';
import '../choice_dialog.dart';
import '../desktop_menu.dart';
import '../dialog_focus.dart';
import '../lyrics_settings_dialog.dart';
import '../playback_dialogs.dart';
import '../theme.dart';
import '../widgets.dart';
import 'playback_controls.dart';
import 'playback_seekbar.dart';

class PlaybackActionControls {
  const PlaybackActionControls({
    required this.app,
    required this.actions,
    required this.onQueue,
    this.onLyrics,
    this.immersive = false,
  });

  final AppState app;
  final MusicActions actions;
  final VoidCallback onQueue;
  final VoidCallback? onLyrics;
  final bool immersive;

  Widget volume(
    BuildContext context, {
    required bool slide,
    required double width,
    required double iconSize,
  }) {
    final player = app.playback;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: player.volume == 0 ? '取消静音' : '静音',
          style: playerIconStyle(context, size: iconSize),
          isSelected: player.volume == 0,
          onPressed: player.toggleMute,
          icon: Icon(
            player.volume == 0
                ? PhosphorIconsRegular.speakerSlash
                : PhosphorIconsRegular.speakerHigh,
            size: 20,
          ),
        ),
        if (slide)
          SizedBox(
            width: width - iconSize,
            child: DesktopPlaybackSlider(
              label: '音量',
              value: player.volume,
              onChanged: player.setVolume,
              format: (value) => '${(value * 100).round()}%',
            ),
          ),
      ],
    );
  }

  Widget favorite(BuildContext context, {double size = playerIconSize}) {
    final entry = app.playback.committed?.entry;
    final favorite = entry != null && app.library.isSourceFavorite(entry.ref);
    return IconButton(
      style: playerIconStyle(context, size: size),
      tooltip: favorite ? '取消收藏' : '收藏歌曲',
      isSelected: favorite,
      onPressed: entry == null
          ? null
          : () => actions.perform(() => app.toggleFavorite(entry)),
      icon: Icon(
        favorite ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
        color: favorite ? Theme.of(context).colorScheme.secondary : null,
        size: 21,
      ),
    );
  }

  Widget comments(BuildContext context, {double size = playerIconSize}) =>
      IconButton(
        tooltip: '查看评论',
        style: playerIconStyle(context, size: size),
        onPressed: actions.playingComments,
        icon: const Icon(PhosphorIconsRegular.chatCircleText, size: 20),
      );

  Widget rate({double size = playerIconSize}) => Builder(
    builder: (context) {
      final active = (app.playback.rate - 1.0).abs() > 0.001;
      return DesktopPopupMenuButton<double>(
        tooltip: active
            ? '播放倍速 · ${formatRateLabel(app.playback.rate)}'
            : '播放倍速',
        icon: Icon(
          PhosphorIconsRegular.speedometer,
          size: 19,
          color: active ? Theme.of(context).colorScheme.secondary : null,
        ),
        style: playerIconBase(size),
        onSelected: app.playback.setRate,
        itemBuilder: (_) => [
          for (final rate in [.5, .75, 1.0, 1.25, 1.5, 2.0])
            CheckedPopupMenuItem(
              value: rate,
              checked: app.playback.rate == rate,
              child: Text('$rate ×'),
            ),
        ],
      );
    },
  );

  Widget options(
    BuildContext context, {
    required bool extras,
    required bool volumeSlider,
    required double size,
    required bool showVolume,
    required bool showQueue,
    required bool showFavorite,
    bool showComments = true,
    VoidCallback? onNavigateAway,
  }) {
    final entry = app.playback.committed?.entry;
    final playingSongId =
        app.playback.committed?.item.songId ??
        (entry == null ? null : app.library.versionForRef(entry.ref)?.songId);
    final favorite = entry != null && app.library.isSourceFavorite(entry.ref);
    if (isCompactScreen(context)) {
      return IconButton(
        tooltip: '更多播放选项',
        style: playerIconBase(math.max(48, size)),
        icon: const Icon(PhosphorIconsRegular.dotsThree, size: 22),
        onPressed: () => _openMobileOptions(
          context,
          entry: entry,
          playingSongId: playingSongId,
          favorite: favorite,
          showQueue: showQueue,
          showFavorite: showFavorite,
          showComments: showComments,
          onNavigateAway: onNavigateAway,
        ),
      );
    }
    return DesktopPopupMenuButton<VoidCallback>(
      tooltip: '更多播放选项',
      icon: const Icon(PhosphorIconsRegular.dotsThree, size: 21),
      style: playerIconBase(size),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        if (!showQueue)
          PopupMenuItem(value: onQueue, child: const Text('打开播放队列')),
        if (!showComments && entry != null)
          PopupMenuItem(
            value: actions.playingComments,
            child: const Text('查看评论'),
          ),
        if (!showFavorite && entry != null)
          PopupMenuItem(
            value: () => actions.perform(() => app.toggleFavorite(entry)),
            child: Text(favorite ? '取消收藏' : '收藏歌曲'),
          ),
        if (entry != null)
          PopupMenuItem(
            value: () => actions.addSourceToPlaylist(entry),
            child: const Text('加入歌单'),
          ),
        if (entry != null)
          PopupMenuItem(
            value: () => actions.actSource('parts', entry),
            child: const Text('分 P 与来源详情'),
          ),
        PopupMenuItem(
          value: () => actions.versions(),
          child: const Text('播放版本'),
        ),
        if (playingSongId != null)
          PopupMenuItem(
            value: actions.playingCatalogue,
            child: const Text('匹配 / 更换标准封面…'),
          ),
        PopupMenuItem(value: actions.quality, child: const Text('音质与音轨')),
        if (!immersive && onLyrics != null && app.playback.committed != null)
          PopupMenuItem(value: onLyrics, child: const Text('沉浸歌词')),
        PopupMenuItem(value: actions.lyrics, child: const Text('选择 / 导入歌词')),
        PopupMenuItem(value: actions.calibration, child: const Text('校准歌词时间')),
        PopupMenuItem(
          value: () {
            const order = ['original', 'simplified', 'traditional'];
            final next =
                order[(order.indexOf(app.lyricsScript) + 1) % order.length];
            app.setPreference('lyricsScript', next);
          },
          child: Text('简繁转换（${lyricsScriptLabels[app.lyricsScript] ?? '原样'}）'),
        ),
        PopupMenuItem(value: actions.lyricsSettings, child: const Text('歌词设置')),
        if (actions.onFloating != null)
          PopupMenuItem(
            value: actions.floatingSettings,
            child: const Text('桌面歌词显示'),
          ),
        if (!volumeSlider || !showVolume)
          PopupMenuItem(
            value: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('音量'),
                content: ListenableBuilder(
                  listenable: app.playback,
                  builder: (context, _) =>
                      volume(context, slide: true, width: 224, iconSize: 36),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
            child: const Text('音量'),
          ),
        if (!extras) ...[
          PopupMenuItem(value: actions.sleep, child: const Text('睡眠定时')),
          for (final rate in [.5, .75, 1.0, 1.25, 1.5, 2.0])
            PopupMenuItem(
              value: () => app.playback.setRate(rate),
              child: Text('倍速 $rate ×'),
            ),
        ],
        PopupMenuItem(value: app.playback.stop, child: const Text('停止播放')),
        if (!immersive)
          PopupMenuItem(
            value: () => app.setPreference(
              'bottomStyle',
              app.bottomStyle == 'bar' ? 'island' : 'bar',
            ),
            child: Text(app.bottomStyle == 'bar' ? '切换到悬浮播放岛' : '切换到底部长条'),
          ),
      ],
    );
  }

  static const _mobileArtworkLabels = {
    'record': '唱片',
    'square': '方形封面',
    'circle': '圆形封面',
    'wave': '音波',
    'halo': '音环',
  };

  static String _effectiveMobileArtworkStyle(String style) =>
      _mobileArtworkLabels.containsKey(style) ? style : 'record';

  static String formatRateLabel(double rate) =>
      rate == rate.roundToDouble() ? '${rate.toStringAsFixed(1)}×' : '$rate×';

  static String sleepStatusShort(AppState app) {
    final player = app.playback;
    if (!player.sleep.active) return '未开启';
    if (player.sleep.currentTrack) return '播完本曲';
    if (player.sleepRemaining != null) {
      return timeLabel(
        Duration(
          seconds: (player.sleepRemaining!.inMilliseconds / 1000).ceil(),
        ),
      );
    }
    return '剩 ${player.sleep.remainingTracks} 首';
  }

  Future<void> pickMobileRate(BuildContext context) async {
    final chosen = await showMusicSheetOrDialog<double>(
      context,
      (_) => DesktopChoiceDialog(
        title: '播放倍速',
        emptyLabel: '',
        options: [
          for (final rate in [.5, .75, 1.0, 1.25, 1.5, 2.0])
            DesktopChoiceOption(
              value: rate,
              label: formatRateLabel(rate),
              selected: (app.playback.rate - rate).abs() < 0.001,
            ),
        ],
      ),
    );
    if (chosen != null) {
      mobileHapticSelection();
      await app.playback.setRate(chosen);
    }
  }

  Future<void> _openMobileOptions(
    BuildContext context, {
    required MediaEntry? entry,
    required String? playingSongId,
    required bool favorite,
    required bool showQueue,
    required bool showFavorite,
    required bool showComments,
    VoidCallback? onNavigateAway,
  }) async {
    final effectiveArtwork = _effectiveMobileArtworkStyle(app.artworkStyle);
    final player = app.playback;
    final rateActive = (player.rate - 1.0).abs() > 0.001;
    final sleepActive = player.sleep.active;
    final volumePercent = player.volume == 0
        ? '静音'
        : '${(player.volume * 100).round()}%';
    final qualityBadge = player.committed == null
        ? '默认'
        : compactQualityBadge(player.committed?.track);

    final selected = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      enableDrag: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colors = theme.colorScheme;
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.84;
        final textScale = MediaQuery.textScalerOf(sheetContext).scale(14) / 14;

        Widget quickTile({
          required String id,
          required IconData icon,
          required String label,
          required String value,
          bool active = false,
        }) => Material(
          color: active
              ? colors.secondaryContainer
              : sheetContext.musicSoftSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: active
                  ? colors.secondary.withValues(alpha: .45)
                  : colors.outlineVariant,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('mobile-option-quick-$id'),
            onTap: () => Navigator.pop(sheetContext, id),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 72),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: active ? colors.secondary : colors.onSurface,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: active ? colors.secondary : colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        color: active
                            ? colors.secondary
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        Widget sectionTitle(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            title,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
            ),
          ),
        );

        Widget actionTile({
          required String id,
          required IconData icon,
          required String label,
          String? trailing,
          bool danger = false,
        }) => ListTile(
          minTileHeight: 48,
          leading: Icon(icon, size: 20, color: danger ? colors.error : null),
          title: Text(
            label,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: danger ? colors.error : null,
            ),
          ),
          trailing: trailing == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      trailing,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      PhosphorIconsRegular.caretRight,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
          onTap: () => Navigator.pop(sheetContext, id),
        );

        final quickItems = [
          quickTile(
            id: 'rate',
            icon: PhosphorIconsRegular.speedometer,
            label: '倍速',
            value: formatRateLabel(player.rate),
            active: rateActive,
          ),
          quickTile(
            id: 'sleep',
            icon: sleepActive
                ? PhosphorIconsFill.moon
                : PhosphorIconsRegular.moon,
            label: '睡眠定时',
            value: sleepStatusShort(app),
            active: sleepActive,
          ),
          quickTile(
            id: 'volume',
            icon: player.volume == 0
                ? PhosphorIconsRegular.speakerSlash
                : PhosphorIconsRegular.speakerHigh,
            label: '播放器音量',
            value: volumePercent,
            active: player.volume == 0,
          ),
          quickTile(
            id: 'quality',
            icon: PhosphorIconsRegular.sliders,
            label: '音质与音轨',
            value: qualityBadge,
          ),
        ];

        return ConstrainedBox(
          key: const ValueKey('mobile-playing-options-sheet'),
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(
                    children: [
                      if (player.artwork != null) ...[
                        Artwork(
                          player.artwork,
                          size: 44,
                          gaplessPlayback: true,
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              player.committed == null ? '播放选项' : player.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                            if (player.artists.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                player.artists.join(' / '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final fourCol =
                                  constraints.maxWidth >= 340 &&
                                  textScale <= 1.15;
                              if (fourCol) {
                                return Row(
                                  children: [
                                    for (
                                      var i = 0;
                                      i < quickItems.length;
                                      i++
                                    ) ...[
                                      if (i > 0) const SizedBox(width: 8),
                                      Expanded(child: quickItems[i]),
                                    ],
                                  ],
                                );
                              }
                              return Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: quickItems[0]),
                                      const SizedBox(width: 8),
                                      Expanded(child: quickItems[1]),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(child: quickItems[2]),
                                      const SizedBox(width: 8),
                                      Expanded(child: quickItems[3]),
                                    ],
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                        if (app.immersive) ...[
                          sectionTitle('歌词与互动'),
                          actionTile(
                            id: 'lyrics',
                            icon: PhosphorIconsRegular.textAlignLeft,
                            label: '选择 / 导入歌词',
                          ),
                          actionTile(
                            id: 'calibration',
                            icon: PhosphorIconsRegular.clockCounterClockwise,
                            label: '校准歌词时间',
                            trailing: app.lyricsOffset == 0
                                ? null
                                : '${app.lyricsOffset > 0 ? '+' : ''}${(app.lyricsOffset / 1000).toStringAsFixed(1)}s',
                          ),
                          actionTile(
                            id: 'toggleTranslation',
                            icon: PhosphorIconsRegular.translate,
                            label: '歌词翻译',
                            trailing: app.showTranslation ? '已开启' : '已隐藏',
                          ),
                          actionTile(
                            id: 'lyricsScript',
                            icon: PhosphorIconsRegular.textAa,
                            label: '简繁转换',
                            trailing:
                                lyricsScriptLabels[app.lyricsScript] ?? '原样',
                          ),
                          actionTile(
                            id: 'lyricsSettings',
                            icon: PhosphorIconsRegular.gear,
                            label: '歌词设置',
                          ),
                          if (!showComments && entry != null)
                            actionTile(
                              id: 'comments',
                              icon: PhosphorIconsRegular.chatCircleText,
                              label: '查看评论',
                            ),
                          const Divider(height: 12),
                        ],
                        sectionTitle('版本与来源'),
                        actionTile(
                          id: 'versions',
                          icon: PhosphorIconsRegular.musicNotes,
                          label: '播放版本',
                        ),
                        if (entry != null)
                          actionTile(
                            id: 'parts',
                            icon: PhosphorIconsRegular.listNumbers,
                            label: '分 P 与来源详情',
                          ),
                        if (player.committed != null)
                          actionTile(
                            id: 'details',
                            icon: PhosphorIconsRegular.info,
                            label: '曲目详情',
                          ),
                        if (playingSongId != null)
                          actionTile(
                            id: 'catalogue',
                            icon: PhosphorIconsRegular.disc,
                            label: '匹配 / 更换标准封面…',
                          ),
                        actionTile(
                          id: 'artworkStyle',
                          icon: PhosphorIconsRegular.record,
                          label: '默认封面样式',
                          trailing:
                              _mobileArtworkLabels[effectiveArtwork] ?? '唱片',
                        ),
                        if (!app.immersive) ...[
                          const Divider(height: 12),
                          sectionTitle('歌词与互动'),
                          actionTile(
                            id: 'lyrics',
                            icon: PhosphorIconsRegular.textAlignLeft,
                            label: '选择 / 导入歌词',
                          ),
                          actionTile(
                            id: 'calibration',
                            icon: PhosphorIconsRegular.clockCounterClockwise,
                            label: '校准歌词时间',
                            trailing: app.lyricsOffset == 0
                                ? null
                                : '${app.lyricsOffset > 0 ? '+' : ''}${(app.lyricsOffset / 1000).toStringAsFixed(1)}s',
                          ),
                          actionTile(
                            id: 'toggleTranslation',
                            icon: PhosphorIconsRegular.translate,
                            label: '歌词翻译',
                            trailing: app.showTranslation ? '已开启' : '已隐藏',
                          ),
                          actionTile(
                            id: 'lyricsScript',
                            icon: PhosphorIconsRegular.textAa,
                            label: '简繁转换',
                            trailing:
                                lyricsScriptLabels[app.lyricsScript] ?? '原样',
                          ),
                          actionTile(
                            id: 'lyricsSettings',
                            icon: PhosphorIconsRegular.gear,
                            label: '歌词设置',
                          ),
                          if (!showComments && entry != null)
                            actionTile(
                              id: 'comments',
                              icon: PhosphorIconsRegular.chatCircleText,
                              label: '查看评论',
                            ),
                        ],
                        const Divider(height: 12),
                        sectionTitle('播放与曲目'),
                        if (entry != null)
                          actionTile(
                            id: 'playlist',
                            icon: PhosphorIconsRegular.playlist,
                            label: '加入歌单',
                          ),
                        if (!showFavorite && entry != null)
                          actionTile(
                            id: 'favorite',
                            icon: favorite
                                ? PhosphorIconsFill.heart
                                : PhosphorIconsRegular.heart,
                            label: favorite ? '取消收藏' : '收藏歌曲',
                          ),
                        if (!showQueue)
                          actionTile(
                            id: 'queue',
                            icon: PhosphorIconsRegular.queue,
                            label: '打开播放队列',
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: mobilePillButtonStyle(
                                    sheetContext,
                                    height: 48,
                                  ),
                                  onPressed: () =>
                                      Navigator.pop(sheetContext, 'rewind'),
                                  icon: const Icon(
                                    PhosphorIconsRegular.rewind,
                                    size: 18,
                                  ),
                                  label: const Text('后退 10 秒'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: mobilePillButtonStyle(
                                    sheetContext,
                                    height: 48,
                                  ),
                                  onPressed: () =>
                                      Navigator.pop(sheetContext, 'forward'),
                                  icon: const Icon(
                                    PhosphorIconsRegular.fastForward,
                                    size: 18,
                                  ),
                                  label: const Text('前进 10 秒'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        actionTile(
                          id: 'stop',
                          icon: PhosphorIconsRegular.stop,
                          label: '停止播放',
                          danger: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!context.mounted || selected == null) return;
    switch (selected) {
      case 'queue':
        onQueue();
      case 'comments':
        await actions.playingComments();
      case 'favorite':
        if (entry != null) {
          mobileHapticLight();
          await actions.perform(() => app.toggleFavorite(entry));
        }
      case 'playlist':
        if (entry != null) {
          await actions.addSourceToPlaylist(entry);
        }
      case 'versions':
        await actions.versions();
      case 'parts':
        if (entry != null) {
          await actions.actSource('parts', entry);
        }
      case 'details':
        await showMobileTrackDetailsSheet(
          context,
          app,
          actions,
          onNavigateAway: onNavigateAway,
        );
      case 'catalogue':
        await actions.playingCatalogue();
      case 'quality':
        await actions.quality();
      case 'lyrics':
        await actions.lyrics();
      case 'calibration':
        await actions.calibration();
      case 'toggleTranslation':
        mobileHapticSelection();
        app.setPreference('showTranslation', !app.showTranslation);
      case 'lyricsScript':
        final chosenScript = await showMusicSheetOrDialog<String>(
          context,
          (_) => DesktopChoiceDialog(
            title: '简繁转换',
            emptyLabel: '',
            options: [
              for (final item in lyricsScriptLabels.entries)
                DesktopChoiceOption(
                  value: item.key,
                  label: item.value,
                  selected: app.lyricsScript == item.key,
                ),
            ],
          ),
        );
        if (chosenScript != null) {
          mobileHapticSelection();
          app.setPreference('lyricsScript', chosenScript);
        }
      case 'lyricsSettings':
        await actions.lyricsSettings();
      case 'artworkStyle':
        final currentStyle = _effectiveMobileArtworkStyle(app.artworkStyle);
        final chosen = await showMusicSheetOrDialog<String>(
          context,
          (_) => DesktopChoiceDialog(
            title: '默认封面样式',
            emptyLabel: '',
            options: [
              for (final item in _mobileArtworkLabels.entries)
                DesktopChoiceOption(
                  value: item.key,
                  label: item.value,
                  selected: currentStyle == item.key,
                ),
            ],
          ),
        );
        if (chosen != null) {
          mobileHapticSelection();
          app.setPreference('artworkStyle', chosen);
        }
      case 'rate':
        await pickMobileRate(context);
      case 'sleep':
        await actions.sleep();
      case 'rewind':
        await app.playback.seek(
          app.playback.position - const Duration(seconds: 10),
        );
      case 'forward':
        await app.playback.seek(
          app.playback.position + const Duration(seconds: 10),
        );
      case 'volume':
        await showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true,
          useSafeArea: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          builder: (sheetContext) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(sheetContext)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '播放器音量',
                          style: Theme.of(sheetContext).textTheme.titleMedium
                              ?.copyWith(fontSize: 16),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        style: desktopIconStyle(size: 48),
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(PhosphorIconsRegular.x, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, constraints) => ListenableBuilder(
                      listenable: app.playback,
                      builder: (context, _) => volume(
                        context,
                        slide: true,
                        width: constraints.maxWidth,
                        iconSize: 48,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        );
      case 'stop':
        await app.playback.stop();
    }
  }
}
