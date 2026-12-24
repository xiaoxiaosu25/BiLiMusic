import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_lyrics/studio_lyrics.dart';

import '../app_state.dart';
import '../data/lyric_script.dart';
import '../data/models.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'lyrics_settings_dialog.dart';
import 'theme.dart';
import 'widgets.dart';
import 'files.dart';

Future<void> showLyricsPicker(BuildContext context, AppState app) async {
  if (app.playback.committed?.entry == null) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择歌词'),
        content: const Text('先播放一个版本，再为它选择或导入歌词。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => _LyricsPicker(app: app),
  );
}

class _LyricsPicker extends StatefulWidget {
  const _LyricsPicker({required this.app});
  final AppState app;
  @override
  State<_LyricsPicker> createState() => _LyricsPickerState();
}

class _LyricsPickerState extends State<_LyricsPicker> {
  late final entry = widget.app.playback.committed!.entry!;
  late final query = lyricQuery(
    entry.title,
    artists: entry.artists,
    durationSeconds: entry.duration.inMilliseconds / 1000,
  );
  late final title = TextEditingController(text: query.title);
  late final artist = TextEditingController(text: query.artist);
  final imported = TextEditingController();
  final translation = TextEditingController();
  CancelToken? searchToken;
  CancelToken? previewToken;
  int searchGeneration = 0;
  int previewGeneration = 0;
  List<LyricCandidate> candidates = const [];
  LyricCandidate? selected;
  LyricCandidate? loaded;
  bool busy = false;
  bool previewBusy = false;
  bool importMode = false;
  bool showPreview = false;
  bool stale = false;
  late SavedLyrics? baseline;
  final candidateScroll = ScrollController();
  String provider = 'all';
  String? error;
  String? previewError;
  Iterable<LyricCandidate> get visibleCandidates => candidates.where(
    (candidate) => provider == 'all' || candidate.provider == provider,
  );

  void previewFirstVisible() {
    if (selected != null || MediaQuery.sizeOf(context).width <= 900) return;
    final candidate = visibleCandidates.firstOrNull;
    if (candidate != null) preview(candidate, navigate: false);
  }

