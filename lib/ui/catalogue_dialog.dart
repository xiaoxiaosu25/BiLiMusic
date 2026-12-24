import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../data/catalogue_policy.dart';
import '../data/library_store.dart';
import '../data/models.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

String catalogueStatus(LibrarySong song) {
  final selection = song.desktopCatalog;
  return switch (selection?['state']) {
    'matched' =>
      '已${selection?['selection'] == 'manual' ? '手动选择' : '自动匹配'}网易云目录${song.displayCatalogue?.album == null ? '' : ' · ${song.displayCatalogue!.album}'}',
    'disabled' => '已恢复来源显示，自动匹配已停止',
    'review' => '有待核对的资料，可搜索并选择对应歌曲',
    'not-found' => '暂未找到目录歌曲，现有资料保留',
    'error' => '目录暂时无法读取，现有资料保留，可手动重试',
    _ => '等待明确匹配的目录资料',
  };
}

Future<bool?> showSongCatalogue(
  BuildContext context,
  AppState app,
  String songId,
) => showDialogReturningFocus<bool>(
  context,
  (_) => _SongCatalogue(app: app, songId: songId),
);

class _SongCatalogue extends StatefulWidget {
  const _SongCatalogue({required this.app, required this.songId});
  final AppState app;
  final String songId;
  @override
  State<_SongCatalogue> createState() => _SongCatalogueState();
}

class _SongCatalogueState extends State<_SongCatalogue> {
  late final query = TextEditingController(
    text: [
      widget.app.library.song(widget.songId)?.title ?? '',
      ...?widget.app.library.song(widget.songId)?.artists,
    ].join(' '),
  );
  late int revision = widget.app.library.revision;
  SourcePage<CatalogueSong>? results;
  String? error;
  bool busy = false;
  int generation = 0;
  int wantedPage = 1;
  String lastQuery = '';
  CancelToken? token;

  void cancel() {
    generation++;
    token?.cancel();
    setState(() => busy = false);
  }

