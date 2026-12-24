import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/artwork_url.dart';
import '../data/artwork_cache.dart' show dataArtworkBytes;
import 'artwork_image.dart';
import 'desktop_dropdown.dart';
import 'desktop_menu.dart';
import 'dialog_focus.dart';
import 'theme.dart';

String timeLabel(Duration value) {
  final seconds = value.inSeconds.clamp(0, 864000);
  return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String countLabel(int count) =>
    count >= 10000 ? '${(count / 10000).toStringAsFixed(1)} 万' : '$count';

class Artwork extends StatelessWidget {
  const Artwork(
    this.url, {
    super.key,
    this.size = 48,
    this.radius = 8,
    this.label = '歌曲封面',
    this.placeholder = PhosphorIconsRegular.musicNotes,
    this.gaplessPlayback = false,
  });
  final String? url;
  final double size;
  final double radius;
  final String label;
  final IconData placeholder;
  final bool gaplessPlayback;
  @override
  Widget build(BuildContext context) {
    final targetPixels = artworkTargetPixels(
      size,
      devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0,
    );
    final fallback = ColoredBox(
      color: context.musicRaised,
      child: Center(
        child: Icon(
          placeholder,
          size: (size * .5).clamp(18.0, 28.0),
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
    Widget content = fallback;
    Widget showFrame(
      BuildContext context,
      Widget child,
      int? frame,
      bool wasSynchronouslyLoaded,
    ) => wasSynchronouslyLoaded || frame != null ? child : fallback;
    if (url != null && url!.isNotEmpty) {
      try {
        if (url!.startsWith('data:image/')) {
          content = Image.memory(
            dataArtworkBytes(url!),
            fit: BoxFit.cover,
            gaplessPlayback: gaplessPlayback,
            cacheWidth: targetPixels,
            frameBuilder: showFrame,
            errorBuilder: (_, _, _) => fallback,
          );
        } else if (url!.startsWith('assets/')) {
          content = Image.asset(
            url!,
            fit: BoxFit.cover,
            gaplessPlayback: gaplessPlayback,
            cacheWidth: targetPixels,
            frameBuilder: showFrame,
            errorBuilder: (_, _, _) => fallback,
          );
        } else if (_localArtworkFile(url!) case final file?) {
          content = Image.file(
            file,
            fit: BoxFit.cover,
            gaplessPlayback: gaplessPlayback,
            cacheWidth: targetPixels,
            frameBuilder: showFrame,
            errorBuilder: (_, _, _) => fallback,
          );
        } else {
          final displayUrl =
              sizedArtworkUrl(url, pixelSize: targetPixels) ?? url!;
          final image = ArtworkNetworkImage(
            displayUrl,
            headers: artworkRequestHeaders(displayUrl),
            managed: true,
            priority: size >= 120,
          );
          content = ArtworkImageDemand(
            image: image,
            child: Image(
              image: ResizeImage.resizeIfNeeded(targetPixels, null, image),
              key: gaplessPlayback ? null : ValueKey(displayUrl),
              fit: BoxFit.cover,
              gaplessPlayback: gaplessPlayback,
              frameBuilder: showFrame,
              errorBuilder: (_, _, _) => fallback,
            ),
          );
        }
      } catch (_) {
        content = fallback;
      }
    }
    return Semantics(
      label: label,
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: content,
        ),
      ),
    );
  }
}

File? _localArtworkFile(String url) {
  if (url.startsWith('//') || url.contains('://')) {
    if (!url.startsWith('file://')) return null;
    try {
      return File.fromUri(Uri.parse(url));
    } catch (_) {
      return null;
    }
  }
  if (url.startsWith('/') ||
      url.startsWith(r'\\') ||
      RegExp(r'^[A-Za-z]:[\\/]').hasMatch(url)) {
    return File(url);
  }
  return null;
}

class PageHeading extends StatelessWidget {
  const PageHeading(
    this.title, {
    super.key,
    this.subtitle,
    this.actions = const [],
  });
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final text = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.headlineMedium),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        );
        if (constraints.maxWidth < 550) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              text,
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: text),
            const SizedBox(width: 16),
            Wrap(spacing: 8, children: actions),
          ],
        );
      },
    ),
  );
}

class EmptyMessage extends StatelessWidget {
  const EmptyMessage(
    this.title, {
    super.key,
    this.detail,
    this.icon = PhosphorIconsRegular.musicNote,
    this.action,
    this.verticalPadding = 56,
  });
  final String title;
  final String? detail;
  final IconData icon;
  final Widget? action;
  final double verticalPadding;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.symmetric(
          vertical: verticalPadding,
          horizontal: 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.secondaryContainer.withValues(
                  alpha: dark ? .42 : .55,
                ),
                border: Border.all(
                  color: colors.secondary.withValues(alpha: dark ? .20 : .14),
                ),
              ),
              child: Center(
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.surface,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: dark ? .22 : .06),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(icon, size: 22, color: colors.secondary),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
              textAlign: TextAlign.center,
            ),
            if (detail != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  detail!,
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

class ResourceNotice extends StatelessWidget {
  const ResourceNotice({
    super.key,
    required this.busy,
    this.error,
    this.message,
    this.retry,
    this.retryLabel = '重试',
    this.cancel,
  });
  final bool busy;
  final String? error;
  final String? message;
  final VoidCallback? retry;
  final String retryLabel;
  final VoidCallback? cancel;
  @override
  Widget build(BuildContext context) {
    if (!busy && error == null && message == null) {
      return const SizedBox.shrink();
    }
    final color = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          if (busy)
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(
              error == null
                  ? PhosphorIconsRegular.checkCircle
                  : PhosphorIconsRegular.info,
              color: error == null ? color.secondary : color.error,
              size: 18,
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              busy ? '正在读取…' : error ?? message!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (busy && cancel != null)
            TextButton(onPressed: cancel, child: const Text('取消')),
          if (!busy && error != null && retry != null)
            TextButton(onPressed: retry, child: Text(retryLabel)),
        ],
      ),
    );
  }
}

class SearchTrackHeader extends StatelessWidget {
  const SearchTrackHeader({
    super.key,
    required this.showAuthor,
    required this.showSource,
  });

