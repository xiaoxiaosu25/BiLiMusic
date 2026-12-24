import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:extended_image/extended_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../app_state.dart';
import '../data/artwork_url.dart';
import '../data/models.dart';
import 'dialogs.dart';
import 'files.dart';
import 'theme.dart';
import 'dialog_focus.dart';
import 'widgets.dart';

Future<void> showCoverEditor(
  BuildContext context,
  AppState app, {
  LibraryPlaylist? playlist,
  Uint8List? initialImage,
}) => showDialogReturningFocus<void>(
  context,
  (_) => CoverEditor(
    app: app,
    playlistId: playlist?.id,
    name: playlist?.name ?? '我的收藏',
    songs: app.library
        .collectionRows(playlistId: playlist?.id)
        .map((row) => row.song)
        .toList(),
    initialImage: initialImage,
  ),
);

enum _CoverMode { upload, songs, auto }

/// The crop gesture, image bounds and crop rectangle belong to extended_image.
/// This page supplies the product's controls and a fixed 512px portable bitmap.
class CoverEditor extends StatefulWidget {
  const CoverEditor({
    super.key,
    required this.app,
    required this.name,
    required this.songs,
    this.playlistId,
    this.initialImage,
  });
  final AppState app;
  final String name;
  final String? playlistId;
  final List<LibrarySong> songs;
  final Uint8List? initialImage;
  @override
  State<CoverEditor> createState() => _CoverEditorState();
}

