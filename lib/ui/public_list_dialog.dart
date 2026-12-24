import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/browse_models.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'desktop_dropdown.dart';
import 'widgets.dart';

Future<void> showPublicListDialog(
  BuildContext context,
  AppState app, {
  PublicListRef? reference,
  String? title,
  String? input,
}) => showDialog<void>(
  context: context,
  builder: (_) => PublicListDialog(
    app: app,
    reference: reference,
    title: title,
    input: input,
  ),
);

class PublicListDialog extends StatefulWidget {
  const PublicListDialog({
    super.key,
    required this.app,
    this.reference,
    this.title,
    this.input,
  });
  final AppState app;
  final PublicListRef? reference;
  final String? title, input;
  @override
  State<PublicListDialog> createState() => _PublicListDialogState();
}

class _PublicListDialogState extends State<PublicListDialog> {
  late final input = TextEditingController(text: widget.input);
  final name = TextEditingController();
  SourceImportPreview? preview;
  Set<int> selected = {};
  String target = 'favorites', duplicates = 'allow';
  bool expand = false,
      partial = false,
      busy = false,
      saving = false,
      saved = false;
  String? error, status;
  SourceImportResult? result;
  CancelToken? work;
  int generation = 0;
  AppState get app => widget.app;
  @override
  void dispose() {
    generation++;
    work?.cancel();
    input.dispose();
    name.dispose();
    super.dispose();
  }

  void cancel() {
    generation++;
    work?.cancel();
    setState(() {
      busy = false;
      status = '读取已取消，尚未添加歌曲。';
    });
  }

