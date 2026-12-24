import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'desktop_dropdown.dart';
import 'theme.dart';
import 'widgets.dart';

/// Grouped rounded surface card shared by desktop and mobile settings.
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.children,
    this.dividerIndent = 14,
  });

  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = isCompactScreen(context);
    final items = children;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compact ? 14 : 12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in items.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: dividerIndent,
                endIndent: dividerIndent,
              ),
            child,
          ],
        ],
      ),
    );
  }
}

/// Section header + grouped [SettingsCard].
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
    this.topSpacing = 18,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final double topSpacing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(4, topSpacing, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
        SettingsCard(children: children),
      ],
    );
  }
}

/// Standard navigation / dialog trigger row inside a [SettingsCard].
class SettingsNavRow extends StatelessWidget {
  const SettingsNavRow({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.value,
    this.valueHighlighted = false,
    this.trailingIcon,
    this.trailingColor,
    this.enabled = true,
    this.minTileHeight,
    this.onTap,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final String? value;
  final bool valueHighlighted;
  final IconData? trailingIcon;
  final Color? trailingColor;
  final bool enabled;
  final double? minTileHeight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    final resolvedTrailingIcon =
        trailingIcon ??
        (onTap != null ? PhosphorIconsRegular.caretRight : null);

    Widget? trailing;
    if (value != null || resolvedTrailingIcon != null) {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: compact ? 132 : 180),
              child: valueHighlighted
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: colors.secondary.withValues(alpha: .35),
                        ),
                      ),
                      child: Text(
                        value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.secondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  : Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
            ),
          if (value != null && resolvedTrailingIcon != null)
            const SizedBox(width: 6),
          if (resolvedTrailingIcon != null)
            Icon(
              resolvedTrailingIcon,
              size: trailingIcon != null ? 18 : 16,
              color: trailingColor ?? colors.onSurfaceVariant,
            ),
        ],
      );
    }

    return ListTile(
      enabled: enabled,
      minTileHeight: minTileHeight ?? (compact ? 56 : 52),
      leading: leading ?? (icon != null ? Icon(icon, size: 20) : null),
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontSize: compact ? 15 : 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: trailing,
      onTap: onTap,
    );
  }
}

/// Standard boolean preference switch row inside a [SettingsCard].
class SettingsToggleRow extends StatelessWidget {
  const SettingsToggleRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = isCompactScreen(context);
    return SwitchListTile(
      secondary: icon != null ? Icon(icon, size: 20) : null,
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontSize: compact ? 15 : 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: subtitle == null ? null : Text(subtitle!),
      value: value,
      onChanged: onChanged == null
          ? null
          : (next) {
              mobileHapticSelection();
              onChanged!(next);
            },
    );
  }
}

