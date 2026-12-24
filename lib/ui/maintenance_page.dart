import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../app_state.dart';
import '../data/library_store.dart';
import '../data/maintenance_models.dart';
import '../data/models.dart';
import 'actions.dart';
import 'desktop_menu.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';
import 'dialog_focus.dart';

Future<bool> reviewMaintenance(
  BuildContext context,
  AppState app,
  MaintenanceAction action,
) async {
  final preview = app.library.previewMaintenance(action);
  final sourceKeys = preview.affectedVersions
      .map((id) => app.library.version(id)?.sourceKey)
      .whereType<String>()
      .toSet();
  final queue = app.playback.queue.items
      .where(
        (q) =>
            preview.affectedSongs.contains(q.value.songId) ||
            preview.affectedVersions.contains(q.value.pinnedVersionId) ||
            preview.affectedVersions.contains(q.value.explicitVersionId) ||
            sourceKeys.contains(q.value.entry?.ref.key),
      )
      .toList();
  final applied = await showDialogReturningFocus<bool>(
    context,
    (context) => MusicDialog(
      title: '资料变更影响预览',
      width: 820,
      height: 640,
      body: ListView(
        children: [
          Text(
            preview.describe(),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 20),
          Text(
            '当前队列有 ${queue.length} 个相关条目，队列身份和当前音频保持。已删除／移动的指定版本下次读取时需要重新选择；成员取消固定后跟随歌曲选择。',
          ),
          const SizedBox(height: 12),
          const Text('歌词和偏移按来源保留。远端资源不会在这一步写入；最后一个 BV 贡献解除后，需到收藏夹关联中另行预览与确认。'),
          const SizedBox(height: 20),
          for (final id in preview.affectedSongs)
            ListTile(
              title: Text(app.library.song(id)?.title ?? id),
              subtitle: Text('歌曲身份 $id'),
            ),
          for (final id in preview.affectedVersions)
            ListTile(
              title: Text(app.library.version(id)?.label ?? id),
              subtitle: Text(app.library.version(id)?.sourceKey ?? id),
            ),
          if (preview.impact['remoteRemovals'] is List)
            for (final removal
                in (preview.impact['remoteRemovals'] as List).cast<Map>())
              Text('待单独预览的远端 BV：${removal['bvid']}'),
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          TextButton(
            style: compactTouchButtonStyle(context),
            key: const ValueKey('maintenance-preview-cancel'),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('maintenance-preview-commit'),
            onPressed: () {
              try {
                app.library.commitMaintenance(preview);
                for (final id in preview.affectedSongs) {
                  final resolved = app.library.resolveSongId(id),
                      song = app.library.song(resolved);
                  if (song == null) continue;
                  for (final q
                      in app.playback.queue.items
                          .where((q) => q.value.songId == id)
                          .toList()) {
                    app.playback.updateQueueItem(
                      q.id,
                      app.songItem(
                        song,
                        pinnedVersionId: q.value.pinnedVersionId,
                        explicitVersionId: q.value.explicitVersionId,
                        playlistMemberId: q.value.playlistMemberId,
                      ),
                    );
                  }
                  app.refreshSong(resolved);
                }
                app.changed();
                Navigator.pop(context, true);
              } catch (failure) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(readableError(failure))));
              }
            },
            child: const Text('应用已预览变更'),
          ),
        ],
      ),
    ),
  );
  return applied == true;
}

class MaintenancePage extends StatefulWidget {
  const MaintenancePage({super.key, required this.app, required this.actions});
  final AppState app;
  final MusicActions actions;
  @override
  State<MaintenancePage> createState() => _MaintenancePageState();
}

class _MaintenancePageState extends State<MaintenancePage> {
  final query = TextEditingController();
  final selected = <String>{};
  List<({LibrarySong song, LibraryVersion version})> rows = [];
  List<String> _searchTitles = const [];
  List<LibrarySong> emptySongs = const [];
  int revision = -1;
  bool busy = false, cancelled = false;
  String filter = 'all';
  String? error, message;
  CancelToken? checking;
  AppState get app => widget.app;
  @override
  void dispose() {
    query.dispose();
    cancelled = true;
    checking?.cancel();
    super.dispose();
  }

