import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import '../data/playlist_discovery.dart';
import 'actions.dart';
import 'desktop_dropdown.dart';
import 'dialogs.dart';
import 'public_list_dialog.dart';
import 'theme.dart';
import 'widgets.dart';

String externalPlaylistProviderLabel(String provider) => switch (provider) {
  'netease' => '网易云音乐',
  'qq' => 'QQ 音乐',
  'apple' => 'Apple Music',
  _ => provider,
};

Future<void> showExternalPlaylistLinkDialog(
  BuildContext context,
  AppState app,
  MusicActions actions, {
  String? initial,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ExternalPlaylistLinkDialog(
    app: app,
    actions: actions,
    initial: initial,
  ),
);

class _ExternalPlaylistLinkDialog extends StatefulWidget {
  const _ExternalPlaylistLinkDialog({
    required this.app,
    required this.actions,
    this.initial,
  });
  final AppState app;
  final MusicActions actions;
  final String? initial;

  @override
  State<_ExternalPlaylistLinkDialog> createState() =>
      _ExternalPlaylistLinkDialogState();
}

class _ExternalPlaylistLinkDialogState
    extends State<_ExternalPlaylistLinkDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  bool _busy = false;
  String? _error;
  CancelToken? _token;

  @override
  void dispose() {
    _token?.cancel();
    _controller.dispose();
    super.dispose();
  }

  static final _bilibiliPublicListUrlPattern = RegExp(
    r'https?://space\.bilibili\.com/[^\s　<>()\[\]{}"\x27，。！？；：、（）【】《》]+',
  );

  String? _extractBilibiliPublicListUrl(String text) {
    final match = _bilibiliPublicListUrlPattern.firstMatch(text);
    return match?.group(0);
  }

  String? _detectedHint(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final direct = identifyExternalPlaylist(trimmed);
    if (direct != null) {
      return '已识别：${externalPlaylistProviderLabel(direct.provider)}歌单 #${direct.id}';
    }
    final url = extractExternalPlaylistUrl(trimmed);
    if (url != null && isExternalPlaylistShortUrl(url)) {
      return '已识别：分享短链（${url.host}），读取时自动解析';
    }
    final biliUrl = _extractBilibiliPublicListUrl(trimmed);
    if (biliUrl != null) {
      try {
        identifyPublicList(biliUrl);
        return '已识别：B站公开列表链接';
      } on SourceException {
        return null;
      }
    }
    return null;
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;
    _token?.cancel();
    final token = _token = CancelToken();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final externalUrl = extractExternalPlaylistUrl(text);
      if (externalUrl != null) {
        final ref = await widget.app.catalogues.resolveExternalPlaylist(
          text,
          cancelToken: token,
        );
        if (!mounted || token.isCancelled) return;
        Navigator.of(context).pop();
        unawaited(
          widget.app.openExternalPlaylist(
            ref,
            origin: formatPlaylistOrigin(ref.provider, fromShare: true),
          ),
        );
        return;
      }
      final biliUrl = _extractBilibiliPublicListUrl(text);
      if (biliUrl != null) {
        final reference = identifyPublicList(biliUrl);
        if (!mounted) return;
        Navigator.of(context).pop();
        await showPublicListDialog(
          widget.actions.context,
          widget.app,
          reference: reference,
          input: biliUrl,
        );
        return;
      }
      throw const SourceException(
        'invalid-input',
        '请粘贴网易云（含 163cn.tv 短链）、QQ 音乐、Apple Music 或 B站公开歌单链接',
      );
    } catch (failure) {
      if (!mounted || token.isCancelled) return;
      setState(() => _error = readableError(failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = _detectedHint(_controller.text);
    final theme = Theme.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: MusicDialog(
        title: '粘贴外部歌单链接',
        width: 560,
        height: 360,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '支持直接粘贴整段分享文案或网址：网易云音乐（含 163cn.tv 短链）、QQ 音乐、Apple Music 公开歌单，以及 B站公开收藏夹 / 合集。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('external-playlist-link-input'),
              controller: _controller,
              autofocus: true,
              minLines: 2,
              maxLines: 4,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: '歌单分享链接或文案',
                hintText: '例如：https://music.163.com/#/playlist?id=...',
                suffixIcon: IconButton(
                  tooltip: '从剪贴板粘贴',
                  onPressed: _busy
                      ? null
                      : () async {
                          final data = await Clipboard.getData(
                            Clipboard.kTextPlain,
                          );
                          final text = data?.text?.trim();
                          if (text != null && text.isNotEmpty && mounted) {
                            setState(() {
                              _controller.text = text;
                              _error = null;
                            });
                          }
                        },
                  icon: const Icon(PhosphorIconsRegular.clipboardText, size: 18),
                ),
              ),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
            ),
            if (hint != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    PhosphorIconsRegular.checkCircle,
                    size: 16,
                    color: theme.colorScheme.secondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      hint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.secondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            ResourceNotice(
              busy: _busy,
              error: _error,
              cancel: _busy
                  ? () {
                      _token?.cancel();
                      setState(() => _busy = false);
                    }
                  : null,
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
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('external-playlist-link-submit'),
              style: desktopButtonStyle(context, filled: true),
              onPressed: _busy || _controller.text.trim().isEmpty
                  ? null
                  : _submit,
              child: Text(_busy ? '解析中…' : '读取歌单'),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showExternalPlaylistImportDialog(
  BuildContext context,
  AppState app,
  CataloguePlaylistDetail detail,
) => showDialog<void>(
  context: context,
  builder: (_) => _ExternalPlaylistImportDialog(app: app, detail: detail),
);

class _ExternalPlaylistImportDialog extends StatefulWidget {
  const _ExternalPlaylistImportDialog({
    required this.app,
    required this.detail,
  });
  final AppState app;
  final CataloguePlaylistDetail detail;

  @override
  State<_ExternalPlaylistImportDialog> createState() =>
      _ExternalPlaylistImportDialogState();
}

class _ExternalPlaylistImportDialogState
    extends State<_ExternalPlaylistImportDialog> {
  late final _name = TextEditingController(text: widget.detail.summary.title);
  late List<CatalogueSong> _songs = [...widget.detail.songs];
  late bool _hasMore = widget.detail.hasMore;
  late Set<int> _selected = {for (var i = 0; i < widget.detail.songs.length; i++) i};
  String _target = 'new';
  String _duplicates = 'skip';
  bool _loadingAll = false;
  bool _saving = false;
  bool _saved = false;
  String? _createdPlaylistId;
  String? _error;
  String? _status;
  CancelToken? _token;

  AppState get app => widget.app;

  @override
  void dispose() {
    _token?.cancel();
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadAllSongs() async {
    if (_loadingAll || !_hasMore) return;
    _token?.cancel();
    final token = _token = CancelToken();
    setState(() {
      _loadingAll = true;
      _error = null;
      _status = '正在读取完整歌单…';
    });
    try {
      final all = await app.catalogues.playlistAllSongs(
        widget.detail,
        onProgress: (loaded, total) {
          if (!mounted || token.isCancelled) return;
          setState(() => _status = '正在读取歌曲 $loaded / $total 首…');
        },
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _songs = all;
        _hasMore = false;
        _selected = {for (var i = 0; i < all.length; i++) i};
        _status = '已读取全部 ${all.length} 首歌曲。';
      });
    } catch (failure) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = readableError(failure);
        _status = null;
      });
    } finally {
      if (mounted) setState(() => _loadingAll = false);
    }
  }

  void _commit() {
    if (_saving || _loadingAll || _saved || _selected.isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
      _status = null;
    });
    try {
      final ordered = _selected.toList()..sort();
      final chosen = [for (final index in ordered) _songs[index]];
      final outcome = app.importExternalPlaylistSongs(
        chosen,
        playlistId: _target == 'favorites' || _target == 'new' ? null : _target,
        newPlaylistName: _target == 'new' ? _name.text.trim() : null,
        favorite: _target == 'favorites',
        duplicatePolicy: _duplicates,
      );
      setState(() {
        _saved = true;
        _createdPlaylistId = outcome.playlistId;
        _status =
            '已导入 ${outcome.added} 首${outcome.skipped > 0 ? '，跳过重复 ${outcome.skipped} 首' : ''}。播放时将自动匹配音源。';
      });
    } catch (failure) {
      setState(() => _error = readableError(failure));
    } finally {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final touchStyle = compactTouchButtonStyle(context);
    final present = _target == 'favorites'
        ? app.library.favoriteSongs().map((song) => song.id).toSet()
        : _target == 'new'
        ? const <String>{}
        : app.library.members(_target).map((member) => member.songId).toSet();
    final duplicateRows = <int>{};
    if (present.isNotEmpty) {
      for (final (index, song) in _songs.indexed) {
        final known = app.library.findCatalogueSong(song);
        if (known != null && present.contains(known.id)) {
          duplicateRows.add(index);
        }
      }
    }
    final totalCount = widget.detail.summary.trackCount > _songs.length
        ? widget.detail.summary.trackCount
        : _songs.length;

    Widget buildRow(int index) {
      final song = _songs[index];
      final artist = song.artists.isEmpty ? '歌手未知' : song.artists.join(' / ');
      final duplicate = duplicateRows.contains(index);
      return CheckboxListTile(
        key: ValueKey('external-import-row-$index'),
        dense: !compact,
        contentPadding: compact
            ? const EdgeInsets.symmetric(horizontal: 4, vertical: 2)
            : null,
        value: _selected.contains(index),
        controlAffinity: ListTileControlAffinity.leading,
        onChanged: _loadingAll || _saving || _saved
            ? null
            : (value) => setState(() {
                if (value == true) {
                  _selected.add(index);
                } else {
                  _selected.remove(index);
                }
              }),
        title: Text(
          '${index + 1}. ${song.title}',
          maxLines: compact ? 2 : 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '$artist${song.album == null ? '' : ' · ${song.album}'}${duplicate ? ' · 目标中已存在' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    final headerControls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '已选 ${_selected.length}/${_songs.length} 首'
              '${_hasMore ? '（原歌单共 $totalCount 首）' : ''}'
              '${duplicateRows.isEmpty ? '' : ' · 重复 ${duplicateRows.length} 项'}',
              key: const ValueKey('external-import-summary'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            TextButton(
              onPressed: _loadingAll || _saving || _saved
                  ? null
                  : () => setState(() {
                      if (_selected.length == _songs.length) {
                        _selected.clear();
                      } else {
                        _selected = {for (var i = 0; i < _songs.length; i++) i};
                      }
                    }),
              child: Text(_selected.length == _songs.length ? '取消全选' : '全选'),
            ),
            if (_hasMore && !_saved)
              OutlinedButton.icon(
                key: const ValueKey('external-import-load-all'),
                onPressed: _loadingAll ? null : _loadAllSongs,
                icon: const Icon(
                  PhosphorIconsRegular.downloadSimple,
                  size: 16,
                ),
                label: Text('读取全部 $totalCount 首'),
              ),
          ],
        ),
        ResourceNotice(
          busy: _loadingAll || _saving,
          error: _error,
          message: _status,
          cancel: _loadingAll
              ? () {
                  _token?.cancel();
                  setState(() {
                    _loadingAll = false;
                    _status = '已停止读取，可导入当前已加载曲目。';
                  });
                }
              : null,
        ),
      ],
    );

    final bottomControls = Padding(
      padding: const EdgeInsets.only(top: 10),
      child: LayoutBuilder(
        builder: (context, box) {
          final fieldWidth = box.maxWidth < 460 ? box.maxWidth : 220.0;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                width: fieldWidth,
                child: DesktopDropdownFormField<String>(
                  key: ValueKey('external-import-target-$_target'),
                  initialValue: _target,
                  decoration: const InputDecoration(
                    labelText: '导入到',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(value: 'new', child: Text('新建歌单')),
                    const DropdownMenuItem(
                      value: 'favorites',
                      child: Text('我的收藏'),
                    ),
                    for (final list in app.library.playlists())
                      DropdownMenuItem(value: list.id, child: Text(list.name)),
                  ],
                  onChanged: _loadingAll || _saving || _saved
                      ? null
                      : (value) => setState(() => _target = value!),
                ),
              ),
              if (_target == 'new')
                SizedBox(
                  width: fieldWidth,
                  child: TextField(
                    key: const ValueKey('external-import-name'),
                    controller: _name,
                    enabled: !_loadingAll && !_saving && !_saved,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: '新歌单名称',
                      isDense: true,
                    ),
                  ),
                ),
              if (_target != 'favorites')
                SizedBox(
                  width: fieldWidth,
                  child: DesktopDropdownFormField<String>(
                    key: ValueKey('external-import-dup-$_duplicates'),
                    initialValue: _duplicates,
                    decoration: const InputDecoration(
                      labelText: '重复歌曲',
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(value: 'skip', child: Text('跳过重复')),
                      DropdownMenuItem(value: 'allow', child: Text('允许重复成员')),
                      DropdownMenuItem(
                        value: 'reject',
                        child: Text('遇到重复整体拒绝'),
                      ),
                    ],
                    onChanged: _loadingAll || _saving || _saved
                        ? null
                        : (value) => setState(() => _duplicates = value!),
                  ),
                ),
            ],
          );
        },
      ),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: MusicDialog(
        title: '导入歌单 · ${widget.detail.summary.title}',
        width: 860,
        height: 740,
        body: compact
            ? CustomScrollView(
                key: const ValueKey('external-import-list'),
                slivers: [
                  SliverToBoxAdapter(child: headerControls),
                  SliverList.builder(
                    itemCount: _songs.length,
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
                      key: const ValueKey('external-import-list'),
                      itemCount: _songs.length,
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
            if (_saved && _createdPlaylistId != null)
              OutlinedButton(
                style: desktopButtonStyle(context),
                onPressed: () {
                  final id = _createdPlaylistId!;
                  Navigator.of(context).pop();
                  app.navigate(AppPage.playlist, playlist: id);
                },
                child: const Text('打开歌单'),
              ),
            TextButton(
              style: touchStyle,
              onPressed: () => Navigator.of(context).pop(),
              child: Text(_saved ? '完成' : '取消'),
            ),
            FilledButton(
              key: const ValueKey('external-import-confirm'),
              style: desktopButtonStyle(context, filled: true),
              onPressed:
                  _loadingAll ||
                      _saving ||
                      _saved ||
                      _selected.isEmpty ||
                      (_target == 'new' && _name.text.trim().isEmpty)
                  ? null
                  : _commit,
              child: Text(_saving ? '导入中…' : '确认导入'),
            ),
          ],
        ),
      ),
    );
  }
}