  final bool showAuthor;
  final bool showSource;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          SizedBox(
            height: 46,
            child: Row(
              children: [
                SizedBox(
                  width: showAuthor ? 28 : 24,
                  child: Center(
                    child: Text(
                      '#',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
                SizedBox(width: 44 + (showAuthor ? 24 : 16)),
                Expanded(
                  child: Text(
                    '歌曲',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (showAuthor)
                  _SearchColumn(
                    width: _searchAuthorWidth(constraints.maxWidth),
                    text: '作者',
                  ),
                if (showSource)
                  _SearchColumn(width: showAuthor ? 86 : 92, text: '来源'),
                _SearchColumn(
                  width: showAuthor ? 72 : 68,
                  text: '时长',
                  right: true,
                  inset: 0,
                ),
                SizedBox(width: showAuthor ? 96 : 88),
              ],
            ),
          ),
          const Divider(),
        ],
      ),
    ),
  );
}

double _searchAuthorWidth(double width) => (width - 372) * 2 / 7 + 12;

class _SearchColumn extends StatelessWidget {
  const _SearchColumn({
    required this.width,
    required this.text,
    this.icon,
    this.right = false,
    this.inset = 8,
  });

  final double width;
  final String text;
  final IconData? icon;
  final bool right;
  final double inset;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Padding(
      padding: EdgeInsets.only(right: inset),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 14,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              text,
              textAlign: right ? TextAlign.right : TextAlign.left,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class RowAction {
  const RowAction(
    this.id,
    this.label,
    this.icon, {
    this.danger = false,
    this.enabled = true,
  }) : separator = false,
       sectionHeader = false;
  const RowAction.divider()
    : id = '',
      label = '',
      icon = PhosphorIconsRegular.dotsThree,
      danger = false,
      enabled = false,
      separator = true,
      sectionHeader = false;
  const RowAction.section(this.label)
    : id = '',
      icon = PhosphorIconsRegular.dotsThree,
      danger = false,
      enabled = false,
      separator = false,
      sectionHeader = true;
  final String id;
  final String label;
  final IconData icon;
  final bool danger;
  final bool enabled;
  final bool separator;
  final bool sectionHeader;
}

class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.title,
    this.subtitle = '',
    this.artwork,
    this.index,
    this.duration,
    this.selected = false,
    this.keyboardTarget = false,
    this.favorite = false,
    this.onPlay,
    this.onFavorite,
    this.actions = const [],
    this.onAction,
    this.leading,
    this.trailing,
    this.sourceAuthor,
    this.sourceLabel = 'B站',
    this.onParts,
    this.searchResult = false,
    this.showSearchSource = false,
    this.showSubtitleWithAuthor = false,
    this.partCount,
    this.playing = false,
    this.libraryResult = false,
    this.chartResult = false,
    this.browseResult = false,
    this.beforeFavorite,
    this.menuTitle,
    this.menuSubtitle,
    this.onFocused,
    this.autofocus = false,
  });
  final String title;
  final String subtitle;
  final String? artwork;
  final int? index;
  final Duration? duration;
  final bool selected;
  final bool keyboardTarget;
  final bool favorite;
  final VoidCallback? onPlay;
  final VoidCallback? onFavorite;
  final List<RowAction> actions;
  final ValueChanged<String>? onAction;
  final Widget? leading;
  final Widget? trailing;
  final String? sourceAuthor;
  final String sourceLabel;
  final VoidCallback? onParts;
  final bool searchResult;
  final bool showSearchSource;
  final bool showSubtitleWithAuthor;
  final int? partCount;
  final bool playing;
  final bool libraryResult;
  final bool chartResult;
  final bool browseResult;
  final Widget? beforeFavorite;
  final String? menuTitle;
  final String? menuSubtitle;
  final VoidCallback? onFocused;
  final bool autofocus;
  List<PopupMenuEntry<String>> _menu(BuildContext context) => [
    if (menuTitle != null) ...[
      PopupMenuItem<String>(
        enabled: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              menuTitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            if (menuSubtitle != null)
              Text(
                menuSubtitle!,
                maxLines: 2,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
      const PopupMenuDivider(),
    ],
    ...actions.map<PopupMenuEntry<String>>(
      (action) => action.separator
          ? const PopupMenuDivider()
          : action.sectionHeader
          ? PopupMenuItem<String>(
              enabled: false,
              height: 32,
              child: Text(
                action.label,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            )
          : PopupMenuItem<String>(
              value: action.id,
              enabled: action.enabled,
              height: libraryResult ? 36 : kMinInteractiveDimension,
              child: Row(
                children: [
                  Icon(
                    action.icon,
                    size: 18,
                    color: action.enabled && action.danger
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      action.label,
                      style: TextStyle(
                        fontSize: libraryResult
                            ? Theme.of(context).textTheme.bodyMedium?.fontSize
                            : null,
                        color: action.enabled && action.danger
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    ),
  ];
  Future<void> _contextMenu(
    BuildContext context,
    Offset at,
    FocusNode origin,
  ) async {
    origin.requestFocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    final route = ModalRoute.of(context);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final selected = await showDesktopMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(at.dx, at.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: _menu(context),
      constraints: const BoxConstraints.tightFor(width: 264),
    );
    if (!context.mounted) return;
    if (origin.context != null && route?.isCurrent != false) {
      origin.requestFocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
    }
    if (selected != null) onAction?.call(selected);
  }

  Future<void> _mobileSheet(BuildContext context) async {
    final selected = await showMobileActionSheet(
      context,
      title: menuTitle ?? title,
      subtitle: menuSubtitle ?? (subtitle.isEmpty ? null : subtitle),
      artwork: artwork,
      actions: actions,
    );
    if (!context.mounted) return;
    if (selected != null) onAction?.call(selected);
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    return _TrackRowTarget(
      autofocus: autofocus,
      onFocused: onFocused,
      onPlay: onPlay,
      menuEnabled: actions.isNotEmpty,
      onMenu: compact ? (ctx, _, _) => _mobileSheet(ctx) : _contextMenu,
      onLongPress: compact && actions.isNotEmpty
          ? (ctx) => _mobileSheet(ctx)
          : null,
      builder: (context, target) => target.surface(
        context,
        selected: selected,
        keyboardTarget: keyboardTarget,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth - 16;
            final narrow = width < 540;
            final showAuthor = !narrow && sourceAuthor != null;
            final showSource = searchResult ? showSearchSource : showAuthor;
            final gap = showAuthor ? 12.0 : 8.0;
            final hasActions =
                beforeFavorite != null ||
                onFavorite != null ||
                trailing != null ||
                actions.isNotEmpty;
            final partsHovered = onParts != null && target.partsHovered;
            return Row(
              crossAxisAlignment: constraints.hasTightHeight
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: target.primary(
                    selected: selected,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        8,
                        _verticalPadding,
                        hasActions ? 0 : 8,
                        _verticalPadding,
                      ),
                      child: Row(
                        children: [
                          if (leading != null)
                            leading!
                          else if (index != null && !narrow) ...[
                            _indexCue(
                              context,
                              showAuthor,
                              onPlay != null && target.hovered && !partsHovered,
                            ),
                            if (searchResult || libraryResult)
                              SizedBox(width: gap),
                          ],
                          Artwork(artwork, size: 44),
                          SizedBox(width: searchResult ? gap : 12),
                          Expanded(
                            child: _trackText(
                              context,
                              narrow: narrow,
                              showSubtitle:
                                  !showAuthor || showSubtitleWithAuthor,
                              onPartsHover: target.setPartsHovered,
                            ),
                          ),
                          if (showAuthor) ...[
                            SizedBox(width: gap),
                            _SearchColumn(
                              width: searchResult
                                  ? _searchAuthorWidth(width)
                                  : width * .18,
                              text: sourceAuthor!,
                            ),
                          ] else if (searchResult && !narrow)
                            SizedBox(width: gap),
                          if (showSource) ...[
                            _SearchColumn(
                              width: searchResult
                                  ? (showAuthor ? 86 : 92)
                                  : width * .10,
                              text: sourceLabel,
                              icon: PhosphorIconsRegular.television,
                            ),
                          ],
                          if (!narrow && (searchResult || duration != null))
                            _SearchColumn(
                              width: searchResult ? (showAuthor ? 72 : 68) : 64,
                              text: duration == null
                                  ? '—'
                                  : timeLabel(duration!),
                              right: true,
                              inset: searchResult ? 0 : 8,
                            ),
                          if (searchResult && !narrow) SizedBox(width: gap),
                        ],
                      ),
                    ),
                  ),
                ),
                if (hasActions)
                  Align(
                    alignment: Alignment.centerRight,
                    widthFactor: 1,
                    child: _actionButtons(
                      context,
                      target,
                      menuGap: searchResult && !narrow ? gap : 0,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _trackText(
    BuildContext context, {
    required bool narrow,
    required bool showSubtitle,
    required ValueChanged<bool> onPartsHover,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = Text(
      title,
      maxLines: narrow && onParts == null && !searchResult && !libraryResult
          ? 2
          : 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyLarge?.copyWith(
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        color: selected ? colors.secondary : null,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (selected && leading == null && (narrow || index == null))
            Row(
              children: [
                Flexible(child: name),
                const SizedBox(width: 6),
                Icon(
                  playing
                      ? PhosphorIconsRegular.equalizer
                      : PhosphorIconsRegular.musicNotes,
                  size: 14,
                  color: colors.secondary,
                ),
              ],
            )
          else
            name,
          if (onParts != null)
            MouseRegion(
              onEnter: (_) => onPartsHover(true),
              onExit: (_) => onPartsHover(false),
              child: TextButton(
                style: TextButton.styleFrom(
                  enabledMouseCursor: SystemMouseCursors.click,
                  minimumSize: isCompactScreen(context)
                      ? const Size(48, 32)
                      : const Size(0, 24),
                  tapTargetSize: isCompactScreen(context)
                      ? MaterialTapTargetSize.padded
                      : MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompactScreen(context) ? 10 : 8,
                  ),
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: colors.outline),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  foregroundColor: colors.onSurfaceVariant,
                  textStyle: TextStyle(
                    fontSize: isCompactScreen(context) ? 12 : 11,
                  ),
                  backgroundColor: context.musicSoftSurface,
                ),
                onPressed: onParts,
                child: Text(partCount == null ? '分 P' : '$partCount 个分 P'),
              ),
            )
          else if (showSubtitle && subtitle.isNotEmpty)
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: chartResult
                  ? theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    )
                  : theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget _actionButtons(
    BuildContext context,
    _TrackRowTargetState target, {
    required double menuGap,
  }) {
    final compact = isCompactScreen(context);
    final iconStyle = desktopIconStyle(
      size: compact
          ? 48
          : libraryResult || searchResult
          ? 36
          : onParts != null
          ? 40
          : 44,
    );
    if (compact) {
      final buttons = <Widget>[
        ?beforeFavorite,
        if (onFavorite != null)
          IconButton(
            style: iconStyle,
            tooltip: favorite ? '取消收藏' : '收藏歌曲',
            onPressed: () {
              mobileHapticLight();
              onFavorite!();
            },
            icon: Icon(
              favorite ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
              size: 20,
              color: favorite ? Theme.of(context).colorScheme.secondary : null,
            ),
          ),
        ?trailing,
        if (actions.isNotEmpty)
          IconButton(
            tooltip: '$title 的更多操作',
            style: iconStyle,
            onPressed: () => _mobileSheet(context),
            icon: const Icon(PhosphorIconsRegular.dotsThree, size: 22),
          ),
      ];
      return Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < buttons.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              buttons[i],
            ],
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?beforeFavorite,
          if (onFavorite != null)
            IconButton(
              style: iconStyle,
              tooltip: favorite ? '取消收藏' : '收藏歌曲',
              onPressed: () {
                mobileHapticLight();
                onFavorite!();
              },
              icon: Icon(
                favorite ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                size: 20,
                color: favorite
                    ? Theme.of(context).colorScheme.secondary
                    : null,
              ),
            ),
          ?trailing,
          if (actions.isNotEmpty) ...[
            SizedBox(width: menuGap),
            DesktopPopupMenuButton<String>(
              tooltip: '$title 的更多操作',
              style: iconStyle,
              constraints: libraryResult || searchResult
                  ? const BoxConstraints.tightFor(width: 264)
                  : null,
              icon: const Icon(PhosphorIconsRegular.dotsThree, size: 20),
              onOpenChanged: target.setButtonMenuOpen,
              onSelected: (value) => onAction?.call(value),
              itemBuilder: _menu,
            ),
          ],
        ],
      ),
    );
  }

  double get _verticalPadding => chartResult
      ? 14
      : browseResult
      ? 12
      : libraryResult
      ? 8
      : searchResult || onParts != null
      ? 7
      : 10;

  Widget _indexCue(BuildContext context, bool showAuthor, bool hovered) {
    final compact = searchResult || libraryResult;
    final theme = Theme.of(context);
    return SizedBox(
      width: !compact || chartResult
          ? 40
          : showAuthor
          ? 28
          : 24,
      child: Align(
        alignment: compact ? Alignment.center : Alignment.centerLeft,
        child: playing
            ? Icon(
                PhosphorIconsRegular.equalizer,
                size: 18,
                color: theme.colorScheme.secondary,
              )
            : hovered && compact
            ? const Icon(PhosphorIconsFill.play, size: 14)
            : Text(
                libraryResult && !searchResult && !chartResult
                    ? '${index! + 1}'
                    : (index! + 1).toString().padLeft(2, '0'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: chartResult ? theme.colorScheme.secondary : null,
                ),
              ),
      ),
    );
  }
}

class _TrackRowTarget extends StatefulWidget {
  const _TrackRowTarget({
    required this.autofocus,
    required this.onFocused,
    required this.onPlay,
    required this.menuEnabled,
    required this.onMenu,
    this.onLongPress,
    required this.builder,
  });
  final bool autofocus;
  final VoidCallback? onFocused;
  final VoidCallback? onPlay;
  final bool menuEnabled;
  final Future<void> Function(BuildContext, Offset, FocusNode) onMenu;
  final Future<void> Function(BuildContext)? onLongPress;
  final Widget Function(BuildContext, _TrackRowTargetState) builder;
  @override
  State<_TrackRowTarget> createState() => _TrackRowTargetState();
}

class _TrackRowTargetState extends State<_TrackRowTarget> {
  final focus = FocusNode(debugLabel: '歌曲行');
  bool hovered = false;
  bool pressed = false;
  bool partsHovered = false;
  bool rowMenuOpen = false;
  bool buttonMenuOpen = false;

  @override
  void didUpdateWidget(covariant _TrackRowTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    // InkWell cancels an active press while rebuilding after it is disabled.
    if (widget.onPlay == null) pressed = false;
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  void setPartsHovered(bool value) {
    if (partsHovered != value) setState(() => partsHovered = value);
  }

  void setButtonMenuOpen(bool value) {
    if (mounted && buttonMenuOpen != value) {
      setState(() => buttonMenuOpen = value);
    }
  }

  Future<void> openMenu(Offset point) async {
    if (!widget.menuEnabled || rowMenuOpen || buttonMenuOpen) return;
    setState(() => rowMenuOpen = true);
    try {
      await widget.onMenu(context, point, focus);
    } finally {
      if (mounted) setState(() => rowMenuOpen = false);
    }
  }

  Widget surface(
    BuildContext context, {
    required bool selected,
    required bool keyboardTarget,
    required Widget child,
  }) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(8);
    return ListenableBuilder(
      listenable: focus,
      builder: (context, child) {
        final outlined =
            !buttonMenuOpen &&
            (focus.hasPrimaryFocus || keyboardTarget || rowMenuOpen);
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: outlined ? colors.secondary : Colors.transparent,
            ),
          ),
          child: child,
        );
      },
      child: Material(
        color:
            colors.musicControlFill(
              selected: selected,
              hovered: widget.onPlay != null && hovered && !partsHovered,
              pressed:
                  isDesktopPlatform &&
                  widget.onPlay != null &&
                  pressed &&
                  !partsHovered,
            ) ??
            Colors.transparent,
        borderRadius: radius,
        child: child,
      ),
    );
  }

  Widget primary({required bool selected, required Widget child}) {
    final useDesktopOverlay = isDesktopPlatform;
    return Semantics(
      selected: selected ? true : null,
      child: InkWell(
        canRequestFocus: false,
        mouseCursor: widget.onPlay == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        overlayColor: useDesktopOverlay
            ? const WidgetStatePropertyAll(Colors.transparent)
            : null,
        borderRadius: BorderRadius.circular(8),
        onTap: widget.onPlay,
        onLongPress: widget.onLongPress == null
            ? null
            : () => widget.onLongPress!(context),
        onHover: (value) {
          if (hovered != value) setState(() => hovered = value);
        },
        onHighlightChanged: (value) {
          if (pressed != value) setState(() => pressed = value);
        },
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focus,
    canRequestFocus: widget.onPlay != null || widget.menuEnabled,
    autofocus: widget.autofocus,
    onFocusChange: (value) {
      if (value) widget.onFocused?.call();
    },
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      if (node.hasPrimaryFocus &&
          widget.onPlay != null &&
          (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.space)) {
        widget.onPlay?.call();
        return KeyEventResult.handled;
      }
      if (widget.menuEnabled &&
          (event.logicalKey == LogicalKeyboardKey.contextMenu ||
              event.logicalKey == LogicalKeyboardKey.f10 &&
                  HardwareKeyboard.instance.isShiftPressed)) {
        final box = context.findRenderObject()! as RenderBox;
        openMenu(
          box.localToGlobal(Offset(box.size.width - 44, box.size.height / 2)),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: widget.menuEnabled
          ? (details) => openMenu(details.globalPosition)
          : null,
      child: widget.builder(context, this),
    ),
  );
}

class PagePagination extends StatelessWidget {
  const PagePagination({
    super.key,
    required this.page,
    required this.total,
    this.pageSize = 30,
    this.collectionStyle = false,
    this.allowJump = true,
    this.hasMore,
    this.onPageSize,
    this.onLoadMore,
    required this.busy,
    required this.onPage,
  });
  final int page;
  final int total;
  final int pageSize;
  final bool collectionStyle;
  final bool allowJump;
  final bool? hasMore;
  final ValueChanged<int>? onPageSize;
  final VoidCallback? onLoadMore;
  final bool busy;
  final ValueChanged<int> onPage;
  @override
  Widget build(BuildContext context) {
    if (isCompactScreen(context)) {
      return _mobileFooter(context);
    }
    return collectionStyle
        ? _collection(context)
        : Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 16),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(
                  total > 0 ? '共 $total 项' : '第 $page 页',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                IconButton(
                  tooltip: '上一页',
                  onPressed: !busy && page > 1 ? () => onPage(page - 1) : null,
                  icon: const Icon(PhosphorIconsRegular.caretLeft, size: 18),
                ),
                Text('$page', style: Theme.of(context).textTheme.bodyMedium),
                IconButton(
                  tooltip: '下一页',
                  onPressed: !busy && (hasMore ?? total > page * pageSize)
                      ? () => onPage(page + 1)
                      : null,
                  icon: const Icon(PhosphorIconsRegular.caretRight, size: 18),
                ),
              ],
            ),
          );
  }

  Widget _mobileFooter(BuildContext context) {
    final canNext = hasMore ?? total > page * pageSize;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (onLoadMore != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: busy
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 10),
                      Text('正在加载更多…'),
                    ],
                  ),
                )
              : canNext
              ? TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(120, 48),
                    foregroundColor: colors.onSurfaceVariant,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: onLoadMore,
                  icon: const Icon(PhosphorIconsRegular.caretDown, size: 15),
                  label: const Text('加载更多'),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    total > 0 ? '已加载全部 $total 项' : '已到末尾',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
        ),
      );
    }
    final pages = total > 0 ? math.max(1, (total / pageSize).ceil()) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            style: desktopOutlineStyle(context).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
              shape: const WidgetStatePropertyAll(StadiumBorder()),
            ),
            onPressed: !busy && page > 1 ? () => onPage(page - 1) : null,
            icon: const Icon(PhosphorIconsRegular.caretLeft, size: 15),
            label: const Text('上一页'),
          ),
          Text(
            pages != null ? '$page / $pages' : '第 $page 页',
            style: theme.textTheme.bodySmall,
          ),
          OutlinedButton.icon(
            style: desktopOutlineStyle(context).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
              shape: const WidgetStatePropertyAll(StadiumBorder()),
            ),
            onPressed: !busy && canNext ? () => onPage(page + 1) : null,
            icon: const Icon(PhosphorIconsRegular.caretRight, size: 15),
            label: const Text('下一页'),
          ),
        ],
      ),
    );
  }

  Widget _collection(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact =
          box.maxWidth <=
          560 * (MediaQuery.textScalerOf(context).scale(12) / 12);
      final size = compact ? 44.0 : 36.0;
      final pages = total > 0 ? math.max(1, (total / pageSize).ceil()) : 10000;
      Widget turn(String label, IconData icon, int target, bool enabled) =>
          !compact && ['上一页', '下一页'].contains(label)
          ? Tooltip(
              message: label,
              child: OutlinedButton.icon(
                style: desktopOutlineStyle(context),
                onPressed: !busy && enabled ? () => onPage(target) : null,
                icon: Icon(icon, size: 14),
                label: Text(label),
              ),
            )
          : IconButton(
              tooltip: label,
              style: desktopIconStyle(size: size),
              onPressed: !busy && enabled ? () => onPage(target) : null,
              icon: Icon(icon, size: 16),
            );
      final perPage = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('每页', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(width: 6),
          SizedBox(
            width: 88,
            height: size,
            child: DesktopDropdownFormField<int>(
              isExpanded: true,
              initialValue: pageSize,
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
              ),
              style: Theme.of(context).textTheme.bodySmall,
              items: [
                for (final count in [10, 20, 30, 50, 100])
                  DropdownMenuItem(value: count, child: Text('$count 条')),
              ],
              onChanged: busy || onPageSize == null
                  ? null
                  : (value) {
                      if (value != null) onPageSize!(value);
                    },
            ),
          ),
        ],
      );
      final number = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('第', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(width: 6),
          if (allowJump)
            SizedBox(
              width: 48,
              height: size,
              child: Semantics(
                label: '页码',
                child: TextFormField(
                  key: ValueKey('pagination-page-$page'),
                  initialValue: '$page',
                  enabled: !busy,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  style: Theme.of(context).textTheme.bodySmall,
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                  ),
                  onFieldSubmitted: (value) {
                    final target = int.tryParse(value);
                    if (target != null) onPage(target.clamp(1, pages));
                  },
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '$page',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(width: 6),
          Text(
            total > 0 ? '/ $pages 页' : '页',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
      final first = turn(
        '第一页',
        PhosphorIconsRegular.caretDoubleLeft,
        1,
        page > 1,
      );
      final previous = turn(
        '上一页',
        PhosphorIconsRegular.caretLeft,
        page - 1,
        page > 1,
      );
      final next = turn(
        '下一页',
        PhosphorIconsRegular.caretRight,
        page + 1,
        hasMore ?? total > page * pageSize,
      );
      final last = turn(
        '最后一页',
        PhosphorIconsRegular.caretDoubleRight,
        pages,
        allowJump && total > 0 && page < pages && (hasMore != false),
      );
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          children: [
            const Divider(),
            const SizedBox(height: 16),
            if (compact) ...[
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [perPage, number],
                ),
              ),
              const SizedBox(height: 12),
              Row(children: [first, previous, const Spacer(), next, last]),
            ] else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  perPage,
                  const SizedBox(width: 12),
                  first,
                  previous,
                  const SizedBox(width: 12),
                  number,
                  const SizedBox(width: 12),
                  next,
                  last,
                ],
              ),
          ],
        ),
      );
    },
  );
}

