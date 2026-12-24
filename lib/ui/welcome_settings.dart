import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/settings.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'files.dart';
import 'theme.dart';
import 'widgets.dart';

Future<String> prepareWelcomeImage(Uint8List bytes) async {
  if (bytes.length > 12 * 1024 * 1024) {
    throw const LibraryException('请选择不超过 12 MiB 的 JPG、PNG 或 WebP 图片');
  }
  final png =
      bytes.length >= 8 &&
      bytes[0] == 137 &&
      bytes[1] == 80 &&
      bytes[2] == 78 &&
      bytes[3] == 71;
  final jpeg =
      bytes.length >= 3 &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[2] == 255;
  final webp =
      bytes.length >= 12 &&
      ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
      ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP';
  if (!png && !jpeg && !webp) {
    throw const LibraryException('欢迎图必须是有效的 JPG、PNG 或 WebP 图片');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width * descriptor.height > 60000000) {
      throw const LibraryException('图片超过 60 MP，请先缩小');
    }
    final ratio =
        2560 /
        (descriptor.width > descriptor.height
            ? descriptor.width
            : descriptor.height);
    codec = await descriptor.instantiateCodec(
      targetWidth: ratio < 1
          ? (descriptor.width * ratio).round()
          : descriptor.width,
      targetHeight: ratio < 1
          ? (descriptor.height * ratio).round()
          : descriptor.height,
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes > 3 * 1024 * 1024) {
      throw const LibraryException('缩小后的图片仍超过 3 MiB，请选择更小的图片');
    }
    return 'data:image/png;base64,${base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))}';
  } on LibraryException {
    rethrow;
  } catch (_) {
    throw const LibraryException('欢迎图不能解码，请重新选择图片');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

class WelcomeScene extends StatefulWidget {
  const WelcomeScene({
    super.key,
    required this.settings,
    this.preview = false,
    this.mobilePreview = false,
    this.message = '正在准备你的音乐…',
  });
  final WelcomeSettings settings;
  final bool preview;
  final bool mobilePreview;
  final String message;
  @override
  State<WelcomeScene> createState() => _WelcomeSceneState();
}

class _WelcomeSceneState extends State<WelcomeScene> {
  Uint8List? bytes;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(WelcomeScene old) {
    super.didUpdateWidget(old);
    if (old.settings.image != widget.settings.image) _read();
  }

  void _read() {
    failed = false;
    bytes = null;
    try {
      if (widget.settings.image != null) {
        bytes = base64Decode(widget.settings.image!.split(',').last);
      }
    } catch (_) {
      failed = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings, picture = settings.background != 'plain';
    final white = picture
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    Widget builtin() => Image.asset(
      'assets/welcome-listening-desk.png',
      fit: BoxFit.cover,
      cacheWidth: 1440,
      alignment: Alignment(settings.x / 50 - 1, settings.y / 50 - 1),
      errorBuilder: (_, _, _) =>
          ColoredBox(color: Theme.of(context).colorScheme.surface),
    );
    final scene = DefaultTextStyle(
      style: Theme.of(context).textTheme.bodyMedium!,
      child: Semantics(
        label: widget.preview
            ? (widget.mobilePreview ? '启动欢迎页预览' : '电脑欢迎页预览')
            : 'BiLiMusic 启动页',
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (picture)
                settings.background == 'custom' && bytes != null && !failed
                    ? Image.memory(
                        bytes!,
                        fit: BoxFit.cover,
                        cacheWidth: 1440,
                        gaplessPlayback: true,
                        alignment: Alignment(
                          settings.x / 50 - 1,
                          settings.y / 50 - 1,
                        ),
                        errorBuilder: (_, _, _) => builtin(),
                      )
                    : builtin(),
              if (picture)
                ColoredBox(
                  color: Colors.black.withValues(alpha: settings.shade / 100),
                ),
              if (picture)
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: .95,
                      colors: [Color(0x00000000), Color(0x99000000)],
                    ),
                  ),
                ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Image.asset(
                          'assets/app_icon.png',
                          width: 104,
                          height: 104,
                          filterQuality: FilterQuality.medium,
                        ),
                        const SizedBox(height: 30),
                        Text(
                          'BiLiMusic',
                          style: TextStyle(
                            fontSize:
                                widget.mobilePreview ||
                                    MediaQuery.sizeOf(context).width <= 480
                                ? 40
                                : 54,
                            fontWeight: FontWeight.w600,
                            color: white,
                            letterSpacing: -1,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '发现音乐，收藏喜欢的版本。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 18,
                            color: white.withValues(alpha: .9),
                          ),
                        ),
                        const SizedBox(height: 76),
                        if (!widget.preview)
                          SizedBox(
                            width: 120,
                            child: LinearProgressIndicator(
                              color: white.withValues(alpha: .8),
                              backgroundColor: white.withValues(alpha: .15),
                              minHeight: 2,
                            ),
                          ),
                        const SizedBox(height: 22),
                        Text(
                          widget.message,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 14, color: white),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          '搜索音乐 · 选择版本 · 整理歌单',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: white.withValues(alpha: .8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!widget.preview && !isDesktopPlatform && picture) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarContrastEnforced: false,
        ),
        child: scene,
      );
    }
    return scene;
  }
}

