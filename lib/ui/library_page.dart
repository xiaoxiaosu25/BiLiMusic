import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../playback/controller.dart';
import 'actions.dart';
import 'desktop_menu.dart';
import 'theme.dart';
import 'desktop_dropdown.dart';
import 'widgets.dart';

class LibraryToolbarController {
  VoidCallback? toggleSearch;
  VoidCallback? openManage;
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.app,
    required this.actions,
    this.toolbarController,
  });
  final AppState app;
  final MusicActions actions;
  final LibraryToolbarController? toolbarController;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  AppState get app => widget.app;
  MusicActions get actions => widget.actions;
  late final bool favorites = app.page == AppPage.favorites;
  late final String? playlistId = favorites ? null : app.playlistId;
  late final view = app.libraryView(playlistId ?? 'system:favorites');
  late final search = TextEditingController(text: view.query);
  final searchFocus = FocusNode(debugLabel: '搜索歌单内音乐');
  late final scroll = ScrollController(initialScrollOffset: view.scrollOffset);
  List<LibraryRow> rows = const [];
  List<LibraryRow> visible = const [];
  (int, int, int, int)? revision;
  List<LibraryRow>? sortedRows;
  LibrarySort? rowOrder;
  String? selectedQuery;
  LibrarySort? selectedSort;
  LibraryPlaylist? playlist;
  bool _mobileSearchOpen = false;
  late final ValueNotifier<(String?, bool)> _playingRow = ValueNotifier(
    _currentPlaybackRow(),
  );

  (String?, bool) _currentPlaybackRow() {
    final current = app.playback.queue.current?.value;
    final id = favorites ? current?.songId : current?.playlistMemberId;
    return (id, id != null && app.playback.playing);
  }

  void _playbackChanged() => _playingRow.value = _currentPlaybackRow();

  void _toggleMobileSearch() {
    if (!mounted) return;
    final showMobileSearch = _mobileSearchOpen || view.query.isNotEmpty;
    setState(() {
      if (showMobileSearch && view.query.isEmpty) {
        _mobileSearchOpen = false;
      } else {
        _mobileSearchOpen = true;
        resetScroll();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) searchFocus.requestFocus();
        });
      }
    });
  }

  void _bindToolbar(LibraryToolbarController? controller) {
    if (controller == null) return;
    controller
      ..toggleSearch = _toggleMobileSearch
      ..openManage = _openMobileManage;
  }

  void _unbindToolbar(LibraryToolbarController? controller) {
    if (controller == null) return;
    if (controller.toggleSearch == _toggleMobileSearch) {
      controller.toggleSearch = null;
    }
    if (controller.openManage == _openMobileManage) {
      controller.openManage = null;
    }
  }

  @override
  void initState() {
    super.initState();
    app.playback.addListener(_playbackChanged);
    _bindToolbar(widget.toolbarController);
    scroll.addListener(() => view.scrollOffset = scroll.position.pixels);
    searchFocus.addListener(() {
      if (searchFocus.hasFocus) {
        view.searchFocused = true;
        view.focusedRow = null;
      }
    });
    if (view.searchFocused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) searchFocus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant LibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.toolbarController != widget.toolbarController) {
      _unbindToolbar(oldWidget.toolbarController);
      _bindToolbar(widget.toolbarController);
    }
  }

  @override
  void dispose() {
    _unbindToolbar(widget.toolbarController);
    app.playback.removeListener(_playbackChanged);
    _playingRow.dispose();
    search.dispose();
    searchFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void refresh() {
    final currentRevision = app.library.collectionRevision(playlistId);
    if (revision != currentRevision) {
      revision = currentRevision;
      playlist = playlistId == null
          ? null
          : app.library
                .playlists()
                .where((item) => item.id == playlistId)
                .firstOrNull;
      rows = app.library.collectionRows(playlistId: playlistId);
      selectedQuery = null;
      sortedRows = null;
    }
    final query = view.query.trim().toLowerCase();
    if (selectedQuery == query && selectedSort == view.sort) return;
    selectedQuery = query;
    selectedSort = view.sort;
    if (sortedRows == null || rowOrder != view.sort) {
      rowOrder = view.sort;
      sortedRows = view.sort == LibrarySort.manual ? rows : [...rows];
      if (view.sort != LibrarySort.manual) {
        sortedRows!.sort((a, b) {
          final result = switch (view.sort) {
            LibrarySort.title => a.titleSortKey.compareTo(b.titleSortKey),
            LibrarySort.artist => a.artistSortKey.compareTo(b.artistSortKey),
            LibrarySort.newest => b.addedAt.compareTo(a.addedAt),
            LibrarySort.manual => 0,
          };
          return result == 0 ? a.position.compareTo(b.position) : result;
        });
      }
    }
    final ordered = sortedRows!;
    visible = query.isEmpty
        ? ordered
        : ordered.where((row) => row.searchText.contains(query)).toList();
  }

  bool blocked(LibraryRow row) => !app.canQueueRow(row);
  String get playLabel =>
      visible.length > PlaybackController.capacity ? '选择范围播放' : '播放全部';
  Future<void> playVisible({String? startId}) => actions.queueRows(
    visible,
    playlistTitle: name,
    query: view.query.trim(),
    sort: view.sort.name,
    startId: startId,
  );
  String get name => favorites ? '我的收藏' : playlist?.name ?? '歌单';
  bool get canReorder =>
      view.sort == LibrarySort.manual &&
      view.query.trim().isEmpty &&
      visible.length == rows.length;

  void resetScroll() {
    view.scrollOffset = 0;
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> reorder(int from, int to) => actions.perform(() {
    if (!canReorder ||
        from < 0 ||
        to < 0 ||
        from >= rows.length ||
        to >= rows.length) {
      return;
    }
    final ids = rows.map((row) => row.id).toList();
    ids.insert(to, ids.removeAt(from));
    if (favorites) {
      app.library.reorderFavorites(ids);
    } else {
      app.library.reorderMembers(playlistId!, ids);
    }
    app.changed();
  });

  Widget row(int index, double height) {
    final entry = visible[index];
    final song = entry.song;
    final member = entry.member;
    final (playingId, isPlaying) = _playingRow.value;
    final selected = playingId == (member?.id ?? song.id);
    final unavailable = blocked(entry);
    final chosen = entry.chosenVersion;
    final compact = isCompactScreen(context);
    final subtitle = [
      if (unavailable) '来源暂不支持',
      song.artists.isEmpty ? '歌手待整理' : song.artists.join(' / '),
      if (compact && entry.versionCount > 1) '${entry.versionCount} 个版本',
      if (member?.pinnedVersionId != null) '固定 · ${chosen?.label ?? '版本已移除'}',
    ].join(' · ');
    final canMove = canReorder && rows.length > 1;
    void play() => actions.playOne(app.rowItem(entry));
    return Container(
      key: ValueKey(entry.id),
      height: height,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Opacity(
        opacity: unavailable ? .48 : 1,
        child: TrackRow(
          key: ValueKey('library-row-${entry.id}'),
          libraryResult: true,
          title: song.title,
          subtitle: subtitle,
          artwork: song.artwork,
          index: index,
          favorite: entry.favorite,
          selected: selected,
          playing: selected && isPlaying,
          autofocus: view.focusedRow == entry.id,
          onFocused: () {
            view.focusedRow = entry.id;
            view.searchFocused = false;
          },
          onPlay: unavailable ? null : play,
          onFavorite: () => actions.perform(() {
            app.library.setFavorite(song.id, !entry.favorite);
            app.changed();
          }),
          beforeFavorite: !compact && entry.versionCount > 1
              ? TextButton(
                  key: ValueKey('library-versions-${entry.id}'),
                  style: desktopControlFeedback(
                    context,
                    desktopButtonStyle(context),
                  ),
                  onPressed: () =>
                      actions.versions(songId: song.id, member: member),
                  child: Text('${entry.versionCount} 个版本'),
                )
              : null,
          trailing: canMove
              ? ReorderableDragStartListener(
                  key: ValueKey('library-drag-${entry.id}'),
                  index: index,
                  child: Tooltip(
                    message: '拖动调整顺序',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: SizedBox(
                        width: compact ? 36 : 28,
                        height: compact ? 44 : 36,
                        child: const Icon(
                          PhosphorIconsRegular.dotsSixVertical,
                          size: 16,
                        ),
                      ),
                    ),
                  ),
                )
              : null,
          menuTitle: song.title,
          menuSubtitle: chosen == null
              ? '播放时自动匹配'
              : '${member?.pinnedVersionId == null ? '默认' : '歌单固定'} · ${chosen.label}',
          actions: [
            RowAction(
              'play',
              '立即播放',
              PhosphorIconsRegular.play,
              enabled: !blocked(entry),
            ),
            if (visible.length > PlaybackController.capacity)
              RowAction(
                'play-from',
                '从这里连续播放',
                PhosphorIconsRegular.play,
                enabled: !unavailable,
              ),
            const RowAction('next', '下一首播放', PhosphorIconsRegular.queue),
            const RowAction('queue', '加入队尾', PhosphorIconsRegular.queue),
            const RowAction.divider(),
            RowAction(
              'favorite',
              entry.favorite ? '取消收藏' : '收藏',
              PhosphorIconsRegular.heart,
            ),
            const RowAction('playlist', '加入歌单', PhosphorIconsRegular.plus),
            const RowAction(
              'versions',
              '播放版本',
              PhosphorIconsRegular.musicNotes,
            ),
            const RowAction('song', '歌曲与版本', PhosphorIconsRegular.musicNotes),
            if (member != null)
              const RowAction('pin', '歌单播放版本', PhosphorIconsRegular.pushPin),
            if (chosen?.entry != null) ...[
              const RowAction.divider(),
              if (chosen?.entry?.uploaderId != null)
                const RowAction(
                  'creator',
                  '查看 UP / 博主',
                  PhosphorIconsRegular.users,
                ),
              const RowAction('url', '打开原视频', PhosphorIconsRegular.link),
              const RowAction('copy', '复制来源链接', PhosphorIconsRegular.copy),
            ],
            const RowAction.divider(),
            RowAction(
              'up',
              '上移',
              PhosphorIconsRegular.arrowUp,
              enabled: canMove && entry.position > 0,
            ),
            RowAction(
              'down',
              '下移',
              PhosphorIconsRegular.arrowDown,
              enabled: canMove && entry.position < rows.length - 1,
            ),
            if (member != null)
              const RowAction(
                'remove',
                '从歌单移除',
                PhosphorIconsRegular.trash,
                danger: true,
              ),
          ],
          onAction: (id) {
            switch (id) {
              case 'play':
                if (!blocked(entry)) play();
              case 'play-from':
                if (!blocked(entry)) playVisible(startId: entry.id);
              case 'favorite':
                actions.perform(() {
                  app.library.setFavorite(song.id, !entry.favorite);
                  app.changed();
                });
              case 'up':
                reorder(entry.position, entry.position - 1);
              case 'down':
                reorder(entry.position, entry.position + 1);
              default:
                actions.actSong(id, song, member: member);
            }
          },
        ),
      ),
    );
  }

  List<PopupMenuEntry<String>> manageItems() => [
    PopupMenuItem(
      enabled: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: Theme.of(context).textTheme.labelLarge),
          Text(
            '${visible.length} 首歌曲',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
    const PopupMenuDivider(),
    PopupMenuItem(
      value: 'play',
      enabled: visible.any((r) => !blocked(r)),
      child: Text(playLabel),
    ),
    PopupMenuItem(
      value: 'queue',
      enabled: visible.any((r) => !blocked(r)),
      child: const Text('加入队尾'),
    ),
    const PopupMenuDivider(),
    const PopupMenuItem(value: 'cover', child: Text('更换封面…')),
    if (!favorites) const PopupMenuItem(value: 'rename', child: Text('歌单改名')),
    const PopupMenuItem(value: 'new', child: Text('新建歌单')),
    const PopupMenuItem(value: 'songs', child: Text('歌曲管理')),
    const PopupMenuItem(value: 'backup', child: Text('导入 / 导出')),
    if (!favorites) ...[
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'delete',
        child: Text(
          '删除歌单',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    ],
  ];

  void _handleManageAction(String id) {
    final current = playlist;
    switch (id) {
      case 'play':
        playVisible();
      case 'queue':
        actions.queueRows(visible, append: true);
      case 'cover':
        actions.collectionCover(playlist: current);
      case 'rename':
        if (current != null) actions.renamePlaylist(current);
      case 'new':
        actions.addPlaylist();
      case 'songs':
        app.navigate(AppPage.songs);
      case 'backup':
        actions.backups();
      case 'delete':
        if (current != null) actions.deletePlaylist(current);
    }
  }

  Future<void> _openMobileManage() async {
    final canPlay = visible.any((r) => !blocked(r));
    final selected = await showMobileActionSheet(
      context,
      title: name,
      subtitle: '${visible.length} 首歌曲',
      actions: [
        RowAction(
          'play',
          playLabel,
          PhosphorIconsRegular.play,
          enabled: canPlay,
        ),
        RowAction(
          'queue',
          '加入队尾',
          PhosphorIconsRegular.queue,
          enabled: canPlay,
        ),
        const RowAction.divider(),
        const RowAction('cover', '更换封面…', PhosphorIconsRegular.image),
        if (!favorites)
          const RowAction('rename', '歌单改名', PhosphorIconsRegular.pencilSimple),
        const RowAction('new', '新建歌单', PhosphorIconsRegular.plus),
        if (!favorites) ...[
          const RowAction.divider(),
          const RowAction(
            'delete',
            '删除歌单',
            PhosphorIconsRegular.trash,
            danger: true,
          ),
        ],
      ],
    );
    if (mounted && selected != null) _handleManageAction(selected);
  }

  @override
  Widget build(BuildContext context) {
    refresh();
    if (!favorites && playlist == null) {
      return const EmptyMessage('歌单已不存在', detail: '请从音乐库重新选择。');
    }
    final compact = isCompactScreen(context);
    final showMobileSearch = _mobileSearchOpen || view.query.isNotEmpty;
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    // Two text lines, TrackRow padding, the separator and pixel rounding.
    final rowHeight = math
        .max(
          compact ? 70.0 : 64.0,
          (compact ? 26 : 22) +
              scaler.scale(text.bodyLarge?.fontSize ?? 15) *
                  (text.bodyLarge?.height ?? 1.6) +
              scaler.scale(text.bodySmall?.fontSize ?? 12) *
                  (text.bodySmall?.height ?? 1.5),
        )
        .ceilToDouble();
    final cover =
        (favorites
            ? app.library.preference<String?>('desktopFavoritesCover', null)
            : playlist?.cover) ??
        rows.map((row) => row.song.artwork).whereType<String>().firstOrNull;
    final insets = MusicPageInsets.of(context);
    return Padding(
      padding: EdgeInsets.only(top: insets.top),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(right: insets.scrollbarGutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final small = constraints.maxWidth < 480;
                    final countLabel = visible.length == rows.length
                        ? '${rows.length} 首歌曲'
                        : '${visible.length} / ${rows.length} 首歌曲';
                    if (compact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              _CollectionCover(
                                cover: cover,
                                size: 76,
                                touchBadge: true,
                                onTap: () =>
                                    actions.collectionCover(playlist: playlist),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      countLabel,
                                      key: const ValueKey(
                                        'library-result-count',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          MobileActionBar(
                            primary: FilledButton.icon(
                              key: const ValueKey('library-play-all'),
                              style: mobilePillButtonStyle(
                                context,
                                filled: true,
                              ),
                              onPressed: !visible.any((r) => !blocked(r))
                                  ? null
                                  : playVisible,
                              icon: const Icon(
                                PhosphorIconsFill.play,
                                size: 16,
                              ),
                              label: Text(
                                playLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            secondary: [
                              OutlinedButton.icon(
                                key: const ValueKey('library-manage'),
                                style: mobilePillButtonStyle(
                                  context,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                ),
                                onPressed: _openMobileManage,
                                icon: const Icon(
                                  PhosphorIconsRegular.dotsThree,
                                  size: 20,
                                ),
                                label: const Text(
                                  '管理',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _CollectionCover(
                          cover: cover,
                          size: small ? 80 : 128,
                          touchBadge: false,
                          onTap: () =>
                              actions.collectionCover(playlist: playlist),
                        ),
                        SizedBox(width: small ? 16 : 24),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${rows.length} 首歌曲',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                children: [
                                  FilledButton.icon(
                                    key: const ValueKey('library-play-all'),
                                    style:
                                        desktopButtonStyle(
                                          context,
                                          filled: true,
                                        ).copyWith(
                                          minimumSize:
                                              const WidgetStatePropertyAll(
                                                Size(120, 40),
                                              ),
                                        ),
                                    onPressed: !visible.any((r) => !blocked(r))
                                        ? null
                                        : playVisible,
                                    icon: const Icon(
                                      PhosphorIconsFill.play,
                                      size: 18,
                                    ),
                                    label: Text(playLabel),
                                  ),
                                  DesktopPopupMenuButton<String>(
                                    key: const ValueKey('library-manage'),
                                    tooltip: '歌单管理',
                                    outlined: true,
                                    style: desktopOutlineStyle(context)
                                        .copyWith(
                                          minimumSize:
                                              const WidgetStatePropertyAll(
                                                Size(92, 40),
                                              ),
                                        ),
                                    constraints: const BoxConstraints.tightFor(
                                      width: 208,
                                    ),
                                    itemBuilder: (_) => manageItems(),
                                    onSelected: _handleManageAction,
                                    label: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          PhosphorIconsRegular.dotsThree,
                                          size: 20,
                                        ),
                                        SizedBox(width: 8),
                                        Text('管理'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
                SizedBox(height: compact ? 12 : 16),
                const Divider(),
                SizedBox(height: compact ? 10 : 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final searchWidth = compact
                        ? constraints.maxWidth
                        : math.min(320.0, constraints.maxWidth);
                    final input = ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: searchWidth,
                        minHeight: compact ? 44 : 40,
                      ),
                      child: TextField(
                        key: const ValueKey('library-search'),
                        controller: search,
                        focusNode: searchFocus,
                        decoration: InputDecoration(
                          hintText: '搜索歌单内音乐',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          suffixIcon: view.query.isEmpty
                              ? (!compact
                                    ? null
                                    : IconButton(
                                        tooltip: '收起歌单搜索',
                                        style: desktopIconStyle(size: 40),
                                        icon: const Icon(
                                          PhosphorIconsRegular.x,
                                          size: 16,
                                        ),
                                        onPressed: () => setState(
                                          () => _mobileSearchOpen = false,
                                        ),
                                      ))
                              : IconButton(
                                  tooltip: '清除歌单搜索',
                                  style: desktopIconStyle(
                                    size: compact ? 40 : 36,
                                  ),
                                  icon: const Icon(
                                    PhosphorIconsRegular.x,
                                    size: 16,
                                  ),
                                  onPressed: () {
                                    search.clear();
                                    setState(() {
                                      view.query = '';
                                      resetScroll();
                                    });
                                    searchFocus.requestFocus();
                                  },
                                ),
                        ),
                        onChanged: (value) => setState(() {
                          view.query = value;
                          resetScroll();
                        }),
                      ),
                    );
                    final sorting = compact
                        ? MobilePickerButton<LibrarySort>(
                            key: const ValueKey('library-sort'),
                            title: '歌单排序方式',
                            prefix: '排序',
                            value: view.sort,
                            options: [
                              for (final sort in LibrarySort.values)
                                (
                                  value: sort,
                                  label: sort.label,
                                  subtitle: null,
                                ),
                            ],
                            onSelected: (value) {
                              setState(() {
                                view.sort = value;
                                resetScroll();
                              });
                            },
                          )
                        : DesktopDropdown<LibrarySort>(
                            key: const ValueKey('library-sort'),
                            value: view.sort,
                            items: [
                              for (final sort in LibrarySort.values)
                                DropdownMenuItem(
                                  value: sort,
                                  child: Text(sort.label),
                                ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                setState(() {
                                  view.sort = value;
                                  resetScroll();
                                });
                              }
                            },
                          );
                    if (compact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: sorting,
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.outlined(
                                tooltip: showMobileSearch ? '收起歌单搜索' : '歌单内搜索',
                                style: mobileCircleIconStyle(
                                  context,
                                  selected: showMobileSearch,
                                ),
                                isSelected: showMobileSearch,
                                onPressed: _toggleMobileSearch,
                                icon: const Icon(
                                  PhosphorIconsRegular.magnifyingGlass,
                                  size: 19,
                                ),
                              ),
                            ],
                          ),
                          if (showMobileSearch) ...[
                            const SizedBox(height: 8),
                            input,
                          ],
                        ],
                      );
                    }
                    final count = Text(
                      visible.length == rows.length
                          ? '${rows.length} 首歌曲'
                          : '${visible.length} / ${rows.length} 首歌曲',
                      key: const ValueKey('library-result-count'),
                      style: Theme.of(context).textTheme.bodySmall,
                    );
                    return constraints.maxWidth >= 600
                        ? Row(
                            children: [
                              input,
                              const Spacer(),
                              sorting,
                              const SizedBox(width: 20),
                              count,
                            ],
                          )
                        : Wrap(
                            spacing: 16,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [input, sorting, count],
                          );
                  },
                ),
                SizedBox(height: compact ? 10 : 16),
                if (!canReorder)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '清除搜索、显示所有歌曲并切回自定义顺序后，可拖动或上移、下移。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: _playingRow,
              builder: (context, _) => Stack(
                children: [
                  Scrollbar(
                    controller: scroll,
                    child: ReorderableListView.builder(
                      key: PageStorageKey(
                        'library-list-${playlistId ?? 'favorites'}',
                      ),
                      padding: EdgeInsets.only(right: insets.scrollbarGutter),
                      scrollController: scroll,
                      buildDefaultDragHandles: false,
                      itemExtent: rowHeight,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(112),
                      itemCount: visible.length,
                      itemBuilder: (_, index) => row(index, rowHeight),
                      onReorderItem: (from, to) => reorder(from, to),
                      proxyDecorator: (child, _, animation) => Material(
                        color: context.musicSoftSurface,
                        borderRadius: BorderRadius.circular(8),
                        child: child,
                      ),
                    ),
                  ),
                  if (visible.isEmpty)
                    Padding(
                      padding: EdgeInsets.only(right: insets.scrollbarGutter),
                      child: EmptyMessage(
                        rows.isEmpty
                            ? (favorites ? '还没有收藏的歌曲' : '歌单里还没有歌曲')
                            : '没有找到匹配的歌曲',
                        verticalPadding: 16,
                        detail: rows.isEmpty
                            ? '去搜索或发现页挑几首喜欢的歌加入吧。'
                            : '换一个关键词，或清除搜索词查看全部歌曲。',
                        icon: rows.isEmpty
                            ? PhosphorIconsRegular.musicNotes
                            : PhosphorIconsRegular.magnifyingGlass,
                        action: rows.isEmpty
                            ? Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  FilledButton.icon(
                                    style: compact
                                        ? mobilePillButtonStyle(
                                            context,
                                            filled: true,
                                            height: 42,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 18,
                                            ),
                                          )
                                        : desktopButtonStyle(
                                            context,
                                            filled: true,
                                          ),
                                    onPressed: actions.searchMusic,
                                    icon: const Icon(
                                      PhosphorIconsRegular.magnifyingGlass,
                                      size: 16,
                                    ),
                                    label: const Text('去搜索音乐'),
                                  ),
                                  OutlinedButton(
                                    style: compact
                                        ? mobilePillButtonStyle(
                                            context,
                                            height: 42,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                            ),
                                          )
                                        : desktopOutlineStyle(context),
                                    onPressed: () =>
                                        app.navigate(AppPage.discover),
                                    child: const Text('逛逛发现'),
                                  ),
                                ],
                              )
                            : OutlinedButton(
                                style: compact
                                    ? mobilePillButtonStyle(
                                        context,
                                        height: 42,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 18,
                                        ),
                                      )
                                    : desktopOutlineStyle(context),
                                onPressed: () {
                                  search.clear();
                                  setState(() {
                                    view.query = '';
                                    resetScroll();
                                  });
                                },
                                child: const Text('清除搜索'),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CollectionCover extends StatefulWidget {
  const _CollectionCover({
    required this.cover,
    required this.size,
    required this.onTap,
    this.touchBadge = false,
  });
  final String? cover;
  final double size;
  final VoidCallback onTap;
  final bool touchBadge;
  @override
  State<_CollectionCover> createState() => _CollectionCoverState();
}

class _CollectionCoverState extends State<_CollectionCover> {
  bool hover = false;
  bool focus = false;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '更换封面',
    button: true,
    child: SizedBox.square(
      dimension: widget.size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          key: const ValueKey('library-cover'),
          onTap: widget.onTap,
          onHover: (value) => setState(() => hover = value),
          onFocusChange: (value) => setState(() => focus = value),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Artwork(
                widget.cover,
                size: widget.size,
                radius: 8,
                label: '歌单封面',
              ),
              if (widget.touchBadge && !hover && !focus)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: Color(0x99000000),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      PhosphorIconsRegular.camera,
                      color: Colors.white,
                      size: 14,
                    ),
                  ),
                ),
              if (hover || focus)
                ColoredBox(
                  color: Colors.black.withValues(alpha: .48),
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        PhosphorIconsRegular.camera,
                        color: Colors.white,
                        size: 28,
                      ),
                      SizedBox(height: 8),
                      Text('更换封面', style: TextStyle(color: Colors.white)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
