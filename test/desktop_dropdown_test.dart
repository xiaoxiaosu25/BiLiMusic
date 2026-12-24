import 'package:bilimusic/ui/desktop_dropdown.dart';
import 'package:bilimusic/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

void main() {
  testWidgets('窄窗边缘的下拉框保留所选项和焦点，并可滚动选择', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 320);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final theme = musicTheme('paper', Brightness.light);
    final previousFocus = FocusNode();
    addTearDown(previousFocus.dispose);
    int? selection;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: TextButton(
                  focusNode: previousFocus,
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('上一个控件'),
                ),
              ),
              Positioned(
                right: 4,
                bottom: 4,
                width: 230,
                child: DesktopDropdownFormField<int>(
                  key: const ValueKey('dropdown'),
                  initialValue: 13,
                  decoration: const InputDecoration(labelText: '音质'),
                  items: [
                    for (var index = 0; index < 32; index++)
                      DropdownMenuItem(
                        value: index,
                        enabled: index != 14,
                        child: Text(
                          '音轨 ${index.toString().padLeft(2, '0')} · 可用格式',
                        ),
                      ),
                  ],
                  onChanged: (value) => selection = value,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(previousFocus.hasPrimaryFocus, isTrue);
    final trigger = find.byKey(const ValueKey('dropdown'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(trigger));
    await tester.pump();
    MouseCursor? cursor() =>
        tester.binding.mouseTracker.debugDeviceActiveCursor(1);
    expect(cursor(), SystemMouseCursors.click);
    await mouse.down(tester.getCenter(trigger));
    await mouse.up();
    await tester.pumpAndSettle();

    final scroll = find.byType(Scrollbar);
    final bounds = tester.getRect(scroll);
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.top, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(390));
    expect(bounds.bottom, lessThanOrEqualTo(320));
    Finder option(int value) => find.byWidgetPredicate(
      (widget) => widget is DropdownMenuItem<int> && widget.value == value,
    );
    Finder check(int value) => find.descendant(
      of: option(value),
      matching: find.byIcon(PhosphorIconsBold.check),
    );
    Finder ring(int value) => find.descendant(
      of: option(value),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).border ==
                Border.all(color: theme.colorScheme.secondary),
      ),
    );
    expect(check(13), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(ring(13), findsNothing);
    expect(ring(15), findsOneWidget);
    expect(check(13), findsOneWidget);

    await mouse.moveTo(tester.getCenter(option(14)));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.basic);
    await mouse.moveTo(tester.getCenter(option(15)));
    await tester.pump();
    expect(cursor(), SystemMouseCursors.click);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(scroll, findsNothing);
    expect(selection, isNull);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<DesktopDropdownFormField<int>>(),
      isNotNull,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: scroll,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(option(31));
    await tester.pumpAndSettle();
    expect(selection, 31);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(check(31), findsOneWidget);
    expect(tester.takeException(), isNull);
    await mouse.removePointer();
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
}
