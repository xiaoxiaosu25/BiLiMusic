export 'playback_dialogs.dart' show showSleepDialog, showQualityDialog;

import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/search_policy.dart';
import '../playback/models.dart';
import 'queue_actions.dart';
import 'choice_dialog.dart';
import 'dialog_focus.dart';
import 'theme.dart';
import 'widgets.dart';
import 'comments_dialog.dart';

class MusicDialog extends StatelessWidget {
  const MusicDialog({
    super.key,
    required this.title,
    required this.body,
    this.footer,
    this.width = 760,
    this.height = 660,
    this.alignment,
    this.insetPadding = const EdgeInsets.all(20),
    this.bodyPadding = const EdgeInsets.all(24),
    this.footerPadding = const EdgeInsets.all(16),
    this.compactHeader = false,
    this.onClose,
    this.viewportReserve = 8,
    this.headerPadding = const EdgeInsets.fromLTRB(24, 14, 12, 14),
    this.headerDividerPadding = EdgeInsets.zero,
    this.footerDivider = true,
    this.mobileSheet = false,
  });
  final String title;
  final Widget body;
  final Widget? footer;
  final double width;
  final double height;
  final AlignmentGeometry? alignment;
  final EdgeInsets insetPadding;
  final EdgeInsets bodyPadding;
  final EdgeInsets footerPadding;
  final bool compactHeader;
  final VoidCallback? onClose;
  final double viewportReserve;
  final EdgeInsets headerPadding;
  final EdgeInsets headerDividerPadding;
  final bool footerDivider;
  final bool mobileSheet;
  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final inBottomSheet = ModalRoute.of(context) is ModalBottomSheetRoute;
    final compact = isCompactScreen(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final closeAction = onClose ?? () => Navigator.pop(context);
    if (inBottomSheet || compact) {
      final safe = MediaQuery.paddingOf(context);
      final clampedBody = EdgeInsets.fromLTRB(
        math.min(16, bodyPadding.left),
        math.min(16, bodyPadding.top),
        math.min(16, bodyPadding.right),
        math.min(12, bodyPadding.bottom),
      );
      final clampedFooter = EdgeInsets.fromLTRB(
        math.min(16, footerPadding.left),
        math.min(12, footerPadding.top),
        math.min(16, footerPadding.right),
        math.min(16, footerPadding.bottom),
      );
      final availableHeight = math.max(0.0, screen.height - keyboard);
      if (inBottomSheet || mobileSheet) {
        final safeTop = MediaQuery.viewPaddingOf(context).top;
        final sheetAvailable = math.max(
          0.0,
          screen.height - (inBottomSheet ? safeTop : 0.0) - keyboard,
        );
        final maxSheetHeight = keyboard > 0
            ? sheetAvailable
            : math.min(
                sheetAvailable * 0.92,
                math.max(height + safe.bottom + 24, sheetAvailable * 0.68),
              );
        final sheetColumn = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: .35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontSize: 16),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    style: desktopControlFeedback(
                      context,
                      desktopIconStyle(size: 48),
                    ),
                    onPressed: closeAction,
                    icon: const Icon(PhosphorIconsRegular.x, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(),
            Flexible(
              child: Padding(padding: clampedBody, child: body),
            ),
            if (footer != null) ...[
              if (footerDivider) const Divider(),
              Padding(padding: clampedFooter, child: footer!),
            ],
          ],
        );
        final content = ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: screen.width,
            maxHeight: maxSheetHeight,
          ),
          child: SafeArea(
            top: false,
            bottom: keyboard == 0,
            child: maxSheetHeight < 200
                ? SingleChildScrollView(
                    child: SizedBox(height: 220, child: sheetColumn),
                  )
                : sheetColumn,
          ),
        );
        if (inBottomSheet) {
          return Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: content,
          );
        }
        return Dialog(
          alignment: Alignment.bottomCenter,
          insetPadding: EdgeInsets.zero,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          clipBehavior: Clip.antiAlias,
          child: content,
        );
      }
      return Dialog(
        alignment: Alignment.topCenter,
        insetPadding: EdgeInsets.zero,
        shape: const RoundedRectangleBorder(),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: screen.width,
          height: availableHeight,
          child: SafeArea(
            bottom: keyboard == 0,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '关闭',
                        style: desktopControlFeedback(
                          context,
                          desktopIconStyle(size: 48),
                        ),
                        onPressed: closeAction,
                        icon: const Icon(
                          PhosphorIconsRegular.arrowLeft,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontSize: 16),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: Padding(padding: clampedBody, child: body),
                ),
                if (footer != null) ...[
                  if (footerDivider) const Divider(),
                  Padding(padding: clampedFooter, child: footer!),
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Dialog(
      alignment: alignment,
      insetPadding: insetPadding,
      child: SizedBox(
        width: math.max(
          0,
          math.min(width, screen.width - insetPadding.horizontal),
        ),
        height: math.min(
          height,
          math.max(
            0,
            screen.height - keyboard - insetPadding.vertical - viewportReserve,
          ),
        ),
        child: Column(
          children: [
            Padding(
              padding: headerPadding,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: compactHeader
                          ? Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontSize: 16)
                          : Theme.of(context).textTheme.titleLarge,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    style: desktopControlFeedback(context, desktopIconStyle()),
                    onPressed: closeAction,
                    icon: const Icon(PhosphorIconsRegular.x, size: 20),
                  ),
                ],
              ),
            ),
            Padding(padding: headerDividerPadding, child: const Divider()),
            Expanded(
              child: Padding(padding: bodyPadding, child: body),
            ),
            if (footer != null) ...[
              if (footerDivider) const Divider(),
              Padding(padding: footerPadding, child: footer!),
            ],
          ],
        ),
      ),
    );
  }
}

