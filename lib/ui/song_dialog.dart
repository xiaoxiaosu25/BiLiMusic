import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/maintenance_models.dart';
import 'desktop_menu.dart';
import 'dialogs.dart';
import 'desktop_dropdown.dart';
import 'theme.dart';
import 'widgets.dart';
import 'dialog_focus.dart';
import 'maintenance_page.dart';
import 'catalogue_dialog.dart';

Future<void> showSongEditor(
  BuildContext context,
  AppState app,
  String songId,
) => showDialogReturningFocus<void>(
  context,
  (_) => _SongEditor(app: app, songId: songId),
);

class _SongEditor extends StatefulWidget {
  const _SongEditor({required this.app, required this.songId});
  final AppState app;
  final String songId;
  @override
  State<_SongEditor> createState() => _SongEditorState();
}

class _SongEditorState extends State<_SongEditor> {
  late final title = TextEditingController(
    text: widget.app.library.song(widget.songId)?.title ?? '',
  );
  late final artists = TextEditingController(
    text: widget.app.library.song(widget.songId)?.artists.join(' / ') ?? '',
  );
  late final artwork = TextEditingController(
    text: widget.app.library.song(widget.songId)?.artwork ?? '',
  );
  late String contentKind =
      widget.app.library.song(widget.songId)?.contentKind ?? 'single';
  late String? defaultVersion = widget.app.library
      .song(widget.songId)
      ?.defaultVersionId;
  late int baseRevision = widget.app.library.revision;
  bool clearArtwork = false;
  bool resetArtworkProtection = false;
  bool dirty = false;
  bool busy = false;
  String? error;
  Future<void> run(FutureOr<void> Function() action) async {
    if (!mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
      baseRevision = widget.app.library.revision;
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() => run(() async {
    if (widget.app.library.revision != baseRevision) {
      final current = widget.app.library.song(widget.songId);
      throw LibraryException(
        '资料已变化，现有歌名为「${current?.title ?? '已删除'}」。请重读版本后继续；草稿仍保留。',
      );
    }
    if (!await reviewMaintenance(
      context,
      widget.app,
      MaintenanceAction(
        'edit-song',
        songId: widget.songId,
        title: title.text,
        artists: artists.text
            .split(RegExp(r'\s*[/、]\s*'))
            .map((name) => name.trim())
            .where((name) => name.isNotEmpty)
            .toList(),
        artwork: clearArtwork || resetArtworkProtection ? null : artwork.text,
        clearArtwork: clearArtwork,
        resetArtworkProtection: resetArtworkProtection,
        contentKind: contentKind,
        defaultVersionId: defaultVersion,
      ),
    )) {
      return;
    }
    dirty = false;
    clearArtwork = false;
    resetArtworkProtection = false;
    widget.app.refreshSong(widget.songId);
    if (mounted) Navigator.pop(context);
  });
  Future<String?> chooseTarget(String title) => showMusicSheetOrDialog<String>(
    context,
    (context) => MusicDialog(
      title: title,
      width: 560,
      height: 560,
      mobileSheet: true,
      body: ListView(
        shrinkWrap: true,
        children: [
          for (final song in widget.app.library.managedSongs().where(
            (song) => song.id != widget.songId,
          ))
            ListTile(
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
            ),
        ],
      ),
    ),
  );
  Future<void> addVersion() => run(() async {
    final input = await askText(
      context,
      title: '添加来源版本',
      label: 'B站视频链接或 BV 号',
      action: '读取',
    );
    if (input == null || !mounted) return;
    final entry = await widget.app.resolveInput(input);
    if (!mounted) return;
    MediaEntry? chosen = entry;
    if (entry.parts.length > 1) {
      chosen = await showMusicSheetOrDialog<MediaEntry>(
        context,
        (context) => MusicDialog(
          title: '选择添加的分 P',
          height: 560,
          mobileSheet: true,
          body: ListView.builder(
            shrinkWrap: true,
            itemCount: entry.parts.length,
            itemBuilder: (context, index) => ListTile(
              minTileHeight: isCompactScreen(context) ? 52 : null,
              title: Text(
                '${index + 1}. ${entry.parts[index].title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(timeLabel(entry.parts[index].duration)),
              onTap: () => Navigator.pop(context, entry.parts[index]),
            ),
          ),
        ),
      );
    }
    if (chosen == null) return;
    await widget.app.saveEntry(chosen, targetSongId: widget.songId);
    defaultVersion ??= widget.app.library.song(widget.songId)?.defaultVersionId;
  });
  Future<void> labelVersion(LibraryVersion version) => run(() async {
    final result =
        await showMusicSheetOrDialog<
          ({String title, String kind, List<String> performers})
        >(context, (_) => _VersionLabelDialog(version: version));
    if (result != null && mounted) {
      await reviewMaintenance(
        context,
        widget.app,
        MaintenanceAction(
          'label-version',
          versionId: version.id,
          title: result.title,
          kind: result.kind,
          performers: result.performers,
        ),
      );
    }
  });
  Future<void> moveVersion(LibraryVersion version) => run(() async {
    final target = await chooseTarget('将版本移至另一首歌曲');
    if (target == null || !mounted) return;
    if (!await reviewMaintenance(
      context,
      widget.app,
      MaintenanceAction(
        'move-version',
        versionId: version.id,
        targetId: target,
      ),
    )) {
      return;
    }
    defaultVersion = widget.app.library.song(widget.songId)?.defaultVersionId;
    widget.app.changed();
  });
  Future<void> deleteVersion(LibraryVersion version) => run(() async {
    if (!await reviewMaintenance(
      context,
      widget.app,
      MaintenanceAction('delete-version', versionId: version.id),
    )) {
      return;
    }
    defaultVersion = widget.app.library.song(widget.songId)?.defaultVersionId;
    widget.app.changed();
  });
  Future<void> merge() => run(() async {
    final target = await chooseTarget('合并到另一首歌曲');
    if (target == null || !mounted) return;
    if (!await reviewMaintenance(
      context,
      widget.app,
      MaintenanceAction('merge-songs', songId: widget.songId, targetId: target),
    )) {
      return;
    }
    widget.app.changed();
    if (mounted) Navigator.pop(context);
  });
  Future<void> removeSong() => run(() async {
    if (!await reviewMaintenance(
      context,
      widget.app,
      MaintenanceAction('delete-song', songId: widget.songId),
    )) {
      return;
    }
    widget.app.changed();
    if (mounted) Navigator.pop(context);
  });
  Future<void> catalogue() => run(() async {
    if (await showSongCatalogue(context, widget.app, widget.songId) == true &&
        mounted) {
      final current = widget.app.library.song(widget.songId);
      if (current == null) return;
      title.text = current.title;
      artists.text = current.artists.join(' / ');
      artwork.text = current.artwork ?? '';
      clearArtwork = false;
      resetArtworkProtection = false;
    }
  });
  Future<void> organization() => run(() async {
    if (await showOrganization(context, widget.app, widget.songId) == true &&
        mounted) {
      final current = widget.app.library.song(widget.songId);
      if (current == null) return;
      title.text = current.title;
      artists.text = current.artists.join(' / ');
    }
  });
  @override
  void dispose() {
    title.dispose();
    artists.dispose();
    artwork.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.app.library.song(widget.songId);
    final versions = widget.app.library.versions(widget.songId);
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);

    Future<void> openVersionActions(LibraryVersion version) async {
      final selected = await showMobileActionSheet(
        context,
        title: version.label.isEmpty
            ? version.entry?.title ?? '未命名版本'
            : version.label,
        subtitle: version.ref.provider == 'bilibili'
            ? 'B站'
            : version.ref.provider,
        actions: const [
          RowAction('label', '修改版本资料', PhosphorIconsRegular.pencilSimple),
          RowAction('move', '移至另一首歌曲', PhosphorIconsRegular.arrowsLeftRight),
          RowAction('delete', '删除版本', PhosphorIconsRegular.trash, danger: true),
        ],
      );
      if (!mounted || selected == null) return;
      if (selected == 'label') await labelVersion(version);
      if (selected == 'move') await moveVersion(version);
      if (selected == 'delete') await deleteVersion(version);
    }

    return MusicDialog(
      title: '歌曲资料与版本',
      width: 880,
      height: 760,
      body: song == null
          ? const EmptyMessage('歌曲已不存在')
          : ListView(
              padding: compact ? const EdgeInsets.only(top: 8) : null,
              children: [
                TextField(
                  controller: title,
                  decoration: const InputDecoration(labelText: '歌曲名称'),
                  onChanged: (_) => setState(() => dirty = true),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: artists,
                  decoration: const InputDecoration(
                    labelText: '歌手',
                    helperText: '多位歌手用 / 分隔',
                  ),
                  onChanged: (_) => setState(() => dirty = true),
                ),
                const SizedBox(height: 16),
                DesktopDropdownFormField<String>(
                  initialValue:
                      [
                        'single',
                        'medley',
                        'collection',
                        'unknown',
                      ].contains(contentKind)
                      ? contentKind
                      : 'unknown',
                  decoration: const InputDecoration(labelText: '内容类型'),
                  items: const [
                    DropdownMenuItem(value: 'single', child: Text('单曲')),
                    DropdownMenuItem(value: 'medley', child: Text('串烧')),
                    DropdownMenuItem(value: 'collection', child: Text('合集')),
                    DropdownMenuItem(value: 'unknown', child: Text('未分类')),
                  ],
                  onChanged: (value) {
                    if (value != null && value != contentKind) {
                      setState(() {
                        contentKind = value;
                        dirty = true;
                      });
                    }
                  },
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Artwork(
                      clearArtwork
                          ? null
                          : artwork.text.trim().isEmpty
                          ? song.artwork
                          : artwork.text.trim(),
                      size: 56,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: artwork,
                            decoration: InputDecoration(
                              labelText: '歌曲封面链接',
                              helperText: song.fieldProtected('artwork')
                                  ? '已人工保护，不会自动被目录覆盖'
                                  : '优先使用匹配目录封面或来源封面',
                            ),
                            onChanged: (_) => setState(() {
                              clearArtwork = false;
                              resetArtworkProtection = false;
                              dirty = true;
                            }),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                style: touchStyle,
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        artwork.clear();
                                        clearArtwork = true;
                                        resetArtworkProtection = false;
                                        dirty = true;
                                      }),
                                child: const Text('清除封面'),
                              ),
                              TextButton(
                                style: touchStyle,
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        artwork.text =
                                            song.displayCatalogue?.artwork ??
                                            versions
                                                .map((v) => v.entry?.artwork)
                                                .whereType<String>()
                                                .firstOrNull ??
                                            '';
                                        clearArtwork = false;
                                        resetArtworkProtection = true;
                                        dirty = true;
                                      }),
                                child: const Text('恢复自动封面'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text('目录与整理', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(catalogueStatus(song)),
                if (dirty) const Text('先保存歌曲草稿，再选择目录或采用整理建议。'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: busy || dirty ? null : catalogue,
                      child: const Text('匹配或更换目录资料'),
                    ),
                    TextButton(
                      style: touchStyle,
                      onPressed: busy || dirty ? null : organization,
                      child: const Text('查看整理建议'),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '来源版本 · ${versions.length}',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    TextButton.icon(
                      style: touchStyle,
                      onPressed: busy ? null : addVersion,
                      icon: const Icon(PhosphorIconsRegular.plus, size: 18),
                      label: const Text('添加版本'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '选择默认版本不会立即改变正在播放的音频。歌单固定版本会保持自己的选择。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (error != null) ...[
                  ResourceNotice(busy: false, error: error),
                  TextButton(
                    style: touchStyle,
                    onPressed: () => setState(() {
                      baseRevision = widget.app.library.revision;
                      final current = widget.app.library.song(widget.songId);
                      if (!versions.any(
                        (version) => version.id == defaultVersion,
                      )) {
                        defaultVersion = current?.defaultVersionId;
                      }
                      error = null;
                    }),
                    child: const Text('重读版本并保留草稿'),
                  ),
                ],
                const SizedBox(height: 12),
                for (final version in versions)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Material(
                      color: version.id == defaultVersion
                          ? Theme.of(context).colorScheme.secondary
                                .withValues(alpha: 0.07)
                          : compact
                          ? context.musicSoftSurface
                          : Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: compact
                            ? BorderSide(
                                color: version.id == defaultVersion
                                    ? Theme.of(context).colorScheme.secondary
                                    : Theme.of(context)
                                          .colorScheme
                                          .outlineVariant,
                              )
                            : BorderSide.none,
                      ),
                      child: compact
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(4, 8, 10, 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      IconButton(
                                        tooltip: '设为默认版本',
                                        style: desktopIconStyle(size: 44),
                                        onPressed: busy
                                            ? null
                                            : () => setState(() {
                                                defaultVersion = version.id;
                                                dirty = true;
                                              }),
                                        icon: Icon(
                                          defaultVersion == version.id
                                              ? PhosphorIconsFill.radioButton
                                              : PhosphorIconsRegular.circle,
                                          size: 20,
                                        ),
                                      ),
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            top: 6,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                version.label.isEmpty
                                                    ? version.entry?.title ??
                                                          '未命名版本'
                                                    : version.label,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .titleMedium,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                [
                                                  version.ref.provider ==
                                                          'bilibili'
                                                      ? 'B站'
                                                      : version.ref.provider,
                                                  if (version.id ==
                                                      defaultVersion)
                                                    '默认版本',
                                                  if (widget
                                                          .app
                                                          .playback
                                                          .committed
                                                          ?.entry
                                                          ?.ref
                                                          .key ==
                                                      version.sourceKey)
                                                    '正在播放',
                                                ].join(' · '),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 10),
                                    child: Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        Tooltip(
                                          message: '试听此版本',
                                          child: OutlinedButton.icon(
                                            style: desktopOutlineStyle(context),
                                            onPressed:
                                                !widget.app.sourceEnabled(
                                                      version.ref.provider,
                                                    ) ||
                                                    busy
                                                ? null
                                                : () => widget.app.playback
                                                      .audition(
                                                        widget.app.songItem(
                                                          song,
                                                          explicitVersionId:
                                                              version.id,
                                                        ),
                                                        initialItem: widget.app
                                                            .songItem(song),
                                                      ),
                                            icon: const Icon(
                                              PhosphorIconsFill.play,
                                              size: 16,
                                            ),
                                            label: const Text('试听此版本'),
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          style: desktopOutlineStyle(context),
                                          onPressed: busy
                                              ? null
                                              : () =>
                                                    openVersionActions(version),
                                          icon: const Icon(
                                            PhosphorIconsRegular.dotsThree,
                                            size: 18,
                                          ),
                                          label: const Text('版本管理'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListTile(
                              contentPadding: const EdgeInsets.only(
                                left: 12,
                                right: 4,
                              ),
                              title: Text(
                                version.label.isEmpty
                                    ? version.entry?.title ?? '未命名版本'
                                    : version.label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                [
                                  version.ref.provider == 'bilibili'
                                      ? 'B站'
                                      : version.ref.provider,
                                  if (version.id == defaultVersion) '默认版本',
                                  if (widget
                                          .app
                                          .playback
                                          .committed
                                          ?.entry
                                          ?.ref
                                          .key ==
                                      version.sourceKey)
                                    '正在播放',
                                ].join(' · '),
                              ),
                              leading: IconButton(
                                tooltip: '设为默认版本',
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        defaultVersion = version.id;
                                        dirty = true;
                                      }),
                                icon: Icon(
                                  defaultVersion == version.id
                                      ? PhosphorIconsFill.radioButton
                                      : PhosphorIconsRegular.circle,
                                  size: 20,
                                ),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: '试听此版本',
                                    onPressed:
                                        !widget.app.sourceEnabled(
                                              version.ref.provider,
                                            ) ||
                                            busy
                                        ? null
                                        : () => widget.app.playback.audition(
                                            widget.app.songItem(
                                              song,
                                              explicitVersionId: version.id,
                                            ),
                                            initialItem: widget.app.songItem(
                                              song,
                                            ),
                                          ),
                                    icon: const Icon(
                                      PhosphorIconsFill.play,
                                      size: 16,
                                    ),
                                  ),
                                  DesktopPopupMenuButton<String>(
                                    tooltip: '版本管理',
                                    onSelected: (id) {
                                      if (id == 'label') labelVersion(version);
                                      if (id == 'move') moveVersion(version);
                                      if (id == 'delete') {
                                        deleteVersion(version);
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      const PopupMenuItem(
                                        value: 'label',
                                        child: Text('修改版本资料'),
                                      ),
                                      const PopupMenuItem(
                                        value: 'move',
                                        child: Text('移至另一首歌曲'),
                                      ),
                                      const PopupMenuItem(
                                        value: 'delete',
                                        child: Text('删除版本'),
                                      ),
                                    ],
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
            style: touchStyle,
            onPressed: busy ? null : removeSong,
            child: const Text('删除歌曲'),
          ),
          TextButton(
            style: touchStyle,
            onPressed: busy || dirty ? null : merge,
            child: const Text('合并到另一首歌曲'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: busy || song == null ? null : save,
            child: Text(busy ? '正在保存…' : '保存歌曲'),
          ),
        ],
      ),
    );
  }
}

class _VersionLabelDialog extends StatefulWidget {
  const _VersionLabelDialog({required this.version});

  final LibraryVersion version;

  @override
  State<_VersionLabelDialog> createState() => _VersionLabelDialogState();
}

class _VersionLabelDialogState extends State<_VersionLabelDialog> {
  static const _validKinds = [
    'other',
    'studio',
    'live',
    'cover',
    'instrumental',
    'remix',
  ];

  late final TextEditingController _label;
  late final TextEditingController _performers;
  late String _kind;

  @override
  void initState() {
    super.initState();
    _label = TextEditingController(text: widget.version.label);
    _performers = TextEditingController(
      text: widget.version.performers.join(' / '),
    );
    _kind = _validKinds.contains(widget.version.kind)
        ? widget.version.kind
        : 'other';
  }

  @override
  void dispose() {
    _label.dispose();
    _performers.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.pop(context, (
      title: _label.text,
      kind: _kind,
      performers: _performers.text
          .split(RegExp(r'\s*[/、]\s*'))
          .map((name) => name.trim())
          .where((name) => name.isNotEmpty)
          .toList(),
    ));
  }

  @override
  Widget build(BuildContext context) => MusicDialog(
    title: '版本资料',
    width: 480,
    height: 400,
    mobileSheet: true,
    body: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _label,
            decoration: const InputDecoration(labelText: '版本名称'),
          ),
          const SizedBox(height: 16),
          DesktopDropdownFormField<String>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: '版本类型'),
            items: const [
              DropdownMenuItem(value: 'other', child: Text('其他')),
              DropdownMenuItem(value: 'studio', child: Text('录音室')),
              DropdownMenuItem(value: 'live', child: Text('现场')),
              DropdownMenuItem(value: 'cover', child: Text('翻唱')),
              DropdownMenuItem(value: 'instrumental', child: Text('伴奏')),
              DropdownMenuItem(value: 'remix', child: Text('混音')),
            ],
            onChanged: (value) => setState(() => _kind = value ?? _kind),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _performers,
            decoration: const InputDecoration(
              labelText: '演唱者',
              helperText: '多位演唱者用 / 分隔（翻唱、现场版本优先用于歌词匹配）',
            ),
          ),
        ],
      ),
    ),
    footer: Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: [
        TextButton(
          style: compactTouchButtonStyle(context),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    ),
  );
}
