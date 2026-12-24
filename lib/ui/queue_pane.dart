import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_player/studio_player.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../playback/models.dart';
import 'desktop_menu.dart';
import 'player/playback_controls.dart';
import 'theme.dart';
import 'choice_dialog.dart';
import 'desktop_dropdown.dart';
import 'widgets.dart';
import 'dialogs.dart';

class QueuePane extends StatefulWidget {
  const QueuePane({super.key, required this.app, required this.onClose});
  final AppState app;
  final VoidCallback onClose;
  @override
  State<QueuePane> createState() => _QueuePaneState();
}

class _DisplayRow {
  const _DisplayRow(
    this.key,
    this.entries, {
    this.header = false,
    this.grouped = false,
  });
  final String key;
  final List<QueueEntry<PlaybackItem>> entries;
  final bool header;
  final bool grouped;
}

class _QueuePaneState extends State<QueuePane> {
  final expanded = <String>{};
  List<_DisplayRow> _rows() {
    final items = widget.app.playback.queue.items.toList();
    final rows = <_DisplayRow>[];
    for (var index = 0; index < items.length;) {
      final first = items[index];
      var end = index + 1;
      if (first.groupId != null) {
        while (end < items.length && items[end].groupId == first.groupId) {
          end++;
        }
      }
      final group = items.sublist(index, end);
      final grouped = first.groupId != null && group.length > 1;
      if (grouped) {
        rows.add(
          _DisplayRow(
            'group:${first.groupId}:${first.id}',
            group,
            header: true,
          ),
        );
      }
      if (!grouped || expanded.contains(first.groupId)) {
        rows.addAll(
          group.map(
            (entry) => _DisplayRow(entry.id, [entry], grouped: grouped),
          ),
        );
      }
      index = end;
    }
    return rows;
  }

