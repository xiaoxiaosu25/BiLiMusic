import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../playback/models.dart';
import 'desktop_dropdown.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showPlaybackVersions(
  BuildContext context,
  AppState app, {
  String? songId,
  PlaylistMember? member,
}) async {
  final lease = app.playback.committed;
  final known = lease?.entry == null
      ? null
      : app.library.versionForRef(lease!.entry!.ref);
  await showDialogReturningFocus<void>(
    context,
    (_) => PlaybackVersionsDialog(
      app: app,
      songId: songId ?? lease?.item.songId ?? known?.songId,
      memberId: member?.id,
    ),
  );
}

class PlaybackVersionsDialog extends StatefulWidget {
  const PlaybackVersionsDialog({
    super.key,
    required this.app,
    this.songId,
    this.memberId,
  });
  final AppState app;
  final String? songId;
  final String? memberId;
  @override
  State<PlaybackVersionsDialog> createState() => _PlaybackVersionsDialogState();
}

class _PlaybackVersionsDialogState extends State<PlaybackVersionsDialog> {
  AppState get app => widget.app;
  late String? songId = widget.songId;
  LibrarySong? get song => songId == null ? null : app.library.song(songId!);
  PlaylistMember? get member =>
      widget.memberId == null ? null : app.library.member(widget.memberId!);
  late final query = TextEditingController(
    text:
        '${song?.artists.join(' ') ?? app.playback.artists.join(' ')} ${song?.title ?? app.playback.title}'
            .trim(),
  );
  final queryFocus = FocusNode(debugLabel: '版本搜索关键词');
  final searchTriggerFocus = FocusNode(debugLabel: '搜索其他版本');
  final scroll = ScrollController();
  bool searching = false;
  bool busy = false;
  bool saving = false;
  String? feedback;
  String? searchError;
  String? pendingVersion;
  String searched = '';
  int page = 1;
  bool hasMore = false;
  List<MediaEntry> results = const [];
  CancelToken? searchToken;
  CancelToken? metadataToken;
  int searchGeneration = 0;
  int auditionGeneration = 0;
  final expanded = <String>{};