Future<String?> showMobileActionSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  String? artwork,
  required List<RowAction> actions,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  enableDrag: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  constraints: const BoxConstraints(maxWidth: double.infinity),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colors.onSurfaceVariant.withValues(alpha: .35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  if (artwork != null) ...[
                    Artwork(artwork, size: 44),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                        if (subtitle != null && subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final action in actions)
                      if (action.separator)
                        const Divider(height: 12)
                      else if (action.sectionHeader)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                          child: Text(
                            action.label,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        ListTile(
                          enabled: action.enabled,
                          minTileHeight: 48,
                          leading: Icon(
                            action.icon,
                            size: 20,
                            color: action.enabled && action.danger
                                ? colors.error
                                : null,
                          ),
                          title: Text(
                            action.label,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: action.enabled && action.danger
                                  ? colors.error
                                  : null,
                            ),
                          ),
                          onTap: action.enabled
                              ? () => Navigator.pop(context, action.id)
                              : null,
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String detail,
  String action = '确认',
  bool danger = false,
}) async {
  if (isCompactScreen(context)) {
    return await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
          constraints: const BoxConstraints(maxWidth: double.infinity),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          clipBehavior: Clip.antiAlias,
          builder: (context) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.onSurfaceVariant
                            .withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(title, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        detail,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        style: desktopButtonStyle(context).copyWith(
                          minimumSize: const WidgetStatePropertyAll(
                            Size(72, 48),
                          ),
                        ),
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        style:
                            (danger
                                    ? FilledButton.styleFrom(
                                        backgroundColor: Theme.of(context)
                                            .colorScheme
                                            .error,
                                        foregroundColor: Theme.of(context)
                                            .colorScheme
                                            .onError,
                                      )
                                    : FilledButton.styleFrom())
                                .copyWith(
                                  minimumSize: const WidgetStatePropertyAll(
                                    Size(88, 48),
                                  ),
                                ),
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(action),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ) ??
        false;
  }
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Text(detail),
          ),
          actions: [
            TextButton(
              autofocus: true,
              style: desktopControlFeedback(
                context,
                desktopButtonStyle(context),
              ),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: danger
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    )
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? hint,
  String action = '保存',
  int maxLines = 1,
  Key? fieldKey,
}) {
  if (isCompactScreen(context)) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (context) => _AskTextContent(
        compact: true,
        title: title,
        label: label,
        initial: initial,
        hint: hint,
        action: action,
        maxLines: maxLines,
        fieldKey: fieldKey,
      ),
    );
  }
  return showDialogReturningFocus<String>(
    context,
    (context) => _AskTextContent(
      compact: false,
      title: title,
      label: label,
      initial: initial,
      hint: hint,
      action: action,
      maxLines: maxLines,
      fieldKey: fieldKey,
    ),
    blur: false,
  );
}