  @override
  void initState() {
    super.initState();
    baseline = widget.app.library.lyrics(entry.ref.key);
    candidates = widget.app.lyricCandidates;
    widget.app.playback.addListener(_playbackChanged);
    widget.app.lyricsView.addListener(_onLyricsViewChanged);
    widget.app.ensureLyricsScriptLoaded();
    if (candidates.isEmpty) search();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = baseline;
      if (current != null) {
        preview(
          candidates
                  .where(
                    (row) =>
                        row.id == current.candidateId &&
                        row.provider == current.provider,
                  )
                  .firstOrNull ??
              LyricCandidate(
                id: current.candidateId ?? 'current',
                provider: current.provider,
                title: entry.title,
                artist: entry.artists.join(' / '),
                durationSeconds: query.durationSeconds,
                syncedText: current.text,
                translation: current.translation,
              ),
          navigate: false,
        );
      } else {
        previewFirstVisible();
      }
    });
  }

  void _onLyricsViewChanged() {
    if (mounted) setState(() {});
  }

  void _playbackChanged() {
    final changed = widget.app.playback.committed?.entry?.ref != entry.ref;
    if (changed == stale) return;
    setState(() => stale = changed);
    if (changed) {
      searchGeneration++;
      previewGeneration++;
      searchToken?.cancel();
      previewToken?.cancel();
      setState(() {
        busy = false;
        previewBusy = false;
      });
    }
  }

  Future<void> search() async {
    searchToken?.cancel();
    final token = searchToken = CancelToken();
    final generation = ++searchGeneration;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.app.lyricsClient.search(
        LyricQuery(
          title.text.trim(),
          artist: artist.text.trim(),
          durationSeconds: query.durationSeconds,
        ),
        cancelToken: token,
        onResults: (partial) {
          if (!mounted || generation != searchGeneration || token.isCancelled) {
            return;
          }
          setState(() => candidates = partial.candidates);
          widget.app.cacheLyricCandidates(partial.candidates);
          previewFirstVisible();
        },
      );
      if (mounted && generation == searchGeneration) {
        setState(() {
          candidates = result.candidates;
          error = result.errors.isEmpty
              ? null
              : result.errors.entries.map((error) => error.value).join('；');
        });
        widget.app.cacheLyricCandidates(result.candidates);
        previewFirstVisible();
      }
    } catch (failure) {
      if (mounted &&
          generation == searchGeneration &&
          !(failure is DioException && CancelToken.isCancel(failure))) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && generation == searchGeneration) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> preview(LyricCandidate candidate, {bool navigate = true}) async {
    previewToken?.cancel();
    final token = previewToken = CancelToken();
    final generation = ++previewGeneration;
    setState(() {
      selected = candidate;
      loaded = null;
      previewError = null;
      previewBusy = true;
      if (navigate) showPreview = true;
    });
    try {
      final saved = baseline;
      final result =
          saved != null &&
              candidate.id == (saved.candidateId ?? 'current') &&
              candidate.provider == saved.provider
          ? LyricCandidate(
              id: candidate.id,
              provider: candidate.provider,
              title: candidate.title,
              artist: candidate.artist,
              album: candidate.album,
              durationSeconds: candidate.durationSeconds,
              syncedText: saved.text,
              translation: saved.translation,
            )
          : await widget.app.lyricsClient.load(candidate, cancelToken: token);
      if (!result.instrumental) {
        parseLyrics(result.body, translation: result.translation);
      }
      if (mounted && generation == previewGeneration) {
        setState(() => loaded = result);
      }
    } catch (failure) {
      if (mounted &&
          generation == previewGeneration &&
          !(failure is DioException && CancelToken.isCancel(failure))) {
        setState(() => previewError = readableError(failure));
      }
    } finally {
      if (mounted && generation == previewGeneration) {
        setState(() => previewBusy = false);
      }
    }
  }

  Future<void> readFile() async {
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['lrc', 'txt'],
      );
      if (result == null || !mounted) return;
      final bytes = await readPickedFile(result, maxLyricsBytes);
      if (!mounted) return;
      final text = utf8.decode(bytes).replaceFirst('\uFEFF', '');
      parseLyrics(text);
      imported.text = text;
      setState(() => previewError = null);
    } catch (failure) {
      if (mounted) {
        setState(
          () => previewError = failure is FormatException
              ? '请使用 UTF-8 编码的歌词文件，或直接粘贴正文'
              : readableError(failure),
        );
      }
    }
  }

  void adopt() {
    try {
      if (widget.app.playback.committed?.entry?.ref != entry.ref) {
        throw const LyricsException('播放版本已变化，请为当前版本重新打开歌词选择');
      }
      final body = importMode ? imported.text : loaded?.body ?? '';
      if (body.trim().isEmpty) throw const LyricsException('请先选择有正文的候选，或导入歌词');
      widget.app.saveLyrics(
        entry.ref.key,
        body,
        translation: importMode ? translation.text : loaded?.translation,
        provider: importMode ? '用户导入' : loaded!.provider,
        candidateId: importMode ? null : loaded!.id,
        expected: baseline,
        compare: true,
      );
      Navigator.pop(context);
    } catch (failure) {
      setState(() => previewError = readableError(failure));
    }
  }

  void clearSaved() {
    try {
      if (widget.app.playback.committed?.entry?.ref != entry.ref) {
        throw const LyricsException('播放版本已变化，请为当前版本重新打开歌词选择');
      }
      widget.app.clearLyrics(entry.ref.key, expected: baseline);
      setState(() {
        baseline = null;
        previewError = null;
      });
    } catch (failure) {
      setState(() => previewError = readableError(failure));
    }
  }

  @override
  void dispose() {
    searchToken?.cancel();
    previewToken?.cancel();
    widget.app.playback.removeListener(_playbackChanged);
    widget.app.lyricsView.removeListener(_onLyricsViewChanged);
    candidateScroll.dispose();
    title.dispose();
    artist.dispose();
    imported.dispose();
    translation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width <= 900;
    final results = visibleCandidates.toList();
    void filter(String value) {
      setState(() => provider = value);
      final visible = visibleCandidates.toList();
      if (visible.isEmpty) {
        previewToken?.cancel();
        ++previewGeneration;
        setState(() {
          selected = null;
          loaded = null;
          previewBusy = false;
        });
      } else if (value != 'all' && selected?.provider != value) {
        preview(visible.first, navigate: false);
      }
    }

    Widget previewPane({bool back = false}) {
      final rawLines = loaded == null
          ? const <LyricLine>[]
          : parseLyrics(
              loaded!.body,
              translation: widget.app.showTranslation
                  ? loaded!.translation
                  : null,
            );
      final lines = LyricScriptConverter.convertLines(
        rawLines,
        widget.app.lyricsScript,
      );
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (back)
              TextButton.icon(
                onPressed: () => setState(() => showPreview = false),
                icon: const Icon(PhosphorIconsRegular.caretLeft, size: 18),
                label: const Text('返回候选'),
              ),
            Text(
              selected?.title ?? '歌词全文',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(
              selected == null
                  ? '选择候选后在此阅读'
                  : '${selected!.provider} · ${loaded?.instrumental == true
                        ? '纯音乐'
                        : loaded != null
                        ? (loaded!.synced ? '同步歌词' : '纯文本歌词')
                        : selected!.knownSynced == true
                        ? '同步歌词'
                        : selected!.knownSynced == false
                        ? '纯文本歌词'
                        : '时间轴待确认'}${loaded?.translation?.isNotEmpty == true ? ' · 含翻译' : ''}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            ResourceNotice(
              busy: previewBusy,
              error: previewError,
              retry: selected == null ? null : () => preview(selected!),
            ),
            Expanded(
              child: loaded == null
                  ? const EmptyMessage(
                      '点选候选预览正文',
                      icon: PhosphorIconsRegular.textAlignLeft,
                    )
                  : loaded!.instrumental
                  ? const EmptyMessage(
                      '纯音乐',
                      detail: '这首歌曲标记为纯音乐，没有歌词正文。',
                      icon: PhosphorIconsRegular.musicNote,
                    )
                  : ListView.builder(
                      itemCount: lines.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              lines[index].text,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    height: 1.65,
                                  ),
                            ),
                            if (lines[index].translation != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: SelectableText(
                                  lines[index].translation!,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      );
    }

    Widget candidateList() => Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              Text(
                '候选歌词 · ${results.length}',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text('点选即可查看全文', style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? const EmptyMessage(
                  '还没有可用候选',
                  detail: '调整歌名、歌手，或导入自己的歌词。',
                  icon: PhosphorIconsRegular.magnifyingGlass,
                )
              : ListView.builder(
                  key: PageStorageKey(
                    'lyric-candidates:${entry.ref.key}:$provider',
                  ),
                  controller: candidateScroll,
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final candidate = results[index];
                    final current =
                        selected?.id == candidate.id &&
                        selected?.provider == candidate.provider;
                    final difference =
                        candidate.durationSeconds == null ||
                            query.durationSeconds == null
                        ? null
                        : candidate.durationSeconds! - query.durationSeconds!;
                    return Semantics(
                      selected: current,
                      child: TextButton(
                        key: ValueKey(
                          'lyric-candidate:${candidate.provider}:${candidate.id}',
                        ),
                        style: desktopSelectionStyle(context, selected: current)
                            .copyWith(
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.zero,
                              ),
                              alignment: AlignmentDirectional.centerStart,
                            ),
                        onPressed: () => preview(candidate),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      candidate.title,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  if (candidate.durationSeconds != null)
                                    Text(
                                      timeLabel(
                                        Duration(
                                          milliseconds:
                                              (candidate.durationSeconds! *
                                                      1000)
                                                  .round(),
                                        ),
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${candidate.artist}${candidate.album.isEmpty ? '' : ' · ${candidate.album}'}',
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ),
                                  if (difference != null &&
                                      difference.abs() >= 1)
                                    Text(
                                      '比当前版本${difference > 0 ? '长' : '短'} ${difference.abs().round()} 秒',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .secondary,
                                          ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${candidate.provider} · ${candidate.instrumental
                                    ? '纯音乐'
                                    : candidate.knownSynced == true
                                    ? '同步歌词'
                                    : candidate.knownSynced == false
                                    ? '纯文本歌词'
                                    : '时间轴待确认'}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
    final compact = isCompactScreen(context);
    final controlSize = touchControlSize(context);
    Widget queryField(
      String label,
      TextEditingController controller, {
      bool autofocus = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Semantics(
          label: label,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: compact
                  ? 44
                  : MediaQuery.textScalerOf(context).scale(40),
            ),
            child: TextField(
              key: ValueKey('lyrics-query-$label'),
              controller: controller,
              autofocus: autofocus,
              decoration: InputDecoration(
                isDense: true,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.secondary,
                    width: 2,
                  ),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              onSubmitted: (_) => search(),
            ),
          ),
        ),
      ],
    );
    final searchStyle = FilledButton.styleFrom(
      minimumSize: Size(94, controlSize),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    final controls = Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 16 : 24,
        compact ? 12 : 16,
        compact ? 16 : 24,
        8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth < 500
                ? Column(
                    children: [
                      queryField('歌名', title, autofocus: true),
                      const SizedBox(height: 12),
                      queryField('歌手', artist),
                      const SizedBox(height: 12),
                      FilledButton(
                        style: searchStyle,
                        onPressed: busy ? null : search,
                        child: const Text('查找歌词'),
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        flex: 6,
                        child: queryField('歌名', title, autofocus: true),
                      ),
                      const SizedBox(width: 12),
                      Expanded(flex: 5, child: queryField('歌手', artist)),
                      const SizedBox(width: 12),
                      FilledButton(
                        style: searchStyle,
                        onPressed: busy ? null : search,
                        child: const Text('查找歌词'),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: MusicSegmentedTabs<String>(
                    scrollable: isCompactScreen(context),
                    labels: const {
                      'all': '全部',
                      '网易云': '网易云',
                      'LRCLIB': 'LRCLIB',
                    },
                    badges: {
                      'all': '${candidates.length}',
                      '网易云':
                          '${candidates.where((row) => row.provider == '网易云').length}',
                      'LRCLIB':
                          '${candidates.where((row) => row.provider == 'LRCLIB').length}',
                    },
                    selected: provider,
                    itemKey: (id) => ValueKey('lyrics-provider-$id'),
                    onSelected: filter,
                  ),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('lyrics-import'),
                onPressed: () => setState(() {
                  importMode = true;
                  previewError = null;
                }),
                icon: const Icon(PhosphorIconsRegular.uploadSimple, size: 16),
                label: const Text('导入歌词'),
              ),
            ],
          ),
          ExpansionTile(
            key: const ValueKey('lyrics-keywords'),
            title: Text(
              '调整搜索关键词',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '原始标题：${entry.videoTitle ?? entry.title}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () {
                        title.text = entry.videoTitle ?? entry.title;
                        artist.text = entry.artists.join(' / ');
                      },
                      child: const Text('填入原标题'),
                    ),
                    TextButton(
                      onPressed: () {
                        title.text = query.title;
                        artist.text = query.artist;
                      },
                      child: const Text('恢复歌名与歌手'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ResourceNotice(busy: busy, error: error, retry: search),
        ],
      ),
    );
    final importedPane = Padding(
      padding: const EdgeInsets.all(24),
      child: ListView(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => importMode = false),
              icon: const Icon(PhosphorIconsRegular.caretLeft, size: 18),
              label: const Text('返回候选'),
            ),
          ),
          const Text('导入后只应用于当前播放版本。'),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: readFile,
            icon: const Icon(PhosphorIconsRegular.uploadSimple, size: 18),
            label: const Text('选择 LRC / TXT 文件'),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('lyrics-import-text'),
            controller: imported,
            onChanged: (_) => setState(() {}),
            minLines: 6,
            maxLines: 10,
            decoration: const InputDecoration(
              labelText: '歌词正文（UTF-8，最多 128 KiB）',
              alignLabelWithHint: true,
              hintText: '[00:12.50]这一句歌词',
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: translation,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '翻译（可选）',
              alignLabelWithHint: true,
            ),
          ),
          if (previewError != null)
            ResourceNotice(busy: false, error: previewError),
        ],
      ),
    );
    return MusicDialog(
      title: '选择歌词',
      width: 1100,
      height: 780,
      bodyPadding: EdgeInsets.zero,
      body: Column(
        children: [
          if (stale)
            const ResourceNotice(busy: false, error: '播放版本已变化，请为当前版本重新打开歌词选择'),
          Expanded(
            child: importMode
                ? importedPane
                : narrow && showPreview && selected != null
                ? previewPane(back: true)
                : Column(
                    children: [
                      controls,
                      Expanded(
                        child: narrow
                            ? candidateList()
                            : Row(
                                children: [
                                  Expanded(flex: 18, child: candidateList()),
                                  const VerticalDivider(width: 1),
                                  Expanded(flex: 17, child: previewPane()),
                                ],
                              ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
      footer: compact
          ? Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListenableBuilder(
                      listenable: widget.app.playback,
                      builder: (context, _) => IconButton(
                        tooltip: widget.app.playback.playing ? '暂停播放' : '继续播放',
                        style: IconButton.styleFrom(
                          minimumSize: Size.square(controlSize),
                        ),
                        onPressed: () => widget.app.playback.toggle(),
                        icon: Icon(
                          widget.app.playback.playing
                              ? PhosphorIconsFill.pause
                              : PhosphorIconsFill.play,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '预览不会替换当前歌词',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (previewError?.contains('已更新') == true)
                      TextButton(
                        onPressed: () => setState(() {
                          baseline = widget.app.library.lyrics(entry.ref.key);
                          previewError = null;
                        }),
                        child: const Text('重读当前歌词'),
                      ),
                    if (baseline != null && !importMode)
                      TextButton(
                        onPressed: stale ? null : clearSaved,
                        child: const Text('清除歌词'),
                      ),
                    TextButton(
                      key: const ValueKey('lyrics-settings'),
                      onPressed: () => showLyricsSettings(context, widget.app),
                      child: const Text('歌词设置'),
                    ),
                    FilledButton(
                      key: const ValueKey('lyrics-adopt'),
                      style: desktopButtonStyle(context, filled: true),
                      onPressed:
                          stale ||
                              previewBusy ||
                              (importMode
                                  ? imported.text.trim().isEmpty
                                  : loaded == null || loaded!.instrumental)
                          ? null
                          : adopt,
                      child: const Text('使用这份歌词'),
                    ),
                  ],
                ),
              ],
            )
          : Row(
              children: [
                ListenableBuilder(
                  listenable: widget.app.playback,
                  builder: (context, _) => IconButton(
                    tooltip: widget.app.playback.playing ? '暂停播放' : '继续播放',
                    onPressed: () => widget.app.playback.toggle(),
                    icon: Icon(
                      widget.app.playback.playing
                          ? PhosphorIconsFill.pause
                          : PhosphorIconsFill.play,
                      size: 18,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '预览不会替换当前歌词',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (previewError?.contains('已更新') == true)
                  TextButton(
                    onPressed: () => setState(() {
                      baseline = widget.app.library.lyrics(entry.ref.key);
                      previewError = null;
                    }),
                    child: const Text('重读当前歌词'),
                  ),
                if (baseline != null && !importMode)
                  TextButton(
                    onPressed: stale ? null : clearSaved,
                    child: const Text('清除歌词'),
                  ),
                TextButton(
                  key: const ValueKey('lyrics-settings'),
                  onPressed: () => showLyricsSettings(context, widget.app),
                  child: const Text('歌词设置'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('lyrics-adopt'),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed:
                      stale ||
                          previewBusy ||
                          (importMode
                              ? imported.text.trim().isEmpty
                              : loaded == null || loaded!.instrumental)
                      ? null
                      : adopt,
                  child: const Text('使用这份歌词'),
                ),
              ],
            ),
    );
  }
}

Future<void> showLyricsCalibration(
  BuildContext context,
  AppState app, {
  bool anchored = false,
}) async {
  final original = app.savedLyrics;
  if (original == null) {
    await showLyricsPicker(context, app);
    return;
  }
  try {
    if (anchored) {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.transparent,
        builder: (_) =>
            _CalibrationDialog(app: app, original: original, anchored: true),
      );
    } else {
      await showMusicSheetOrDialog<void>(
        context,
        (_) =>
            _CalibrationDialog(app: app, original: original, anchored: false),
      );
    }
  } finally {
    app.setPreviewOffset(null);
  }
}

class _CalibrationDialog extends StatefulWidget {
  const _CalibrationDialog({
    required this.app,
    required this.original,
    required this.anchored,
  });
  final AppState app;
  final SavedLyrics original;
  final bool anchored;
  @override
  State<_CalibrationDialog> createState() => _CalibrationState();
}

class _CalibrationState extends State<_CalibrationDialog> {
  late SavedLyrics saved = widget.original;
  late int offset = saved.offsetMs;
  late final input = TextEditingController(
    text: (offset / 1000).toStringAsFixed(2),
  );
  String? error;
  bool get stale =>
      widget.app.playback.committed?.entry?.ref.key != saved.refKey;
  void change(int value) {
    if (stale) return;
    setState(() {
      offset = value.clamp(-3600000, 3600000);
      input.text = (offset / 1000).toStringAsFixed(2);
      error = null;
    });
    widget.app.setPreviewOffset(offset);
  }

  void save() {
    try {
      if (stale) throw const LyricsException('歌曲已切换，请重新打开校准。');
      final value = double.tryParse(input.text.trim());
      if (value == null || !value.isFinite || value.abs() > 3600) {
        throw const LyricsException('请输入 -3600 至 3600 的有效秒数');
      }
      widget.app.library.setLyricsOffset(
        saved.refKey,
        (value * 1000).round(),
        expected: saved,
        compare: true,
      );
      widget.app.setPreviewOffset(null);
      widget.app.refreshLyrics();
      if (widget.anchored) {
        setState(() {
          saved = widget.app.savedLyrics!;
          offset = saved.offsetMs;
          error = null;
        });
      } else {
        Navigator.pop(context);
      }
    } catch (failure) {
      setState(() => error = readableError(failure));
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.app,
      widget.app.playback,
      widget.app.lyricsView,
    ]),
    builder: (context, _) => MusicDialog(
      title: '歌词校准',
      width: widget.anchored ? 336 : 480,
      height: widget.anchored ? 432 : 468,
      mobileSheet: !widget.anchored,
      alignment: widget.anchored ? Alignment.bottomRight : null,
      insetPadding: widget.anchored
          ? EdgeInsets.fromLTRB(
              16,
              16,
              MediaQuery.sizeOf(context).width >= 540 ? 72 : 16,
              112,
            )
          : const EdgeInsets.all(20),
      body: ListView(
        children: [
          const Text('正值让歌词延后显示，负值让歌词提前。'),
          const SizedBox(height: 18),
          TextField(
            key: const ValueKey('lyrics-offset'),
            controller: input,
            keyboardType: const TextInputType.numberWithOptions(
              signed: true,
              decimal: true,
            ),
            decoration: const InputDecoration(
              labelText: '偏移（秒）',
              suffixText: 's',
            ),
            onChanged: (text) {
              final value = double.tryParse(text);
              if (!stale &&
                  value != null &&
                  value.isFinite &&
                  value.abs() <= 3600) {
                offset = (value * 1000).round();
                widget.app.setPreviewOffset(offset);
              }
            },
            onSubmitted: (_) => save(),
          ),
          const SizedBox(height: 12),
          Slider(
            key: const ValueKey('lyrics-calibration-slider'),
            value: offset.clamp(-5000, 5000).toDouble(),
            min: -5000,
            max: 5000,
            divisions: 200,
            label: '${(offset / 1000).toStringAsFixed(2)} 秒',
            onChanged: stale ? null : (value) => change(value.round()),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final delta in [-500, -50, 50, 500])
                OutlinedButton(
                  onPressed: stale ? null : () => change(offset + delta),
                  child: Text(
                    '${delta > 0 ? '+' : ''}${(delta / 1000).toStringAsFixed(2)} 秒',
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            stale
                ? '播放版本已变化，请重新打开校准。'
                : offset == saved.offsetMs
                ? '与已保存偏移一致'
                : '当前为预览，关闭撤销未保存偏移。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (error != null) ResourceNotice(busy: false, error: error),
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          TextButton(
            onPressed: stale ? null : () => change(0),
            child: const Text('归零'),
          ),
          TextButton(
            onPressed: stale ? null : () => change(saved.offsetMs),
            child: const Text('撤销'),
          ),
          if (error?.contains('已更新') == true)
            TextButton(
              onPressed: () {
                final reloaded = widget.app.library.lyrics(saved.refKey);
                setState(() {
                  if (reloaded != null) saved = reloaded;
                  error = null;
                });
                widget.app.refreshLyrics();
                change(saved.offsetMs);
              },
              child: const Text('重读'),
            ),
          FilledButton(
            onPressed: stale ? null : save,
            child: const Text('保存偏移'),
          ),
        ],
      ),
    ),
  );
}
