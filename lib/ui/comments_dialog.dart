import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import 'browse_pages.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showReadOnlyComments(
  BuildContext context,
  AppState app,
  MediaEntry entry,
) => showMusicSheetOrDialog<void>(
  context,
  (_) => CommentsDialog(app: app, entry: entry),
  returnFocus: true,
);

Future<void> showPlayingComments(BuildContext context, AppState app) =>
    showMusicSheetOrDialog<void>(
      context,
      (_) => ListenableBuilder(
        listenable: app.playback,
        builder: (context, _) {
          final entry = app.playback.committed?.entry;
          if (entry != null) return CommentsDialog(app: app, entry: entry);
          return const MusicDialog(
            title: '评论',
            width: 980,
            height: 760,
            mobileSheet: true,
            body: EmptyMessage('播放一首音乐后查看原视频评论'),
          );
        },
      ),
      returnFocus: true,
    );

class CommentsDialog extends StatefulWidget {
  const CommentsDialog({super.key, required this.app, required this.entry});
  final AppState app;
  final MediaEntry entry;
  @override
  State<CommentsDialog> createState() => _CommentsDialogState();
}

class _CommentsDialogState extends State<CommentsDialog> {
  final data = Loadable<SourcePage<SourceComment>>();
  final replies = <String, Loadable<SourcePage<SourceComment>>>{};
  final cache = <String, SourcePage<SourceComment>>{};
  final offsets = <String, double>{};
  final continuations = <String, Map<int, String>>{};
  final replyContinuations = <String, Map<int, String>>{};
  final replyPages = <String, int>{};
  final expiredCursors = <Loadable<SourcePage<SourceComment>>>{};
  final scroll = ScrollController();
  bool newest = false;
  bool refreshPending = false;
  int page = 1;
  late int sourceContext;
  String? status, focused;
  String get orderKey => newest ? 'newest' : 'hot';
  int get currentSourceContext => widget.app.accountGeneration;
  @override
  void initState() {
    super.initState();
    sourceContext = currentSourceContext;
    widget.app.addListener(sourceChanged);
    scroll.addListener(() {
      if (scroll.hasClients) offsets[orderKey] = scroll.offset;
    });
    unawaited(load());
  }

