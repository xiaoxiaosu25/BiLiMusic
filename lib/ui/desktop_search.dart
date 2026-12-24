import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/discovery_config.dart';
import '../playback/models.dart';
import 'actions.dart';
import 'dialogs.dart';
import 'player/bottom_player.dart';
import 'player/playback_controls.dart';
import 'theme.dart';
import 'choice_dialog.dart';
import 'desktop_dropdown.dart';
import 'widgets.dart';
import 'preferences_dialog.dart';

class DesktopSearchSession {
  String? draft;
  double offset = 0;
  int highlighted = -1;
  bool resumeResultFocus = false;
  final partCounts = <String, int>{};
}

class _UserSearchCard extends StatelessWidget {
  const _UserSearchCard({
    super.key,
    required this.author,
    required this.onOpen,
    required this.onFollow,
    required this.followed,
    required this.selected,
    required this.onFocused,
    this.autofocus = false,
  });
  final Creator author;
  final VoidCallback onOpen, onFollow, onFocused;
  final bool followed, selected, autofocus;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Focus(
      autofocus: autofocus,
      onFocusChange: (focused) {
        if (focused) onFocused();
      },
      onKeyEvent: (node, event) {
        if (node.hasPrimaryFocus &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.enter) {
          onOpen();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: selected ? context.musicSelected : Colors.transparent,
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.secondary
                : Theme.of(context).colorScheme.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipOval(
                  child: Artwork(
                    author.avatar,
                    size: 56,
                    label: '作者头像',
                    placeholder: PhosphorIconsRegular.userCircle,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        author.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${countLabel(author.fans)} 粉丝',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              author.description.isEmpty ? '查看这位作者的投稿与合集。' : author.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const Spacer(),
            Row(
              children: [
                TextButton(
                  style: desktopButtonStyle(context),
                  onPressed: onOpen,
                  child: const Text('查看投稿'),
                ),
                const Spacer(),
                FilledButton(
                  style: desktopButtonStyle(context, filled: true),
                  onPressed: onFollow,
                  child: Text(followed ? '已关注' : '关注到 BiLiMusic'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

Future<AppPage?> showDesktopCommands(
  BuildContext context, {
  DiscoveryConfig? discoveryConfig,
}) => showDialog<AppPage>(
  context: context,
  builder: (_) => _DesktopCommands(discoveryConfig: discoveryConfig),
);

class _DesktopCommands extends StatefulWidget {
  const _DesktopCommands({this.discoveryConfig});

  final DiscoveryConfig? discoveryConfig;

  @override
  State<_DesktopCommands> createState() => _DesktopCommandsState();
}

class _DesktopCommandsState extends State<_DesktopCommands> {
  static const commands = {
    AppPage.search: '搜索音乐',
    AppPage.discover: '发现',
    AppPage.charts: '音乐榜单',
    AppPage.playlistSquare: '歌单广场',
    AppPage.follows: '关注',
    AppPage.favorites: '歌单',
    AppPage.settings: '设置',
  };
  var query = '';
  var selected = 0;

  @override
  Widget build(BuildContext context) {
    final config = widget.discoveryConfig;
    final matches = commands.entries.where((entry) {
      if (config != null) {
        if (entry.key == AppPage.charts && !config.chartsEnabled) return false;
        if (entry.key == AppPage.playlistSquare &&
            !config.playlistSquareEnabled) {
          return false;
        }
      }
      return entry.value.contains(query);
    }).toList();
    void select() {
      if (matches.isNotEmpty) Navigator.pop(context, matches[selected].key);
    }

    void step(int offset) {
      if (matches.isNotEmpty) {
        setState(() => selected = (selected + offset) % matches.length);
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => step(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => step(-1),
      },
      child: MusicDialog(
        title: '快捷指令',
        width: 480,
        height: 458,
        body: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '查找操作或页面',
                prefixIcon: Icon(
                  PhosphorIconsRegular.magnifyingGlass,
                  size: 18,
                ),
              ),
              onChanged: (value) => setState(() {
                query = value.trim();
                selected = 0;
              }),
              onEditingComplete: () {},
              onSubmitted: (_) => select(),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: matches.isEmpty
                  ? const Center(child: Text('没有匹配的指令'))
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) => Semantics(
                        selected: index == selected,
                        child: TextButton(
                          style:
                              desktopSelectionStyle(
                                context,
                                selected: index == selected,
                              ).copyWith(
                                alignment: AlignmentDirectional.centerStart,
                                minimumSize: const WidgetStatePropertyAll(
                                  Size(0, 48),
                                ),
                              ),
                          onPressed: () =>
                              Navigator.pop(context, matches[index].key),
                          child: Text(matches[index].value),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showDesktopSearch(
  BuildContext context,
  AppState app,
  DesktopSearchSession session, {
  required Future<void> Function(BuildContext) openLyrics,
  void Function(BuildContext)? onQueue,
  Future<void> Function(BuildContext)? onPlaying,
}) {
  if (isCompactScreen(context)) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        settings: const RouteSettings(name: '/search'),
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        reverseTransitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        pageBuilder: (_, _, _) => _SearchDialog(
          app: app,
          session: session,
          openLyrics: openLyrics,
          onQueue: onQueue,
          onPlaying: onPlaying,
        ),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
          child: child,
        ),
      ),
    );
  }
  return Navigator.of(context, rootNavigator: true).push<void>(
    RawDialogRoute<void>(
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      barrierDismissible: true,
      barrierLabel: '关闭搜索',
      barrierColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xA8080B0A)
          : const Color(0x661B231B),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : desktopMotion,
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: animation.drive(CurveTween(curve: desktopEnter)),
        child: child,
      ),
      pageBuilder: (context, _, _) => Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          _SearchDialog(
            app: app,
            session: session,
            openLyrics: openLyrics,
            onQueue: onQueue,
            onPlaying: onPlaying,
          ),
        ],
      ),
    ),
  );
}

class _SearchDialog extends StatefulWidget {
  const _SearchDialog({
    required this.app,
    required this.session,
    required this.openLyrics,
    this.onQueue,
    this.onPlaying,
  });
  final AppState app;
  final DesktopSearchSession session;
  final Future<void> Function(BuildContext) openLyrics;
  final void Function(BuildContext)? onQueue;
  final Future<void> Function(BuildContext)? onPlaying;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

typedef _SearchPlayback = ({
  String? provider,
  String? videoId,
  bool playing,
  bool hasPlayback,
});

class _SearchDialogState extends State<_SearchDialog> {
  static const rowExtent = 68.0;
  double get _rowExtent {
    final scale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14) / 14,
    );
    if (!app.userSearch) {
      return isCompactScreen(context)
          ? (94.0 * scale).ceilToDouble()
          : rowExtent;
    }
    return (isCompactScreen(context) ? 224 : 212) * scale;
  }

  late final _input = TextEditingController(
    text: widget.session.draft ?? app.query,
  );
  final _focus = FocusNode(debugLabel: '弹窗搜索关键词');
  late final _results = ScrollController(
    initialScrollOffset: widget.session.offset,
  )..addListener(_rememberScroll);
  AppState get app => widget.app;
  DesktopSearchSession get session => widget.session;
  CancelToken? _details;
  SourceRef? _loading;
  String? _error;
  (bool, String, int)? _autoLoadedPage;
  late final bool _restoreResultFocus;
  late final Listenable _changes = Listenable.merge([app, app.searchView]);
  late final ValueNotifier<_SearchPlayback> _rowPlayback;
  (List<Object>, int, bool)? _marksKey;
  Set<String> _marks = const {};

  _SearchPlayback _readPlayback() {
    final player = app.playback;
    final ref = player.committed?.entry?.ref;
    return (
      provider: ref?.provider,
      videoId: ref?.bvid,
      playing: player.playing,
      hasPlayback: player.queue.items.isNotEmpty || player.committed != null,
    );
  }

  void _playbackChanged() => _rowPlayback.value = _readPlayback();

  Set<String> _resultMarks(
    List<MediaEntry> videos,
    List<Creator> users, {
    required bool userSearch,
  }) {
    final items = userSearch ? users : videos;
    if (items.isEmpty) return const {};
    final key = (items, app.library.revision, userSearch);
    if (key != _marksKey) {
      _marksKey = key;
      _marks = userSearch
          ? app.library.followedCreatorKeys(users)
          : app.library.sourceFavoriteKeys(videos.map((entry) => entry.ref));
    }
    return _marks;
  }

  @override
  void initState() {
    super.initState();
    _restoreResultFocus = session.resumeResultFocus;
    session.resumeResultFocus = false;
    _focus.addListener(_refreshKeyboardTarget);
    _rowPlayback = ValueNotifier(_readPlayback());
    app.playback.addListener(_playbackChanged);
  }

  List<MediaEntry> get _videos => app.visibleSearch;
  List<Creator> get _users => app.users.data?.items ?? const [];
  int get _count => app.userSearch ? _users.length : _videos.length;
  bool get _isSubmittedDraft =>
      app.query.isNotEmpty && _input.text.trim() == app.query;

  void _cancelSearch() => app.cancelSearch(modalOnly: true);

  @override
  void dispose() {
    _details?.cancel();
    app.cancelSearch(notify: false);
    app.playback.removeListener(_playbackChanged);
    _rowPlayback.dispose();
    _input.dispose();
    _focus.dispose();
    _results.dispose();
    super.dispose();
  }

  void _rememberScroll() {
    if (!_results.hasClients) return;
    final position = _results.position;
    session.offset = position.pixels;
    if (!mounted ||
        !isCompactScreen(context) ||
        !_isSubmittedDraft ||
        !app.canPageSearch) {
      return;
    }
    final resource = app.userSearch ? app.users : app.videos;
    final data = app.userSearch ? app.users.data : app.videos.data;
    if (resource.busy || resource.error != null || data?.hasMore != true) {
      return;
    }
    final page = data!.page;
    final key = (app.userSearch, app.query, page);
    if (_autoLoadedPage != key &&
        position.pixels > 0 &&
        position.extentAfter <= 240) {
      _autoLoadedPage = key;
      _requestPage(page + 1, append: true);
    }
  }

  void _refreshKeyboardTarget() {
    if (session.highlighted >= 0) setState(() {});
  }

  void _clearDetails() {
    _details?.cancel();
    _details = null;
    _loading = null;
    _error = null;
  }

  void _edit(String draft) {
    final previous = (session.draft ?? app.query).trim();
    final next = draft.trim();
    final presentationChanged =
        previous.isEmpty != next.isEmpty ||
        (previous == app.query) != (next == app.query) ||
        session.highlighted >= 0 ||
        _loading != null ||
        _error != null;
    session.draft = draft;
    session.highlighted = -1;
    _clearDetails();
    if (next != app.query && (app.videos.busy || app.users.busy)) {
      _cancelSearch();
    } else if (presentationChanged) {
      setState(() {});
    }
  }

  void _search() => _requestSearch(_input.text, page: 1, append: false);

  void _submitOrRefresh() => _requestSearch(
    _input.text,
    page: 1,
    append: false,
    refresh: _isSubmittedDraft && app.canPageSearch,
  );

  void _requestPage(int page, {bool append = false}) {
    if (!_isSubmittedDraft || !app.canPageSearch) return;
    _requestSearch(app.query, page: page, append: append);
  }

  void _retry() {
    _clearDetails();
    _autoLoadedPage = null;
    if (_isSubmittedDraft) unawaited(app.retrySearch(navigateToPage: false));
  }

  void _requestSearch(
    String text, {
    required int page,
    required bool append,
    bool refresh = false,
  }) {
    _clearDetails();
    if (!append) {
      _autoLoadedPage = null;
      session.highlighted = -1;
      session.offset = 0;
      if (_results.hasClients) _results.jumpTo(0);
    }
    unawaited(
      app.search(
        text,
        pageNumber: page,
        navigateToPage: false,
        append: append,
        refresh: refresh,
      ),
    );
  }

  void _highlight(int direction) {
    if (_count == 0) return;
    _focus.requestFocus();
    final index = session.highlighted < 0 && direction < 0
        ? _count - 1
        : (session.highlighted + direction).clamp(0, _count - 1);
    setState(() => session.highlighted = index);
    if (!_results.hasClients) return;
    final position = _results.position;
    final top = index * _rowExtent;
    final bottom = top + _rowExtent;
    final target = top < position.pixels
        ? top
        : bottom > position.pixels + position.viewportDimension
        ? bottom - position.viewportDimension
        : position.pixels;
    _results.jumpTo(target.clamp(0.0, position.maxScrollExtent));
  }

  void _submit() {
    final index = session.highlighted;
    if (_input.text.trim() == app.query && index >= 0 && index < _count) {
      if (app.userSearch) {
        _openCreator(_users[index]);
      } else {
        unawaited(_openVideo(_videos[index]));
      }
    } else {
      _search();
    }
  }

  void _openCreator(Creator author) {
    final index = _users.indexWhere((item) => item.id == author.id);
    if (index >= 0) session.highlighted = index;
    session.resumeResultFocus = true;
    Navigator.of(context).pop();
    app.openSearchCreator(author);
  }

  Future<void> _openVideo(MediaEntry entry, {bool showParts = false}) async {
    _details?.cancel();
    final token = _details = CancelToken();
    setState(() {
      _loading = entry.ref;
      _error = null;
    });
    try {
      final exact = entry.parts.isNotEmpty || (entry.ref.exact && !showParts)
          ? entry
          : await app.metadata(entry.ref, cancelToken: token);
      if (!mounted ||
          token.isCancelled ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      setState(() {
        if (entry.parts.isNotEmpty || showParts || entry.ref.cid == null) {
          if (session.partCounts.length >= 100 &&
              !session.partCounts.containsKey(entry.ref.bvid)) {
            session.partCounts.remove(session.partCounts.keys.first);
          }
          session.partCounts[entry.ref.bvid] = exact.parts.length;
        }
        _loading = null;
      });
      if (exact.ref.provider == 'bilibili' &&
          (showParts || exact.parts.length > 1)) {
        await showPartsDialog(context, app, exact);
      } else {
        await MusicActions(context, app).playSource(exact);
      }
    } catch (failure) {
      if (mounted && !token.isCancelled) {
        setState(() => _error = readableError(failure));
      }
    } finally {
      if (mounted && identical(token, _details)) {
        setState(() => _loading = null);
      }
    }
  }

  static const _searchTypeLabels = {false: '歌曲', true: '用户'};
  static const _searchTypeIcons = {
    false: PhosphorIconsRegular.musicNotes,
    true: PhosphorIconsRegular.user,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changes,
    builder: (context, _) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final userSearch = app.userSearch;
      final resource = userSearch ? app.users : app.videos;
      final data = userSearch ? app.users.data : app.videos.data;
      final total = data?.total;
      final page = data?.page;
      final hasMore = data?.hasMore;
      final showPagination =
          _isSubmittedDraft &&
          app.canPageSearch &&
          page != null &&
          (page > 1 || hasMore == true || (total ?? 0) > 30);
      final showAll = !userSearch && app.searchShowAll;
      final filtered = userSearch ? const <MediaEntry>[] : app.filteredSearch;
      final hidden = app.hiddenSearchSummary;
      final previous = app.previousSearchLabel;
      final refresh = _isSubmittedDraft && app.canPageSearch;
      final videos = userSearch ? const <MediaEntry>[] : app.visibleSearch;
      final users = userSearch ? _users : const <Creator>[];
      final count = userSearch ? users.length : videos.length;
      final marks = _resultMarks(videos, users, userSearch: userSearch);
      final actions = MusicActions(context, app);
      final size = MediaQuery.sizeOf(context);
      final compact = size.height < 720;
      final desktopColumns = size.width > 760;
      final showAuthor = size.width > 1250;
      final showSource = size.width > 650;
      Widget buildEmptyResults() => Center(
        child: resource.busy
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : resource.error != null || app.query.isEmpty
            ? const SizedBox.shrink()
            : EmptyMessage(
                '没有匹配的结果',
                detail: hidden ?? '试试其他关键词或调整筛选条件。',
                action: hidden == null
                    ? null
                    : TextButton(
                        onPressed: () {
                          app.searchShowAll = true;
                          app.searchChanged(modalOnly: true);
                        },
                        child: const Text('显示全部'),
                      ),
                icon: PhosphorIconsRegular.magnifyingGlass,
                verticalPadding: 24,
              ),
      );
      Widget buildResultsSliver() => SliverPadding(
        padding: EdgeInsets.only(right: desktopColumns ? 12 : 0),
        sliver: SliverFixedExtentList.builder(
          itemExtent: _rowExtent,
          itemCount: count,
          itemBuilder: (context, index) {
            if (userSearch) {
              final author = users[index];
              final followed = marks.contains(author.key);
              return _UserSearchCard(
                key: ValueKey('search-user-${author.id}'),
                author: author,
                selected: session.highlighted == index,
                onOpen: () => _openCreator(author),
                onFocused: () => session.highlighted = index,
                autofocus: _restoreResultFocus && session.highlighted == index,
                onFollow: () => actions.perform(() {
                  final followedNow = app.library.followedCreatorKeys([
                    author,
                  ]).isNotEmpty;
                  app.setFollow(author, !followedNow);
                }),
                followed: followed,
              );
            }
            final entry = videos[index];
            final partCount = entry.parts.isEmpty
                ? session.partCounts[entry.ref.bvid]
                : entry.parts.length;
            return ValueListenableBuilder<_SearchPlayback>(
              valueListenable: _rowPlayback,
              builder: (context, playback, _) {
                final current =
                    playback.provider == entry.ref.provider &&
                    playback.videoId == entry.ref.bvid;
                return Column(
                  children: [
                    Expanded(
                      child: TrackRow(
                        key: ValueKey('search-video-${entry.ref.bvid}'),
                        title: entry.title,
                        subtitle: entry.uploader ?? '',
                        searchResult: true,
                        sourceAuthor: showAuthor ? entry.uploader ?? '—' : null,
                        showSearchSource: showSource,
                        sourceLabel: 'B站',
                        artwork: entry.artwork,
                        index: index,
                        duration: entry.duration,
                        selected: current,
                        keyboardTarget:
                            _focus.hasFocus && session.highlighted == index,
                        onFocused: () => session.highlighted = index,
                        playing: current && playback.playing,
                        favorite: marks.contains(entry.ref.key),
                        onPlay: () => _openVideo(entry),
                        onParts: partCount != null && partCount < 2
                            ? null
                            : () => _openVideo(entry, showParts: true),
                        partCount: partCount,
                        onFavorite: () =>
                            actions.perform(() => app.toggleFavorite(entry)),
                        actions: [
                          ...sourceRowActions,
                          const RowAction.divider(),
                          const RowAction(
                            'prefer',
                            '优先匹配此结果',
                            PhosphorIconsRegular.pushPin,
                          ),
                        ],
                        onAction: (id) {
                          if (id == 'prefer') {
                            showPreferResult(context, app, entry);
                          } else if (id == 'creator' &&
                              entry.uploaderId?.isNotEmpty == true) {
                            _openCreator(
                              Creator(
                                entry.uploaderId!,
                                entry.uploader ?? '作者',
                                provider: entry.ref.provider,
                              ),
                            );
                          } else if (id == 'parts' || id == 'play') {
                            _openVideo(entry, showParts: id == 'parts');
                          } else {
                            actions.actSource(id, entry);
                          }
                        },
                      ),
                    ),
                    const Divider(),
                  ],
                );
              },
            );
          },
        ),
      );
      Widget buildFiltersAndSummary() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MusicSegmentedTabs<bool>(
                key: const ValueKey('search-type-tabs'),
                labels: _searchTypeLabels,
                icons: _searchTypeIcons,
                selected: app.userSearch,
                onSelected: (value) {
                  if (app.userSearch == value) return;
                  app.userSearch = value;
                  _search();
                },
              ),
            ],
          ),
          if (!app.userSearch) ...[
            SizedBox(height: compact || !desktopColumns ? 8 : 41),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'B站排序',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                MusicSegmentedTabs<String>(
                  labels: const {
                    'totalrank': '综合排序',
                    'click': '最多播放',
                    'stow': '最多收藏',
                    'pubdate': '最新发布',
                  },
                  selected: app.searchOrder,
                  onSelected: (value) {
                    if (app.searchOrder == value) return;
                    app.searchOrder = value;
                    _search();
                  },
                ),
              ],
            ),
          ],
          if (app.userSearch)
            Padding(
              padding: EdgeInsets.only(
                top: compact || !desktopColumns ? 8 : 40,
              ),
              child: Row(
                children: [
                  Text('用户排序', style: theme.textTheme.bodySmall),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 132,
                    height: desktopColumns ? 40 : 44,
                    child: DesktopDropdownFormField<String>(
                      key: ValueKey(
                        'user-sort-${app.fansFirst ? 'fans' : 'relevance'}',
                      ),
                      initialValue: app.fansFirst ? 'fans' : 'relevance',
                      isExpanded: true,
                      style: theme.textTheme.bodyMedium,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'relevance',
                          child: Text('综合排序'),
                        ),
                        DropdownMenuItem(value: 'fans', child: Text('粉丝最多')),
                      ],
                      onChanged: (value) {
                        app.fansFirst = value == 'fans';
                        _search();
                      },
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(height: compact || !desktopColumns ? 12 : 35),
          Row(
            children: [
              Expanded(
                child: Text(
                  app.query.isEmpty
                      ? app.userSearch
                            ? '输入昵称，找到喜欢的作者。'
                            : '输入歌名，找到想听的版本。'
                      : '“${app.query}” 的搜索结果',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              if (resource.busy && (app.userSearch || app.query.isEmpty))
                TextButton(onPressed: _cancelSearch, child: const Text('取消搜索')),
            ],
          ),
          if (app.userSearch && app.query.isNotEmpty) ...[
            SizedBox(height: compact || !desktopColumns ? 6 : 16),
            Text(
              '搜索 B站用户，关注名单保存在 BiLiMusic 中。',
              style: theme.textTheme.bodySmall,
            ),
            SizedBox(height: compact || !desktopColumns ? 8 : 20),
          ],
          if (!app.userSearch && app.query.isNotEmpty) ...[
            SizedBox(height: compact || !desktopColumns ? 8 : 20),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text('B站', style: theme.textTheme.titleLarge),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      style: desktopButtonStyle(context, filled: true).copyWith(
                        minimumSize: WidgetStatePropertyAll(
                          Size(0, desktopColumns ? 36 : 44),
                        ),
                      ),
                      onPressed: filtered.isEmpty
                          ? null
                          : () => actions.playItems(
                              filtered.map(PlaybackItem.source).toList(),
                            ),
                      icon: const Icon(PhosphorIconsFill.play, size: 16),
                      label: const Text('播放全部'),
                    ),
                    DialogTriggerButton(
                      style: desktopOutlineStyle(context).copyWith(
                        minimumSize: WidgetStatePropertyAll(
                          Size(0, desktopColumns ? 36 : 44),
                        ),
                      ),
                      onPressed: filtered.isEmpty || resource.busy
                          ? null
                          : () => actions.addSourcesToPlaylist(filtered),
                      icon: const Icon(PhosphorIconsRegular.playlist, size: 16),
                      child: const Text('加入歌单'),
                    ),
                    if (resource.busy)
                      TextButton(
                        style: desktopButtonStyle(context),
                        onPressed: _cancelSearch,
                        child: const Text('取消搜索'),
                      ),
                  ],
                ),
              ],
            ),
            SizedBox(height: compact || !desktopColumns ? 8 : 14),
            const Divider(),
            Padding(
              padding: EdgeInsets.symmetric(
                vertical: compact || !desktopColumns ? 6 : 14,
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '已读 ${app.videos.data?.items.length ?? 0} 条 · 批量操作 ${filtered.length} 条',
                        style: theme.textTheme.bodyLarge,
                      ),
                      if (!compact && desktopColumns)
                        Text(
                          showAll
                              ? '当前显示全部已读结果；批量操作仍采用筛选范围。'
                              : '已按分区、版本和排除词筛选，保留来源排序。',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: const ValueKey('search-preferences'),
                        onPressed: () => showBrowsePreferences(context, app),
                        child: const Text('搜索偏好'),
                      ),
                      const SizedBox(width: 4),
                      OutlinedButton(
                        key: const ValueKey('search-show-all'),
                        style: desktopOutlineStyle(context),
                        onPressed: () {
                          app.searchShowAll = !showAll;
                          app.searchChanged(modalOnly: true);
                        },
                        child: Text(showAll ? '恢复筛选' : '显示全部'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(),
            if (!compact && desktopColumns && videos.isNotEmpty) ...[
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: SearchTrackHeader(
                  showAuthor: showAuthor,
                  showSource: showSource,
                ),
              ),
            ],
          ],
          if (previous != null && resource.error == null)
            Text(previous, style: theme.textTheme.bodySmall),
          if (_error != null || resource.error != null || _loading != null)
            ResourceNotice(
              busy: _loading != null,
              error: _error ?? resource.error,
              retry: resource.error == null || !_isSubmittedDraft
                  ? null
                  : _retry,
            ),
        ],
      );
      Widget buildMiniFooter() => ListenableBuilder(
        listenable: app.playback,
        builder: (context, _) {
          final player = app.playback;
          return SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    player.error ??
                        (player.committed == null
                            ? '未播放'
                            : '${player.title} · ${player.playing ? '正在播放' : '已暂停'}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (player.committed != null)
                  IconButton(
                    tooltip: '沉浸歌词',
                    style: desktopIconStyle(),
                    onPressed: () => widget.openLyrics(context),
                    icon: const Icon(
                      PhosphorIconsRegular.textAlignLeft,
                      size: 20,
                    ),
                  ),
                const SizedBox(width: 8),
                PlaybackTransport(app: app),
              ],
            ),
          );
        },
      );

      if (!desktopColumns) {
        const videoSortLabels = {
          'totalrank': '综合排序',
          'click': '最多播放',
          'stow': '最多收藏',
          'pubdate': '最新发布',
        };
        final history = app.searchHistory;
        final showHistoryState =
            _input.text.trim().isEmpty || app.query.isEmpty;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
          },
          child: Scaffold(
            backgroundColor: context.musicBackground,
            resizeToAvoidBottomInset: true,
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(
                  color: scheme.surface,
                  child: SafeArea(
                    bottom: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 8, 12, 8),
                          child: Row(
                            children: [
                              IconButton(
                                tooltip: '关闭搜索',
                                style: desktopIconStyle(size: 44),
                                onPressed: () => Navigator.of(context).pop(),
                                icon: const Icon(
                                  PhosphorIconsRegular.arrowLeft,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: TextField(
                                  key: const ValueKey('desktop-search-input'),
                                  controller: _input,
                                  focusNode: _focus,
                                  autofocus: !_restoreResultFocus,
                                  style: theme.textTheme.bodyLarge,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: true,
                                    fillColor: context.musicSoftSurface,
                                    hintText: app.userSearch
                                        ? '搜索 B站用户昵称'
                                        : '搜索歌曲、歌手或 UP 主',
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: scheme.outlineVariant,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: scheme.outlineVariant,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: scheme.secondary,
                                        width: 1.6,
                                      ),
                                    ),
                                    suffixIcon: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        ValueListenableBuilder<
                                          TextEditingValue
                                        >(
                                          valueListenable: _input,
                                          builder: (context, value, _) =>
                                              SizedBox.square(
                                                dimension: 40,
                                                child: value.text.isEmpty
                                                    ? null
                                                    : IconButton(
                                                        tooltip: '清空',
                                                        style: desktopIconStyle(
                                                          size: 40,
                                                        ),
                                                        onPressed: () {
                                                          _input.clear();
                                                          _edit('');
                                                          _focus.requestFocus();
                                                        },
                                                        icon: const Icon(
                                                          PhosphorIconsRegular
                                                              .x,
                                                          size: 16,
                                                        ),
                                                      ),
                                              ),
                                        ),
                                        SizedBox.square(
                                          dimension: 40,
                                          child: IconButton(
                                            key: const ValueKey(
                                              'mobile-search-submit',
                                            ),
                                            tooltip: resource.busy
                                                ? '取消搜索'
                                                : refresh
                                                ? '刷新搜索结果'
                                                : '搜索',
                                            style: desktopIconStyle(size: 40),
                                            onPressed: resource.busy
                                                ? _cancelSearch
                                                : () {
                                                    _focus.unfocus();
                                                    _submitOrRefresh();
                                                  },
                                            icon: Icon(
                                              resource.busy
                                                  ? PhosphorIconsRegular
                                                        .stopCircle
                                                  : refresh
                                                  ? PhosphorIconsRegular
                                                        .arrowClockwise
                                                  : PhosphorIconsRegular
                                                        .magnifyingGlass,
                                              size: 20,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  textInputAction: TextInputAction.search,
                                  onChanged: _edit,
                                  onEditingComplete: () {},
                                  onSubmitted: (_) {
                                    _focus.unfocus();
                                    _submit();
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
                          child: OverflowBar(
                            key: const ValueKey('mobile-search-actions'),
                            alignment: MainAxisAlignment.spaceBetween,
                            spacing: 8,
                            overflowSpacing: 6,
                            overflowAlignment: OverflowBarAlignment.end,
                            children: [
                              MusicSegmentedTabs<bool>(
                                key: const ValueKey('search-type-tabs'),
                                labels: _searchTypeLabels,
                                icons: _searchTypeIcons,
                                selected: userSearch,
                                onSelected: (value) {
                                  if (app.userSearch == value) return;
                                  app.userSearch = value;
                                  _search();
                                },
                              ),
                              if (showHistoryState)
                                IconButton.outlined(
                                  key: const ValueKey('search-link-input'),
                                  tooltip: '粘贴 B站链接',
                                  style: mobileCircleIconStyle(
                                    context,
                                    size: 40,
                                  ),
                                  onPressed: actions.linkInput,
                                  icon: const Icon(
                                    PhosphorIconsRegular.link,
                                    size: 18,
                                  ),
                                ),
                              if (!userSearch && !showHistoryState)
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    FilledButton.icon(
                                      style: mobilePillButtonStyle(
                                        context,
                                        filled: true,
                                        height: 40,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                        ),
                                      ),
                                      onPressed: filtered.isEmpty
                                          ? null
                                          : () => actions.playItems(
                                              filtered
                                                  .map(PlaybackItem.source)
                                                  .toList(),
                                            ),
                                      icon: const Icon(
                                        PhosphorIconsFill.play,
                                        size: 14,
                                      ),
                                      label: const Text('播放全部'),
                                    ),
                                    IconButton.outlined(
                                      tooltip: '加入歌单',
                                      style: mobileCircleIconStyle(
                                        context,
                                        size: 40,
                                      ),
                                      onPressed:
                                          filtered.isEmpty || resource.busy
                                          ? null
                                          : () => actions.addSourcesToPlaylist(
                                              filtered,
                                            ),
                                      icon: const Icon(
                                        PhosphorIconsRegular.playlist,
                                        size: 18,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        if (!showHistoryState)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: SizedBox(
                              height: 36,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                children: [
                                  if (!app.userSearch)
                                    MobilePickerButton<String>(
                                      title: '视频排序',
                                      height: 36,
                                      value: app.searchOrder,
                                      options: [
                                        for (final entry
                                            in videoSortLabels.entries)
                                          (
                                            value: entry.key,
                                            label: entry.value,
                                            subtitle: null,
                                          ),
                                      ],
                                      onSelected: (value) {
                                        if (app.searchOrder == value) return;
                                        app.searchOrder = value;
                                        _search();
                                      },
                                    )
                                  else
                                    MobilePickerButton<String>(
                                      title: '用户排序',
                                      height: 36,
                                      value: app.fansFirst
                                          ? 'fans'
                                          : 'relevance',
                                      options: const [
                                        (
                                          value: 'relevance',
                                          label: '综合排序',
                                          subtitle: null,
                                        ),
                                        (
                                          value: 'fans',
                                          label: '粉丝最多',
                                          subtitle: null,
                                        ),
                                      ],
                                      onSelected: (value) {
                                        app.fansFirst = value == 'fans';
                                        _search();
                                      },
                                    ),
                                  if (!app.userSearch) ...[
                                    const SizedBox(width: 8),
                                    FilterChip(
                                      key: const ValueKey('search-show-all'),
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      visualDensity: const VisualDensity(
                                        vertical: -2,
                                      ),
                                      label: Text(showAll ? '显示全部' : '已筛选'),
                                      selected: showAll,
                                      onSelected: (_) {
                                        app.searchShowAll = !showAll;
                                        app.searchChanged(modalOnly: true);
                                      },
                                    ),
                                    const SizedBox(width: 8),
                                    ActionChip(
                                      key: const ValueKey('search-preferences'),
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      visualDensity: const VisualDensity(
                                        vertical: -2,
                                      ),
                                      avatar: const Icon(
                                        PhosphorIconsRegular.slidersHorizontal,
                                        size: 14,
                                      ),
                                      label: const Text('偏好'),
                                      onPressed: () =>
                                          showBrowsePreferences(context, app),
                                    ),
                                    const SizedBox(width: 10),
                                    Center(
                                      child: Text(
                                        '批量操作 ${filtered.length} 条',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        const Divider(height: 1),
                      ],
                    ),
                  ),
                ),
                if (previous != null && resource.error == null)
                  Text(previous, style: theme.textTheme.bodySmall),
                if (_error != null ||
                    resource.error != null ||
                    _loading != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: ResourceNotice(
                      busy: _loading != null,
                      error: _error ?? resource.error,
                      retry: resource.error == null || !_isSubmittedDraft
                          ? null
                          : _retry,
                    ),
                  ),
                Expanded(
                  child: CustomScrollView(
                    key: const ValueKey('desktop-search-results'),
                    controller: _results,
                    slivers: [
                      if (showHistoryState)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (history.isNotEmpty) ...[
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '搜索历史',
                                          style: theme.textTheme.titleMedium,
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => app.clearSearchHistory(
                                          modalOnly: true,
                                        ),
                                        child: const Text('清空'),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final term in history)
                                        InputChip(
                                          label: Text(term),
                                          onPressed: () {
                                            _input.text = term;
                                            _edit(term);
                                            _focus.unfocus();
                                            _search();
                                          },
                                          onDeleted: () =>
                                              app.removeSearchHistory(
                                                term,
                                                modalOnly: true,
                                              ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 20),
                                ],
                                Text(
                                  app.userSearch
                                      ? '输入 B站 UP 主昵称，查找作者与合集。'
                                      : '输入歌名、歌手或关键词，快速播放 B站音乐。',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        )
                      else ...[
                        if (count == 0)
                          if (showPagination)
                            SliverToBoxAdapter(child: buildEmptyResults())
                          else
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: buildEmptyResults(),
                            )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            sliver: buildResultsSliver(),
                          ),
                        if (showPagination)
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            sliver: SliverToBoxAdapter(
                              child: PagePagination(
                                collectionStyle: true,
                                page: page,
                                pageSize: data?.pageSize ?? 30,
                                total: total ?? 0,
                                hasMore: hasMore,
                                busy: resource.busy,
                                onLoadMore: () =>
                                    _requestPage(page + 1, append: true),
                                onPage: _requestPage,
                              ),
                            ),
                          ),
                      ],
                      const SliverToBoxAdapter(child: SizedBox(height: 16)),
                    ],
                  ),
                ),
              ],
            ),
            bottomNavigationBar: Builder(
              builder: (context) {
                // Unlike Scaffold.body, this slot retains the real view
                // insets emitted by the host. Only this footer observes them.
                if (MediaQuery.viewInsetsOf(context).bottom > 0) {
                  return const SizedBox.shrink();
                }
                return ValueListenableBuilder<_SearchPlayback>(
                  valueListenable: _rowPlayback,
                  builder: (context, playback, _) => AnimatedSize(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: playback.hasPlayback
                        ? SafeArea(
                            top: false,
                            child: BottomPlayer(
                              key: const ValueKey('search-mobile-player'),
                              app: app,
                              actions: actions,
                              onQueue: () => widget.onQueue?.call(context),
                              onPlaying: widget.onPlaying == null
                                  ? () {
                                      Navigator.of(context).pop();
                                      app.navigate(AppPage.player);
                                    }
                                  : () => unawaited(widget.onPlaying!(context)),
                              mobile: true,
                            ),
                          )
                        : const SafeArea(top: false, child: SizedBox.shrink()),
                  ),
                );
              },
            ),
          ),
        );
      }

      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _highlight(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _highlight(-1),
        },
        child: Dialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: 24,
            vertical: compact ? 16 : 32,
          ),
          backgroundColor: scheme.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: scheme.outline),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints.tightFor(
              width: 1040,
              height: 840,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                compact ? 12 : 24,
                24,
                compact ? 8 : 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('搜索音乐', style: theme.textTheme.titleLarge),
                      ),
                      IconButton(
                        style: desktopIconStyle(size: 40),
                        tooltip: '关闭搜索',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(PhosphorIconsRegular.x, size: 20),
                      ),
                    ],
                  ),
                  SizedBox(height: compact ? 6 : 12),
                  const Divider(),
                  SizedBox(height: compact ? 6 : 12),
                  TextField(
                    key: const ValueKey('desktop-search-input'),
                    controller: _input,
                    focusNode: _focus,
                    autofocus: !_restoreResultFocus,
                    style: theme.textTheme.bodyLarge,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: null,
                      hintText: app.userSearch ? '搜索 B站用户昵称' : '搜索歌曲或视频',
                      constraints: const BoxConstraints.tightFor(height: 40),
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      prefixIconConstraints: const BoxConstraints.tightFor(
                        width: 42,
                        height: 40,
                      ),
                      suffixIconConstraints: const BoxConstraints.tightFor(
                        width: 56,
                        height: 40,
                      ),
                      prefixIcon: const Icon(
                        PhosphorIconsRegular.magnifyingGlass,
                        size: 18,
                      ),
                      suffixIcon: IconButton(
                        style: desktopIconStyle(),
                        tooltip: refresh ? '刷新搜索结果' : '搜索',
                        onPressed: _submitOrRefresh,
                        icon: Icon(
                          refresh
                              ? PhosphorIconsRegular.arrowClockwise
                              : PhosphorIconsRegular.magnifyingGlass,
                          size: 20,
                        ),
                      ),
                    ),
                    textInputAction: TextInputAction.search,
                    onChanged: _edit,
                    onEditingComplete: () {},
                    onSubmitted: (_) => _submit(),
                  ),
                  SizedBox(height: compact ? 8 : 12),
                  buildFiltersAndSummary(),
                  Expanded(
                    child: count == 0 && !showPagination
                        ? buildEmptyResults()
                        : CustomScrollView(
                            key: const ValueKey('desktop-search-results'),
                            controller: _results,
                            slivers: [
                              if (count == 0)
                                SliverToBoxAdapter(child: buildEmptyResults())
                              else
                                buildResultsSliver(),
                              if (showPagination)
                                SliverToBoxAdapter(
                                  child: PagePagination(
                                    collectionStyle: true,
                                    page: page,
                                    pageSize: data?.pageSize ?? 30,
                                    total: total ?? 0,
                                    hasMore: hasMore,
                                    busy: resource.busy,
                                    onPage: _requestPage,
                                  ),
                                ),
                            ],
                          ),
                  ),
                  SizedBox(height: compact ? 4 : 12),
                  const Divider(),
                  SizedBox(height: compact ? 4 : 12),
                  buildMiniFooter(),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