class WelcomeEditor extends StatefulWidget {
  const WelcomeEditor({super.key, required this.app, this.showHeader = true});
  final AppState app;
  final bool showHeader;
  @override
  State<WelcomeEditor> createState() => _WelcomeEditorState();
}

class _WelcomeEditorState extends State<WelcomeEditor> {
  late WelcomeSettings saved = widget.app.welcome, draft = saved;
  late Object? expected = widget.app.library.preference<Object?>(
    'welcome',
    null,
  );
  bool busy = false, darkPreview = false;
  int serial = 0;
  String? error, message;
  Offset? drag;
  WelcomeSettings? dragSettings;
  @override
  void dispose() {
    serial++;
    super.dispose();
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      await work();
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void change(WelcomeSettings value) => setState(() {
    draft = value;
    message = null;
  });
  Future<void> upload() => run(() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (file == null || !mounted) return;
    final current = ++serial;
    final image = await prepareWelcomeImage(
      await readPickedFile(file, 12 * 1024 * 1024),
    );
    if (mounted && current == serial) {
      change(draft.copyWith(background: 'custom', image: image));
    }
  });
  Future<void> save() => run(() async {
    widget.app.saveWelcome(draft, expected);
    if (mounted) {
      setState(() {
        saved = draft;
        expected = saved.toJson();
        message = '欢迎页已保存，下次打开 BiLiMusic 时生效。';
      });
    }
  });
  Future<void> export() => run(() async {
    final data = {
      'format': 'bibimusic-welcome',
      'version': 1,
      'welcome': saved.toJson(includeImage: false),
      if (saved.image != null) 'image': saved.image,
    };
    await FilePicker.saveFile(
      dialogTitle: '导出欢迎页',
      fileName: 'bilimusic-welcome.json',
      mimeType: 'application/json',
      bytes: Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(data)),
      ),
    );
  });
  Future<void> import() => run(() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (file == null || !mounted) return;
    final raw = jsonDecode(
      utf8
          .decode(await readPickedFile(file, 4 * 1024 * 1024 + 16384))
          .replaceFirst('\uFEFF', ''),
    );
    if (raw is! Map ||
        (raw['format'] != 'bilimusic-welcome' &&
            raw['format'] != 'bibimusic-welcome') ||
        raw['version'] != 1 ||
        raw['welcome'] is! Map) {
      throw const LibraryException('欢迎页备份格式无效');
    }
    final data = Map<String, dynamic>.from(raw['welcome'] as Map);
    data.remove('imageId');
    if (raw['image'] != null) data['image'] = raw['image'];
    var value = WelcomeSettings.fromJson(data);
    if (value.image != null) {
      value = value.copyWith(
        image: await prepareWelcomeImage(
          base64Decode(value.image!.split(',').last),
        ),
      );
    }
    if (mounted) {
      setState(() {
        draft = value;
        message = '备份已载入预览，保存后生效。';
      });
    }
  });
  Widget range(
    BuildContext context, {
    required bool compact,
    required String label,
    required String key,
    required double value,
    required double max,
    required ValueChanged<double> update,
  }) {
    final slider = Slider(
      key: ValueKey(key),
      value: value,
      min: 0,
      max: max,
      divisions: max.toInt(),
      onChanged: busy || draft.background == 'plain' ? null : update,
    );
    if (compact) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(label),
                Text(
                  '${value.round()}%',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            slider,
          ],
        ),
      );
    }
    return Row(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 104, maxWidth: 140),
          child: Text('$label · ${value.round()}%'),
        ),
        Expanded(child: slider),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = !isDesktopPlatform || isCompactScreen(context);
    final previewAspect = compact ? 9 / 16 : 1.5;
    final previewCanvasSize = compact
        ? const Size(390, 693)
        : const Size(1200, 800);
    Widget previewBox = LayoutBuilder(
      builder: (context, size) {
        final previewWidth = size.maxWidth;
        final previewHeight = previewWidth / previewAspect;
        return GestureDetector(
          onPanStart: busy || draft.background == 'plain'
              ? null
              : (event) {
                  drag = event.localPosition;
                  dragSettings = draft;
                },
          onPanUpdate: busy || draft.background == 'plain'
              ? null
              : (event) {
                  if (drag == null || previewWidth <= 0 || previewHeight <= 0) {
                    return;
                  }
                  final delta = event.localPosition - drag!;
                  change(
                    dragSettings!.copyWith(
                      x: (dragSettings!.x - delta.dx / previewWidth * 100)
                          .clamp(0, 100),
                      y: (dragSettings!.y - delta.dy / previewHeight * 100)
                          .clamp(0, 100),
                    ),
                  );
                },
          onPanEnd: (_) {
            drag = null;
          },
          child: AspectRatio(
            aspectRatio: previewAspect,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: previewCanvasSize.width,
                  height: previewCanvasSize.height,
                  child: Theme(
                    data: musicTheme(
                      widget.app.palette,
                      darkPreview ? Brightness.dark : Brightness.light,
                    ),
                    child: WelcomeScene(
                      key: const ValueKey('welcome-preview'),
                      settings: draft,
                      preview: true,
                      mobilePreview: compact,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (compact) {
      previewBox = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 224),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Padding(padding: const EdgeInsets.all(2), child: previewBox),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showHeader) ...[
          Text('欢迎页', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
        ],
        const Text('选择启动背景，调整图片构图和明暗。'),
        const SizedBox(height: 16),
        MusicSegmentedTabs<String>(
          scrollable: compact,
          labels: const {'builtin': '内置背景', 'custom': '自定义图片', 'plain': '纯色'},
          selected: draft.background,
          itemKey: (value) => ValueKey('welcome-$value'),
          onSelected: busy
              ? null
              : (value) {
                  if (value == 'custom' && draft.image == null) {
                    upload();
                    return;
                  }
                  change(draft.copyWith(background: value));
                },
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('welcome-upload'),
            style: desktopOutlineStyle(context),
            onPressed: busy ? null : upload,
            icon: const Icon(PhosphorIconsRegular.uploadSimple, size: 18),
            label: Text(draft.image == null ? '上传欢迎图' : '更换欢迎图'),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '支持 JPG、PNG、WebP，原图不超过 12 MiB。保存前缩小至最长边 2560 并重新编码；欢迎图保存在本地资料中。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 24),
        Text('预览与构图', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        MusicSegmentedTabs<bool>(
          labels: const {false: '白天', true: '黑夜'},
          icons: const {
            false: PhosphorIconsRegular.sun,
            true: PhosphorIconsRegular.moon,
          },
          selected: darkPreview,
          onSelected: (value) => setState(() => darkPreview = value),
        ),
        const SizedBox(height: 12),
        previewBox,
        const SizedBox(height: 10),
        Text(
          compact ? '拖动预览图片，或用下方滑块调整构图与遮罩。' : '拖动预览图片，或用滑块调整电脑构图。',
          textAlign: compact ? TextAlign.center : TextAlign.start,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        range(
          context,
          compact: compact,
          label: '水平焦点',
          key: 'welcome-x',
          value: draft.x,
          max: 100,
          update: (v) => change(draft.copyWith(x: v)),
        ),
        range(
          context,
          compact: compact,
          label: '垂直焦点',
          key: 'welcome-y',
          value: draft.y,
          max: 100,
          update: (v) => change(draft.copyWith(y: v)),
        ),
        range(
          context,
          compact: compact,
          label: '背景遮罩',
          key: 'welcome-shade',
          value: draft.shade,
          max: 70,
          update: (v) => change(draft.copyWith(shade: v)),
        ),
        ResourceNotice(busy: busy, error: error, message: message),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const ValueKey('welcome-save'),
              style: desktopButtonStyle(context, filled: true),
              onPressed: busy ? null : save,
              child: const Text('保存欢迎页'),
            ),
            TextButton(
              key: const ValueKey('welcome-cancel'),
              style: compactTouchButtonStyle(context),
              onPressed: busy
                  ? null
                  : () => setState(() {
                      serial++;
                      draft = saved;
                      error = null;
                      message = null;
                    }),
              child: const Text('取消修改'),
            ),
            TextButton(
              key: const ValueKey('welcome-reset'),
              style: compactTouchButtonStyle(context),
              onPressed: busy
                  ? null
                  : () => setState(() {
                      draft = const WelcomeSettings();
                      message = '已恢复默认预览，保存后生效。';
                    }),
              child: const Text('恢复默认'),
            ),
            if (error != null)
              TextButton(
                style: compactTouchButtonStyle(context),
                onPressed: () => setState(() {
                  saved = widget.app.welcome;
                  expected = widget.app.library.preference<Object?>(
                    'welcome',
                    null,
                  );
                  draft = saved;
                  error = null;
                }),
                child: const Text('重读当前设置'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        ExpansionTile(
          key: const PageStorageKey('welcome-backup-expanded'),
          title: const Text('备份与恢复欢迎页'),
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('单独备份欢迎图和构图设置。导入后先预览，再保存。'),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  style: compactTouchButtonStyle(context),
                  onPressed: busy ? null : export,
                  child: const Text('导出欢迎页'),
                ),
                TextButton(
                  key: const ValueKey('welcome-import'),
                  style: compactTouchButtonStyle(context),
                  onPressed: busy ? null : import,
                  child: const Text('导入欢迎页'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class WelcomeMiniPreview extends StatefulWidget {
  const WelcomeMiniPreview({
    super.key,
    required this.settings,
    this.width = 56,
    this.height = 38,
  });

  final WelcomeSettings settings;
  final double width;
  final double height;

  @override
  State<WelcomeMiniPreview> createState() => _WelcomeMiniPreviewState();
}

class _WelcomeMiniPreviewState extends State<WelcomeMiniPreview> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(WelcomeMiniPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.image != widget.settings.image) _decode();
  }

  void _decode() {
    _bytes = null;
    final raw = widget.settings.image;
    if (raw == null || raw.isEmpty) return;
    try {
      _bytes = base64Decode(raw.split(',').last);
    } catch (_) {
      _bytes = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final settings = widget.settings;
    final alignment = Alignment(settings.x / 50 - 1, settings.y / 50 - 1);
    Widget background;
    if (settings.background == 'plain') {
      background = ColoredBox(
        color: colors.surface,
        child: Center(
          child: Icon(
            PhosphorIconsRegular.sparkle,
            size: 16,
            color: colors.secondary,
          ),
        ),
      );
    } else {
      final image = settings.background == 'custom' && _bytes != null
          ? Image.memory(
              _bytes!,
              fit: BoxFit.cover,
              cacheWidth: 168,
              alignment: alignment,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => ColoredBox(color: context.musicRaised),
            )
          : Image.asset(
              'assets/welcome-listening-desk.png',
              fit: BoxFit.cover,
              cacheWidth: 168,
              alignment: alignment,
              errorBuilder: (_, _, _) => ColoredBox(color: context.musicRaised),
            );
      background = Stack(
        fit: StackFit.expand,
        children: [
          image,
          ColoredBox(
            color: Colors.black.withValues(alpha: settings.shade / 100),
          ),
        ],
      );
    }
    return Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: background,
    );
  }
}

Future<void> showWelcomeSettingsDialog(BuildContext context, AppState app) =>
    showDialogReturningFocus<void>(
      context,
      (_) => MusicDialog(
        key: const ValueKey('welcome-settings-dialog'),
        title: '启动欢迎页',
        width: 720,
        height: 760,
        body: SingleChildScrollView(
          key: const PageStorageKey('welcome-settings-scroll'),
          child: WelcomeEditor(app: app, showHeader: false),
        ),
        footer: Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          ),
        ),
      ),
    );