  void _reorder(List<_DisplayRow> rows, int from, int to) {
    final row = rows[from];
    if (row.header) return;
    final remaining = [...rows]..removeAt(from);
    final player = widget.app.playback;
    final id = row.entries.single.id;
    final old = player.queue.items.indexWhere((entry) => entry.id == id);
    var target = to >= remaining.length
        ? player.queue.items.length
        : player.queue.items.indexWhere(
            (entry) => entry.id == remaining[to].entries.first.id,
          );
    if (target > old) target--;
    player.move(id, target);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.app, widget.app.playback]),
    builder: (context, _) {
      final player = widget.app.playback;
      final compact = isCompactScreen(context);
      final controlSize = touchControlSize(context);
      final items = player.queue.items;
      final window = player.playlistWindow;
      final playable = items
          .where(
            (e) => widget.app.sourceEnabled(
              widget.app.itemProvider(e.value) ?? 'bilibili',
            ),
          )
          .toList();
      final rows = _rows();
      return Material(
        color: Theme.of(context).colorScheme.surface,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                compact ? 12 : 24,
                compact ? 12 : 16,
                6,
              ),
              child: Row(
                children: [
                  Text('播放队列', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.musicSoftSurface,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      child: Text(
                        '${items.length} 首',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭队列',
                    style: desktopIconStyle(size: controlSize),
                    onPressed: widget.onClose,
                    icon: const Icon(PhosphorIconsRegular.x, size: 20),
                  ),
                ],
              ),
            ),
            if (window != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text(
                  window.last - window.first + 1 == window.loaded
                      ? '${window.title} · 第 ${window.first}–${window.last} 首 / 共 ${window.total} 首'
                      : '${window.title} · ${window.current == null ? '已加载 ${window.loaded} 首' : '正在播放第 ${window.current} 首'} / 共 ${window.total} 首',
                  key: const ValueKey('playlist-playback-window'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: [
                  FilledButton.icon(
                    style: desktopButtonStyle(context, filled: true),
                    onPressed: window != null
                        ? player.restartPlaylist
                        : playable.isEmpty
                        ? null
                        : () => player.select(playable.first.id, play: true),
                    icon: const Icon(PhosphorIconsFill.play, size: 16),
                    label: const Text('播放全部'),
                  ),
                  const SizedBox(width: 8),
                  DialogTriggerButton(
                    style: desktopOutlineStyle(context),
                    onPressed: items.isEmpty
                        ? null
                        : () async {
                            final snapshot = items
                                .map(
                                  (entry) => LibrarySelection(
                                    songId: entry.value.songId,
                                    pinnedVersionId:
                                        entry.value.explicitVersionId ??
                                        entry.value.pinnedVersionId,
                                    entry: entry.value.entry,
                                    catalogue: entry.value.catalogue,
                                  ),
                                )
                                .toList();
                            final target = await choosePlaylist(
                              context,
                              widget.app,
                            );
                            if (target == null || !context.mounted) return;
                            try {
                              widget.app.library.addSelections(
                                target,
                                snapshot,
                              );
                              widget.app.changed();
                            } catch (error) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('$error')),
                                );
                              }
                            }
                          },
                    icon: const Icon(PhosphorIconsRegular.playlist, size: 16),
                    child: const Text('加入歌单'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  PlaybackModeButton(app: widget.app, showLabel: true),
                  if (player.queue.mode == PlayMode.shuffle && window == null)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).colorScheme.outline,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: DesktopDropdown<bool>(
                            isExpanded: true,
                            isDense: true,
                            style: Theme.of(context).textTheme.bodySmall,
                            value: player.queue.groupShuffle,
                            items: const [
                              DropdownMenuItem(
                                value: true,
                                child: Text(
                                  '按组随机 · 组内顺序',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              DropdownMenuItem(
                                value: false,
                                child: Text('逐曲随机'),
                              ),
                            ],
                            onChanged: (value) =>
                                player.setGroupShuffle(value!),
                          ),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Divider(),
            ),
            Expanded(
              child: rows.isEmpty
                  ? const EmptyMessage(
                      '队列还是空的',
                      detail: '播放歌曲或将内容加入队列。',
                      icon: PhosphorIconsRegular.queue,
                    )
                  : ReorderableListView.builder(
                      key: const ValueKey('playback-reorderable-queue'),
                      buildDefaultDragHandles: false,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      itemCount: rows.length,
                      onReorderItem: (from, to) => _reorder(rows, from, to),
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        final first = row.entries.first;
                        if (!row.header) {
                          return Padding(
                            key: ValueKey('queue-row:${row.key}'),
                            padding: EdgeInsets.only(
                              left: row.grouped ? 12 : 0,
                            ),
                            child: _track(context, first, index),
                          );
                        }
                        final current = row.entries
                            .where(
                              (entry) => entry.id == player.queue.currentId,
                            )
                            .firstOrNull;
                        final groupId = first.groupId!;
                        final allMembers = items
                            .where((entry) => entry.groupId == groupId)
                            .toList();
                        return Container(
                          key: ValueKey(row.key),
                          margin: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            color: current == null
                                ? Colors.transparent
                                : Theme.of(context).colorScheme.secondary
                                      .withValues(alpha: .08),
                          ),
                          child: ListTile(
                            dense: true,
                            minTileHeight: 56,
                            contentPadding: const EdgeInsets.only(
                              left: 8,
                              right: 4,
                            ),
                            leading: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  expanded.contains(groupId)
                                      ? PhosphorIconsRegular.caretDown
                                      : PhosphorIconsRegular.caretRight,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                const Icon(PhosphorIconsRegular.list, size: 18),
                              ],
                            ),
                            title: Text(
                              first.groupTitle ?? '视频分曲',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: current == null
                                        ? null
                                        : Theme.of(context)
                                              .colorScheme
                                              .secondary,
                                  ),
                            ),
                            subtitle: Text(
                              current == null
                                  ? '${row.entries.length} 首分曲 · 展开选曲'
                                  : '${player.playing ? '正在播放' : '当前'}第 ${row.entries.indexOf(current) + 1}/${row.entries.length} 首 · ${current.value.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => setState(() {
                              if (!expanded.add(groupId)) {
                                expanded.remove(groupId);
                              }
                            }),
                            trailing: compact
                                ? IconButton(
                                    tooltip: '整组操作 ${first.groupTitle}',
                                    style: desktopIconStyle(size: controlSize),
                                    icon: const Icon(
                                      PhosphorIconsRegular.dotsThree,
                                      size: 20,
                                    ),
                                    onPressed: () async {
                                      final picked =
                                          await showMobileActionSheet(
                                            context,
                                            title: first.groupTitle ?? '分组操作',
                                            subtitle:
                                                '${allMembers.length} 首队列曲目',
                                            actions: [
                                              RowAction(
                                                'remove',
                                                '移除整组（${allMembers.length} 首）',
                                                PhosphorIconsRegular.trash,
                                              ),
                                            ],
                                          );
                                      if (picked == 'remove') {
                                        for (final member in allMembers) {
                                          player.remove(member.id);
                                        }
                                      }
                                    },
                                  )
                                : DesktopPopupMenuButton<String>(
                                    tooltip: '整组操作 ${first.groupTitle}',
                                    style: desktopIconStyle(),
                                    icon: const Icon(
                                      PhosphorIconsRegular.dotsThree,
                                      size: 20,
                                    ),
                                    onSelected: (_) {
                                      for (final member in allMembers) {
                                        player.remove(member.id);
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'remove',
                                        child: Text(
                                          '移除整组（${allMembers.length} 首）',
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        );
                      },
                    ),
            ),
            if (items.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 12, 10),
                child: Row(
                  children: [
                    Text(
                      '${items.length} 首音乐',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const Spacer(),
                    TextButton.icon(
                      style: desktopButtonStyle(context),
                      onPressed: player.clear,
                      icon: const Icon(PhosphorIconsRegular.trash, size: 15),
                      label: const Text('清空队列并停止'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
  Widget _track(
    BuildContext context,
    QueueEntry<PlaybackItem> entry,
    int displayIndex,
  ) {
    final player = widget.app.playback;
    final compact = isCompactScreen(context);
    final provider = widget.app.itemProvider(entry.value);
    final blocked = provider != null && !widget.app.sourceEnabled(provider);
    final current = player.queue.currentId == entry.id;
    final index = player.queue.items.indexWhere((item) => item.id == entry.id);
    return Opacity(
      opacity: blocked ? .48 : 1,
      child: TrackRow(
        title: entry.value.title,
        subtitle:
            '${blocked ? '来源暂不支持 · ' : ''}${current ? '${player.playing ? '正在播放' : '当前歌曲'} · ' : ''}${entry.value.artists.join(' / ')}',
        artwork: entry.value.artwork,
        selected: current,
        leading: SizedBox(
          width: 24,
          child: player.pendingId == entry.id
              ? const Center(
                  child: SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : current
              ? Icon(
                  player.playing
                      ? PhosphorIconsRegular.equalizer
                      : PhosphorIconsRegular.musicNotes,
                  size: 18,
                  color: Theme.of(context).colorScheme.secondary,
                )
              : Text(
                  '${index + 1}'.padLeft(2, '0'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
        ),
        onPlay: blocked ? null : () => player.select(entry.id, play: true),
        menuTitle: entry.value.title,
        trailing: ReorderableDragStartListener(
          key: ValueKey('queue-drag:${entry.id}'),
          index: displayIndex,
          child: Tooltip(
            message: '拖动重排',
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: SizedBox(
                width: compact ? 48 : null,
                height: compact ? 48 : null,
                child: const ColoredBox(
                  color: Colors.transparent,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Center(
                      child: Icon(
                        PhosphorIconsRegular.dotsSixVertical,
                        size: 16,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        actions: [
          RowAction(
            'play',
            '播放此项',
            PhosphorIconsRegular.play,
            enabled: !blocked,
          ),
          if (!current)
            const RowAction('next', '移到下一首', PhosphorIconsRegular.skipForward),
          if (!current && index < player.queue.items.length - 1)
            const RowAction('tail', '移到队尾', PhosphorIconsRegular.queue),
          if (index > 0)
            const RowAction('up', '向上移动', PhosphorIconsRegular.arrowUp),
          if (index < player.queue.items.length - 1)
            const RowAction('down', '向下移动', PhosphorIconsRegular.arrowDown),
          const RowAction('remove', '从播放队列移除', PhosphorIconsRegular.trash),
        ],
        onAction: (action) {
          switch (action) {
            case 'play':
              if (!blocked) player.select(entry.id, play: true);
            case 'remove':
              player.remove(entry.id);
            case 'next':
              player.moveNext(entry.id);
            case 'tail':
              player.moveToTail(entry.id);
            case 'up':
              player.move(entry.id, index - 1);
            case 'down':
              player.move(entry.id, index + 1);
          }
        },
      ),
    );
  }
}
