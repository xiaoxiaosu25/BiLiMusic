import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

// Desktop values follow slowtune's src/styles/tokens.css.
const desktopMotion = Duration(milliseconds: 200);
const desktopOverlayMotion = Duration(milliseconds: 320);
const desktopEnter = Cubic(.2, .8, .2, 1);
const musicFontFamily = 'BiLiMusic Latin';

bool get isDesktopPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => true,
  _ => false,
};

void mobileHapticSelection() {
  if (!isDesktopPlatform) HapticFeedback.selectionClick();
}

void mobileHapticLight() {
  if (!isDesktopPlatform) HapticFeedback.lightImpact();
}

bool isCompactScreen(BuildContext context) =>
    MediaQuery.sizeOf(context).width <= 760;

double touchControlSize(
  BuildContext context, {
  double desktop = 36,
  double mobile = 48,
}) => isCompactScreen(context) ? mobile : desktop;

class MusicPageInsets extends InheritedWidget {
  const MusicPageInsets({
    super.key,
    required this.top,
    required this.scrollbarGutter,
    required super.child,
  });

  final double top;
  final double scrollbarGutter;

  static ({double top, double scrollbarGutter}) of(BuildContext context) {
    final inherited = context
        .dependOnInheritedWidgetOfExactType<MusicPageInsets>();
    return (
      top: inherited?.top ?? 0.0,
      scrollbarGutter: inherited?.scrollbarGutter ?? 14.0,
    );
  }

  @override
  bool updateShouldNotify(MusicPageInsets oldWidget) =>
      top != oldWidget.top || scrollbarGutter != oldWidget.scrollbarGutter;
}

extension DesktopColors on BuildContext {
  Color get musicBackground => Theme.of(this).scaffoldBackgroundColor;
  Color get musicSidebar =>
      Color.lerp(musicBackground, Theme.of(this).colorScheme.surface, .2)!;
  Color get musicSelected => Theme.of(this).colorScheme.secondaryContainer;
  Color get musicSoftSurface =>
      Color.lerp(musicBackground, Theme.of(this).colorScheme.surface, .65)!;
  Color get musicRaised {
    final colors = Theme.of(this).colorScheme;
    return Color.lerp(colors.surface, colors.onSurface, .1)!;
  }
}

extension DesktopControlColors on ColorScheme {
  Color get musicHover => onSurface.withValues(alpha: .05);

  Color? musicControlFill({
    bool selected = false,
    bool hovered = false,
    bool pressed = false,
    Color? background,
    bool filledCircle = false,
  }) {
    final base = selected ? secondaryContainer : background;
    if (!pressed && (!hovered || selected)) return base;

    final feedback = pressed
        ? (filledCircle ? onPrimary : onSurface).withValues(
            alpha: filledCircle ? .20 : .10,
          )
        : filledCircle
        ? onPrimary.withValues(alpha: .11)
        : musicHover;
    return base == null ? feedback : Color.alphaBlend(feedback, base);
  }
}

ButtonStyle desktopIconStyle({double size = 36}) => IconButton.styleFrom(
  minimumSize: Size.square(size),
  maximumSize: Size.square(size),
  padding: EdgeInsets.zero,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

ThemeData desktopMenuTheme(BuildContext context) {
  final theme = Theme.of(context);
  final ink = theme.colorScheme.onSurface;
  return theme.copyWith(
    hoverColor: ink.withValues(alpha: .08),
    focusColor: Colors.transparent,
    highlightColor: ink.withValues(alpha: .13),
  );
}

ButtonStyle desktopButtonStyle(BuildContext context, {bool filled = false}) {
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  const padding = EdgeInsets.symmetric(horizontal: 12);
  final minSize = Size(touchControlSize(context), touchControlSize(context));
  return filled
      ? FilledButton.styleFrom(
          minimumSize: minSize,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: padding,
          shape: shape,
        )
      : TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          minimumSize: minSize,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: padding,
          shape: shape,
        );
}

ButtonStyle desktopOutlineStyle(BuildContext context) {
  final minSize = Size(touchControlSize(context), touchControlSize(context));
  return OutlinedButton.styleFrom(
    foregroundColor: Theme.of(context).colorScheme.onSurface,
    backgroundColor: context.musicSoftSurface,
    minimumSize: minSize,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  );
}

