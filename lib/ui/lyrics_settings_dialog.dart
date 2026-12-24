import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_lyrics/studio_lyrics.dart';

import '../app_state.dart';
import '../data/lyric_script.dart';
import 'dialog_focus.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

const lyricsScriptLabels = <String, String>{
  'original': '原样',
  'simplified': '简体',
  'traditional': '繁体',
};

const lyricsKaraokeModeLabels = <String, String>{
  'smart': '智能逐字',
  'exact': '仅真逐字',
  'off': '整句高亮',
};

const lyricsHighlightStyleLabels = <String, String>{
  'glow': '纯亮柔光',
  'accent': '主题染色',
};

const lyricsMotionStyleLabels = <String, String>{
  'fluid': '灵动弹性',
  'calm': '柔和克制',
};

Future<void> showLyricsSettings(
  BuildContext context,
  AppState app, {
  bool floating = false,
  VoidCallback? unlock,
  VoidCallback? reset,
}) => showMusicSheetOrDialog<void>(
  context,
  (_) => _LyricsSettingsDialog(
    app: app,
    floating: floating,
    unlock: unlock,
    reset: reset,
  ),
);

class LyricsStylePreviewCard extends StatelessWidget {
  const LyricsStylePreviewCard({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    final lines = app.lyricLines;
    final script = app.lyricsScript;

    String? previousLine = LyricScriptConverter.convertText(
      '夜色轻轻落在旧唱片上',
      script,
    );
    String activeLine = LyricScriptConverter.convertText('在熟悉的旋律里再次相遇', script);
    String? nextLine = LyricScriptConverter.convertText('风把未说完的话吹向远方', script);
    String translationLine = 'Meeting again inside a familiar melody';

    if (lines.isNotEmpty) {
      final index = activeLyricLine(
        lines,
        app.playback.position,
        app.lyricsOffset,
      );
      final activeIndex = index >= 0 && index < lines.length ? index : 0;
      final current = lines[activeIndex];
      if (current.text.trim().isNotEmpty) {
        activeLine = current.text.trim();
        previousLine =
            activeIndex > 0 && lines[activeIndex - 1].text.trim().isNotEmpty
            ? lines[activeIndex - 1].text.trim()
            : null;
        nextLine =
            activeIndex + 1 < lines.length &&
                lines[activeIndex + 1].text.trim().isNotEmpty
            ? lines[activeIndex + 1].text.trim()
            : null;
        if (current.translation != null &&
            current.translation!.trim().isNotEmpty) {
          translationLine = current.translation!.trim();
        }
      }
    }

    final isFluid = app.lyricsMotionStyle == 'fluid';
    final inactiveFactor = isFluid
        ? (compact ? 0.76 : 0.74)
        : (compact ? 0.86 : 0.84);
    final inactiveSize = (app.lyricsFontSize * inactiveFactor).clamp(
      13.0,
      26.0,
    );
    final alignCenter = app.lyricsAlignment == 'center';
    final translationSize = (app.lyricsFontSize * 0.52).clamp(13.0, 18.0);
    final align = alignCenter ? TextAlign.center : TextAlign.left;
    final crossAxis = alignCenter
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start;
    final isDark = theme.brightness == Brightness.dark;
    final useAccent = app.lyricsHighlightStyle == 'accent';
    final showSweepPreview = app.lyricsKaraokeMode != 'off';
    final litColor = useAccent ? colors.primary : colors.onSurface;
    final dimColor = colors.onSurface.withValues(alpha: isDark ? 0.34 : 0.32);
    final glowShadow = useAccent
        ? [
            Shadow(
              color: colors.primary.withValues(alpha: isDark ? 0.38 : 0.22),
              blurRadius: 12,
            ),
          ]
        : [
            if (isDark)
              Shadow(
                color: colors.onSurface.withValues(alpha: 0.26),
                blurRadius: 12,
              ),
          ];

    Widget secondaryLine(String text, {required double alpha}) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: align,
      style: TextStyle(
        fontSize: inactiveSize,
        fontWeight: FontWeight.w500,
        height: 1.38,
        letterSpacing: -0.15,
        color: colors.onSurface.withValues(alpha: alpha),
      ),
    );

    final activeStyle = TextStyle(
      fontSize: app.lyricsFontSize,
      fontWeight: compact ? FontWeight.w700 : FontWeight.w800,
      height: 1.32,
      letterSpacing: -0.3,
      color: litColor,
      shadows: glowShadow,
    );

    Widget buildPreviewActiveLine() {
      final chars = activeLine.characters;
      if (!showSweepPreview || chars.length < 3) {
        return Text(
          activeLine,
          key: const ValueKey('lyrics-preview-main'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: activeStyle,
        );
      }
      final split = (chars.length * 0.58).round().clamp(1, chars.length - 1);
      final litPart = chars.take(split).join();
      final dimPart = chars.skip(split).join();
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: litPart, style: activeStyle),
            TextSpan(
              text: dimPart,
              style: activeStyle.copyWith(color: dimColor, shadows: const []),
            ),
          ],
        ),
        key: const ValueKey('lyrics-preview-main'),
        style: activeStyle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
      );
    }

    return Container(
      key: const ValueKey('lyrics-preview-card'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: context.musicSoftSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: crossAxis,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '实时效果预览 · ${lyricsScriptLabels[script] ?? '原样'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '${lyricsKaraokeModeLabels[app.lyricsKaraokeMode] ?? '智能逐字'} · ${lyricsHighlightStyleLabels[app.lyricsHighlightStyle] ?? '纯亮柔光'}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (previousLine != null) ...[
            secondaryLine(previousLine, alpha: 0.36),
            const SizedBox(height: 8),
          ],
          buildPreviewActiveLine(),
          if (app.showTranslation) ...[
            const SizedBox(height: 4),
            Text(
              translationLine,
              key: const ValueKey('lyrics-preview-translation'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              style: TextStyle(
                fontSize: translationSize,
                fontWeight: FontWeight.w500,
                height: 1.45,
                color: colors.onSurface.withValues(alpha: 0.80),
              ),
            ),
          ],
          if (nextLine != null) ...[
            const SizedBox(height: 8),
            secondaryLine(nextLine, alpha: 0.50),
          ],
        ],
      ),
    );
  }
}