class _AskTextContent extends StatefulWidget {
  const _AskTextContent({
    required this.compact,
    required this.title,
    required this.label,
    required this.initial,
    this.hint,
    required this.action,
    required this.maxLines,
    this.fieldKey,
  });

  final bool compact;
  final String title;
  final String label;
  final String initial;
  final String? hint;
  final String action;
  final int maxLines;
  final Key? fieldKey;

  @override
  State<_AskTextContent> createState() => _AskTextContentState();
}

class _AskTextContentState extends State<_AskTextContent> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      final size = MediaQuery.sizeOf(context);
      final safeTop = MediaQuery.viewPaddingOf(context).top;
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final maxHeight = math.max(120.0, size.height - safeTop - keyboard);
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SafeArea(
            top: false,
            bottom: keyboard == 0,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.onSurfaceVariant
                            .withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: widget.fieldKey,
                    controller: _controller,
                    autofocus: true,
                    maxLines: widget.maxLines,
                    decoration: InputDecoration(
                      labelText: widget.label,
                      hintText: widget.hint,
                    ),
                    onSubmitted: widget.maxLines == 1
                        ? (_) => Navigator.pop(context, _controller.text)
                        : null,
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        style: desktopButtonStyle(context).copyWith(
                          minimumSize: const WidgetStatePropertyAll(
                            Size(72, 48),
                          ),
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(88, 48),
                        ),
                        onPressed: () =>
                            Navigator.pop(context, _controller.text),
                        child: Text(widget.action),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 440,
        child: TextField(
          key: widget.fieldKey,
          controller: _controller,
          autofocus: true,
          maxLines: widget.maxLines,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
          ),
          onSubmitted: widget.maxLines == 1
              ? (_) => Navigator.pop(context, _controller.text)
              : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(widget.action),
        ),
      ],
    );
  }
}

