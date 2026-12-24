import 'package:bilimusic/ui/desktop_menu.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:bilimusic/ui/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

void main() {
  testWidgets('菜单项区分指针、键盘焦点和勾选，关闭后回到入口', (tester) async {
    final before = FocusNode();
    addTearDown(before.dispose);
    final theme = musicTheme('paper', Brightness.dark);
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  focusNode: before,
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('上一个控件'),
                ),
                DesktopPopupMenuButton<String>(
                  tooltip: '打开菜单',
                  onSelected: (value) => selected = value,
                  itemBuilder: (_) => const [
                    PopupMenuItem(enabled: false, child: Text('不可用')),
                    CheckedPopupMenuItem(
                      value: 'first',
                      checked: true,
                      child: Text('当前模式'),
                    ),
                    PopupMenuItem(value: 'second', child: Text('另一模式')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(before.hasPrimaryFocus, isTrue);
    final trigger = find.byTooltip('打开菜单');
    final triggerFocus = tester
        .widget<IconButton>(find.byType(IconButton))
        .focusNode!;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(trigger));
    await tester.pump();
    MouseCursor? cursor() =>
        tester.binding.mouseTracker.debugDeviceActiveCursor(1);
    expect(cursor(), SystemMouseCursors.click);
    await mouse.down(tester.getCenter(trigger));
    await mouse.up();
    await tester.pumpAndSettle();

    final disabled = find.text('不可用');
    final checked = find.text('当前模式');
    final other = find.text('另一模式');
    expect(
      tester.getTopLeft(disabled).dy,
      greaterThan(tester.getBottomLeft(trigger).dy),
    );
    await mouse.moveTo(tester.getCenter(disabled));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.basic);
    await mouse.moveTo(tester.getCenter(other));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.click);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    Finder ringFor(Finder item) => find.ancestor(
      of: item,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.position == DecorationPosition.foreground &&
            (widget.decoration as BoxDecoration).border ==
                Border.all(color: theme.colorScheme.secondary),
      ),
    );
    expect(ringFor(checked), findsOneWidget);
    expect(ringFor(other), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(ringFor(checked), findsNothing);
    expect(ringFor(other), findsOneWidget);
    expect(
      tester
          .widget<CheckedPopupMenuItem<String>>(
            find.byType(CheckedPopupMenuItem<String>),
          )
          .checked,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(triggerFocus.hasPrimaryFocus, isTrue);
    expect(selected, isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(selected, 'second');
    expect(triggerFocus.hasPrimaryFocus, isTrue);
    await mouse.removePointer();
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('歌曲主区、分 P、收藏和拖拽柄各自响应鼠标', (tester) async {
    var played = 0;
    var openedParts = 0;
    var favorited = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme('paper', Brightness.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 720,
              height: 68,
              child: TrackRow(
                title: '歌曲标题',
                index: 0,
                searchResult: true,
                onPlay: () => played++,
                onParts: () => openedParts++,
                onFavorite: () => favorited++,
                trailing: const MouseRegion(
                  key: ValueKey('drag'),
                  cursor: SystemMouseCursors.grab,
                  child: SizedBox(width: 28, height: 36),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final row = tester.getRect(find.byType(TrackRow));
    final blank = Offset(row.left + 280, row.top + 4);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: blank);
    await tester.pump();
    MouseCursor? cursor() =>
        tester.binding.mouseTracker.debugDeviceActiveCursor(1);
    expect(cursor(), SystemMouseCursors.click);
    expect(find.byIcon(PhosphorIconsFill.play), findsOneWidget);
    await mouse.down(blank);
    await mouse.up();
    await tester.pump();
    expect(played, 1);

    final parts = tester.getCenter(find.text('分 P'));
    await mouse.moveTo(parts);
    await tester.pump();
    expect(cursor(), SystemMouseCursors.click);
    expect(find.byIcon(PhosphorIconsFill.play), findsNothing);
    await mouse.down(parts);
    await mouse.up();
    await tester.tap(find.byTooltip('收藏歌曲'));
    expect(played, 1);
    expect(openedParts, 1);
    expect(favorited, 1);

    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('drag'))));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.grab);
    expect(find.byIcon(PhosphorIconsFill.play), findsNothing);
    await mouse.removePointer();
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('键盘描边与当前播放标记独立，禁用主区使用箭头', (tester) async {
    var played = 0;
    final theme = musicTheme('paper', Brightness.light);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Column(
            children: [
              TrackRow(
                key: const ValueKey('current'),
                title: '当前歌曲',
                index: 0,
                selected: true,
                playing: true,
                onPlay: () {},
                onFavorite: () {},
              ),
              TrackRow(
                key: const ValueKey('target'),
                title: '键盘定位',
                keyboardTarget: true,
                autofocus: true,
                onPlay: () => played++,
                onFavorite: () {},
              ),
              const TrackRow(title: '禁用歌曲', key: ValueKey('disabled')),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final target = find.byKey(const ValueKey('target'));
    final current = find.byKey(const ValueKey('current'));
    expect(
      find.descendant(
        of: current,
        matching: find.byIcon(PhosphorIconsRegular.equalizer),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: target,
        matching: find.byIcon(PhosphorIconsRegular.equalizer),
      ),
      findsNothing,
    );
    final outline = tester.widget<DecoratedBox>(
      find.descendant(
        of: target,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.position == DecorationPosition.foreground,
        ),
      ),
    );
    expect(
      ((outline.decoration as BoxDecoration).border as Border).top.color,
      theme.colorScheme.secondary,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(played, 2);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    Material surface(Finder row) => tester.widget<Material>(
      find.descendant(of: row, matching: find.byType(Material)).first,
    );
    await mouse.addPointer(location: tester.getCenter(target));
    await tester.pump();
    expect(
      surface(target).color,
      theme.colorScheme.onSurface.withValues(alpha: .05),
    );
    await mouse.moveTo(tester.getCenter(current));
    await tester.pump();
    expect(surface(target).color, Colors.transparent);
    expect(surface(current).color, theme.colorScheme.secondaryContainer);
    await mouse.down(tester.getCenter(current));
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      surface(current).color,
      Color.alphaBlend(
        theme.colorScheme.onSurface.withValues(alpha: .10),
        theme.colorScheme.secondaryContainer,
      ),
    );
    await mouse.up();
    await tester.pump();
    expect(surface(current).color, theme.colorScheme.secondaryContainer);

    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('disabled'))),
    );
    await tester.pump();
    expect(
      tester.binding.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.basic,
    );
    await mouse.removePointer();
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('按住歌曲行时禁用播放会取消本次操作', (tester) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    var played = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (context, canPlay, _) =>
                TrackRow(title: '歌曲', onPlay: canPlay ? () => played++ : null),
          ),
        ),
      ),
    );
    final title = find.text('歌曲');
    final press = await tester.startGesture(
      tester.getCenter(title),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 120));
    enabled.value = false;
    await tester.pump();
    await press.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(played, 0);

    enabled.value = true;
    await tester.pump();
    await tester.tap(title);
    expect(played, 1);
  });
}
