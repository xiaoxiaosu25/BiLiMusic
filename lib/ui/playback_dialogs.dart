import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:studio_player/studio_player.dart';

import '../app_state.dart';
import '../playback/controller.dart';
import 'actions.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'player/playback_controls.dart';
import 'theme.dart';
import 'desktop_dropdown.dart';
import 'widgets.dart';

const qualityNames = {
  AudioQuality.automatic: '自动（无损优先）',
  AudioQuality.compatible: '兼容优先',
  AudioQuality.dataSaver: '省流量',
};

String audioTrackDescription(AudioTrack track) => [
  track.label,
  if (track.sampleRate != null) '${track.sampleRate! / 1000} kHz',
  if (track.bitDepth != null) '${track.bitDepth} bit',
  if (track.channels != null) '${track.channels} 声道',
].join(' · ');

String compactQualityBadge(AudioTrack? track) {
  if (track == null) return '标准';
  if (track.lossless) {
    final highRate = (track.sampleRate ?? 0) > 48000;
    final highDepth = (track.bitDepth ?? 0) > 16;
    return highRate || highDepth ? 'Hi-Res' : '无损';
  }
  final kbps = (track.bitrate / 1000).round();
  if (kbps >= 256) return 'HQ';
  if (kbps >= 160) return '${kbps}k';
  if (kbps >= 120) return '标准';
  return kbps > 0 ? '${kbps}k' : '标准';
}