class _LyricsSettingsDialog extends StatefulWidget {
  const _LyricsSettingsDialog({
    required this.app,
    required this.floating,
    this.unlock,
    this.reset,
  });

  final AppState app;
  final bool floating;
  final VoidCallback? unlock;
  final VoidCallback? reset;

  @override
  State<_LyricsSettingsDialog> createState() => _LyricsSettingsDialogState();
}

class _LyricsSettingsDialogState extends State<_LyricsSettingsDialog> {
  late final TextEditingController _textColor;
  late final TextEditingController _highlight;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.app.ensureLyricsScriptLoaded();
    _textColor = TextEditingController(
      text: widget.app.floatingTextColor
          .toRadixString(16)
          .padLeft(8, '0')
          .substring(2)
          .toUpperCase(),
    );
    _highlight = TextEditingController(
      text: widget.app.floatingHighlightColor
          .toRadixString(16)
          .padLeft(8, '0')
          .substring(2)
          .toUpperCase(),
    );
  }

  @override
  void dispose() {
    _textColor.dispose();
    _highlight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final floating = widget.floating;
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.lyricsView]),
      builder: (context, _) => MusicDialog(
        title: floating ? '桌面歌词显示' : '歌词设置',
        width: 480,
        height: floating ? 636 : 660,
        mobileSheet: true,
        body: ListView(
          children: [
            if (!floating) ...[
              LyricsStylePreviewCard(app: app),
              const SizedBox(height: 16),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(floating ? '字号' : '播放页字号'),
                Text(
                  '${(floating ? app.floatingLyricsSize : app.lyricsFontSize).round()} px',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            Slider(
              key: const ValueKey('lyrics-dialog-size'),
              value: floating ? app.floatingLyricsSize : app.lyricsFontSize,
              min: floating ? 18 : 20,
              max: floating ? 64 : 40,
              divisions: floating ? 46 : 20,
              onChanged: (value) {
                if (floating) {
                  app.setPreference('floatingLyricsSize', value);
                } else {
                  app.previewFontSize(value);
                }
              },
              onChangeEnd: floating
                  ? null
                  : (value) {
                      mobileHapticSelection();
                      app.setPreference('lyricsFontSize', value);
                    },
            ),
            SwitchListTile(
              title: const Text('显示歌词翻译'),
              value: app.showTranslation,
              onChanged: (value) {
                mobileHapticSelection();
                app.setPreference('showTranslation', value);
              },
            ),
            if (!floating) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '简繁转换',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    MusicSegmentedTabs<String>(
                      key: const ValueKey('lyrics-script-picker'),
                      expand: true,
                      labels: lyricsScriptLabels,
                      selected: app.lyricsScript,
                      onSelected: (value) =>
                          app.setPreference('lyricsScript', value),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '歌词对齐',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    MusicSegmentedTabs<String>(
                      key: const ValueKey('lyrics-alignment-picker'),
                      expand: true,
                      labels: const {'left': '左对齐', 'center': '居中'},
                      icons: const {
                        'left': PhosphorIconsRegular.textAlignLeft,
                        'center': PhosphorIconsRegular.textAlignCenter,
                      },
                      selected: app.lyricsAlignment,
                      onSelected: (value) =>
                          app.setPreference('lyricsAlignment', value),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '逐字扫色',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    MusicSegmentedTabs<String>(
                      key: const ValueKey('lyrics-karaoke-picker'),
                      expand: true,
                      labels: lyricsKaraokeModeLabels,
                      selected: app.lyricsKaraokeMode,
                      onSelected: (value) =>
                          app.setPreference('lyricsKaraokeMode', value),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '高亮风格',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    MusicSegmentedTabs<String>(
                      key: const ValueKey('lyrics-highlight-picker'),
                      expand: true,
                      labels: lyricsHighlightStyleLabels,
                      selected: app.lyricsHighlightStyle,
                      onSelected: (value) =>
                          app.setPreference('lyricsHighlightStyle', value),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '动效与大小层次',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    MusicSegmentedTabs<String>(
                      key: const ValueKey('lyrics-motion-picker'),
                      expand: true,
                      labels: lyricsMotionStyleLabels,
                      selected: app.lyricsMotionStyle,
                      onSelected: (value) =>
                          app.setPreference('lyricsMotionStyle', value),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ],
            if (floating) ...[
              SwitchListTile(
                title: const Text('双行歌词'),
                value: app.floatingDoubleLine,
                onChanged: (value) =>
                    app.setPreference('floatingDoubleLine', value),
              ),
              const SizedBox(height: 14),
              const Text('高亮预设'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final preset in [
                    ('暖金', 0xfff4cd87),
                    ('薄荷', 0xffa6e9c5),
                    ('晴蓝', 0xffa7d8ff),
                    ('纯白', 0xffffffff),
                  ])
                    OutlinedButton.icon(
                      onPressed: () {
                        app.setPreference('floatingHighlightColor', preset.$2);
                        _highlight.text = preset.$2
                            .toRadixString(16)
                            .substring(2)
                            .toUpperCase();
                      },
                      icon: Icon(
                        PhosphorIconsFill.circle,
                        size: 14,
                        color: Color(preset.$2),
                      ),
                      label: Text(preset.$1),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                key: const ValueKey('floating-text-color'),
                controller: _textColor,
                decoration: const InputDecoration(
                  labelText: '文字颜色',
                  prefixText: '#',
                  hintText: 'FFFFFF',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('floating-highlight-color'),
                controller: _highlight,
                decoration: const InputDecoration(
                  labelText: '高亮颜色',
                  prefixText: '#',
                  hintText: 'F4CD87',
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    final pattern = RegExp(r'^[0-9a-fA-F]{6}$');
                    if (!pattern.hasMatch(_textColor.text.trim()) ||
                        !pattern.hasMatch(_highlight.text.trim())) {
                      setState(() => _error = '请输入六位十六进制颜色');
                      return;
                    }
                    app.setPreference(
                      'floatingTextColor',
                      0xff000000 | int.parse(_textColor.text.trim(), radix: 16),
                    );
                    app.setPreference(
                      'floatingHighlightColor',
                      0xff000000 | int.parse(_highlight.text.trim(), radix: 16),
                    );
                    setState(() => _error = null);
                  },
                  child: const Text('应用颜色'),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Wrap(
                spacing: 8,
                children: [
                  if (widget.unlock != null)
                    TextButton(
                      onPressed: widget.unlock,
                      child: const Text('解锁歌词'),
                    ),
                  if (widget.reset != null)
                    TextButton(
                      onPressed: widget.reset,
                      child: const Text('重置位置'),
                    ),
                ],
              ),
            ],
          ],
        ),
        footer: Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ),
      ),
    );
  }
}