Future<T?> showMobilePickerSheet<T>(
  BuildContext context, {
  required String title,
  required T current,
  required List<({T value, String label, String? subtitle})> options,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  constraints: const BoxConstraints(maxWidth: double.infinity),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colors.onSurfaceVariant.withValues(alpha: .35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    style: desktopIconStyle(size: 48),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(PhosphorIconsRegular.x, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 6),
                children: [
                  for (final option in options)
                    ListTile(
                      minTileHeight: 48,
                      selected: option.value == current,
                      selectedColor: colors.secondary,
                      title: Text(
                        option.label,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: option.value == current
                              ? colors.secondary
                              : null,
                          fontWeight: option.value == current
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                      subtitle: option.subtitle == null
                          ? null
                          : Text(option.subtitle!),
                      trailing: option.value == current
                          ? Icon(
                              PhosphorIconsBold.check,
                              size: 18,
                              color: colors.secondary,
                            )
                          : null,
                      onTap: () => Navigator.pop(context, option.value),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  },
);

class MobilePickerButton<T> extends StatelessWidget {
  const MobilePickerButton({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onSelected,
    this.prefix,
    this.placeholder,
    this.enabled = true,
    this.expand = false,
    this.height = 48,
  });

  final String title;
  final T value;
  final List<({T value, String label, String? subtitle})> options;
  final ValueChanged<T> onSelected;
  final String? prefix;
  final String? placeholder;
  final bool enabled;
  final bool expand;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final match = options.where((o) => o.value == value).firstOrNull;
    final currentLabel = match?.label ?? placeholder ?? '';
    final isPlaceholder = match == null && placeholder != null;
    final canOpen = enabled && options.isNotEmpty;
    final buttonStyle = expand
        ? OutlinedButton.styleFrom(
            minimumSize: Size(double.infinity, height),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            alignment: Alignment.centerLeft,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            side: BorderSide(color: colors.outlineVariant),
            backgroundColor: context.musicSoftSurface,
            foregroundColor: colors.onSurface,
          )
        : mobilePillButtonStyle(
            context,
            height: height,
            padding: EdgeInsets.symmetric(horizontal: height <= 38 ? 12 : 14),
          );
    final labelText = Text(
      currentLabel,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: isPlaceholder
          ? theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)
          : null,
    );
    return OutlinedButton(
      style: buttonStyle,
      onPressed: !canOpen
          ? null
          : () async {
              final picked = await showMobilePickerSheet<T>(
                context,
                title: title,
                current: value,
                options: options,
              );
              if (picked != null) {
                mobileHapticSelection();
                onSelected(picked);
              }
            },
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (prefix != null) ...[
            Text('$prefix ', style: theme.textTheme.bodySmall),
          ],
          if (expand)
            Expanded(child: labelText)
          else
            Flexible(child: labelText),
          const SizedBox(width: 6),
          Icon(
            PhosphorIconsRegular.caretDown,
            size: 15,
            color: canOpen
                ? colors.onSurfaceVariant
                : colors.onSurfaceVariant.withValues(alpha: .4),
          ),
        ],
      ),
    );
  }
}