  @override
  void dispose() {
    searchToken?.cancel();
    metadataToken?.cancel();
    query.dispose();
    queryFocus.dispose();
    searchTriggerFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void close() {
    if (saving) return;
    if (searching) {
      cancelSearch();
      setState(() => searching = false);
      searchTriggerFocus.requestFocus();
    } else {
      Navigator.pop(context);
    }
  }

  void cancelSearch() {
    ++searchGeneration;
    searchToken?.cancel();
    searchToken = null;
    busy = false;
  }

  Future<void> search({bool more = false}) async {
    final keyword = more ? searched : query.text.trim();
    if (keyword.isEmpty) return;
    cancelSearch();
    final generation = searchGeneration;
    final token = searchToken = CancelToken();
    final nextPage = more ? page + 1 : 1;
    setState(() {
      busy = true;
      searchError = null;
      feedback = null;
    });
    try {
      final response = await app.searchVideos(
        keyword,
        page: nextPage,
        musicOnly: false,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || generation != searchGeneration) {
        return;
      }
      setState(() {
        results = more
            ? [
                ...results,
                ...response.items.where(
                  (item) => !results.any((old) => old.ref.key == item.ref.key),
                ),
              ]
            : response.items;
        searched = keyword;
        page = nextPage;
        hasMore = response.hasMore;
      });
    } catch (failure) {
      if (mounted && generation == searchGeneration && !token.isCancelled) {
        setState(() => searchError = readableError(failure));
      }
    } finally {
      if (mounted && generation == searchGeneration) {
        setState(() => busy = false);
      }
    }
  }

  Future<MediaEntry?> exact(MediaEntry entry, CancelToken token) async {
    if (entry.ref.exact) return entry;
    final full = await app.metadata(entry.ref, cancelToken: token);
    if (!mounted || token.isCancelled) return null;
    if (full.parts.length <= 1) return full;
    return showMusicSheetOrDialog<MediaEntry>(
      context,
      (context) => MusicDialog(
        title: '选择分 P',
        width: 640,
        height: 600,
        compactHeader: true,
        mobileSheet: true,
        body: ListView.builder(
          shrinkWrap: true,
          itemCount: full.parts.length,
          itemBuilder: (_, index) {
            final part = full.parts[index];
            return ListTile(
              minTileHeight: isCompactScreen(context) ? 52 : null,
              title: Text(
                'P${index + 1} · ${part.title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(timeLabel(part.duration)),
              onTap: () => Navigator.pop(context, part),
            );
          },
        ),
      ),
      returnFocus: true,
    );
  }

  Future<void> audition(
    PlaybackItem selection,
    String key, {
    MediaEntry? source,
  }) async {
    final generation = ++auditionGeneration;
    metadataToken?.cancel();
    metadataToken = null;
    CancelToken? token;
    setState(() {
      pendingVersion = key;
      feedback = null;
    });
    try {
      final before = app.playback.committed;
      final success = await app.playback.audition(
        selection,
        initialItem: song == null
            ? null
            : app.songItem(
                song!,
                pinnedVersionId: member?.pinnedVersionId,
                playlistMemberId: member?.id,
              ),
        prepareItem: source == null
            ? null
            : (preparationToken) async {
                token = metadataToken = preparationToken;
                final entry = await exact(source, preparationToken);
                if (entry == null ||
                    !mounted ||
                    preparationToken.isCancelled ||
                    generation != auditionGeneration) {
                  return null;
                }
                return PlaybackItem.source(entry);
              },
      );
      if (mounted &&
          generation == auditionGeneration &&
          token?.isCancelled != true) {
        setState(() {
          feedback = success
              ? null
              : before == null
              ? app.playback.error ?? '未能播放此版本，请重试。'
              : '试听未能切换，已恢复原曲与播放位置。${app.playback.error ?? ''}';
        });
      }
    } catch (failure) {
      if (mounted &&
          generation == auditionGeneration &&
          token?.isCancelled != true) {
        setState(() => feedback = readableError(failure));
      }
    } finally {
      if (mounted && generation == auditionGeneration) {
        setState(() => pendingVersion = null);
      }
    }
  }

  Future<void> saveSource(MediaEntry entry) async {
    if (saving) return;
    setState(() {
      saving = true;
      feedback = null;
    });
    metadataToken?.cancel();
    final token = metadataToken = CancelToken();
    try {
      final resolved = await exact(entry, token);
      if (resolved == null || !mounted || token.isCancelled) return;
      if (song == null) {
        final saved = await app.saveEntry(resolved);
        if (mounted) {
          setState(() {
            songId = saved.id;
            feedback = '已归入「${saved.title}」并保存版本。';
          });
        }
      } else {
        app.library.saveSource(resolved, targetSongId: song!.id);
        app.changed();
        if (mounted) setState(() => feedback = '已保存为歌曲版本。');
      }
    } catch (failure) {
      if (mounted && !token.isCancelled) {
        setState(() => feedback = readableError(failure));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget card({
    required String id,
    required String title,
    required String artists,
    required Duration duration,
    required String uploader,
    required String fullTitle,
    required bool current,
    required List<Widget> actions,
    bool isDefault = false,
    String? status,
    String provider = 'B站',
  }) {
    final colors = Theme.of(context).colorScheme;
    final compact = isCompactScreen(context);
    return Container(
      key: ValueKey('version-card-$id'),
      margin: EdgeInsets.only(bottom: compact ? 12 : 14),
      padding: EdgeInsets.all(compact ? 12 : 14),
      decoration: BoxDecoration(
        border: Border.all(
          color: current ? colors.secondary : colors.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    status,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ),
          if (current || isDefault)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                [if (current) '正在播放', if (isDefault) '默认版本'].join('  '),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.secondary),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            '${artists.isEmpty ? '演唱者未提供' : artists} · ${timeLabel(duration)}',
          ),
          const SizedBox(height: 8),
          Text(
            '$provider · ${uploader.isEmpty ? '作者未提供' : uploader}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            style: desktopButtonStyle(context).copyWith(
              padding: WidgetStatePropertyAll(
                compact
                    ? const EdgeInsets.symmetric(horizontal: 6)
                    : EdgeInsets.zero,
              ),
            ),
            onPressed: () => setState(() {
              expanded.contains(id) ? expanded.remove(id) : expanded.add(id);
            }),
            icon: Icon(
              expanded.contains(id)
                  ? PhosphorIconsRegular.caretDown
                  : PhosphorIconsRegular.caretRight,
              size: 12,
            ),
            label: const Text('来源完整标题', style: TextStyle(fontSize: 12)),
          ),
          if (expanded.contains(id))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(fullTitle),
            ),
          Wrap(
            spacing: compact ? 8 : 6,
            runSpacing: compact ? 8 : 6,
            children: actions,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app, app.playback]),
    builder: (context, _) {
      final compact = isCompactScreen(context);
      final touchStyle = compactTouchButtonStyle(context);
      final savedSong = song;
      final versions = savedSong == null
          ? const <LibraryVersion>[]
          : app.library.versions(savedSong.id);
      final currentEntry = app.playback.committed?.entry;
      final pinnedMember = member;
      final keyboardOpen =
          compact && MediaQuery.viewInsetsOf(context).bottom > 0;
      return PopScope(
        canPop: !saving,
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
          child: MusicDialog(
            title: '播放版本',
            viewportReserve: 0,
            width: 880,
            height: 720,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 32,
            ),
            compactHeader: true,
            onClose: close,
            bodyPadding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            footerPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 14,
            ),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  savedSong?.title ?? app.playback.title,
                  key: const ValueKey('playback-versions-title'),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 12),
                if (searchError ?? feedback case final message?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      message,
                      key: const ValueKey('versions-feedback'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.secondary,
                      ),
                    ),
                  ),
                Expanded(
                  child: Scrollbar(
                    controller: scroll,
                    child: ListView(
                      padding: compact
                          ? EdgeInsets.zero
                          : const EdgeInsets.only(right: 12),
                      controller: scroll,
                      children: [
                        if (!searching) ...[
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              key: const ValueKey('versions-search-other'),
                              focusNode: searchTriggerFocus,
                              style: desktopOutlineStyle(context),
                              onPressed: () {
                                setState(() => searching = true);
                                queryFocus.requestFocus();
                              },
                              icon: const Icon(
                                PhosphorIconsRegular.magnifyingGlass,
                                size: 18,
                              ),
                              label: const Text('搜索其他版本'),
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (pinnedMember != null) ...[
                            DesktopDropdownFormField<String>(
                              key: const ValueKey('versions-member-pin'),
                              initialValue: pinnedMember.pinnedVersionId ?? '',
                              decoration: const InputDecoration(
                                labelText: '歌单播放版本',
                                isDense: true,
                              ),
                              items: [
                                const DropdownMenuItem(
                                  value: '',
                                  child: Text('跟随歌曲默认'),
                                ),
                                for (final version in versions)
                                  DropdownMenuItem(
                                    value: version.id,
                                    child: Text(version.label),
                                  ),
                              ],
                              onChanged: saving
                                  ? null
                                  : (value) {
                                      app.library.pinMember(
                                        pinnedMember.id,
                                        value == '' ? null : value,
                                      );
                                      app.changed();
                                    },
                            ),
                            const SizedBox(height: 14),
                          ],
                          if (savedSong == null && currentEntry != null)
                            card(
                              id: 'current',
                              title: '当前音源',
                              artists: currentEntry.artists.join(' / '),
                              duration: currentEntry.duration,
                              uploader: currentEntry.uploader ?? '',
                              fullTitle: currentEntry.title,
                              current: true,
                              actions: [
                                OutlinedButton.icon(
                                  style: desktopOutlineStyle(context),
                                  onPressed: saving
                                      ? null
                                      : () => saveSource(currentEntry),
                                  icon: const Icon(
                                    PhosphorIconsRegular.plus,
                                    size: 16,
                                  ),
                                  label: const Text('归入歌曲并保存版本'),
                                ),
                              ],
                            ),
                          if (savedSong == null && currentEntry == null)
                            const Text('播放音乐后，可在这里选择版本。'),
                          for (final version in versions)
                            card(
                              id: version.id,
                              title: version.label.isEmpty
                                  ? version.entry?.title ?? '未命名版本'
                                  : version.label,
                              artists:
                                  version.entry?.artists.join(' / ') ??
                                  savedSong!.artists.join(' / '),
                              duration:
                                  version.entry?.duration ?? Duration.zero,
                              uploader: version.entry?.uploader ?? '',
                              fullTitle:
                                  version.entry?.title ?? version.sourceKey,
                              current:
                                  currentEntry?.ref.key == version.sourceKey,
                              isDefault:
                                  savedSong!.defaultVersionId == version.id,
                              provider:
                                  version.reference['provider'] == 'bilibili'
                                  ? 'B站'
                                  : '${version.reference['provider']}',
                              status: !app.sourceEnabled(version.ref.provider)
                                  ? '来源暂不支持'
                                  : (version.data['availability']
                                            as Map?)?['state'] ==
                                        'available'
                                  ? '可播放'
                                  : '尚未检查',
                              actions: [
                                OutlinedButton.icon(
                                  key: ValueKey(
                                    'version-audition-${version.id}',
                                  ),
                                  style: desktopOutlineStyle(context),
                                  onPressed:
                                      !app.sourceEnabled(
                                            version.ref.provider,
                                          ) ||
                                          currentEntry?.ref.key ==
                                                  version.sourceKey &&
                                              pendingVersion == null
                                      ? null
                                      : () => audition(
                                          app.songItem(
                                            savedSong,
                                            explicitVersionId: version.id,
                                          ),
                                          version.id,
                                        ),
                                  icon: const Icon(
                                    PhosphorIconsRegular.play,
                                    size: 16,
                                  ),
                                  label: Text(
                                    pendingVersion == version.id
                                        ? '切换中…'
                                        : '播放此版本',
                                  ),
                                ),
                                TextButton(
                                  key: ValueKey(
                                    'version-default-${version.id}',
                                  ),
                                  style: desktopButtonStyle(context),
                                  onPressed:
                                      saving ||
                                          savedSong.defaultVersionId ==
                                              version.id
                                      ? null
                                      : () {
                                          app.library.setDefaultVersion(
                                            savedSong.id,
                                            version.id,
                                          );
                                          app.changed();
                                        },
                                  child: const Text('设为默认'),
                                ),
                              ],
                            ),
                        ] else ...[
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              style: desktopButtonStyle(context),
                              onPressed: close,
                              icon: const Icon(
                                PhosphorIconsRegular.arrowLeft,
                                size: 16,
                              ),
                              label: const Text('返回已保存版本'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            key: const ValueKey('versions-search-input'),
                            controller: query,
                            focusNode: queryFocus,
                            autofocus: true,
                            maxLength: 512,
                            decoration: const InputDecoration(
                              labelText: '搜索其他播放版本',
                              counterText: '',
                            ),
                            onChanged: (_) => setState(cancelSearch),
                            onSubmitted: (_) => search(),
                          ),
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FilledButton.icon(
                              style: desktopButtonStyle(context, filled: true),
                              onPressed: busy ? null : () => search(),
                              icon: const Icon(
                                PhosphorIconsRegular.magnifyingGlass,
                                size: 17,
                              ),
                              label: const Text('搜索'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text('先试听，喜欢的再保存为歌曲版本。'),
                          const SizedBox(height: 14),
                          for (final entry in results)
                            card(
                              id: entry.ref.key,
                              provider: 'B站',
                              title: entry.title,
                              artists: entry.artists.join(' / '),
                              duration: entry.duration,
                              uploader: entry.uploader ?? '',
                              fullTitle: entry.title,
                              current:
                                  currentEntry?.ref.provider ==
                                      entry.ref.provider &&
                                  currentEntry?.ref.bvid == entry.ref.bvid &&
                                  (entry.ref.cid == null ||
                                      currentEntry?.ref.cid == entry.ref.cid),
                              actions: [
                                OutlinedButton.icon(
                                  style: desktopOutlineStyle(context),
                                  onPressed: () => audition(
                                    PlaybackItem.source(entry),
                                    entry.ref.key,
                                    source: entry,
                                  ),
                                  icon: const Icon(
                                    PhosphorIconsRegular.play,
                                    size: 16,
                                  ),
                                  label: const Text('试听'),
                                ),
                                TextButton.icon(
                                  style: desktopButtonStyle(context),
                                  onPressed: saving
                                      ? null
                                      : () => saveSource(entry),
                                  icon: const Icon(
                                    PhosphorIconsRegular.plus,
                                    size: 16,
                                  ),
                                  label: const Text('保存版本'),
                                ),
                              ],
                            ),
                          if (!busy &&
                              searched.isNotEmpty &&
                              results.isEmpty &&
                              searchError == null)
                            const Text('没有找到版本，请调整关键词。'),
                          if (hasMore)
                            TextButton(
                              style: touchStyle,
                              onPressed: busy ? null : () => search(more: true),
                              child: const Text('加载更多版本'),
                            ),
                        ],
                        if (busy)
                          Row(
                            children: [
                              const Expanded(child: Text('正在搜索版本…')),
                              TextButton(
                                style: touchStyle,
                                onPressed: () => setState(cancelSearch),
                                child: const Text('取消'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            footer: Row(
              children: [
                IconButton(
                  key: const ValueKey('versions-play-toggle'),
                  tooltip: app.playback.wantsPlaying ? '暂停试听' : '继续试听',
                  style: desktopIconStyle(size: touchControlSize(context)),
                  onPressed:
                      app.playback.committed == null && !app.playback.preparing
                      ? null
                      : app.playback.toggle,
                  icon: Icon(
                    app.playback.wantsPlaying
                        ? PhosphorIconsFill.pause
                        : PhosphorIconsFill.play,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: compact && !keyboardOpen && currentEntry != null
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              currentEntry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            Text(
                              '试听只切换当前播放，设为默认需单独操作。',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        )
                      : Text(
                          '试听只切换当前播放，设为默认需单独操作。',
                          maxLines: compact ? 2 : null,
                          overflow: compact ? TextOverflow.ellipsis : null,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                ),
                SizedBox(width: compact ? 8 : 16),
                OutlinedButton(
                  key: const ValueKey('versions-done'),
                  style: desktopOutlineStyle(context),
                  onPressed: saving ? null : () => Navigator.pop(context),
                  child: const Text('完成'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