Future<void> showMobileTrackDetailsSheet(
  BuildContext context,
  AppState app,
  MusicActions actions, {
  VoidCallback? onNavigateAway,
}) {
  final player = app.playback;
  final committed = player.committed;
  final entry = committed?.entry;
  final track = committed?.track;
  final title = player.title.isEmpty ? '未在播放' : player.title;
  final artists = player.artists.isEmpty ? '歌手未提供' : player.artists.join(' / ');
  final videoTitle = entry?.videoTitle?.trim();
  final hasDistinctVideoTitle =
      videoTitle != null && videoTitle.isNotEmpty && videoTitle != title;
  final uploader = entry?.uploader?.trim();
  final hasUploaderPage = entry?.uploaderId?.isNotEmpty == true;
  final providerLabel = entry == null
      ? null
      : entry.ref.provider == 'youtube'
      ? 'YouTube'
      : '哔哩哔哩';
  final refCode = entry == null
      ? null
      : [
          entry.ref.bvid,
          if (entry.ref.cid != null && entry.ref.cid!.isNotEmpty)
            'cid ${entry.ref.cid}',
        ].join(' · ');

  Future<void> copyText(
    BuildContext sheetContext,
    String value,
    String label,
  ) async {
    await Clipboard.setData(ClipboardData(text: value));
    mobileHapticSelection();
    if (sheetContext.mounted) Navigator.pop(sheetContext);
    actions.message('已复制$label');
  }

  return showModalBottomSheet<void>(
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
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.82;

      Widget infoRow({
        required IconData icon,
        required String label,
        required String value,
        VoidCallback? onTap,
        IconData? trailingIcon,
      }) {
        final content = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(icon, size: 17, color: colors.onSurfaceVariant),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 8),
                Icon(trailingIcon, size: 17, color: colors.onSurfaceVariant),
              ],
            ],
          ),
        );
        if (onTap == null) return content;
        return InkWell(onTap: onTap, child: content);
      }

      return ConstrainedBox(
        key: const ValueKey('mobile-track-details-sheet'),
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: .35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    Artwork(player.artwork, size: 52, radius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            artists,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: sheetContext.musicSoftSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.outlineVariant),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            infoRow(
                              icon: PhosphorIconsRegular.musicNote,
                              label: hasDistinctVideoTitle
                                  ? '分 P / 曲目名称'
                                  : '完整标题',
                              value: title,
                              onTap: () =>
                                  copyText(sheetContext, title, '曲目标题'),
                              trailingIcon: PhosphorIconsRegular.copy,
                            ),
                            if (hasDistinctVideoTitle) ...[
                              const Divider(height: 1, indent: 42),
                              infoRow(
                                icon: PhosphorIconsRegular.television,
                                label: '完整视频标题',
                                value: videoTitle,
                                onTap: () =>
                                    copyText(sheetContext, videoTitle, '视频标题'),
                                trailingIcon: PhosphorIconsRegular.copy,
                              ),
                            ],
                            if (uploader != null && uploader.isNotEmpty) ...[
                              const Divider(height: 1, indent: 42),
                              infoRow(
                                icon: PhosphorIconsRegular.user,
                                label: 'UP 主 / 投稿者',
                                value: uploader,
                                onTap: hasUploaderPage
                                    ? () {
                                        Navigator.pop(sheetContext);
                                        onNavigateAway?.call();
                                        unawaited(
                                          actions.actSource('creator', entry!),
                                        );
                                      }
                                    : () => copyText(
                                        sheetContext,
                                        uploader,
                                        '作者名',
                                      ),
                                trailingIcon: hasUploaderPage
                                    ? PhosphorIconsRegular.caretRight
                                    : PhosphorIconsRegular.copy,
                              ),
                            ],
                            if (refCode != null) ...[
                              const Divider(height: 1, indent: 42),
                              infoRow(
                                icon: PhosphorIconsRegular.hash,
                                label: '${providerLabel ?? '来源'} 标识',
                                value: refCode,
                                onTap: () => copyText(
                                  sheetContext,
                                  entry!.ref.bvid,
                                  'BV 号',
                                ),
                                trailingIcon: PhosphorIconsRegular.copy,
                              ),
                            ],
                            if (track != null) ...[
                              const Divider(height: 1, indent: 42),
                              infoRow(
                                icon: PhosphorIconsRegular.waveform,
                                label: '当前音轨规格',
                                value: audioTrackDescription(track),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            style: mobilePillButtonStyle(
                              sheetContext,
                              height: 48,
                            ),
                            onPressed: () => copyText(
                              sheetContext,
                              entry?.sourceUrl ?? title,
                              entry != null ? '来源链接' : '曲目标题',
                            ),
                            icon: const Icon(
                              PhosphorIconsRegular.copy,
                              size: 17,
                            ),
                            label: Text(entry != null ? '复制链接' : '复制标题'),
                          ),
                          if (entry != null)
                            OutlinedButton.icon(
                              style: mobilePillButtonStyle(
                                sheetContext,
                                height: 48,
                              ),
                              onPressed: () {
                                Navigator.pop(sheetContext);
                                unawaited(actions.actSource('url', entry));
                              },
                              icon: const Icon(
                                PhosphorIconsRegular.arrowSquareOut,
                                size: 17,
                              ),
                              label: const Text('打开原视频'),
                            ),
                          if (hasUploaderPage)
                            OutlinedButton.icon(
                              style: mobilePillButtonStyle(
                                sheetContext,
                                height: 48,
                              ),
                              onPressed: () {
                                Navigator.pop(sheetContext);
                                onNavigateAway?.call();
                                unawaited(actions.actSource('creator', entry!));
                              },
                              icon: const Icon(
                                PhosphorIconsRegular.user,
                                size: 17,
                              ),
                              label: const Text('查看作者页'),
                            ),
                          if (entry != null)
                            OutlinedButton.icon(
                              style: mobilePillButtonStyle(
                                sheetContext,
                                height: 48,
                              ),
                              onPressed: () {
                                Navigator.pop(sheetContext);
                                unawaited(actions.actSource('parts', entry));
                              },
                              icon: const Icon(
                                PhosphorIconsRegular.listNumbers,
                                size: 17,
                              ),
                              label: const Text('分 P 与来源'),
                            ),
                        ],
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
}

Future<void> showSleepDialog(BuildContext context, AppState app) =>
    showMusicSheetOrDialog<void>(context, (_) => _SleepDialog(app: app));

class _SleepDialog extends StatefulWidget {
  const _SleepDialog({required this.app});
  final AppState app;
  @override
  State<_SleepDialog> createState() => _SleepState();
}