/// Full-width balanced action row for compact mobile headers: expands the
/// primary CTA on the left and keeps secondary pill/circle actions aligned on
/// the right without awkward line wrapping.
class MobileActionBar extends StatelessWidget {
  const MobileActionBar({
    super.key,
    required this.primary,
    this.secondary = const [],
    this.spacing = 8,
  });

  final Widget primary;
  final List<Widget> secondary;
  final double spacing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: primary),
      for (final item in secondary) ...[SizedBox(width: spacing), item],
    ],
  );
}

/// Unified pill-tray segmented switcher used across search, browse tabs,
/// settings, and dialogs.
class MusicSegmentedTabs<T> extends StatefulWidget {
  const MusicSegmentedTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.icons = const {},
    this.badges = const {},
    this.itemKey,
    this.expand = false,
    this.wrap = false,
    this.scrollable = false,
    this.compact = false,
  });

  final Map<T, String> labels;
  final T selected;
  final ValueChanged<T>? onSelected;
  final Map<T, IconData> icons;
  final Map<T, String> badges;
  final Key? Function(T value)? itemKey;
  final bool expand;
  final bool wrap;
  final bool scrollable;
  final bool compact;

  @override
  State<MusicSegmentedTabs<T>> createState() => _MusicSegmentedTabsState<T>();
}