  @override
  void dispose() {
    widget.app.removeListener(sourceChanged);
    data.cancel();
    for (final resource in replies.values) {
      resource.cancel();
    }
    scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CommentsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != widget.app) {
      oldWidget.app.removeListener(sourceChanged);
      widget.app.addListener(sourceChanged);
    }
    final previous = oldWidget.entry.ref;
    final current = widget.entry.ref;
    if (oldWidget.app == widget.app &&
        previous.provider == current.provider &&
        previous.id == current.id) {
      return;
    }
    data.cancel();
    for (final resource in replies.values) {
      resource.cancel();
    }
    replies.clear();
    replyPages.clear();
    replyContinuations.clear();
    expiredCursors.clear();
    cache.clear();
    offsets.clear();
    continuations.clear();
    data.data = null;
    data.error = null;
    page = 1;
    newest = false;
    refreshPending = false;
    status = focused = null;
    sourceContext = currentSourceContext;
    if (scroll.hasClients) scroll.jumpTo(0);
    unawaited(load());
  }

  void sourceChanged() {
    if (!mounted || currentSourceContext == sourceContext) return;
    sourceContext = currentSourceContext;
    data.cancel();
    for (final resource in replies.values) {
      resource.cancel();
    }
    setState(() {
      replies.clear();
      replyPages.clear();
      replyContinuations.clear();
      continuations.clear();
      cache.clear();
      expiredCursors.clear();
      refreshPending = false;
      page = 1;
      data.error = null;
      status = null;
    });
    unawaited(load());
  }

  Future<bool> fetch(
    Loadable<SourcePage<SourceComment>> resource,
    Future<SourcePage<SourceComment>> Function(CancelToken) operation,
  ) async {
    resource.cancel();
    expiredCursors.remove(resource);
    final generation = resource.generation;
    final token = resource.token = CancelToken();
    var accepted = false;
    setState(() {
      resource.busy = true;
      resource.error = null;
      status = null;
    });
    try {
      final next = await operation(token);
      if (mounted && generation == resource.generation && !token.isCancelled) {
        setState(() => resource.data = next);
        accepted = true;
      }
    } catch (failure) {
      if (mounted &&
          generation == resource.generation &&
          !token.isCancelled &&
          !(failure is SourceException && failure.kind == 'cancelled')) {
        setState(() {
          if (failure is SourceException && failure.kind == 'stale-cursor') {
            expiredCursors.add(resource);
          }
          resource.error = readableError(failure);
        });
      }
    } finally {
      if (mounted && generation == resource.generation) {
        setState(() => resource.busy = false);
      }
    }
    return accepted;
  }

  Future<void> load({bool refresh = false}) async {
    if (!widget.app.sourceEnabled(widget.entry.ref.provider)) {
      setState(() => data.error = '当前来源暂不支持读取评论');
      return;
    }
    final key = orderKey, target = refresh ? 1 : page;
    refreshPending = refresh;
    final accepted = await fetch(
      data,
      (token) => widget.app.sourceComments(
        widget.entry,
        newest: newest,
        page: target,
        cursor: refresh ? null : continuations[key]?[target],
        cancelToken: token,
      ),
    );
    if (accepted &&
        mounted &&
        !data.busy &&
        data.error == null &&
        key == orderKey &&
        data.data != null) {
      if (refresh) {
        setState(() {
          for (final resource in replies.values) {
            resource.cancel();
            expiredCursors.remove(resource);
          }
          replies.clear();
          replyPages.clear();
          replyContinuations.clear();
          continuations.remove(key);
          offsets[key] = 0;
        });
        if (scroll.hasClients) scroll.jumpTo(0);
      }
      page = data.data!.page;
      refreshPending = false;
      cache[key] = data.data!;
      if (data.data!.nextCursor != null) {
        continuations.putIfAbsent(key, () => {})[data.data!.page + 1] =
            data.data!.nextCursor!;
      }
    }
  }

  void switchOrder(String order) {
    if ((order == 'newest') == newest) return;
    if (data.data != null) cache[orderKey] = data.data!;
    data.cancel();
    for (final resource in replies.values) {
      resource.cancel();
    }
    replies.clear();
    replyPages.clear();
    replyContinuations.clear();
    expiredCursors.clear();
    refreshPending = false;
    setState(() {
      newest = order == 'newest';
      data.data = cache[orderKey];
      data.error = null;
      page = data.data?.page ?? 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) {
        scroll.jumpTo(
          (offsets[orderKey] ?? 0).clamp(0, scroll.position.maxScrollExtent),
        );
      }
    });
    unawaited(load());
  }

  Future<void> loadReplies(SourceComment comment, {int page = 1}) async {
    if (!widget.app.sourceEnabled(widget.entry.ref.provider)) return;
    final resource = replies.putIfAbsent(
      comment.id,
      Loadable<SourcePage<SourceComment>>.new,
    );
    replyPages[comment.id] = page;
    final accepted = await fetch(
      resource,
      (token) => widget.app.sourceCommentReplies(
        widget.entry,
        comment.id,
        page: page,
        cursor:
            replyContinuations[comment.id]?[page] ??
            (page == 1 ? comment.replyCursor : null),
        cancelToken: token,
      ),
    );
    if (accepted &&
        identical(replies[comment.id], resource) &&
        resource.data?.nextCursor != null) {
      replyContinuations.putIfAbsent(
        comment.id,
        () => {},
      )[resource.data!.page + 1] = resource.data!.nextCursor!;
    }
  }

  void refreshComments() {
    unawaited(load(refresh: true));
  }

  Widget comment(SourceComment value, {bool child = false}) {
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);
    final hasReplySection =
        !child &&
        (value.children.isNotEmpty ||
            value.replyCount > 0 ||
            replies.containsKey(value.id));

    Widget replySection() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!replies.containsKey(value.id)) ...[
          for (final reply in value.children) comment(reply, child: true),
          if (value.replyCount > 0)
            TextButton(
              key: ValueKey('comment-replies-${value.id}'),
              style: touchStyle,
              onPressed: () => loadReplies(value),
              child: Text('查看 ${value.replyCount} 条回复'),
            ),
        ] else ...[
          ResourceNotice(
            busy: replies[value.id]!.busy,
            error: replies[value.id]!.error,
            retryLabel: expiredCursors.contains(replies[value.id])
                ? '从首页重读'
                : '重试',
            retry: () {
              if (expiredCursors.contains(replies[value.id])) {
                refreshComments();
              } else {
                unawaited(loadReplies(value, page: replyPages[value.id] ?? 1));
              }
            },
            cancel: () => setState(() => replies[value.id]!.cancel()),
          ),
          for (final reply
              in replies[value.id]!.data?.items ?? <SourceComment>[])
            comment(reply, child: true),
          if (!replies[value.id]!.busy &&
              replies[value.id]!.error == null &&
              replies[value.id]!.data?.items.isEmpty == true)
            const Text('暂无回复'),
          if (replies[value.id]!.data != null)
            PagePagination(
              collectionStyle: true,
              page: replies[value.id]!.data!.page,
              total: replies[value.id]!.data!.total,
              hasMore: replies[value.id]!.data!.hasMore,
              pageSize: 20,
              busy: replies[value.id]!.busy,
              onPage: (page) => loadReplies(value, page: page),
            ),
          TextButton(
            style: touchStyle,
            onPressed: () => setState(() {
              final resource = replies.remove(value.id);
              resource?.cancel();
              expiredCursors.remove(resource);
              replyPages.remove(value.id);
            }),
            child: const Text('收起回复'),
          ),
        ],
      ],
    );

    final contentColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value.author, style: Theme.of(context).textTheme.labelLarge),
        if (value.pinned)
          Text('置顶', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        SelectableText(
          value.text,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.6),
        ),
        const SizedBox(height: 6),
        Text(
          '${value.publishedText?.isNotEmpty == true ? value.publishedText : browseDate(value.publishedAt)} · ${countLabel(value.likes)} 赞',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (!compact && hasReplySection) replySection(),
      ],
    );

    return Padding(
      key: ValueKey('comment-item-${value.id}'),
      padding: EdgeInsets.fromLTRB(
        !compact && child ? 36 : 0,
        compact && child ? 8 : 12,
        0,
        compact && child ? 8 : 12,
      ),
      child: Focus(
        autofocus: focused == value.id,
        onFocusChange: (hasFocus) {
          if (hasFocus) focused = value.id;
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Artwork(
                  value.avatar,
                  size: compact ? (child ? 24 : 32) : (child ? 28 : 36),
                  label: '评论头像',
                  placeholder: PhosphorIconsRegular.userCircle,
                ),
                SizedBox(width: compact ? (child ? 8 : 10) : 12),
                Expanded(child: contentColumn),
              ],
            ),
            if (compact && hasReplySection)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.musicSoftSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                    child: replySection(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: MusicDialog(
        title: '评论 · ${widget.entry.title}',
        width: 980,
        height: 760,
        mobileSheet: true,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                BrowseTabs(
                  labels: const {'hot': '热门', 'newest': '最新'},
                  selected: orderKey,
                  onSelected: switchOrder,
                ),
                const Text('只读评论'),
                IconButton(
                  key: const ValueKey('comments-refresh'),
                  tooltip: '刷新评论',
                  style: desktopIconStyle(size: touchControlSize(context)),
                  onPressed: data.busy ? null : refreshComments,
                  icon: const Icon(
                    PhosphorIconsRegular.arrowClockwise,
                    size: 18,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ResourceNotice(
              busy: data.busy,
              error: data.error,
              message: status,
              retryLabel: expiredCursors.contains(data) ? '从首页重读' : '重试',
              retry: () => unawaited(
                load(refresh: refreshPending || expiredCursors.contains(data)),
              ),
              cancel: () {
                data.cancel();
                setState(() => status = '更新已取消，保留当前评论。');
              },
            ),
            Expanded(
              child:
                  !data.busy &&
                      data.error == null &&
                      data.data?.items.isEmpty == true
                  ? const EmptyMessage('暂无评论')
                  : ListView.builder(
                      key: const ValueKey('comments-list'),
                      controller: scroll,
                      itemCount: data.data?.items.length ?? 0,
                      itemBuilder: (context, index) => Column(
                        children: [
                          comment(data.data!.items[index]),
                          const Divider(),
                        ],
                      ),
                    ),
            ),
            if (data.data != null)
              PagePagination(
                key: const ValueKey('comments-pagination'),
                collectionStyle: true,
                allowJump: false,
                page: data.data!.page,
                total: data.data!.total,
                hasMore: data.data!.hasMore,
                pageSize: 20,
                busy: data.busy,
                onPage: (value) {
                  page = value;
                  if (scroll.hasClients) scroll.jumpTo(0);
                  unawaited(load());
                },
              ),
          ],
        ),
        footer: Align(
          alignment: compact ? Alignment.centerRight : Alignment.center,
          child: TextButton(
            style: compactTouchButtonStyle(context),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          ),
        ),
      ),
    );
  }
}