/// Unified discrete selector backed by [MusicSegmentedTabs].
/// On desktop wide containers, places the segmented control inline on the right;
/// on mobile or narrow containers, stacks full-width below the label.
class SettingsChoiceRow<T> extends StatelessWidget {
  const SettingsChoiceRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.helperText,
    required this.labels,
    this.icons = const {},
    required this.selected,
    required this.onSelected,
    this.itemKey,
    this.inlineOnDesktop = true,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final String? helperText;
  final Map<T, String> labels;
  final Map<T, IconData> icons;
  final T selected;
  final ValueChanged<T>? onSelected;
  final Key? Function(T value)? itemKey;
  final bool inlineOnDesktop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    final titleStyle = theme.textTheme.bodyLarge?.copyWith(
      fontSize: compact ? 15 : 14,
      fontWeight: FontWeight.w500,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final useInline =
            !compact && inlineOnDesktop && constraints.maxWidth >= 500;
        final picker = MusicSegmentedTabs<T>(
          expand: !useInline,
          compact: useInline,
          labels: labels,
          icons: icons,
          selected: selected,
          itemKey: itemKey,
          onSelected: onSelected == null
              ? null
              : (value) {
                  if (value != selected) onSelected!(value);
                },
        );

        if (useInline) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 20, color: colors.onSurfaceVariant),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: titleStyle),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(subtitle!, style: theme.textTheme.bodySmall),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    picker,
                  ],
                ),
                if (helperText != null) ...[
                  const SizedBox(height: 8),
                  Padding(
                    padding: EdgeInsets.only(left: icon != null ? 34 : 0),
                    child: Text(helperText!, style: theme.textTheme.bodySmall),
                  ),
                ],
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 20, color: colors.onSurfaceVariant),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: titleStyle),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(subtitle!, style: theme.textTheme.bodySmall),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              picker,
              if (helperText != null) ...[
                const SizedBox(height: 8),
                Text(helperText!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Multi-option (4+ items) picker row: compact inline dropdown on desktop,
/// [SettingsNavRow] + bottom picker sheet on mobile.
class SettingsDropdownRow<T> extends StatelessWidget {
  const SettingsDropdownRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.options,
    required this.onChanged,
    this.dropdownKey,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final Key? dropdownKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    final currentLabel = options[value] ?? options.values.first;

    if (compact) {
      return SettingsNavRow(
        key: dropdownKey,
        icon: icon,
        title: title,
        subtitle: subtitle ?? currentLabel,
        value: subtitle != null ? currentLabel : null,
        onTap: () async {
          final picked = await showMobilePickerSheet<T>(
            context,
            title: title,
            current: value,
            options: [
              for (final entry in options.entries)
                (value: entry.key, label: entry.value, subtitle: null),
            ],
          );
          if (picked != null && picked != value) {
            mobileHapticSelection();
            onChanged(picked);
          }
        },
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: colors.onSurfaceVariant),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: 176,
            child: DesktopDropdownFormField<T>(
              key: dropdownKey,
              initialValue: value,
              isExpanded: true,
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                fillColor: context.musicSoftSurface,
              ),
              items: [
                for (final entry in options.entries)
                  DropdownMenuItem<T>(
                    value: entry.key,
                    child: Text(entry.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (next) {
                if (next != null && next != value) onChanged(next);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Immediate command row inside a [SettingsCard] with compact right-aligned actions.
class SettingsActionRow extends StatelessWidget {
  const SettingsActionRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.selectableSubtitle = false,
    required this.actions,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final bool selectableSubtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    final titleStyle = theme.textTheme.bodyLarge?.copyWith(
      fontSize: compact ? 15 : 14,
      fontWeight: FontWeight.w500,
    );

    final textBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: titleStyle),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          selectableSubtitle
              ? SelectableText(subtitle!, style: theme.textTheme.bodySmall)
              : Text(subtitle!, style: theme.textTheme.bodySmall),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final stackActions =
            compact && (actions.length > 1 || constraints.maxWidth < 360);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: stackActions
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (icon != null) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              icon,
                              size: 20,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(child: textBlock),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: actions),
                  ],
                )
              : Row(
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 20, color: colors.onSurfaceVariant),
                      const SizedBox(width: 14),
                    ],
                    Expanded(child: textBlock),
                    const SizedBox(width: 12),
                    Wrap(spacing: 8, runSpacing: 8, children: actions),
                  ],
                ),
        );
      },
    );
  }
}

/// Compact outlined button intended for [SettingsActionRow.actions].
class SettingsRowButton extends StatelessWidget {
  const SettingsRowButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final style = desktopOutlineStyle(context).copyWith(
      minimumSize: WidgetStatePropertyAll(Size(0, compact ? 38 : 34)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
    );
    if (icon != null) {
      return OutlinedButton.icon(
        style: style,
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label),
      );
    }
    return OutlinedButton(
      style: style,
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

/// Unified slider block with top label + bold value, optional +/- steppers,
/// optional [ChoiceChip] presets, and optional bottom helper text.
class SettingsSliderBlock extends StatelessWidget {
  const SettingsSliderBlock({
    super.key,
    required this.title,
    required this.valueLabel,
    this.valueKey,
    this.sliderKey,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    this.enabled = true,
    required this.onChanged,
    this.onChangeEnd,
    this.onDecrement,
    this.onIncrement,
    this.decrementKey,
    this.incrementKey,
    this.decrementTooltip = '减少',
    this.incrementTooltip = '增加',
    this.presets = const [],
    this.helperText,
  });

  final String title;
  final String valueLabel;
  final Key? valueKey;
  final Key? sliderKey;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final bool enabled;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final VoidCallback? onDecrement;
  final VoidCallback? onIncrement;
  final Key? decrementKey;
  final Key? incrementKey;
  final String decrementTooltip;
  final String incrementTooltip;
  final List<({Key? key, String label, bool selected, VoidCallback? onTap})>
  presets;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = isCompactScreen(context);
    final mutedStyle = theme.textTheme.bodySmall?.copyWith(
      color: enabled
          ? colors.onSurfaceVariant
          : colors.onSurfaceVariant.withValues(alpha: .5),
    );
    final hasSteppers = onDecrement != null || onIncrement != null;

    final slider = Slider(
      key: sliderKey,
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      onChanged: enabled ? onChanged : null,
      onChangeEnd: enabled ? onChangeEnd : null,
    );

    return Opacity(
      opacity: enabled ? 1 : .55,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 12, 14, compact ? 14 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: compact ? 15 : 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  valueLabel,
                  key: valueKey,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: enabled ? colors.onSurface : colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (hasSteppers)
              Row(
                children: [
                  IconButton(
                    key: decrementKey,
                    tooltip: decrementTooltip,
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    onPressed: enabled ? onDecrement : null,
                    icon: const Icon(PhosphorIconsRegular.minus),
                  ),
                  Expanded(child: slider),
                  IconButton(
                    key: incrementKey,
                    tooltip: incrementTooltip,
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    onPressed: enabled ? onIncrement : null,
                    icon: const Icon(PhosphorIconsRegular.plus),
                  ),
                ],
              )
            else
              slider,
            if (presets.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in presets)
                    ChoiceChip(
                      key: preset.key,
                      label: Text(preset.label),
                      selected: preset.selected,
                      onSelected: enabled && preset.onTap != null
                          ? (_) => preset.onTap!()
                          : null,
                    ),
                ],
              ),
            ],
            if (helperText != null) ...[
              const SizedBox(height: 10),
              Text(helperText!, style: mutedStyle),
            ],
          ],
        ),
      ),
    );
  }
}