class _MusicSegmentedTabsState<T> extends State<MusicSegmentedTabs<T>> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final Map<T, GlobalKey> _itemKeys = {};
  bool _canScrollLeft = false;
  bool _canScrollRight = false;
  bool _edgeUpdateScheduled = false;

  GlobalKey _keyFor(T id) => _itemKeys.putIfAbsent(id, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateEdgeState);
    if (widget.scrollable) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollToSelected(animate: false);
        _updateEdgeState();
      });
    }
  }

  @override
  void didUpdateWidget(covariant MusicSegmentedTabs<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _itemKeys.removeWhere((key, _) => !widget.labels.containsKey(key));
    if (widget.scrollable &&
        (oldWidget.selected != widget.selected ||
            !mapEquals(oldWidget.labels, widget.labels) ||
            !oldWidget.scrollable)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollToSelected(animate: oldWidget.selected != widget.selected);
        _updateEdgeState();
      });
    }
  }

  void _scheduleEdgeUpdate() {
    if (_edgeUpdateScheduled) return;
    _edgeUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _edgeUpdateScheduled = false;
      if (mounted) _updateEdgeState();
    });
  }

  void _updateEdgeState() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final left = pos.pixels > 2;
    final right = pos.pixels < pos.maxScrollExtent - 2;
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
    }
  }

  void _scrollToSelected({required bool animate}) {
    if (!_scrollController.hasClients) return;
    final itemContext = _itemKeys[widget.selected]?.currentContext;
    final viewportContext = _viewportKey.currentContext;
    if (itemContext == null || viewportContext == null) return;
    final itemBox = itemContext.findRenderObject();
    final viewportBox = viewportContext.findRenderObject();
    if (itemBox is! RenderBox ||
        viewportBox is! RenderBox ||
        !itemBox.hasSize ||
        !viewportBox.hasSize) {
      return;
    }
    final pos = _scrollController.position;
    if (pos.maxScrollExtent <= 0) return;
    final itemCenter = itemBox
        .localToGlobal(itemBox.size.center(Offset.zero), ancestor: viewportBox)
        .dx;
    final delta = itemCenter - viewportBox.size.width / 2;
    final target = (pos.pixels + delta).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((target - pos.pixels).abs() < 1.0) return;
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(target);
    } else {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_updateEdgeState);
    _scrollController.dispose();
    super.dispose();
  }

  BoxDecoration _activePillDecoration(
    BuildContext context, {
    required bool pillRadius,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return BoxDecoration(
      color: dark
          ? colors.secondaryContainer
          : Color.alphaBlend(
              colors.secondary.withValues(alpha: .07),
              colors.surface,
            ),
      borderRadius: BorderRadius.circular(pillRadius ? 999 : 10),
      border: Border.all(
        color: colors.secondary.withValues(alpha: dark ? .36 : .26),
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? .22 : .06),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }

  Widget _buildItem(
    BuildContext context,
    MapEntry<T, String> entry, {
    required double minHeight,
    required bool pillRadius,
    required bool drawActiveBackground,
  }) {
    final selected = entry.key == widget.selected;
    final enabled = widget.onSelected != null;
    final item = MusicSegmentedTabItem(
      key: widget.itemKey?.call(entry.key),
      label: entry.value,
      icon: widget.icons[entry.key],
      badge: widget.badges[entry.key],
      selected: selected,
      enabled: enabled,
      minHeight: minHeight,
      pillRadius: pillRadius,
      drawActiveBackground: drawActiveBackground,
      activeDecoration: _activePillDecoration(context, pillRadius: pillRadius),
      onTap: enabled
          ? () {
              if (isCompactScreen(context)) mobileHapticSelection();
              widget.onSelected!(entry.key);
            }
          : null,
    );
    if (!widget.scrollable) return item;
    return KeyedSubtree(key: _keyFor(entry.key), child: item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final isMobile = isCompactScreen(context);
    final entries = widget.labels.entries.toList();
    final pillRadius = !widget.wrap;
    final minHeight = widget.compact
        ? (isMobile ? 34.0 : 30.0)
        : (isMobile ? 36.0 : 32.0);
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    Widget content;
    if (widget.expand &&
        !widget.wrap &&
        !widget.scrollable &&
        entries.length >= 2) {
      final selectedIndex = entries.indexWhere((e) => e.key == widget.selected);
      final alignX = selectedIndex < 0
          ? -1.0
          : -1.0 + (2.0 * selectedIndex / (entries.length - 1));
      content = Stack(
        alignment: Alignment.center,
        children: [
          if (selectedIndex >= 0)
            Positioned.fill(
              child: AnimatedAlign(
                duration: motion,
                curve: Curves.easeOutCubic,
                alignment: Alignment(alignX, 0),
                child: FractionallySizedBox(
                  widthFactor: 1 / entries.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: _activePillDecoration(
                      context,
                      pillRadius: true,
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              for (final entry in entries)
                Expanded(
                  child: _buildItem(
                    context,
                    entry,
                    minHeight: minHeight,
                    pillRadius: true,
                    drawActiveBackground: false,
                  ),
                ),
            ],
          ),
        ],
      );
    } else if (widget.scrollable) {
      Widget strip = NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _scheduleEdgeUpdate();
          return false;
        },
        child: SingleChildScrollView(
          key: _viewportKey,
          controller: _scrollController,
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (index, entry) in entries.indexed) ...[
                if (index > 0) const SizedBox(width: 2),
                _buildItem(
                  context,
                  entry,
                  minHeight: minHeight,
                  pillRadius: true,
                  drawActiveBackground: true,
                ),
              ],
            ],
          ),
        ),
      );
      if (_canScrollLeft || _canScrollRight) {
        strip = ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            colors: [
              _canScrollLeft ? Colors.transparent : Colors.white,
              Colors.white,
              Colors.white,
              _canScrollRight ? Colors.transparent : Colors.white,
            ],
            stops: const [0.0, 0.06, 0.94, 1.0],
          ).createShader(rect),
          child: strip,
        );
      }
      content = ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: strip,
      );
    } else if (widget.wrap) {
      content = Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final entry in entries)
            _buildItem(
              context,
              entry,
              minHeight: minHeight,
              pillRadius: false,
              drawActiveBackground: true,
            ),
        ],
      );
    } else {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, entry) in entries.indexed) ...[
            if (index > 0) const SizedBox(width: 2),
            _buildItem(
              context,
              entry,
              minHeight: minHeight,
              pillRadius: true,
              drawActiveBackground: true,
            ),
          ],
        ],
      );
    }

    final tray = Opacity(
      opacity: widget.onSelected == null ? .55 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.musicSoftSurface,
          borderRadius: BorderRadius.circular(pillRadius ? 999 : 14),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: dark ? .85 : .95),
          ),
        ),
        child: Padding(padding: const EdgeInsets.all(3), child: content),
      ),
    );
    if (widget.expand) return tray;
    return LayoutBuilder(
      builder: (context, constraints) => constraints.hasTightWidth
          ? Align(alignment: AlignmentDirectional.centerStart, child: tray)
          : tray,
    );
  }
}