  Future<void> read() async {
    final serial = ++generation;
    work?.cancel();
    final token = work = CancelToken();
    setState(() {
      busy = true;
      saved = false;
      saving = false;
      error = null;
      status = null;
      result = null;
    });
    try {
      final reference = widget.reference ?? identifyPublicList(input.text);
      final next = await app.previewPublicList(
        reference,
        expandParts: expand,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || serial != generation) return;
      setState(() {
        preview = next;
        app.publicPreview = next;
        selected = next.source.rows.indexed
            .where((pair) => pair.$2.entry != null)
            .map((pair) => pair.$1)
            .toSet();
        partial = false;
      });
    } catch (failure) {
      if (mounted && serial == generation && !token.isCancelled) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && serial == generation) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    final current = preview;
    if (current == null || selected.isEmpty || saved) return;
    final serial = ++generation;
    work?.cancel();
    final token = work = CancelToken();
    setState(() {
      busy = true;
      saving = true;
      error = null;
      status = null;
    });
    try {
      final next = await app.commitPublicList(
        current,
        selected,
        playlistId: target == 'favorites' || target == 'new' ? null : target,
        newPlaylistName: target == 'new' ? name.text : null,
        favorite: target == 'favorites',
        duplicatePolicy: duplicates,
        allowPartial: partial,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || serial != generation) return;
      setState(() {
        result = next;
        saved = true;
        status =
            '已加入 ${next.added} 首，跳过 ${next.skipped} 首。${next.failures.isEmpty ? '' : '确认后有 ${next.failures.length} 首失效，已按确认范围仅加入可用项。'}';
      });
    } catch (failure) {
      if (mounted && serial == generation && !token.isCancelled) {
        setState(() => error = '${readableError(failure)} · 整批未添加，原资料已保留。');
      }
    } finally {
      if (mounted && serial == generation) {
        setState(() {
          busy = false;
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = preview?.source.rows ?? const <PublicListRow>[];
    final present = target == 'favorites'
        ? app.library.favoriteSongs().map((song) => song.id).toSet()
        : app.library.members(target).map((member) => member.songId).toSet();
    final duplicateRows = <int>{...?preview?.duplicateRows};
    for (final (index, row) in rows.indexed) {
      final known = row.entry == null
          ? null
          : app.library.versionForRef(row.entry!.ref);
      if (known != null && present.contains(known.songId)) {
        duplicateRows.add(index);
      }
    }
    final incomplete =
        preview?.source.incomplete == true ||
        rows.any((row) => row.error != null);
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);

    Widget buildRow(int index) {
      final row = rows[index], usable = row.entry != null;
      return CheckboxListTile(
        key: ValueKey('public-list-row-$index'),
        dense: !compact,
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 4, vertical: 2)
            : null,
        value: selected.contains(index),
        controlAffinity: ListTileControlAffinity.leading,
        onChanged: !usable || busy || saved
            ? null
            : (value) => setState(() {
                if (value == true) {
                  selected.add(index);
                } else {
                  selected.remove(index);
                }
              }),
        title: Text(
          '${row.ordinal}. ${row.title.isEmpty ? '失效视频' : row.title}',
          maxLines: compact ? 2 : 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${row.ref?.bvid ?? 'BV 未知'} / cid ${row.entry?.ref.cid ?? '未取得'}${duplicateRows.contains(index) ? ' · 重复项' : ''}${row.error == null ? '' : ' · ${row.error!.message}'}',
        ),
      );
    }

    final headerControls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.reference == null) ...[
          TextField(
            key: const ValueKey('public-list-input'),
            controller: input,
            decoration: const InputDecoration(labelText: '公开收藏夹／作者合集链接'),
            onChanged: (_) {
              work?.cancel();
              generation++;
              setState(() {
                busy = false;
                preview = null;
                selected = {};
                saved = false;
              });
            },
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: busy
                  ? null
                  : () => setState(() {
                      expand = !expand;
                      preview = null;
                      selected = {};
                      saved = false;
                    }),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: compact ? 44 : 36),
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: expand,
                        onChanged: busy
                            ? null
                            : (value) => setState(() {
                                expand = value!;
                                preview = null;
                                selected = {};
                                saved = false;
                              }),
                      ),
                      const Text('展开全部分 P'),
                    ],
                  ),
                ),
              ),
            ),
            OutlinedButton(
              key: const ValueKey('public-list-read'),
              onPressed: busy ? null : read,
              child: const Text('读取并预览来源'),
            ),
          ],
        ),
        ResourceNotice(
          busy: busy,
          error: error,
          message: status,
          retry: saving ? save : read,
          cancel: busy ? cancel : null,
        ),
        if (preview?.source.issue != null)
          Text(
            preview!.source.issue!.message,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (preview != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '已选 ${selected.length}/${rows.length} 首 · 重复 ${duplicateRows.length} 项 · 失败 ${rows.where((row) => row.error != null).length} 项${preview!.source.incomplete ? ' · 尚未完整读取' : ''}',
              key: const ValueKey('public-list-summary'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );

    final bottomControls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (incomplete || preview != null)
          CheckboxListTile(
            key: const ValueKey('public-list-partial'),
            dense: !compact,
            contentPadding: compact
                ? const EdgeInsets.symmetric(horizontal: 4, vertical: 2)
                : null,
            controlAffinity: ListTileControlAffinity.leading,
            value: partial,
            onChanged: busy || saved
                ? null
                : (value) => setState(() => partial = value!),
            title: Text(
              incomplete ? '确认仅添加已预览并选中的可用项；失败和未读项不包含在内' : '确认后单曲失效时仅加入其余可用项',
            ),
          ),
        if (result?.failures.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              result!.failures
                  .map((row) => '${row.title}：${row.error!.message}')
                  .join('；'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, box) {
            final fieldWidth = box.maxWidth < 460 ? box.maxWidth : 220.0;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: fieldWidth,
                  child: DesktopDropdownFormField<String>(
                    key: ValueKey('public-list-target-$target'),
                    initialValue: target,
                    decoration: const InputDecoration(
                      labelText: '添加到',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: 'favorites',
                        child: Text('我的收藏'),
                      ),
                      for (final list in app.library.playlists())
                        DropdownMenuItem(
                          value: list.id,
                          child: Text(list.name),
                        ),
                      const DropdownMenuItem(value: 'new', child: Text('新建歌单')),
                    ],
                    onChanged: busy || saved
                        ? null
                        : (value) => setState(() => target = value!),
                  ),
                ),
                if (target != 'favorites')
                  SizedBox(
                    width: fieldWidth,
                    child: DesktopDropdownFormField<String>(
                      key: ValueKey('public-list-duplicates-$duplicates'),
                      initialValue: duplicates,
                      decoration: const InputDecoration(
                        labelText: '重复歌曲',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'allow', child: Text('允许重复成员')),
                        DropdownMenuItem(value: 'skip', child: Text('跳过重复')),
                        DropdownMenuItem(
                          value: 'reject',
                          child: Text('遇到重复整体拒绝'),
                        ),
                      ],
                      onChanged: busy || saved
                          ? null
                          : (value) => setState(() => duplicates = value!),
                    ),
                  ),
                if (target == 'new')
                  SizedBox(
                    width: fieldWidth,
                    child: TextField(
                      key: const ValueKey('public-list-name'),
                      controller: name,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: '歌单名称',
                        isDense: true,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: MusicDialog(
        title: '添加歌曲 · ${widget.title ?? preview?.source.title ?? 'B站公开列表'}',
        width: 920,
        height: 790,
        body: compact
            ? CustomScrollView(
                key: const ValueKey('public-list-preview'),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.only(top: 6),
                    sliver: SliverToBoxAdapter(child: headerControls),
                  ),
                  SliverList.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, index) => buildRow(index),
                  ),
                  SliverToBoxAdapter(child: bottomControls),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  headerControls,
                  Expanded(
                    child: ListView.builder(
                      key: const ValueKey('public-list-preview'),
                      itemCount: rows.length,
                      itemBuilder: (_, index) => buildRow(index),
                    ),
                  ),
                  bottomControls,
                ],
              ),
        footer: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              style: touchStyle,
              onPressed: () => Navigator.of(context).pop(),
              child: Text(saved ? '完成' : '取消添加'),
            ),
            FilledButton(
              key: const ValueKey('public-list-confirm'),
              style: desktopButtonStyle(context, filled: true),
              onPressed:
                  busy ||
                      saved ||
                      selected.isEmpty ||
                      incomplete && !partial ||
                      target == 'new' && name.text.trim().isEmpty
                  ? null
                  : save,
              child: Text(saving ? '正在添加…' : '确认添加'),
            ),
          ],
        ),
      ),
    );
  }
}