class _CoverEditorState extends State<CoverEditor> {
  final controller = ImageEditorController();
  final cropFocus = FocusNode(debugLabel: '封面裁剪预览');
  final zoomFocus = FocusNode(debugLabel: '封面缩放');
  final search = TextEditingController();
  final http = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );
  CancelToken? token;
  int generation = 0;
  _CoverMode mode = _CoverMode.upload;
  Uint8List? image;
  _CoverMode? imageMode;
  String? selectedSong;
  String? uploadFilename;
  int songPage = 1;
  int songPageSize = 30;
  String? error;
  bool loading = false;
  bool saving = false;
  bool conflict = false;
  double zoom = 1;
  double baseScale = 1;
  int imageGeneration = 0;
  String? expectedCover;
  bool get hasImage => image != null && imageMode == mode;

  String? get storedCover => widget.playlistId == null
      ? widget.app.library.preference<String?>('desktopFavoritesCover', null)
      : widget.app.library
            .playlists()
            .where((p) => p.id == widget.playlistId)
            .firstOrNull
            ?.cover;
  String? get automaticCover =>
      widget.songs.map((s) => s.artwork).whereType<String>().firstOrNull;

  @override
  void initState() {
    super.initState();
    expectedCover = storedCover;
    if (widget.initialImage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) prepare(() async => widget.initialImage!);
      });
    }
  }

  @override
  void dispose() {
    ++generation;
    token?.cancel();
    http.close(force: true);
    controller.dispose();
    cropFocus.dispose();
    zoomFocus.dispose();
    search.dispose();
    super.dispose();
  }

  void close() {
    if (!saving) Navigator.pop(context);
  }

  void changeMode(_CoverMode value) {
    token?.cancel();
    ++generation;
    setState(() {
      mode = value;
      loading = false;
      error = null;
    });
  }

  Future<Uint8List> readArtwork(String artwork, CancelToken cancel) async {
    if (artwork.startsWith('data:image/')) {
      if (artwork.length > 16 * 1024 * 1024) {
        throw const LibraryException('图片超过 12 MiB');
      }
      return base64Decode(artwork.substring(artwork.indexOf(',') + 1));
    }
    if (artwork.startsWith('assets/')) {
      final data = await rootBundle.load(artwork);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    final uri = Uri.tryParse(artwork);
    if (uri?.scheme != 'https' && uri?.scheme != 'http') {
      final file = File(artwork);
      if (await file.length() > 12 * 1024 * 1024) {
        throw const LibraryException('图片超过 12 MiB');
      }
      return file.readAsBytes();
    }
    final result = await http.get<ResponseBody>(
      artwork,
      options: Options(
        responseType: ResponseType.stream,
        headers: artworkRequestHeaders(artwork),
      ),
      cancelToken: cancel,
    );
    final collected = BytesBuilder(copy: false);
    await for (final chunk in result.data!.stream) {
      if (collected.length + chunk.length > 12 * 1024 * 1024) {
        cancel.cancel();
        throw const LibraryException('图片超过 12 MiB');
      }
      collected.add(chunk);
    }
    return collected.takeBytes();
  }

  Future<void> prepare(
    Future<Uint8List> Function() read, {
    String? songId,
  }) async {
    if (!mounted) return;
    final request = ++generation;
    final sourceMode = mode;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final bytes = await read();
      if (!mounted || request != generation) return;
      if (bytes.length > 12 * 1024 * 1024) {
        throw const LibraryException('请选择不超过 12 MiB 的图片。');
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final description = await ui.ImageDescriptor.encoded(buffer);
        try {
          if (description.width * description.height > 60000000) {
            throw const LibraryException('图片尺寸过大，请先缩小后重新选择。');
          }
          final scale = math.min(
            1.0,
            2048 / math.max(description.width, description.height),
          );
          final codec = await description.instantiateCodec(
            targetWidth: math.max(1, (description.width * scale).round()),
            targetHeight: math.max(1, (description.height * scale).round()),
          );
          try {
            final bitmap = (await codec.getNextFrame()).image;
            try {
              final png = (await bitmap.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              if (mounted && request == generation) {
                setState(() {
                  image = png.buffer.asUint8List(
                    png.offsetInBytes,
                    png.lengthInBytes,
                  );
                  imageMode = sourceMode;
                  imageGeneration = request;
                  baseScale =
                      math.max(bitmap.width, bitmap.height) /
                      math.min(bitmap.width, bitmap.height);
                  selectedSong = songId;
                  zoom = 1;
                });
              }
            } finally {
              bitmap.dispose();
            }
          } finally {
            codec.dispose();
          }
        } finally {
          description.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } catch (failure) {
      if (mounted && request == generation) {
        setState(
          () => error = failure is LibraryException
              ? failure.message
              : '无法读取这张图片，请重试或选择其他图片。',
        );
      }
    } finally {
      if (mounted && request == generation) setState(() => loading = false);
    }
  }

  Future<void> upload() async {
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
        windowsOptions: const WindowsOptions(lockParentWindow: true),
      );
      if (picked == null || !mounted) return;
      setState(() => uploadFilename = picked.name);
      token?.cancel();
      await prepare(() => readPickedFile(picked, 12 * 1024 * 1024));
    } catch (failure) {
      if (mounted) {
        setState(() => error = readableError(failure));
      }
    }
  }

  void chooseSong(LibrarySong song) {
    token?.cancel();
    final cancel = token = CancelToken();
    prepare(() => readArtwork(song.artwork!, cancel), songId: song.id);
  }

  void updateScale(double value) {
    final detail = controller.editActionDetails;
    if (detail == null) return;
    detail.updateScale(value.clamp(1, 4) * baseScale);
    controller.saveCurrentState();
    setState(() => zoom = (detail.totalScale / baseScale).clamp(1, 4));
  }

  void move(Offset delta) {
    final detail = controller.editActionDetails;
    if (detail == null) return;
    detail.updateDelta(delta);
    controller.saveCurrentState();
    setState(() {});
  }

  Future<void> save() async {
    if (saving || loading || conflict || mode != _CoverMode.auto && !hasImage) {
      return;
    }
    if (storedCover != expectedCover) {
      setState(() {
        conflict = true;
        error = '封面已在其他操作中更新。当前选择已保留，请核对后再保存。';
      });
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      String? cover;
      if (mode != _CoverMode.auto) {
        final rect = controller.getCropRect();
        if (rect == null) throw const LibraryException('图片仍在准备，请稍后再保存。');
        final codec = await ui.instantiateImageCodec(image!);
        try {
          final bitmap = (await codec.getNextFrame()).image;
          try {
            final recorder = ui.PictureRecorder();
            ui.Canvas(recorder).drawImageRect(
              bitmap,
              rect,
              const ui.Rect.fromLTWH(0, 0, 512, 512),
              ui.Paint()..filterQuality = ui.FilterQuality.high,
            );
            final picture = recorder.endRecording();
            try {
              final cropped = await picture.toImage(512, 512);
              try {
                final png = (await cropped.toByteData(
                  format: ui.ImageByteFormat.png,
                ))!;
                cover =
                    'data:image/png;base64,${base64Encode(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes))}';
              } finally {
                cropped.dispose();
              }
            } finally {
              picture.dispose();
            }
          } finally {
            bitmap.dispose();
          }
        } finally {
          codec.dispose();
        }
      }
      if (!mounted) return;
      if (widget.playlistId == null) {
        widget.app.library.setPreference('desktopFavoritesCover', cover);
      } else {
        widget.app.library.setPlaylistCover(widget.playlistId!, cover);
      }
      widget.app.changed();
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget preview(BuildContext context) {
    final compact = isCompactScreen(context);
    return SizedBox(
      width: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            hasImage || mode == _CoverMode.auto ? '封面预览' : '当前封面',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          if (hasImage && mode != _CoverMode.auto) ...[
            Focus(
              focusNode: cropFocus,
              onKeyEvent: (_, event) {
                if (saving || event is KeyUpEvent) {
                  return KeyEventResult.ignored;
                }
                final delta = {
                  LogicalKeyboardKey.arrowLeft: const Offset(-4.6875, 0),
                  LogicalKeyboardKey.arrowRight: const Offset(4.6875, 0),
                  LogicalKeyboardKey.arrowUp: const Offset(0, -4.6875),
                  LogicalKeyboardKey.arrowDown: const Offset(0, 4.6875),
                }[event.logicalKey];
                if (delta == null) return KeyEventResult.ignored;
                move(delta);
                return KeyEventResult.handled;
              },
              child: Semantics(
                label: '封面裁剪预览，可拖动或用方向键移动图片',
                child: Listener(
                  onPointerDown: (_) => cropFocus.requestFocus(),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox.square(
                        dimension: 240,
                        key: const ValueKey('cover-crop-preview'),
                        child: IgnorePointer(
                          ignoring: saving,
                          child: ExtendedImage.memory(
                            image!,
                            key: ValueKey('crop-image-$imageGeneration'),
                            width: 240,
                            height: 240,
                            fit: BoxFit.contain,
                            mode: ExtendedImageMode.editor,
                            clearMemoryCacheWhenDispose: true,
                            initEditorConfigHandler: (_) => EditorConfig(
                              controller: controller,
                              maxScale: baseScale * 4,
                              cropRectPadding: EdgeInsets.zero,
                              hitTestSize: 0,
                              cropAspectRatio: 1,
                              initCropRectType: InitCropRectType.layoutRect,
                              cropLayerPainter: const _FullFrameCropLayer(),
                              reverseMousePointerScrollDirection: true,
                              editActionDetailsIsChanged: (detail) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted &&
                                      detail != null &&
                                      zoom !=
                                          (detail.totalScale / baseScale).clamp(
                                            1,
                                            4,
                                          )) {
                                    setState(
                                      () =>
                                          zoom = (detail.totalScale / baseScale)
                                              .clamp(1, 4),
                                    );
                                  }
                                });
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('缩放'),
                Expanded(
                  child: SizedBox(
                    height: compact ? 44 : 36,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        thumbShape: RoundSliderThumbShape(
                          enabledThumbRadius: compact ? 10 : 6,
                        ),
                        overlayShape: RoundSliderOverlayShape(
                          overlayRadius: compact ? 22 : 12,
                        ),
                      ),
                      child: Slider(
                        key: const ValueKey('cover-zoom'),
                        focusNode: zoomFocus,
                        value: zoom,
                        min: 1,
                        max: 4,
                        semanticFormatterCallback: (value) =>
                            '${(value * 100).round()}%',
                        onChanged: saving ? null : updateScale,
                      ),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(minWidth: compact ? 56 : 42),
                  child: Text(
                    '${(zoom * 100).round()}%',
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
            TextButton(
              key: const ValueKey('cover-recenter'),
              style: desktopButtonStyle(context),
              onPressed: saving
                  ? null
                  : () {
                      controller.reset();
                      setState(() => zoom = 1);
                    },
              child: const Text('重新居中'),
            ),
          ] else
            Artwork(
              mode == _CoverMode.auto
                  ? automaticCover
                  : storedCover ?? automaticCover,
              size: 240,
              radius: 8,
              label: '歌单封面预览',
            ),
          if (mode != _CoverMode.auto) ...[
            const SizedBox(height: 12),
            Text(
              '保存后固定使用这张图片，移除歌曲也会保留。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget source(BuildContext context) {
    final compact = isCompactScreen(context);
    if (mode == _CoverMode.upload) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('选择图片'),
          const SizedBox(height: 8),
          InputDecorator(
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.all(4),
            ),
            child: Row(
              children: [
                TextButton(
                  key: const ValueKey('cover-upload'),
                  style: desktopOutlineStyle(context),
                  onPressed: saving || loading ? null : upload,
                  child: const Text('选择文件'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    uploadFilename ?? '未选择文件',
                    maxLines: compact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (uploadFilename != null && (loading || hasImage)) ...[
            const SizedBox(height: 8),
            Text(
              loading
                  ? '正在读取：$uploadFilename'
                  : '已载入文件：$uploadFilename，可拖动或缩放预览区裁剪。',
              key: const ValueKey('cover-upload-feedback'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.secondary),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            '支持 JPG、PNG、WebP，最大 12 MiB。选择后可拖动和缩放，保存为正方形封面。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    }
    if (mode == _CoverMode.auto) {
      return Text(
        '使用列表中第一首有封面的歌曲，随歌曲顺序自动更新。列表没有可用封面时显示默认图标。',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }
    final candidates =
        {
              for (final song in widget.songs)
                if (song.artwork != null) song.id: song,
            }.values
            .where(
              (song) => '${song.title} ${song.artists.join(' ')}'
                  .toLowerCase()
                  .contains(search.text.toLowerCase()),
            )
            .toList();
    final pages = math.max(1, (candidates.length / songPageSize).ceil());
    final currentPage = songPage.clamp(1, pages);
    final pageSongs = candidates
        .skip((currentPage - 1) * songPageSize)
        .take(songPageSize)
        .toList();
    final scaler = MediaQuery.textScalerOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('搜索当前列表中的歌曲', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('cover-song-search'),
          controller: search,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          enabled: !saving && !loading,
          onChanged: (_) => setState(() => songPage = 1),
        ),
        const SizedBox(height: 16),
        if (candidates.isEmpty)
          Text(
            widget.songs.any((song) => song.artwork != null)
                ? '没有匹配的歌曲。'
                : '当前列表还没有可用的歌曲封面，可以上传图片。',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth < 300 ? 2 : 3;
              const spacing = 12.0;
              final tileWidth = math.max(
                40.0,
                (box.maxWidth - (columns - 1) * spacing) / columns,
              );
              final textHeight =
                  scaler.scale(13) * 1.5 + scaler.scale(12) * 1.5;
              final mainExtent = tileWidth + 8 + 6 + textHeight + 10;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: spacing,
                  mainAxisSpacing: spacing,
                  mainAxisExtent: mainExtent,
                ),
                itemCount: pageSongs.length,
                itemBuilder: (context, index) {
                  final song = pageSongs[index];
                  return TextButton(
                    key: ValueKey('cover-song-${song.id}'),
                    style:
                        desktopSelectionStyle(
                          context,
                          selected: selectedSong == song.id,
                        ).copyWith(
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.all(4),
                          ),
                          foregroundColor: WidgetStatePropertyAll(
                            Theme.of(context).colorScheme.onSurface,
                          ),
                          shape: WidgetStatePropertyAll(
                            RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: selectedSong == song.id
                                  ? BorderSide(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .secondary,
                                      width: 2,
                                    )
                                  : BorderSide.none,
                            ),
                          ),
                        ),
                    onPressed: saving || loading
                        ? null
                        : () => chooseSong(song),
                    child: LayoutBuilder(
                      builder: (context, tileBox) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Artwork(
                            song.artwork,
                            size: tileBox.maxWidth,
                            radius: 8,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            song.artists.join(' / '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        PagePagination(
          page: currentPage,
          total: candidates.length,
          pageSize: songPageSize,
          busy: saving || loading,
          collectionStyle: true,
          onPage: (page) => setState(() => songPage = page),
          onPageSize: (size) => setState(() {
            songPageSize = size;
            songPage = 1;
          }),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    return PopScope(
      canPop: !saving,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
        child: MusicDialog(
          title: '更换封面',
          width: 680,
          height: error == null ? 704 : 768,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 32,
          ),
          compactHeader: false,
          viewportReserve: 0,
          headerPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          headerDividerPadding: const EdgeInsets.symmetric(horizontal: 24),
          bodyPadding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
          footerDivider: false,
          onClose: close,
          footerPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.name, style: Theme.of(context).textTheme.bodySmall),
              SizedBox(height: compact ? 12 : 20),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final entry in [
                        (
                          _CoverMode.upload,
                          '上传图片',
                          PhosphorIconsRegular.uploadSimple,
                        ),
                        (
                          _CoverMode.songs,
                          '从歌曲选择',
                          PhosphorIconsRegular.imageSquare,
                        ),
                        (
                          _CoverMode.auto,
                          '恢复自动封面',
                          PhosphorIconsRegular.arrowCounterClockwise,
                        ),
                      ])
                        TextButton.icon(
                          key: ValueKey('cover-mode-${entry.$1.name}'),
                          style:
                              desktopSelectionStyle(
                                context,
                                selected: mode == entry.$1,
                              ).copyWith(
                                minimumSize: WidgetStatePropertyAll(
                                  Size(36, compact ? 44 : 40),
                                ),
                              ),
                          onPressed: saving ? null : () => changeMode(entry.$1),
                          icon: Icon(entry.$3, size: 18),
                          label: Text(entry.$2),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: compact ? 14 : 24),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => constraints.maxWidth >= 560
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                child: source(context),
                              ),
                            ),
                            const SizedBox(width: 32),
                            SingleChildScrollView(child: preview(context)),
                          ],
                        )
                      : ListView(
                          children: [
                            source(context),
                            const SizedBox(height: 20),
                            Align(
                              alignment: compact
                                  ? Alignment.center
                                  : Alignment.centerLeft,
                              child: preview(context),
                            ),
                          ],
                        ),
                ),
              ),
              if (loading) const Text('正在读取图片…'),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error!,
                    key: const ValueKey('cover-feedback'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (conflict)
                TextButton(
                  style: compactTouchButtonStyle(context),
                  onPressed: () => setState(() {
                    expectedCover = storedCover;
                    conflict = false;
                    error = '当前选择已保留，请确认预览后再次保存。';
                  }),
                  child: const Text('已核对，保留我的选择'),
                ),
            ],
          ),
          footer: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: compact ? WrapAlignment.end : WrapAlignment.start,
            children: [
              TextButton(
                style: desktopButtonStyle(context).copyWith(
                  minimumSize: WidgetStatePropertyAll(
                    Size(56, compact ? 44 : 40),
                  ),
                  textStyle: const WidgetStatePropertyAll(
                    TextStyle(fontSize: 14),
                  ),
                ),
                onPressed: saving ? null : close,
                child: const Text('取消'),
              ),
              FilledButton(
                key: const ValueKey('cover-save'),
                style: desktopButtonStyle(context, filled: true).copyWith(
                  minimumSize: WidgetStatePropertyAll(
                    Size(94, compact ? 44 : 40),
                  ),
                  textStyle: const WidgetStatePropertyAll(
                    TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                onPressed:
                    saving ||
                        loading ||
                        conflict ||
                        mode != _CoverMode.auto && !hasImage
                    ? null
                    : save,
                child: Text(saving ? '正在保存…' : '保存封面'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FullFrameCropLayer extends EditorCropLayerPainter {
  const _FullFrameCropLayer();
  @override
  void paint(
    ui.Canvas canvas,
    ui.Size size,
    ExtendedImageCropLayerPainter painter,
    ui.Rect rect,
  ) {}
}