class MusicSegmentedTabItem extends StatefulWidget {
  const MusicSegmentedTabItem({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.minHeight,
    required this.pillRadius,
    required this.drawActiveBackground,
    required this.activeDecoration,
    this.icon,
    this.badge,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final String? badge;
  final bool selected;
  final bool enabled;
  final double minHeight;
  final bool pillRadius;
  final bool drawActiveBackground;
  final BoxDecoration activeDecoration;
  final VoidCallback? onTap;

  @override
  State<MusicSegmentedTabItem> createState() => _MusicSegmentedTabItemState();
}

class _MusicSegmentedTabItemState extends State<MusicSegmentedTabItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(widget.pillRadius ? 999 : 10);
    final fg = widget.selected ? colors.secondary : colors.onSurfaceVariant;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    final inner = ConstrainedBox(
      constraints: BoxConstraints(minHeight: widget.minHeight),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: widget.icon != null ? 12 : 14,
          vertical: 6,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.icon != null) ...[
              Icon(widget.icon, size: 15, color: fg),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: fg,
                  fontWeight: widget.selected
                      ? FontWeight.w600
                      : FontWeight.w500,
                  height: 1.2,
                ),
              ),
            ),
            if (widget.badge != null) ...[
              const SizedBox(width: 6),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.selected
                      ? colors.secondary.withValues(alpha: dark ? .22 : .14)
                      : colors.onSurface.withValues(alpha: dark ? .10 : .07),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  child: Text(
                    widget.badge!,
                    maxLines: 1,
                    softWrap: false,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      height: 1.25,
                      color: fg,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    final tile = AnimatedContainer(
      duration: motion,
      curve: Curves.easeOutCubic,
      decoration: widget.drawActiveBackground && widget.selected
          ? widget.activeDecoration
          : BoxDecoration(
              color: Colors.transparent,
              borderRadius: radius,
              border: Border.all(color: Colors.transparent),
            ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (focused) {
            if (_focused != focused) setState(() => _focused = focused);
          },
          borderRadius: radius,
          focusColor: Colors.transparent,
          hoverColor: widget.selected ? Colors.transparent : colors.musicHover,
          splashColor: colors.secondary.withValues(alpha: .10),
          highlightColor: colors.secondary.withValues(alpha: .06),
          child: inner,
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: widget.selected,
      enabled: widget.enabled,
      inMutuallyExclusiveGroup: true,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          tile,
          if (_focused && widget.enabled)
            Positioned.fill(
              left: 1,
              top: 1,
              right: 1,
              bottom: 1,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.secondary, width: 1.5),
                    borderRadius: radius,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Mobile segmented tab bar paired with a swipeable [PageView], keeping tab
/// selection and page position synchronized across taps, swipes, and external
/// state changes.
class MobileSegmentedPageView<T> extends StatefulWidget {
  const MobileSegmentedPageView({
    super.key,
    required this.tabs,
    required this.labels,
    required this.selected,
    required this.onSelected,
    required this.children,
    this.icons = const {},
    this.itemKey,
    this.pageViewKey,
    this.headerBottomSpacing = 8,
  }) : assert(tabs.length == children.length);

  final List<T> tabs;
  final Map<T, String> labels;
  final Map<T, IconData> icons;
  final T selected;
  final ValueChanged<T> onSelected;
  final Key? Function(T value)? itemKey;
  final Key? pageViewKey;
  final double headerBottomSpacing;
  final List<Widget> children;

  @override
  State<MobileSegmentedPageView<T>> createState() =>
      _MobileSegmentedPageViewState<T>();
}

class _MobileSegmentedPageViewState<T>
    extends State<MobileSegmentedPageView<T>> {
  late PageController _controller;
  bool _animating = false;
  int _animationGen = 0;

  int get _selectedIndex {
    final index = widget.tabs.indexOf(widget.selected);
    return index < 0 ? 0 : index;
  }

  @override
  void initState() {
    super.initState();
    _controller = PageController(initialPage: _selectedIndex);
  }

  @override
  void didUpdateWidget(covariant MobileSegmentedPageView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = _selectedIndex;
    if (_controller.hasClients &&
        !_animating &&
        _controller.page?.round() != target) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients || _animating) return;
        final current = _selectedIndex;
        if (_controller.page?.round() != current) {
          _controller.jumpToPage(current);
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _switchTab(T tab) {
    if (tab == widget.selected) return;
    final target = widget.tabs.indexOf(tab);
    if (target < 0) return;
    widget.onSelected(tab);
    if (!_controller.hasClients) return;
    final gen = ++_animationGen;
    if (MediaQuery.disableAnimationsOf(context)) {
      _animating = false;
      _controller.jumpToPage(target);
      return;
    }
    _animating = true;
    _controller
        .animateToPage(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (mounted && _animationGen == gen) _animating = false;
        });
  }

  @override
  Widget build(BuildContext context) {
    final target = _selectedIndex;
    if (!_controller.hasClients && _controller.initialPage != target) {
      _controller.dispose();
      _controller = PageController(initialPage: target);
    }
    final insets = MusicPageInsets.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            0,
            insets.top,
            insets.scrollbarGutter,
            widget.headerBottomSpacing,
          ),
          child: MusicSegmentedTabs<T>(
            labels: widget.labels,
            icons: widget.icons,
            expand: true,
            selected: widget.tabs[target],
            itemKey: widget.itemKey,
            onSelected: _switchTab,
          ),
        ),
        Expanded(
          child: PageView(
            key: widget.pageViewKey,
            controller: _controller,
            onPageChanged: (index) {
              if (_animating) return;
              if (index < 0 || index >= widget.tabs.length) return;
              final next = widget.tabs[index];
              if (next != widget.selected) widget.onSelected(next);
            },
            children: widget.children,
          ),
        ),
      ],
    );
  }
}

/// Lightweight dashed rounded border container for inviting empty-state cards.
class DashedRoundedBorder extends StatelessWidget {
  const DashedRoundedBorder({
    super.key,
    required this.child,
    this.radius = 18,
    this.color,
    this.backgroundColor,
    this.strokeWidth = 1.2,
    this.dashLength = 6,
    this.gapLength = 5,
  });

  final Widget child;
  final double radius;
  final Color? color;
  final Color? backgroundColor;
  final double strokeWidth;
  final double dashLength;
  final double gapLength;

  @override
  Widget build(BuildContext context) {
    final borderColor = color ?? Theme.of(context).colorScheme.outlineVariant;
    return CustomPaint(
      foregroundPainter: _DashedRoundedPainter(
        color: borderColor,
        radius: radius,
        strokeWidth: strokeWidth,
        dashLength: dashLength,
        gapLength: gapLength,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _DashedRoundedPainter extends CustomPainter {
  const _DashedRoundedPainter({
    required this.color,
    required this.radius,
    required this.strokeWidth,
    required this.dashLength,
    required this.gapLength,
  });

  final Color color;
  final double radius;
  final double strokeWidth;
  final double dashLength;
  final double gapLength;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final inset = strokeWidth / 2;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        inset,
        inset,
        math.max(0, size.width - strokeWidth),
        math.max(0, size.height - strokeWidth),
      ),
      Radius.circular(math.max(0, radius - inset)),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashLength + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRoundedPainter oldDelegate) =>
      color != oldDelegate.color ||
      radius != oldDelegate.radius ||
      strokeWidth != oldDelegate.strokeWidth ||
      dashLength != oldDelegate.dashLength ||
      gapLength != oldDelegate.gapLength;
}