Future<String?> choosePlaylist(BuildContext context, AppState app) =>
    showMusicSheetOrDialog<String>(
      context,
      (context) => DesktopChoiceDialog(
        title: '加入歌单',
        emptyLabel: '还没有歌单',
        options: [
          for (final list in app.library.playlists())
            DesktopChoiceOption(
              value: list.id,
              label: '${list.name} · ${list.count} 首',
            ),
        ],
        action: DialogTriggerButton(
          key: const ValueKey('playlist-picker-create'),
          variant: DialogTriggerStyle.text,
          style: desktopButtonStyle(context),
          icon: const Icon(PhosphorIconsRegular.plus, size: 16),
          onPressed: () async {
            final name = await askText(
              context,
              title: '新建歌单',
              label: '歌单名称',
              fieldKey: const ValueKey('playlist-picker-name'),
            );
            if (name == null || !context.mounted) return;
            try {
              final id = app.library.createPlaylist(name);
              app.changed();
              Navigator.pop(context, id);
            } catch (failure) {
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(readableError(failure))));
              }
            }
          },
          child: const Text('新建歌单'),
        ),
      ),
      returnFocus: true,
      blur: false,
    );

Future<void> choosePinnedVersion(
  BuildContext context,
  AppState app,
  LibrarySong song,
  PlaylistMember member,
) async {
  await showMusicSheetOrDialog<void>(
    context,
    (context) => MusicDialog(
      title: '「${song.title}」的播放版本',
      width: 620,
      height: 480,
      mobileSheet: true,
      body: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: const Text('跟随歌曲默认版本'),
            subtitle: const Text('修改默认版本后，此成员会随之更新。'),
            selected: member.pinnedVersionId == null,
            trailing: member.pinnedVersionId == null
                ? const Icon(PhosphorIconsRegular.check, size: 18)
                : null,
            onTap: () {
              app.library.pinMember(member.id, null);
              app.changed();
              Navigator.pop(context);
            },
          ),
          for (final version in app.library.versions(song.id))
            ListTile(
              title: Text(version.label),
              subtitle: Text(version.supported ? '固定播放此版本' : '来源尚未启用，保存关系仍可保留'),
              selected: member.pinnedVersionId == version.id,
              trailing: member.pinnedVersionId == version.id
                  ? const Icon(PhosphorIconsRegular.check, size: 18)
                  : null,
              onTap: () {
                app.library.pinMember(member.id, version.id);
                app.changed();
                Navigator.pop(context);
              },
            ),
        ],
      ),
    ),
  );
}