/// Read-only key/value diagnostic row inside a [SettingsCard].
class SettingsInfoRow extends StatelessWidget {
  const SettingsInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.selectable = false,
  });

  final String label;
  final String value;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final valueStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurface,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 96, maxWidth: 160),
            child: Text(label, style: theme.textTheme.bodySmall),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: selectable
                  ? SelectableText(
                      value,
                      textAlign: TextAlign.end,
                      style: valueStyle,
                    )
                  : Text(value, textAlign: TextAlign.end, style: valueStyle),
            ),
          ),
        ],
      ),
    );
  }
}

/// Unified 2x2 light/dark theme palette picker shared across desktop and mobile.
class SettingsPaletteGrid extends StatelessWidget {
  const SettingsPaletteGrid({
    super.key,
    required this.selectedId,
    required this.onSelect,
  });

  final String selectedId;
  final ValueChanged<String> onSelect;

  static String descriptionOf(String id) => switch (id) {
    'paper' => '暖纸炭红 · 复古唱片感',
    'mint' => '暖纸鲜绿 · 清爽自然',
    'ocean' => '暖纸明粉 · 轻快明亮',
    _ => '暖纸珊瑚红 · 鲜活直接',
  };

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 10.0;
        final width = constraints.maxWidth >= 280
            ? (constraints.maxWidth - spacing) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final palette in musicPalettes)
              SizedBox(
                width: width,
                child: _PaletteTile(
                  palette: palette,
                  selected: selectedId == palette.id,
                  onTap: () {
                    if (selectedId != palette.id) {
                      mobileHapticSelection();
                      onSelect(palette.id);
                    }
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PaletteTile extends StatefulWidget {
  const _PaletteTile({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final MusicPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PaletteTile> createState() => _PaletteTileState();
}

class _PaletteTileState extends State<_PaletteTile> {
  bool _focused = false;

  Widget _swatchHalf(ColorScheme scheme, String label) => Expanded(
    child: ColoredBox(
      color: scheme.surface,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: scheme.secondary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: .76),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ),
            Container(
              height: 3,
              width: 30,
              decoration: BoxDecoration(
                color: scheme.onSurfaceVariant.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: scheme.secondary.withValues(alpha: .82),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.1,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = widget.palette;
    final selected = widget.selected;
    final lightScheme = musicTheme(palette.id, Brightness.light).colorScheme;
    final darkScheme = musicTheme(palette.id, Brightness.dark).colorScheme;
    final previewScheme = theme.brightness == Brightness.dark
        ? darkScheme
        : lightScheme;

    return Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      label: '主题配色 ${palette.name}',
      child: Material(
        key: ValueKey('settings-palette-${palette.id}'),
        color: selected
            ? colors.secondaryContainer.withValues(alpha: .55)
            : context.musicSoftSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected || _focused
                ? colors.secondary
                : colors.outlineVariant,
            width: selected || _focused ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (focused) {
            if (_focused != focused) setState(() => _focused = focused);
          },
          focusColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 54,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: previewScheme.outlineVariant,
                          width: 0.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          _swatchHalf(lightScheme, '白天'),
                          Container(width: 1, color: colors.outlineVariant),
                          _swatchHalf(darkScheme, '黑夜'),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        palette.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 14,
                          color: selected ? colors.secondary : colors.onSurface,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(
                        PhosphorIconsFill.checkCircle,
                        size: 16,
                        color: colors.secondary,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  SettingsPaletteGrid.descriptionOf(palette.id),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Top Bilibili account hero card shared by mobile settings overview and
/// desktop settings sidebar header.
class SettingsAccountCard extends StatefulWidget {
  const SettingsAccountCard({
    super.key,
    required this.name,
    required this.accountId,
    required this.avatarUrl,
    required this.syncLinkCount,
    required this.onTap,
    this.error,
    this.onRetry,
    this.compact = true,
    this.verifying = false,
  });

  final String? name;
  final String? accountId;
  final String? avatarUrl;
  final int syncLinkCount;
  final VoidCallback onTap;
  final String? error;
  final Future<void> Function()? onRetry;
  final bool compact;
  final bool verifying;

  bool get loggedIn => accountId != null && accountId!.isNotEmpty;

  @override
  State<SettingsAccountCard> createState() => _SettingsAccountCardState();
}

class _SettingsAccountCardState extends State<SettingsAccountCard> {
  bool _focused = false;
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await widget.onRetry?.call();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Widget _buildAvatar(BuildContext context, {required double size}) {
    final colors = Theme.of(context).colorScheme;
    final loggedIn = widget.loggedIn;
    final hasAvatar = widget.avatarUrl != null && widget.avatarUrl!.isNotEmpty;
    final innerSize = size - 4;
    return SizedBox(
      width: size + 2,
      height: size + 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: loggedIn
                    ? colors.secondary.withValues(alpha: .55)
                    : colors.outlineVariant,
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: colors.shadow.withValues(alpha: .08),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: ClipOval(
              child: hasAvatar
                  ? Artwork(
                      widget.avatarUrl,
                      size: innerSize,
                      radius: innerSize / 2,
                      label: 'B站账号头像',
                      placeholder: PhosphorIconsRegular.user,
                    )
                  : ColoredBox(
                      color: loggedIn
                          ? colors.secondaryContainer
                          : colors.surfaceContainerHighest.withValues(
                              alpha: .7,
                            ),
                      child: Center(
                        child: Icon(
                          loggedIn
                              ? PhosphorIconsFill.user
                              : PhosphorIconsRegular.television,
                          size: innerSize * 0.46,
                          color: loggedIn
                              ? colors.secondary
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
            ),
          ),
          if (loggedIn)
            Positioned(
              right: 2,
              bottom: 2,
              child: Container(
                width: widget.compact ? 14 : 11,
                height: widget.compact ? 14 : 11,
                decoration: BoxDecoration(
                  color: colors.secondary,
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusPill(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: colors.secondary.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.secondary.withValues(alpha: .32)),
      ),
      child: Text(
        '已登录',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colors.secondary,
          fontWeight: FontWeight.w600,
          height: 1.2,
        ),
      ),
    );
  }

  Widget _buildErrorStrip(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: colors.errorContainer.withValues(alpha: .28),
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: .65)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            PhosphorIconsRegular.warningCircle,
            size: 16,
            color: colors.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ),
          if (widget.onRetry != null) ...[
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _retrying ? null : _retry,
              child: Text(_retrying ? '检查中' : '重试'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final loggedIn = widget.loggedIn;
    final dark = theme.brightness == Brightness.dark;
    final tintStart = Color.alphaBlend(
      colors.secondaryContainer.withValues(alpha: dark ? .52 : .68),
      colors.surface,
    );
    final tintEnd = colors.surface;
    final subtitleText = widget.verifying
        ? '正在核验 B站账号'
        : loggedIn
        ? widget.syncLinkCount > 0
              ? 'UID ${widget.accountId} · 已关联 ${widget.syncLinkCount} 个收藏夹'
              : 'UID ${widget.accountId} · B站账号已连接'
        : '登录后可浏览 B站收藏夹，并与本地歌单同步';

    return Semantics(
      button: true,
      label: loggedIn ? 'B站账号 ${widget.name ?? ''}，点击管理' : '登录 B站账号',
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(widget.compact ? 16 : 14),
          side: BorderSide(
            color: _focused
                ? colors.secondary
                : loggedIn
                ? colors.secondary.withValues(alpha: .32)
                : colors.outlineVariant,
            width: _focused ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tintStart, tintEnd],
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                right: -18,
                top: -22,
                child: IgnorePointer(
                  child: Container(
                    width: widget.compact ? 110 : 74,
                    height: widget.compact ? 110 : 74,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.secondary.withValues(
                        alpha: dark ? .09 : .07,
                      ),
                    ),
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: widget.onTap,
                    onFocusChange: (focused) {
                      if (_focused != focused) {
                        setState(() => _focused = focused);
                      }
                    },
                    focusColor: Colors.transparent,
                    child: widget.compact
                        ? _buildCompactBody(context, subtitleText)
                        : _buildDesktopBody(context, subtitleText),
                  ),
                  if (widget.error != null) _buildErrorStrip(context),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactBody(BuildContext context, String subtitleText) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final loggedIn = widget.loggedIn;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;

    return LayoutBuilder(
      builder: (context, constraints) {
        final stackAction = constraints.maxWidth < 325 || textScale > 1.2;
        final accountBadge = Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: loggedIn ? colors.surface : colors.secondary,
            border: loggedIn ? Border.all(color: colors.outlineVariant) : null,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                loggedIn
                    ? PhosphorIconsRegular.userGear
                    : PhosphorIconsRegular.qrCode,
                size: 15,
                color: loggedIn ? colors.secondary : colors.onSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                loggedIn ? '管理账号' : '扫码登录',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: loggedIn ? colors.onSurface : colors.onSecondary,
                ),
              ),
            ],
          ),
        );

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _buildAvatar(context, size: 58),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              widget.name ?? '登录 B站账号',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (loggedIn) _statusPill(context),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitleText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!stackAction) ...[
                    const SizedBox(width: 10),
                    accountBadge,
                  ],
                ],
              ),
              if (stackAction) ...[
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerLeft, child: accountBadge),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildDesktopBody(BuildContext context, String subtitleText) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final loggedIn = widget.loggedIn;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _buildAvatar(context, size: 42),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.name ?? '登录 B站账号',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      loggedIn ? 'UID ${widget.accountId}' : '扫码同步收藏夹与歌单',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                PhosphorIconsRegular.caretRight,
                size: 15,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: loggedIn
                  ? colors.surface.withValues(alpha: .72)
                  : colors.secondary,
              borderRadius: BorderRadius.circular(8),
              border: loggedIn
                  ? Border.all(
                      color: colors.outlineVariant.withValues(alpha: .8),
                    )
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  loggedIn
                      ? PhosphorIconsRegular.userGear
                      : PhosphorIconsRegular.qrCode,
                  size: 14,
                  color: loggedIn ? colors.secondary : colors.onSecondary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    loggedIn
                        ? (widget.syncLinkCount > 0
                              ? '管理账号 · 已关联 ${widget.syncLinkCount} 个'
                              : '管理 B站账号')
                        : '扫码登录 B站',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: loggedIn ? colors.onSurface : colors.onSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// First-level category entry tile used on the mobile settings overview.
class SettingsCategoryTile extends StatelessWidget {
  const SettingsCategoryTile({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    required this.subtitle,
    this.summary,
    this.summaryHighlighted = false,
    required this.onTap,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String subtitle;
  final String? summary;
  final bool summaryHighlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final resolvedLeading =
        leading ??
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: colors.secondaryContainer.withValues(alpha: .58),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 19, color: colors.secondary),
        );

    return InkWell(
      onTap: onTap,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackSummary =
              constraints.maxWidth < 345 ||
              MediaQuery.textScalerOf(context).scale(14) > 17;
          final summaryLabel = summary == null
              ? null
              : Text(
                  summary!,
                  maxLines: stackSummary ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: summaryHighlighted
                        ? colors.onSecondaryContainer
                        : colors.onSurfaceVariant,
                    fontWeight: summaryHighlighted ? FontWeight.w600 : null,
                  ),
                );
          final Widget? summaryView = summaryLabel == null
              ? null
              : summaryHighlighted
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: summaryLabel,
                )
              : summaryLabel;
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 62),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  resolvedLeading,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: stackSummary ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        if (stackSummary && summaryView != null) ...[
                          const SizedBox(height: 3),
                          summaryView,
                        ],
                      ],
                    ),
                  ),
                  if (!stackSummary && summaryView != null) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 112),
                      child: summaryView,
                    ),
                  ],
                  const SizedBox(width: 6),
                  Icon(
                    PhosphorIconsRegular.caretRight,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