  Future<void> run(Future<void> Function() work) async {
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      await work();
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> check() => run(() async {
    cancelled = false;
    final token = checking = CancelToken();
    final result = await app.library.checkVersions(
      selected.toList(),
      read: (ref) => app.metadata(ref, fresh: true, cancelToken: token),
      enabled: app.sourceEnabled,
      cancelled: () => cancelled || token.isCancelled || !mounted,
    );
    if (mounted) {
      setState(
        () => message =
            '已检查 ${result.checked} 个版本：明确失效 ${result.unavailable}、暂不能确认 ${result.uncertain}、来源关闭跳过 ${result.skipped}。${result.stoppedReason == null ? '' : '暂时失败后停止，未清理资料。'}',
      );
    }
    app.changed();
  });
  Future<String?> target() {
    final songs = app.library.managedSongs(limit: 5000);
    return showMusicSheetOrDialog<String>(
      context,
      (context) => MusicDialog(
        title: '选择目标歌曲',
        width: 620,
        height: 560,
        mobileSheet: true,
        body: ListView.builder(
          itemCount: songs.length,
          itemBuilder: (context, index) {
            final song = songs[index];
            return ListTile(
              minTileHeight: isCompactScreen(context) ? 52 : null,
              title: Text(
                song.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                song.artists.join(' / '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.pop(context, song.id),
            );
          },
        ),
      ),
      returnFocus: true,
    );
  }

  Future<void> batch(String type) => run(() async {
    final destination = type.contains('move') || type.contains('group')
        ? await target()
        : null;
    if (!mounted ||
        (type.contains('move') || type.contains('group')) &&
            destination == null) {
      return;
    }
    final applied = await reviewMaintenance(
      context,
      app,
      MaintenanceAction(
        type,
        targetId: destination,
        versionIds: selected.toList(),
      ),
    );
    if (applied && mounted) {
      setState(() {
        selected.clear();
        message = '资料已更新。';
      });
    }
  });
  Future<void> suggestions() => run(() async {
    final buckets = <String, List<LibrarySong>>{};
    for (final song in app.library.managedSongs(limit: 5000)) {
      final title = song.title.trim().toLowerCase(),
          artist = song.artists.map((a) => a.trim().toLowerCase()).join('/');
      if (title.runes.length < 2 || artist.isEmpty) continue;
      buckets.putIfAbsent('$title:$artist', () => []).add(song);
    }
    final groups = buckets.values.where((g) => g.length > 1).toList();
    if (!mounted) return;
    await showDialogReturningFocus<void>(context, (context) {
      final compact = isCompactScreen(context);
      final touchStyle = compactTouchButtonStyle(context);
      return MusicDialog(
        title: '歌曲归组建议',
        width: 760,
        height: 640,
        body: ListView(
          children: [
            const Text('仅列出歌名与歌手完全一致的独立歌曲。目标人工资料与默认版本保留；每项仍先预览影响。'),
            const SizedBox(height: 16),
            if (groups.isEmpty) const EmptyMessage('没有明确的同名同歌手建议'),
            for (final group in groups)
              if (compact)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.musicSoftSurface,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${group.first.title} · ${group.first.artists.join(' / ')}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${group.length} 首独立资料',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: () async {
                              final others = group
                                  .skip(1)
                                  .expand((s) => app.library.versions(s.id))
                                  .map((v) => v.id)
                                  .toList();
                              await reviewMaintenance(
                                context,
                                app,
                                MaintenanceAction(
                                  'group-versions',
                                  targetId: group.first.id,
                                  versionIds: others,
                                ),
                              );
                            },
                            child: const Text('预览归组'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                ListTile(
                  title: Text(
                    '${group.first.title} · ${group.first.artists.join(' / ')}',
                  ),
                  subtitle: Text('${group.length} 首独立资料'),
                  trailing: TextButton(
                    onPressed: () async {
                      final others = group
                          .skip(1)
                          .expand((s) => app.library.versions(s.id))
                          .map((v) => v.id)
                          .toList();
                      await reviewMaintenance(
                        context,
                        app,
                        MaintenanceAction(
                          'group-versions',
                          targetId: group.first.id,
                          versionIds: others,
                        ),
                      );
                    },
                    child: const Text('预览归组'),
                  ),
                ),
          ],
        ),
        footer: TextButton(
          style: touchStyle,
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      );
    });
  });
  @override
  Widget build(BuildContext context) {
    final currentRevision = app.library.revision;
    if (revision != currentRevision) {
      revision = currentRevision;
      rows = app.library.maintenanceRows();
      _searchTitles = [
        for (final row in rows)
          '${row.song.title} ${row.song.artists.join(' ')} ${row.version.label} ${row.version.sourceKey}'
              .toLowerCase(),
      ];
      final versionIds = rows.map((r) => r.version.id).toSet();
      selected.removeWhere((id) => !versionIds.contains(id));
      final withSources = rows.map((r) => r.song.id).toSet();
      emptySongs = app.library
          .managedSongs(limit: 5000)
          .where((s) => !withSources.contains(s.id))
          .toList();
    }
    final text = query.text.trim().toLowerCase();
    bool matchesFilter(LibraryVersion version, String kind) {
      final state = (version.data['availability'] as Map?)?['state'];
      return switch (kind) {
        'unavailable' => state == 'unavailable',
        'pending' =>
          state == null || state == 'unknown' || state == 'uncertain',
        _ => true,
      };
    }

    final counts = {'all': 0, 'unavailable': 0, 'pending': 0};
    final visible = <({LibrarySong song, LibraryVersion version})>[];
    for (final (index, row) in rows.indexed) {
      if (text.isNotEmpty && !_searchTitles[index].contains(text)) continue;
      counts['all'] = counts['all']! + 1;
      if (matchesFilter(row.version, 'unavailable')) {
        counts['unavailable'] = counts['unavailable']! + 1;
      }
      if (matchesFilter(row.version, 'pending')) {
        counts['pending'] = counts['pending']! + 1;
      }
      if (matchesFilter(row.version, filter)) visible.add(row);
    }
    final insets = MusicPageInsets.of(context);
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);

    Future<void> openBatchSheet() async {
      final chosen = await showMobileActionSheet(
        context,
        title: '批量整理（已选 ${selected.length} 个版本）',
        actions: const [
          RowAction(
            'move-versions',
            '预览移动选中版本',
            PhosphorIconsRegular.arrowsLeftRight,
          ),
          RowAction('group-versions', '预览归组选中版本', PhosphorIconsRegular.stack),
          RowAction(
            'delete-versions',
            '预览删除选中版本',
            PhosphorIconsRegular.trash,
            danger: true,
          ),
        ],
      );
      if (mounted && chosen != null) await batch(chosen);
    }

    final headerBlock = Padding(
      padding: EdgeInsets.only(right: insets.scrollbarGutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '先检查或预览影响，再提交资料变更。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    style: touchStyle,
                    onPressed: busy ? null : suggestions,
                    child: const Text('归组建议'),
                  ),
                ],
              ),
            )
          else
            PageHeading(
              '歌曲资料整理',
              subtitle: '先检查或预览影响，再提交资料变更。',
              actions: [
                TextButton(
                  onPressed: busy ? null : suggestions,
                  child: const Text('归组建议'),
                ),
              ],
            ),
          TextField(
            key: const ValueKey('maintenance-search'),
            controller: query,
            decoration: const InputDecoration(hintText: '搜索歌名、歌手、BV 或版本'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          MusicSegmentedTabs<String>(
            scrollable: compact,
            labels: const {
              'all': '全部版本',
              'unavailable': '明确失效',
              'pending': '待检查',
            },
            badges: {
              'all': '${counts['all'] ?? 0}',
              'unavailable': '${counts['unavailable'] ?? 0}',
              'pending': '${counts['pending'] ?? 0}',
            },
            selected: filter,
            onSelected: (value) => setState(() => filter = value),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('已选 ${selected.length} / ${visible.length} 个版本'),
              OutlinedButton(
                key: const ValueKey('maintenance-check'),
                onPressed: busy || selected.isEmpty || selected.length > 20
                    ? null
                    : check,
                child: const Text('检查来源（最多 20）'),
              ),
              TextButton(
                style: touchStyle,
                onPressed: busy || selected.isEmpty
                    ? null
                    : () => batch('clean-unavailable'),
                child: const Text('预览清理明确失效'),
              ),
              if (compact)
                OutlinedButton.icon(
                  key: const ValueKey('maintenance-batch-sheet'),
                  onPressed: busy || selected.isEmpty ? null : openBatchSheet,
                  icon: const Icon(PhosphorIconsRegular.dotsThree, size: 18),
                  label: const Text('批量整理'),
                )
              else
                DesktopPopupMenuButton<String>(
                  enabled: !busy && selected.isNotEmpty,
                  onSelected: batch,
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'move-versions',
                      child: Text('预览移动选中版本'),
                    ),
                    PopupMenuItem(
                      value: 'group-versions',
                      child: Text('预览归组选中版本'),
                    ),
                    PopupMenuItem(
                      value: 'delete-versions',
                      child: Text('预览删除选中版本'),
                    ),
                  ],
                  label: const Text('批量整理'),
                ),
              if (busy)
                TextButton(
                  style: touchStyle,
                  onPressed: () {
                    cancelled = true;
                    checking?.cancel();
                  },
                  child: const Text('取消检查'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ResourceNotice(busy: busy, error: error, message: message),
          if (emptySongs.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${emptySongs.length} 首资料暂未关联来源：'),
                for (final song in emptySongs.take(4))
                  TextButton(
                    style: touchStyle,
                    onPressed: () => widget.actions.song(song.id),
                    child: Text(song.title),
                  ),
              ],
            ),
        ],
      ),
    );

    Widget buildRow(int index) {
      final row = visible[index], v = row.version;
      final state = (v.data['availability'] as Map?)?['state'];
      return ListTile(
        key: ValueKey('maintenance-version-${v.id}'),
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 4, vertical: 4)
            : null,
        leading: Checkbox(
          value: selected.contains(v.id),
          onChanged: busy
              ? null
              : (on) => setState(() {
                  if (on == true) {
                    selected.add(v.id);
                  } else {
                    selected.remove(v.id);
                  }
                }),
        ),
        title: Text(
          '${row.song.title} · ${v.label}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${row.song.artists.join(' / ')} · ${v.ref.provider == 'bilibili' ? 'B站' : v.ref.provider} · ${state == 'unavailable'
              ? '明确失效'
              : state == 'uncertain'
              ? '暂不能确认'
              : '未判定失效'}\n${v.ref.id}${v.ref.cid == null ? '' : ' · cid ${v.ref.cid}'}',
        ),
        trailing: IconButton(
          tooltip: '编辑歌曲与版本',
          onPressed: busy ? null : () => widget.actions.song(row.song.id),
          icon: const Icon(PhosphorIconsRegular.pencilSimple, size: 18),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: insets.top),
      child: compact
          ? CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: headerBlock),
                SliverPadding(
                  padding: EdgeInsets.only(right: insets.scrollbarGutter),
                  sliver: SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (_, index) => buildRow(index),
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                headerBlock,
                Expanded(
                  child: ListView.builder(
                    padding: EdgeInsets.only(right: insets.scrollbarGutter),
                    itemCount: visible.length,
                    itemBuilder: (_, index) => buildRow(index),
                  ),
                ),
              ],
            ),
    );
  }
}