Future<void> showPartsDialog(
  BuildContext context,
  AppState app,
  MediaEntry entry,
) async {
  final parts = entry.parts.isEmpty ? [entry] : entry.parts;
  final selected = {entry.ref.key};
  String? error;
  String? notice;
  bool busy = false;
  int playGeneration = 0;
  SourceRef? pendingPart;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        Future<void> run(FutureOr<void> Function() action) async {
          setState(() {
            busy = true;
            error = null;
            notice = null;
          });
          try {
            await action();
          } catch (failure) {
            if (context.mounted) setState(() => error = readableError(failure));
          } finally {
            if (context.mounted) setState(() => busy = false);
          }
        }

        Future<void> play(List<MediaEntry> entries) async {
          final generation = ++playGeneration;
          setState(() {
            error = null;
            notice = null;
            pendingPart = entries.first.ref;
          });
          final ok = await submitQueue(
            context,
            app.playback,
            entries,
            PlaybackItem.source,
            operation: entries.length == 1
                ? QueueOperation.play
                : QueueOperation.replace,
            groupTitle: entry.videoTitle ?? entry.title,
          );
          if (!context.mounted || generation != playGeneration) return;
          if (ok && ModalRoute.of(context)?.isCurrent == true) {
            Navigator.pop(context);
          } else {
            setState(() {
              pendingPart = null;
              error = app.playback.error;
            });
          }
        }

        final compact = isCompactScreen(context);
        final touchButtonStyle = compactTouchButtonStyle(context);
        final chosen = parts
            .where((part) => selected.contains(part.ref.key))
            .toList();
        return MusicDialog(
          title: entry.videoTitle ?? entry.title,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${entry.uploader ?? 'B站'} · ${entry.parts.length <= 1 ? '单曲视频' : '${entry.parts.length} 个分 P'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Row(
                children: [
                  TextButton(
                    style: touchButtonStyle,
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            if (selected.length == parts.length) {
                              selected.clear();
                            } else {
                              selected.addAll(
                                parts.map((part) => part.ref.key),
                              );
                            }
                          }),
                    child: Text(
                      selected.length == parts.length ? '取消全选' : '选择全部',
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '已选 ${chosen.length} 首',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              if (error != null || notice != null)
                ResourceNotice(busy: false, error: error, message: notice),
              Expanded(
                child: ListView.builder(
                  itemCount: parts.length,
                  itemBuilder: (context, index) {
                    final part = parts[index];
                    return Column(
                      children: [
                        ListTile(
                          minTileHeight: compact ? 52 : null,
                          contentPadding: compact
                              ? const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                )
                              : null,
                          leading: Checkbox(
                            value: selected.contains(part.ref.key),
                            semanticLabel: '勾选 P${index + 1}',
                            onChanged: busy
                                ? null
                                : (checked) => setState(() {
                                    if (checked == true) {
                                      selected.add(part.ref.key);
                                    } else {
                                      selected.remove(part.ref.key);
                                    }
                                  }),
                          ),
                          title: Text(
                            'P${index + 1}  ${part.title}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(timeLabel(part.duration)),
                          trailing: IconButton(
                            key: ValueKey('play-part-${part.ref.cid}'),
                            tooltip: '播放 P${index + 1}',
                            style: desktopIconStyle(size: compact ? 48 : 40),
                            onPressed: busy ? null : () => play([part]),
                            icon: pendingPart == part.ref
                                ? const SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(PhosphorIconsFill.play, size: 17),
                          ),
                          onTap: busy ? null : () => play([part]),
                        ),
                        const Divider(),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
          footer: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                style: touchButtonStyle,
                onPressed: busy || chosen.isEmpty
                    ? null
                    : () => run(() {
                        app.library.addSources(chosen, favorite: true);
                        app.changed();
                        notice = '已收藏 ${chosen.length} 首歌曲';
                      }),
                child: const Text('收藏所选'),
              ),
              DialogTriggerButton(
                style: touchButtonStyle,
                onPressed: busy || chosen.isEmpty
                    ? null
                    : () => run(() async {
                        final playlist = await choosePlaylist(context, app);
                        if (playlist == null) return;
                        app.library.addSources(chosen, playlistId: playlist);
                        app.changed();
                        notice = '已加入歌单';
                      }),
                child: const Text('加入歌单'),
              ),
              OutlinedButton(
                onPressed: busy || chosen.isEmpty
                    ? null
                    : () => run(() async {
                        final added = await submitQueue(
                          context,
                          app.playback,
                          chosen,
                          PlaybackItem.source,
                          operation: QueueOperation.append,
                          groupTitle: entry.videoTitle ?? entry.title,
                        );
                        if (added && context.mounted) Navigator.pop(context);
                      }),
                child: const Text('加入队列'),
              ),
              FilledButton.icon(
                onPressed: busy || chosen.isEmpty ? null : () => play(chosen),
                icon: const Icon(PhosphorIconsFill.play, size: 17),
                label: const Text('播放所选'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<MediaEntry?> chooseCatalogueSource(
  BuildContext context,
  AppState app,
  CatalogueSong song,
) => showDialog<MediaEntry>(
  context: context,
  builder: (_) => _CatalogueSourceDialog(app: app, song: song),
);

class _CatalogueSourceDialog extends StatefulWidget {
  const _CatalogueSourceDialog({required this.app, required this.song});
  final AppState app;
  final CatalogueSong song;
  @override
  State<_CatalogueSourceDialog> createState() => _CatalogueSourceState();
}

class _CatalogueSourceState extends State<_CatalogueSourceDialog> {
  late final TextEditingController query = TextEditingController(
    text: '${widget.song.artists.join(' ')} ${widget.song.title}'.trim(),
  );
  CancelToken? token;
  int generation = 0;
  bool busy = false;
  String? error;
  List<MediaEntry> entries = const [];
  bool? showAllOverride;
  String resultKeyword = '';
  (List<MediaEntry>, String, SearchConfig)? _shownKey;
  List<MediaEntry> _filtered = const [];

  List<MediaEntry> _shown(SearchConfig config) {
    final key = (entries, resultKeyword, config);
    if (key != _shownKey) {
      _shownKey = key;
      final filter = SearchFilter(config, resultKeyword);
      _filtered = entries.where(filter.allows).toList(growable: false);
    }
    return _filtered;
  }

  @override
  void initState() {
    super.initState();
    search();
  }

  Future<void> search() async {
    token?.cancel();
    final request = token = CancelToken();
    final current = ++generation;
    final keyword = query.text;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.app.searchVideos(
        keyword,
        musicOnly: false,
        cancelToken: request,
      );
      if (mounted && generation == current) {
        setState(() {
          entries = result.items;
          resultKeyword = keyword;
        });
      }
    } catch (failure) {
      if (mounted &&
          generation == current &&
          !request.isCancelled &&
          !(failure is SourceException && failure.kind == 'cancelled') &&
          !(failure is DioException && CancelToken.isCancel(failure))) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && generation == current) setState(() => busy = false);
    }
  }

  Future<void> choose(MediaEntry entry) async {
    token?.cancel();
    final request = token = CancelToken();
    final current = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final full = await widget.app.metadata(entry.ref, cancelToken: request);
      if (!mounted || current != generation || request.isCancelled) return;
      var chosen = full;
      if (full.parts.length > 1) {
        final part = await showMusicSheetOrDialog<MediaEntry>(
          context,
          (context) => MusicDialog(
            title: '选择确切分 P',
            height: 560,
            mobileSheet: true,
            body: ListView.builder(
              shrinkWrap: true,
              itemCount: full.parts.length,
              itemBuilder: (context, index) => ListTile(
                minTileHeight: isCompactScreen(context) ? 52 : null,
                title: Text(
                  '${index + 1}. ${full.parts[index].title}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(timeLabel(full.parts[index].duration)),
                onTap: () => Navigator.pop(context, full.parts[index]),
              ),
            ),
          ),
        );
        if (part == null) return;
        chosen = part;
      }
      if (mounted && current == generation && !request.isCancelled) {
        Navigator.pop(context, chosen);
      }
    } catch (failure) {
      if (mounted && current == generation && !request.isCancelled) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && current == generation) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    token?.cancel();
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.app.searchConfig;
    final showAll = showAllOverride ?? !config.filterByDefault;
    final shown = showAll ? entries : _shown(config);
    return MusicDialog(
      title: '为「${widget.song.title}」选择来源',
      width: 880,
      height: 680,
      body: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: query,
                  decoration: const InputDecoration(labelText: '搜索播放版本'),
                  onChanged: (_) {
                    if (!busy && error == null) return;
                    token?.cancel();
                    generation++;
                    setState(() {
                      busy = false;
                      error = null;
                    });
                  },
                  onSubmitted: (_) => search(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: '搜索',
                onPressed: busy ? null : search,
                icon: const Icon(
                  PhosphorIconsRegular.magnifyingGlass,
                  size: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: compactTouchButtonStyle(context),
              onPressed: () => setState(() => showAllOverride = !showAll),
              child: Text(showAll ? '恢复筛选' : '显示全部'),
            ),
          ),
          ResourceNotice(
            busy: busy,
            error: error,
            retry: search,
            cancel: () {
              token?.cancel();
              generation++;
              setState(() => busy = false);
            },
          ),
          Expanded(
            child: shown.isEmpty
                ? const EmptyMessage('暂无可选来源', detail: '调整关键词后重试。')
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, index) {
                      final entry = shown[index];
                      return TrackRow(
                        key: ValueKey(
                          'catalogue-source-${entry.ref.key}:$index',
                        ),
                        title: entry.title,
                        subtitle: entry.uploader ?? '',
                        artwork: entry.artwork,
                        duration: entry.duration,
                        libraryResult: true,
                        onPlay: busy ? null : () => choose(entry),
                        trailing: TextButton(
                          key: ValueKey('catalogue-select-${entry.ref.key}'),
                          style: compactTouchButtonStyle(context),
                          onPressed: busy ? null : () => choose(entry),
                          child: const Text('选择'),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

Future<void> showCommentsDialog(
  BuildContext context,
  AppState app,
  MediaEntry entry,
) => showReadOnlyComments(context, app, entry);