/// Unified capsule button style for compact mobile action bars and pickers.
ButtonStyle mobilePillButtonStyle(
  BuildContext context, {
  bool filled = false,
  double height = 48,
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(horizontal: 16),
}) {
  final colors = Theme.of(context).colorScheme;
  const shape = StadiumBorder();
  final minSize = Size(0, height);
  return filled
      ? FilledButton.styleFrom(
          minimumSize: minSize,
          padding: padding,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: shape,
        )
      : OutlinedButton.styleFrom(
          foregroundColor: colors.onSurface,
          backgroundColor: context.musicSoftSurface,
          minimumSize: minSize,
          padding: padding,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          side: BorderSide(color: colors.outlineVariant),
          shape: shape,
        );
}

/// Unified circular icon button style for compact mobile toolbars.
ButtonStyle mobileCircleIconStyle(
  BuildContext context, {
  double size = 48,
  bool selected = false,
}) {
  final colors = Theme.of(context).colorScheme;
  return IconButton.styleFrom(
    minimumSize: Size.square(size),
    maximumSize: Size.square(size),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const CircleBorder(),
    backgroundColor: selected
        ? colors.secondaryContainer
        : context.musicSoftSurface,
    foregroundColor: selected ? colors.secondary : colors.onSurface,
    side: BorderSide(
      color: selected
          ? colors.secondary.withValues(alpha: .4)
          : colors.outlineVariant,
    ),
  );
}

ButtonStyle? compactTouchButtonStyle(BuildContext context) =>
    isCompactScreen(context)
    ? const ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(48, 48)),
        tapTargetSize: MaterialTapTargetSize.padded,
      )
    : null;

ButtonStyle desktopSelectionStyle(
  BuildContext context, {
  required bool selected,
}) {
  final colors = Theme.of(context).colorScheme;
  return desktopControlFeedback(
    context,
    desktopButtonStyle(context),
    selected: selected,
  ).copyWith(
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return null;
      return selected ? colors.secondary : colors.onSurfaceVariant;
    }),
  );
}

ButtonStyle desktopControlFeedback(
  BuildContext context,
  ButtonStyle style, {
  bool selected = false,
  bool filledCircle = false,
  bool fillOnInteraction = true,
}) {
  final colors = Theme.of(context).colorScheme;
  final useDesktopFeedback = isDesktopPlatform;
  return style.copyWith(
    overlayColor: useDesktopFeedback || !fillOnInteraction
        ? const WidgetStatePropertyAll(Colors.transparent)
        : null,
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      final background = style.backgroundColor?.resolve(states);
      if (states.contains(WidgetState.disabled)) return background;
      return colors.musicControlFill(
        background: background,
        selected: selected,
        hovered: fillOnInteraction && states.contains(WidgetState.hovered),
        pressed:
            useDesktopFeedback &&
            fillOnInteraction &&
            states.contains(WidgetState.pressed),
        filledCircle: filledCircle,
      );
    }),
    backgroundBuilder: (_, states, child) => _desktopControlFocus(
      states,
      child,
      color: filledCircle ? colors.onPrimary : colors.secondary,
      circle: filledCircle,
    ),
  );
}

Widget _desktopControlFocus(
  Set<WidgetState> states,
  Widget? child, {
  required Color color,
  required bool circle,
}) {
  final content = child ?? const SizedBox.shrink();
  if (!states.contains(WidgetState.focused) ||
      states.contains(WidgetState.disabled)) {
    return content;
  }
  return Stack(
    fit: StackFit.passthrough,
    children: [
      content,
      Positioned.fill(
        left: 2,
        top: 2,
        right: 2,
        bottom: 2,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: color),
              shape: circle ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: circle ? null : BorderRadius.circular(6),
            ),
          ),
        ),
      ),
    ],
  );
}

class MusicPalette {
  const MusicPalette(
    this.id,
    this.name,
    this.lightPrimary,
    this.lightAccent,
    this.darkPrimary,
  );
  final String id;
  final String name;
  final Color lightPrimary;
  final Color lightAccent;
  final Color darkPrimary;
}