  Future<void> search({int page = 1}) async {
    token?.cancel();
    final current = ++generation;
    final work = token = CancelToken();
    final text = page == 1 ? query.text.trim() : lastQuery;
    if (text.isEmpty) return;
    wantedPage = page;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final found = await widget.app.catalogues.searchNeteaseDetailedPage(
        text,
        page: page,
        cancelToken: work,
      );
      if (!mounted || work.isCancelled || current != generation) return;
      setState(() {
        results = found;
        lastQuery = text;
      });
    } catch (failure) {
      if (mounted && current == generation && !work.isCancelled) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && current == generation) setState(() => busy = false);
    }
  }

  Future<void> adopt(CatalogueSong? record) async {
    if (busy) return;
    token?.cancel();
    final current = ++generation;
    final work = token = CancelToken();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (record == null) {
        widget.app.library.setCatalogueSelection(
          widget.songId,
          null,
          expectedRevision: revision,
        );
        widget.app.refreshSong(widget.songId);
      } else {
        await widget.app.adoptCatalogueForSong(
          widget.songId,
          record.id,
          expectedRevision: revision,
          cancelToken: work,
        );
      }
      if (mounted && current == generation && !work.isCancelled) {
        Navigator.pop(context, true);
      }
    } catch (failure) {
      if (mounted && current == generation && !work.isCancelled) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && current == generation) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    generation++;
    token?.cancel();
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);
    final song = widget.app.library.song(widget.songId);
    return MusicDialog(
      title: '匹配或更换目录资料',
      width: 800,
      height: 700,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('选择网易云的专辑或单曲资料，统一显示封面、歌名和歌手。人工修改的字段继续保留，播放版本保持。'),
          const SizedBox(height: 12),
          if (song != null) Text(catalogueStatus(song)),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: query,
                  enabled: !busy,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: '目录搜索关键词',
                    counterText: '',
                  ),
                  onSubmitted: (_) => search(),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: busy ? null : () => search(),
                child: const Text('搜索目录'),
              ),
            ],
          ),
          if (busy)
            Row(
              children: [
                const Expanded(child: Text('正在读取目录…')),
                TextButton(
                  style: touchStyle,
                  onPressed: cancel,
                  child: const Text('取消读取'),
                ),
              ],
            ),
          if (error != null) ...[
            ResourceNotice(
              busy: false,
              error: error,
              retry: () => search(page: wantedPage),
            ),
            if (revision != widget.app.library.revision)
              TextButton(
                style: touchStyle,
                onPressed: busy
                    ? null
                    : () => setState(() {
                        revision = widget.app.library.revision;
                        error = null;
                      }),
                child: const Text('重读状态并保留搜索'),
              ),
          ],
          const SizedBox(height: 12),
          Expanded(
            child: results == null
                ? const EmptyMessage('按歌名和歌手搜索，再核对专辑或单曲')
                : results!.items.isEmpty
                ? const EmptyMessage('没有找到目录歌曲，可调整关键词后重试')
                : ListView.separated(
                    itemCount: results!.items.length,
                    separatorBuilder: (_, _) => const Divider(height: 16),
                    itemBuilder: (context, index) {
                      final record = results!.items[index];
                      final info = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            record.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(record.artists.join(' / ')),
                          Text(
                            '${record.album ?? '专辑未提供'} · ${record.duration == null ? '时长未知' : timeLabel(record.duration!)} · 网易云 ID ${record.id}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          TextButton(
                            style: touchStyle,
                            onPressed: record.sourceUrl == null
                                ? null
                                : () => launchUrl(Uri.parse(record.sourceUrl!)),
                            child: const Text('查看目录来源'),
                          ),
                        ],
                      );
                      final adoptButton = OutlinedButton(
                        onPressed: busy ? null : () => adopt(record),
                        child: const Text('采用这份资料'),
                      );
                      if (compact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Artwork(record.artwork, size: 56),
                                const SizedBox(width: 12),
                                Expanded(child: info),
                              ],
                            ),
                            const SizedBox(height: 8),
                            adoptButton,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Artwork(record.artwork, size: 56),
                          const SizedBox(width: 12),
                          Expanded(child: info),
                          const SizedBox(width: 8),
                          adoptButton,
                        ],
                      );
                    },
                  ),
          ),
          if (results != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('第 ${results!.page} 页 · ${results!.total} 首'),
                IconButton(
                  tooltip: '上一页目录',
                  onPressed: busy || results!.page <= 1
                      ? null
                      : () => search(page: results!.page - 1),
                  icon: const Icon(PhosphorIconsRegular.caretLeft, size: 18),
                ),
                IconButton(
                  tooltip: '下一页目录',
                  onPressed: busy || !results!.hasMore
                      ? null
                      : () => search(page: results!.page + 1),
                  icon: const Icon(PhosphorIconsRegular.caretRight, size: 18),
                ),
              ],
            ),
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          TextButton(
            style: touchStyle,
            onPressed: busy || song?.desktopCatalog?['state'] == 'disabled'
                ? null
                : () => adopt(null),
            child: const Text('保留来源资料，停止自动匹配'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

Future<bool?> showOrganization(
  BuildContext context,
  AppState app,
  String songId,
) => showDialogReturningFocus<bool>(
  context,
  (_) => _Organization(app: app, songId: songId),
);

class _Organization extends StatefulWidget {
  const _Organization({required this.app, required this.songId});
  final AppState app;
  final String songId;
  @override
  State<_Organization> createState() => _OrganizationState();
}

class _OrganizationState extends State<_Organization> {
  late OrganizationPreview preview;
  final selected = <String, Set<String>>{};
  String? error;
  @override
  void initState() {
    super.initState();
    generate();
  }

  void generate() {
    preview = widget.app.library.previewOrganization(widget.songId);
    selected.clear();
    for (final candidate in preview.candidates) {
      selected[candidate.id] = candidate.patch.keys.toSet();
    }
  }

  void adopt(OrganizationCandidate candidate) {
    try {
      widget.app.library.adoptOrganization(
        preview,
        candidate.id,
        selected[candidate.id]!,
      );
      widget.app.refreshSong(widget.songId);
      Navigator.pop(context, true);
    } catch (failure) {
      setState(() => error = readableError(failure));
    }
  }

  @override
  Widget build(BuildContext context) => MusicDialog(
    title: '整理歌曲资料',
    width: 760,
    height: 650,
    body: ListView(
      children: [
        const Text('仅根据已保存的资料生成建议。核对后按字段采用，采用字段会受人工保护。'),
        for (final warning in preview.warnings)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(warning)),
        if (error != null) ResourceNotice(busy: false, error: error),
        if (preview.revision != widget.app.library.revision)
          const Text('资料已变化，请重新生成建议；现有播放保持。'),
        if (preview.candidates.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: EmptyMessage('没有需要采用的建议，人工保护字段已保留'),
          ),
        for (final candidate in preview.candidates)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final field in candidate.patch.keys)
                      CheckboxListTile(
                        title: Text(
                          '${field == 'title' ? '歌名' : '歌手'}：${candidate.patch[field] is List ? (candidate.patch[field] as List).join(' / ') : candidate.patch[field]}',
                        ),
                        value: selected[candidate.id]!.contains(field),
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            selected[candidate.id]!.add(field);
                          } else {
                            selected[candidate.id]!.remove(field);
                          }
                        }),
                      ),
                    ExpansionTile(
                      title: const Text('查看建议依据'),
                      children: [
                        for (final fact in candidate.evidence)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: SelectableText(fact),
                            ),
                          ),
                      ],
                    ),
                    OutlinedButton(
                      onPressed:
                          selected[candidate.id]!.isEmpty ||
                              preview.revision != widget.app.library.revision
                          ? null
                          : () => adopt(candidate),
                      child: const Text('采用所选字段'),
                    ),
                  ],
                ),
              ),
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
          style: compactTouchButtonStyle(context),
          onPressed: () => setState(() {
            generate();
            error = null;
          }),
          child: const Text('重新生成建议'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