class _SleepState extends State<_SleepDialog> {
  final amount = TextEditingController(text: '30');
  String trigger = 'duration';
  String unit = 'minutes';
  SleepAction action = SleepAction.pause;
  String? error;
  @override
  void initState() {
    super.initState();
    _sync();
  }

  void _sync() {
    final sleep = widget.app.playback.sleep;
    if (!sleep.active) return;
    trigger = sleep.currentTrack
        ? 'current'
        : sleep.remainingTracks != null
        ? 'items'
        : 'duration';
    action = sleep.action;
    amount.text = trigger == 'items'
        ? '${sleep.trackRule}'
        : '${(sleep.durationRule?.inMilliseconds ?? 1800000) / 60000}';
    unit = 'minutes';
  }

  void _run(void Function() run) {
    try {
      run();
      setState(() {
        error = null;
        _sync();
      });
    } catch (failure) {
      setState(() => error = readableError(failure));
    }
  }

  void _apply() => _run(() {
    final player = widget.app.playback;
    if (trigger == 'current') {
      player.setSleepCurrent(action);
      return;
    }
    final value = double.tryParse(amount.text.trim());
    if (value == null || !value.isFinite || value <= 0) {
      throw const FormatException('请输入有效的正数');
    }
    if (trigger == 'items') {
      if (value != value.roundToDouble() || value > 9007199254740991) {
        throw const FormatException('请输入有效的正整数曲数');
      }
      player.setSleepTracks(value.toInt(), action);
    } else {
      final milliseconds = value * (unit == 'minutes' ? 60000 : 1000);
      if (milliseconds < 1 || milliseconds > 9007199254740991) {
        throw const FormatException('请输入至少 0.001 秒的有效倒计时');
      }
      player.setSleepDuration(
        Duration(milliseconds: milliseconds.round()),
        action,
      );
    }
  });
  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.app.playback;
    final labels = {
      SleepAction.pause: '暂停播放',
      SleepAction.stop: '停止播放',
      if (player.onSleepExit != null) SleepAction.close: '退出 BiLiMusic',
    };
    final compact = isCompactScreen(context);
    return MusicDialog(
      title: '睡眠定时',
      width: 500,
      height: 706,
      mobileSheet: true,
      body: ListView(
        children: [
          ListenableBuilder(
            listenable: Listenable.merge([player, player.sleepProgress]),
            builder: (context, _) => Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: context.musicSoftSurface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    player.sleep.active
                        ? PhosphorIconsFill.moon
                        : PhosphorIconsRegular.moon,
                    size: 28,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          player.sleep.active ? '定时已开启' : '让音乐陪你入睡',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          player.sleep.active
                              ? player.sleep.currentTrack
                                    ? '播完当前曲'
                                    : player.sleepRemaining != null
                                    ? timeLabel(
                                        Duration(
                                          seconds:
                                              (player
                                                          .sleepRemaining!
                                                          .inMilliseconds /
                                                      1000)
                                                  .ceil(),
                                        ),
                                      )
                                    : '再播完 ${player.sleep.remainingTracks} 首'
                              : player.sleepActionPending
                              ? '正在结束播放…'
                              : player.lastSleepAction != null
                              ? '本次定时已结束'
                              : '选一个时间，安心休息',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          player.sleep.active
                              ? '结束后${labels[player.sleep.action]}'
                              : '到时自动暂停，留住听到的位置。',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(PhosphorIconsRegular.timer, size: 18),
                  const SizedBox(width: 8),
                  const Text('快捷设置'),
                ],
              ),
              Text(
                '点击立即生效 · 到时暂停',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (compact)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final minutes in [15, 30, 45, 60, 90])
                  SizedBox(
                    width: 76,
                    child: OutlinedButton(
                      key: ValueKey('sleep-preset-$minutes'),
                      style: desktopControlFeedback(
                        context,
                        OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        selected:
                            player.sleep.active &&
                            player.sleep.action == SleepAction.pause &&
                            player.sleep.durationRule ==
                                Duration(minutes: minutes),
                      ),
                      onPressed: () => _run(
                        () => player.setSleepDuration(
                          Duration(minutes: minutes),
                          SleepAction.pause,
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            '$minutes',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Text('分钟'),
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else
            Row(
              children: [
                for (final minutes in [15, 30, 45, 60, 90])
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: minutes == 90 ? 0 : 8),
                      child: OutlinedButton(
                        key: ValueKey('sleep-preset-$minutes'),
                        style: desktopControlFeedback(
                          context,
                          OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          selected:
                              player.sleep.active &&
                              player.sleep.action == SleepAction.pause &&
                              player.sleep.durationRule ==
                                  Duration(minutes: minutes),
                        ),
                        onPressed: () => _run(
                          () => player.setSleepDuration(
                            Duration(minutes: minutes),
                            SleepAction.pause,
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '$minutes',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const Text('分钟'),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('sleep-current'),
            onPressed: () =>
                _run(() => player.setSleepCurrent(SleepAction.pause)),
            icon: const Icon(PhosphorIconsRegular.musicNotes, size: 18),
            label: const Text('播完当前曲 · 自然结束后暂停'),
          ),
          const SizedBox(height: 24),
          if (compact) ...[
            Row(
              children: [
                const Icon(PhosphorIconsRegular.slidersHorizontal, size: 18),
                const SizedBox(width: 8),
                Text('自定义定时', style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 12),
            MobilePickerButton<String>(
              key: ValueKey('sleep-trigger-$trigger'),
              title: '选择结束条件',
              prefix: '条件',
              value: trigger,
              expand: true,
              options: const [
                (value: 'duration', label: '倒计时', subtitle: '按时间倒计时自动结束'),
                (value: 'items', label: '自然播完 N 首', subtitle: '播完指定曲数后结束'),
                (value: 'current', label: '播完当前曲', subtitle: '当前歌曲自然播完后结束'),
              ],
              onSelected: (value) => setState(() {
                trigger = value;
                amount.text = trigger == 'items' ? '3' : '30';
                error = null;
              }),
            ),
            if (trigger != 'current') ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('sleep-amount'),
                      controller: amount,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: trigger == 'items' ? '曲数' : '时长',
                      ),
                      onSubmitted: (_) => _apply(),
                    ),
                  ),
                  if (trigger == 'duration') ...[
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 96),
                      child: MobilePickerButton<String>(
                        key: ValueKey('sleep-unit-$unit'),
                        title: '选择时间单位',
                        value: unit,
                        options: const [
                          (value: 'minutes', label: '分钟', subtitle: null),
                          (value: 'seconds', label: '秒', subtitle: null),
                        ],
                        onSelected: (value) => setState(() => unit = value),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 12),
            MobilePickerButton<SleepAction>(
              key: ValueKey('sleep-action-${action.name}'),
              title: '选择结束动作',
              prefix: '动作',
              value: action,
              expand: true,
              options: [
                for (final choice in labels.entries)
                  (value: choice.key, label: choice.value, subtitle: null),
              ],
              onSelected: (value) => setState(() => action = value),
            ),
          ] else ...[
            DesktopDropdownFormField<String>(
              key: ValueKey('sleep-trigger-$trigger'),
              initialValue: trigger,
              decoration: const InputDecoration(labelText: '结束条件'),
              items: const [
                DropdownMenuItem(value: 'duration', child: Text('倒计时')),
                DropdownMenuItem(value: 'items', child: Text('自然播完 N 首')),
                DropdownMenuItem(value: 'current', child: Text('播完当前曲')),
              ],
              onChanged: (value) => setState(() {
                trigger = value!;
                amount.text = trigger == 'items' ? '3' : '30';
                error = null;
              }),
            ),
            if (trigger != 'current') ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('sleep-amount'),
                      controller: amount,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: trigger == 'items' ? '曲数' : '时长',
                      ),
                      onSubmitted: (_) => _apply(),
                    ),
                  ),
                  if (trigger == 'duration') ...[
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 116,
                      child: DesktopDropdownFormField<String>(
                        key: ValueKey('sleep-unit-$unit'),
                        initialValue: unit,
                        decoration: const InputDecoration(labelText: '单位'),
                        items: const [
                          DropdownMenuItem(value: 'minutes', child: Text('分钟')),
                          DropdownMenuItem(value: 'seconds', child: Text('秒')),
                        ],
                        onChanged: (value) => setState(() => unit = value!),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 16),
            DesktopDropdownFormField<SleepAction>(
              key: ValueKey('sleep-action-${action.name}'),
              initialValue: action,
              decoration: const InputDecoration(labelText: '结束动作'),
              items: [
                for (final choice in labels.entries)
                  DropdownMenuItem(
                    value: choice.key,
                    child: Text(choice.value),
                  ),
              ],
              onChanged: (value) => setState(() => action = value!),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            trigger == 'duration'
                ? '暂停播放时，倒计时也会继续。'
                : trigger == 'items'
                ? '包含当前曲剩余部分；手动切歌或快进到末尾不计数。'
                : '等待当前曲自然播完；切歌后会等待新的当前曲。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (error != null || player.sleepError != null)
            ResourceNotice(busy: false, error: error ?? player.sleepError),
        ],
      ),
      footer: ListenableBuilder(
        listenable: player,
        builder: (context, _) => Wrap(
          alignment: WrapAlignment.end,
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton(
              style: compact ? desktopOutlineStyle(context) : null,
              onPressed:
                  player.sleep.active ||
                      player.sleepError != null ||
                      player.lastSleepAction != null
                  ? () => _run(player.cancelSleep)
                  : null,
              child: const Text('取消定时'),
            ),
            FilledButton(
              key: const ValueKey('sleep-apply'),
              style: compact ? desktopButtonStyle(context, filled: true) : null,
              onPressed: _apply,
              child: Text(player.sleep.active ? '应用设置' : '开启定时'),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showQualityDialog(BuildContext context, AppState app) =>
    showMusicSheetOrDialog<void>(context, (_) => _QualityDialog(app: app));

class _QualityDialog extends StatefulWidget {
  const _QualityDialog({required this.app});
  final AppState app;
  @override
  State<_QualityDialog> createState() => _QualityState();
}

class _QualityState extends State<_QualityDialog> {
  SourceRef? ref;
  String? queueId;
  CancelToken? token;
  int loadRevision = 0;
  int? ownedPreparation;
  List<AudioTrack> tracks = const [];
  String choice = 'preference:automatic';
  String? _pendingChoice;
  String? error;
  String? message;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    widget.app.playback.addListener(_sync);
    _sync();
  }

  void _sync() {
    final player = widget.app.playback;
    final current = player.committed;
    if (ref == current?.entry?.ref && queueId == player.queue.currentId) return;
    ref = current?.entry?.ref;
    queueId = player.queue.currentId;
    choice = current?.selectedFormatId != null
        ? 'format:${current!.selectedFormatId}'
        : 'preference:${(current?.quality ?? player.quality).name}';
    _pendingChoice = null;
    message = null;
    if (ref != null) {
      unawaited(load());
    } else {
      setState(() => tracks = const []);
    }
  }

  Future<void> load() async {
    token?.cancel();
    final request = token = CancelToken();
    final revision = ++loadRevision;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.app.sourceTracks(ref!, cancelToken: request);
      if (mounted && revision == loadRevision && !request.isCancelled) {
        setState(() => tracks = result);
      }
    } catch (failure) {
      if (mounted && revision == loadRevision && !request.isCancelled) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && revision == loadRevision) setState(() => busy = false);
    }
  }

  void _cancelOwnPreparation() {
    final player = widget.app.playback;
    if (ownedPreparation == player.preparationRevision && player.preparing) {
      player.cancelPreparation();
    }
    ownedPreparation = null;
    _pendingChoice = null;
  }

  Future<void> _applyChoice(String nextChoice, {bool instant = false}) async {
    final player = widget.app.playback;
    if (!player.hasActiveAudio ||
        queueId != player.queue.currentId ||
        ref != player.committed?.entry?.ref) {
      return;
    }
    if (instant) mobileHapticSelection();
    setState(() {
      choice = nextChoice;
      _pendingChoice = nextChoice;
      error = null;
      message = null;
    });
    final result = nextChoice.startsWith('format:')
        ? player.applyTrack(nextChoice.substring(7))
        : player.applyQuality(
            AudioQuality.values.byName(nextChoice.substring(11)),
          );
    final revision = ownedPreparation = player.preparationRevision;
    final success = await result;
    if (!mounted || revision != ownedPreparation) return;
    ownedPreparation = null;
    _pendingChoice = null;
    final committed = player.committed;
    setState(() {
      if (success) {
        choice = committed?.selectedFormatId != null
            ? 'format:${committed!.selectedFormatId}'
            : 'preference:${(committed?.quality ?? player.quality).name}';
        message = instant ? '已切换当前曲音轨。' : '音质选择已更新。';
      } else {
        choice = committed?.selectedFormatId != null
            ? 'format:${committed!.selectedFormatId}'
            : 'preference:${(committed?.quality ?? player.quality).name}';
        error = player.error ?? '音轨准备已取消，保留原音轨。';
      }
    });
  }

  Future<void> apply() => _applyChoice(choice);

  static const _qualityDescriptions = {
    AudioQuality.automatic: '优先无损或高解析度音轨',
    AudioQuality.compatible: '优先高兼容度标准音轨',
    AudioQuality.dataSaver: '优先较低码率，节省移动流量',
  };

  Widget _buildMobileQualitySheet(
    BuildContext context,
    PlaybackController player,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = player.committed;
    final decoded = player.decodedAudio;
    final switching = ownedPreparation != null && player.preparing;
    final activeTrackId = current?.selectedFormatId ?? current?.track?.id;
    final activePreference = current?.quality ?? player.quality;
    final hasTechDetails =
        ref != null || current?.track != null || decoded['sampleRate'] != null;

    Widget badgePill(String text, {bool highlighted = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlighted
            ? colors.secondaryContainer
            : context.musicSoftSurface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlighted
              ? colors.secondary.withValues(alpha: .4)
              : colors.outlineVariant,
        ),
      ),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: highlighted ? colors.secondary : colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    Widget trackOptionRow({
      required Key key,
      required String title,
      String? subtitle,
      String? badge,
      required bool selected,
      required bool loading,
      required VoidCallback? onTap,
    }) => ListTile(
      key: key,
      minTileHeight: 52,
      selected: selected,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      title: Row(
        children: [
          if (badge != null) ...[
            badgePill(badge, highlighted: selected),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? colors.secondary : colors.onSurface,
              ),
            ),
          ),
        ],
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
      trailing: loading
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colors.secondary,
              ),
            )
          : selected
          ? Icon(
              PhosphorIconsFill.checkCircle,
              size: 18,
              color: colors.secondary,
            )
          : Icon(PhosphorIconsRegular.circle, size: 18, color: colors.outline),
      onTap: onTap,
    );

    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancelOwnPreparation();
      },
      child: MusicDialog(
        key: const ValueKey('mobile-quality-sheet'),
        title: '音质与音轨',
        width: 680,
        height: 620,
        mobileSheet: true,
        onClose: () {
          _cancelOwnPreparation();
          Navigator.pop(context);
        },
        body: ListView(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('默认音质偏好', style: theme.textTheme.titleMedium),
                Text('立即生效', style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 4),
            Text('用于后续新播放的曲目，不打断当前正在播的音轨。', style: theme.textTheme.bodySmall),
            const SizedBox(height: 10),
            Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colors.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (index, option)
                      in qualityNames.entries.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    trackOptionRow(
                      key: ValueKey(
                        'quality-default-option-${option.key.name}',
                      ),
                      title: option.value,
                      subtitle: _qualityDescriptions[option.key],
                      selected: player.quality == option.key,
                      loading: false,
                      onTap: () {
                        if (player.quality != option.key) {
                          mobileHapticSelection();
                          player.setQuality(option.key);
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('当前曲音轨', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        '点选直切，保留播放进度与暂停状态',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (ref != null && player.hasActiveAudio)
                  TextButton.icon(
                    key: const ValueKey('quality-reload'),
                    style: compactTouchButtonStyle(context),
                    onPressed: busy || player.preparing ? null : load,
                    icon: const Icon(
                      PhosphorIconsRegular.arrowsClockwise,
                      size: 16,
                    ),
                    label: const Text('重读'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (ref == null || !player.hasActiveAudio)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.musicSoftSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Text(
                  '当前未在播放歌曲，默认音质偏好将在下次播放时自动应用。',
                  style: theme.textTheme.bodySmall,
                ),
              )
            else ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: context.musicSoftSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Row(
                  children: [
                    badgePill(
                      compactQualityBadge(current?.track),
                      highlighted: true,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        current?.track == null
                            ? '尚未取得来源音轨信息'
                            : audioTrackDescription(current!.track!),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: colors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    if (tracks.isNotEmpty) ...[
                      trackOptionRow(
                        key: ValueKey(
                          'quality-track-preference-${player.quality.name}',
                        ),
                        title: '按默认偏好自动选择',
                        subtitle: qualityNames[player.quality],
                        selected:
                            current?.selectedFormatId == null &&
                            activePreference == player.quality,
                        loading:
                            switching &&
                            _pendingChoice ==
                                'preference:${player.quality.name}',
                        onTap: player.preparing
                            ? null
                            : () => _applyChoice(
                                'preference:${player.quality.name}',
                                instant: true,
                              ),
                      ),
                      for (final track in tracks) ...[
                        const Divider(height: 1),
                        trackOptionRow(
                          key: ValueKey('quality-track-format-${track.id}'),
                          badge: compactQualityBadge(track),
                          title: audioTrackDescription(track),
                          subtitle:
                              current?.selectedFormatId == null &&
                                  activeTrackId == track.id
                              ? '当前自动命中的音轨'
                              : null,
                          selected: current?.selectedFormatId != null
                              ? current!.selectedFormatId == track.id
                              : activeTrackId == track.id,
                          loading:
                              switching &&
                              _pendingChoice == 'format:${track.id}',
                          onTap: player.preparing
                              ? null
                              : () => _applyChoice(
                                  'format:${track.id}',
                                  instant: true,
                                ),
                        ),
                      ],
                    ] else
                      for (final (index, option)
                          in qualityNames.entries.indexed) ...[
                        if (index > 0) const Divider(height: 1),
                        trackOptionRow(
                          key: ValueKey(
                            'quality-track-preference-${option.key.name}',
                          ),
                          title: option.value,
                          subtitle: _qualityDescriptions[option.key],
                          selected:
                              current?.selectedFormatId == null &&
                              activePreference == option.key,
                          loading:
                              switching &&
                              _pendingChoice == 'preference:${option.key.name}',
                          onTap: player.preparing
                              ? null
                              : () => _applyChoice(
                                  'preference:${option.key.name}',
                                  instant: true,
                                ),
                        ),
                      ],
                  ],
                ),
              ),
            ],
            ResourceNotice(
              busy: busy || switching,
              error: error,
              message: message,
              retry: ref == null ? null : load,
              cancel: switching ? _cancelOwnPreparation : null,
            ),
            if (hasTechDetails) ...[
              const SizedBox(height: 12),
              ExpansionTile(
                key: const ValueKey('quality-tech-details'),
                initiallyExpanded: false,
                title: const Text('技术详情'),
                subtitle: Text(
                  'BV / cid 与实际解码参数',
                  style: theme.textTheme.bodySmall,
                ),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (ref != null)
                        Text(
                          '来源标识：${ref!.bvid}${ref!.cid != null ? ' · cid ${ref!.cid}' : ''}',
                          style: theme.textTheme.bodySmall,
                        ),
                      const SizedBox(height: 4),
                      Text(
                        current?.selectedFormatId != null
                            ? '当前策略：本次指定音轨（format ${current!.selectedFormatId}）'
                            : '当前策略：${qualityNames[activePreference]}',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (decoded['sampleRate'] != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          '实际解码：${decoded['sampleRate']} Hz · ${decoded['channels']} 声道 · ${decoded['sampleFormat']}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    token?.cancel();
    _cancelOwnPreparation();
    widget.app.playback.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app.playback,
    builder: (context, _) {
      final player = widget.app.playback;
      if (isCompactScreen(context)) {
        return _buildMobileQualitySheet(context, player);
      }
      final current = player.committed;
      final decoded = player.decodedAudio;
      final selections = <String, String>{
        for (final entry in qualityNames.entries)
          'preference:${entry.key.name}': entry.value,
        for (final track in tracks)
          'format:${track.id}': audioTrackDescription(track),
      };
      final value = selections.containsKey(choice)
          ? choice
          : 'preference:${(current?.quality ?? player.quality).name}';
      final selectionDecoration = InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Theme.of(context).colorScheme.outline),
        ),
      );
      return PopScope<void>(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) _cancelOwnPreparation();
        },
        child: MusicDialog(
          title: '音质与音轨',
          width: 680,
          height: 568,
          mobileSheet: true,
          compactHeader: true,
          headerDividerPadding: const EdgeInsets.symmetric(horizontal: 24),
          bodyPadding: const EdgeInsets.fromLTRB(48, 24, 48, 12),
          footerPadding: const EdgeInsets.fromLTRB(48, 16, 48, 32),
          footerDivider: false,
          onClose: () {
            _cancelOwnPreparation();
            Navigator.pop(context);
          },
          body: ListView(
            children: [
              Text('默认音质', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              DesktopDropdownFormField<AudioQuality>(
                key: ValueKey('quality-default-${player.quality.name}'),
                initialValue: player.quality,
                decoration: selectionDecoration,
                items: [
                  for (final option in qualityNames.entries)
                    DropdownMenuItem(
                      value: option.key,
                      child: Text(option.value),
                    ),
                ],
                onChanged: (value) => player.setQuality(value!),
              ),
              const SizedBox(height: 8),
              Text(
                '用于后续播放，当前歌曲保持原选择。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 22),
              Text('当前播放', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                current?.track == null
                    ? '尚未取得来源音轨信息'
                    : audioTrackDescription(current!.track!),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (ref != null)
                Text(
                  '${ref!.bvid} · cid ${ref!.cid}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              Text(
                current?.selectedFormatId != null
                    ? '本次指定音轨 · 来源音轨规格'
                    : '${qualityNames[current?.quality ?? player.quality]} · 来源音轨规格',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (decoded['sampleRate'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '实际解码：${decoded['sampleRate']} Hz · ${decoded['channels']} 声道 · ${decoded['sampleFormat']}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 22),
              Text('本次播放选择', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              DesktopDropdownFormField<String>(
                key: ValueKey('quality-choice-$value'),
                initialValue: value,
                isExpanded: true,
                decoration: selectionDecoration,
                items: [
                  for (final option in selections.entries)
                    DropdownMenuItem(
                      value: option.key,
                      child: Text(
                        option.value,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: player.preparing
                    ? null
                    : (value) => setState(() => choice = value!),
              ),
              const SizedBox(height: 10),
              Text(
                '应用后保留播放进度和播放／暂停状态；所选音轨不可用时恢复原音轨。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              ResourceNotice(
                busy: busy || ownedPreparation != null && player.preparing,
                error: error,
                message: message,
                retry: ref == null ? null : load,
                cancel: ownedPreparation != null && player.preparing
                    ? _cancelOwnPreparation
                    : null,
              ),
            ],
          ),
          footer: Row(
            children: [
              PlayButton(app: widget.app, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      style: desktopOutlineStyle(context),
                      onPressed:
                          ref == null ||
                              !player.hasActiveAudio ||
                              busy ||
                              player.preparing
                          ? null
                          : load,
                      child: const Text('重读音轨'),
                    ),
                    FilledButton(
                      key: const ValueKey('quality-apply'),
                      style: desktopButtonStyle(context, filled: true),
                      onPressed:
                          ref == null ||
                              !player.hasActiveAudio ||
                              busy ||
                              player.preparing
                          ? null
                          : apply,
                      child: Text(
                        ownedPreparation != null && player.preparing
                            ? '正在准备…'
                            : '应用到当前曲',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