const musicPalettes = [
  MusicPalette(
    'paper',
    '暖纸炭黑',
    Color(0xFF252720),
    Color(0xFFAC3E27),
    Color(0xFFF2ECE1),
  ),
  MusicPalette(
    'mint',
    '经典薄荷',
    Color(0xFF31C27C),
    Color(0xFF126D46),
    Color(0xFF43D99A),
  ),
  MusicPalette(
    'ocean',
    '晴樱粉',
    Color(0xFFFF6699),
    Color(0xFFB62758),
    Color(0xFFFF80AB),
  ),
  MusicPalette(
    'plum',
    '珊瑚红',
    Color(0xFFFA233B),
    Color(0xFFBE263C),
    Color(0xFFFF6377),
  ),
];
ThemeData musicTheme(String paletteId, Brightness brightness) {
  final desktop = isDesktopPlatform;
  final minTouch = desktop ? 44.0 : 48.0;
  final desktopCursor = desktop ? WidgetStateMouseCursor.clickable : null;
  final palette = musicPalettes.firstWhere(
    (p) => p.id == paletteId,
    orElse: () => musicPalettes.first,
  );
  final dark = brightness == Brightness.dark;
  final background = dark ? const Color(0xFF1B1916) : const Color(0xFFF3F0E9);
  final surface = dark ? const Color(0xFF27231F) : const Color(0xFFFFFCF7);
  final text = dark ? const Color(0xFFF2ECE1) : const Color(0xFF252720);
  final muted = dark ? const Color(0xFFB9AEA0) : const Color(0xFF6D6B60);
  final primary = dark ? palette.darkPrimary : palette.lightPrimary;
  final accent = dark
      ? switch (palette.id) {
          'paper' => const Color(0xFFEEA086),
          'plum' => const Color(0xFFFF7385),
          _ => palette.darkPrimary,
        }
      : palette.lightAccent;
  final border = dark ? const Color(0xFF443C32) : const Color(0xFFDCD6C9);
  final softSurface = Color.lerp(background, surface, .65)!;
  final trackThumb = Color.lerp(surface, muted, .65)!;
  final scheme =
      ColorScheme.fromSeed(seedColor: primary, brightness: brightness).copyWith(
        primary: primary,
        onPrimary: palette.id == 'paper' ? surface : const Color(0xFF151515),
        secondary: accent,
        secondaryContainer: palette.id == 'paper'
            ? dark
                  ? const Color(0xFF3E2B23)
                  : const Color(0xFFF1E0D6)
            : Color.lerp(surface, accent, dark ? .14 : .10),
        surface: surface,
        onSurface: text,
        onSurfaceVariant: muted,
        outline: border,
        outlineVariant: Color.lerp(background, border, .55),
      );
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    fontFamily: musicFontFamily,
    fontFamilyFallback: defaultTargetPlatform == TargetPlatform.windows
        ? const ['Microsoft YaHei', 'Malgun Gothic']
        : null,
    visualDensity: VisualDensity.standard,
  );
  final typography = base.textTheme;
  final tileShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(10),
  );
  final disclosureShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
    side: BorderSide(color: scheme.outlineVariant),
  );
  return base.copyWith(
    hoverColor: text.withValues(alpha: .05),
    highlightColor: text.withValues(alpha: .09),
    focusColor: scheme.secondary.withValues(alpha: .08),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      },
    ),
    textTheme: typography.copyWith(
      headlineMedium: typography.headlineMedium!.copyWith(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        height: 1.4,
        letterSpacing: 0,
        color: text,
      ),
      titleLarge: typography.titleLarge!.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: 1.4,
        letterSpacing: 0,
        color: text,
      ),
      titleMedium: typography.titleMedium!.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.5,
        letterSpacing: 0,
        color: text,
      ),
      bodyLarge: typography.bodyLarge!.copyWith(
        fontSize: 15,
        height: 1.6,
        letterSpacing: 0,
        color: text,
      ),
      bodyMedium: typography.bodyMedium!.copyWith(
        fontSize: 13,
        height: 1.6,
        letterSpacing: 0,
        color: text,
      ),
      bodySmall: typography.bodySmall!.copyWith(
        fontSize: 12,
        height: 1.5,
        letterSpacing: 0,
        color: muted,
      ),
      labelLarge: typography.labelLarge!.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        height: 1.6,
        letterSpacing: 0,
        color: text,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.secondary, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: Size(48, minTouch),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ).copyWith(mouseCursor: desktopCursor),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        minimumSize: Size(48, minTouch),
        side: BorderSide(color: scheme.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ).copyWith(mouseCursor: desktopCursor),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: desktop ? null : Size(48, minTouch),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ).copyWith(mouseCursor: desktopCursor),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        mouseCursor: desktopCursor,
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
        backgroundColor: WidgetStateProperty.fromMap({
          WidgetState.selected: scheme.secondaryContainer,
          WidgetState.any: softSurface,
        }),
        foregroundColor: WidgetStateProperty.fromMap({
          WidgetState.selected: scheme.secondary,
          WidgetState.any: muted,
        }),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: Size(minTouch, minTouch),
        foregroundColor: muted,
      ).copyWith(mouseCursor: desktopCursor),
    ),
    listTileTheme: ListTileThemeData(
      shape: tileShape,
      selectedTileColor: scheme.secondaryContainer,
      selectedColor: scheme.secondary,
      iconColor: muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      horizontalTitleGap: 14,
      minVerticalPadding: 8,
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: disclosureShape,
      collapsedShape: disclosureShape,
      backgroundColor: Color.lerp(background, surface, .45),
      collapsedBackgroundColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      childrenPadding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
      iconColor: muted,
      collapsedIconColor: muted,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: softSurface,
      selectedColor: scheme.secondaryContainer,
      disabledColor: Color.lerp(background, surface, .35),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      labelPadding: const EdgeInsets.symmetric(horizontal: 3),
      shape: const StadiumBorder(),
      side: _StateBorderSide(
        normal: BorderSide(color: scheme.outlineVariant),
        selected: BorderSide(color: scheme.secondary.withValues(alpha: .42)),
        disabled: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: .5),
        ),
      ),
      labelStyle: typography.labelLarge!.copyWith(color: muted),
      secondaryLabelStyle: typography.labelLarge!.copyWith(
        color: scheme.secondary,
        fontWeight: FontWeight.w600,
      ),
      checkmarkColor: scheme.secondary,
      showCheckmark: false,
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      side: BorderSide(color: scheme.onSurfaceVariant, width: 1.5),
      fillColor: WidgetStateProperty.fromMap({
        WidgetState.disabled: null,
        WidgetState.selected: scheme.secondary,
        WidgetState.any: Colors.transparent,
      }),
      checkColor: WidgetStatePropertyAll(
        dark ? const Color(0xFF151515) : Colors.white,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.fromMap({
        WidgetState.disabled: null,
        WidgetState.selected: dark ? const Color(0xFF151515) : Colors.white,
        WidgetState.any: muted,
      }),
      trackColor: WidgetStateProperty.fromMap({
        WidgetState.disabled: null,
        WidgetState.selected: scheme.secondary,
        WidgetState.any: softSurface,
      }),
      trackOutlineColor: WidgetStateProperty.fromMap({
        WidgetState.selected: Colors.transparent,
        WidgetState.any: scheme.outlineVariant,
      }),
    ),
    scrollbarTheme: ScrollbarThemeData(
      interactive: true,
      thickness: const WidgetStateProperty.fromMap({
        WidgetState.hovered: 6.0,
        WidgetState.dragged: 6.0,
        WidgetState.any: 4.0,
      }),
      radius: const Radius.circular(999),
      minThumbLength: 36,
      crossAxisMargin: 2,
      mainAxisMargin: 6,
      trackVisibility: const WidgetStatePropertyAll(false),
      trackColor: const WidgetStatePropertyAll(Colors.transparent),
      trackBorderColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbColor: WidgetStateProperty.fromMap({
        WidgetState.dragged: Color.lerp(trackThumb, text, .20)!,
        WidgetState.hovered: trackThumb.withValues(alpha: dark ? .56 : .64),
        WidgetState.any: trackThumb.withValues(alpha: dark ? .30 : .36),
      }),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surface,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      mouseCursor: desktopCursor,
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: scheme.secondary,
      inactiveTrackColor: scheme.outlineVariant,
      trackHeight: 4,
      thumbColor: scheme.secondary,
      overlayColor: scheme.secondary.withValues(alpha: 0.1),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: text,
      contentTextStyle: TextStyle(color: surface),
      actionTextColor: dark ? palette.lightAccent : const Color(0xFFFFD8C5),
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 500),
    ),
    splashFactory: desktop ? NoSplash.splashFactory : base.splashFactory,
  );
}

class _StateBorderSide extends WidgetStateBorderSide {
  const _StateBorderSide({
    required this.normal,
    required this.selected,
    required this.disabled,
  });

  final BorderSide normal;
  final BorderSide selected;
  final BorderSide disabled;

  @override
  BorderSide? resolve(Set<WidgetState> states) {
    if (states.contains(WidgetState.disabled)) return disabled;
    if (states.contains(WidgetState.selected)) return selected;
    return normal;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _StateBorderSide &&
          other.normal == normal &&
          other.selected == selected &&
          other.disabled == disabled;

  @override
  int get hashCode => Object.hash(normal, selected, disabled);
}
