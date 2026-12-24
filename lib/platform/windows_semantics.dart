import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

/// Keeps the Windows AX update in the framework's actual traversal tree.
/// Flutter 3.50 can send dirty nodes omitted from that tree; the native bridge
/// then chooses an unrelated first root and rejects every subsequent delta.
class WindowsClientBinding extends WidgetsFlutterBinding {
  String? semanticsTracePath;
  int _traceSequence = 0;
  final _graph = SemanticsTraversalGraph<VoidCallback>();
  List<SemanticsNode> _roots = [];

  @override
  void initInstances() {
    super.initInstances();
    addSemanticsEnabledListener(() {
      if (!semanticsEnabled) {
        _graph.reset();
        _roots = [];
      }
    });
  }

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() {
    final delegate = super.createSemanticsUpdateBuilder();
    final roots = <SemanticsNode>[
      for (final view in renderViews)
        ?view.owner?.semanticsOwner?.rootSemanticsNode,
    ];
    if (roots.length != _roots.length ||
        roots.asMap().entries.any(
          (entry) => !identical(entry.value, _roots[entry.key]),
        )) {
      _graph.reset();
      _roots = roots;
    }
    return _WindowsSemanticsBuilder(
      delegate,
      _graph,
      () {
        final nodes = <Map<String, Object?>>[];
        final attached = <int>{};
        final tracing = semanticsTracePath != null && _traceSequence < 80;
        void visit(SemanticsNode node) {
          attached.add(node.id);
          final children = <int>[];
          node.visitChildren((child) {
            if (tracing) children.add(child.id);
            visit(child);
            return true;
          });
          if (tracing) {
            nodes.add({
              'id': node.id,
              'children': children,
              'merged': node.isMergedIntoParent,
              'mergeDescendants': node.mergeAllDescendantsIntoThisNode,
            });
          }
        }

        roots.forEach(visit);
        return (
          roots: roots.map((node) => node.id).toSet(),
          attached: attached,
          tree: nodes,
        );
      },
      (updates, tree, forwarded) {
        // The optional isolated trace contains structural facts only.
        if (semanticsTracePath == null || ++_traceSequence > 80) return;
        File(semanticsTracePath!).writeAsStringSync(
          '${jsonEncode({'sequence': _traceSequence, 'roots': roots.map((node) => node.id).toList(), 'updates': updates, 'tree': tree, 'forwarded': forwarded})}\n',
          mode: FileMode.append,
        );
        stderr.writeln(
          '[semantics-trace] $_traceSequence ${updates.map((n) => n['id']).join(',')}',
        );
      },
    );
  }
}

/// Retains payloads for attached nodes omitted from traversal. If they become
/// reachable later, their full payload is sent even when it is no longer dirty.
/// Detached nodes and an old semantics owner are released immediately.
class SemanticsTraversalGraph<T> {
  final _payloads = <int, T>{};
  final _children = <int, List<int>>{};
  Set<int> _delivered = {};

  void reset() {
    _payloads.clear();
    _children.clear();
    _delivered.clear();
  }

  List<int> update(
    Map<int, T> pending,
    Map<int, List<int>> children, {
    required Set<int> roots,
    required Set<int> attached,
  }) {
    _payloads.addAll(pending);
    _children.addAll(children);
    _payloads.removeWhere((id, _) => !attached.contains(id));
    _children.removeWhere((id, _) => !attached.contains(id));
    final reachable = <int>{};
    void visit(int id) {
      if (!attached.contains(id) || !reachable.add(id)) return;
      for (final child in _children[id] ?? <int>[]) {
        visit(child);
      }
    }

    roots.forEach(visit);
    final send = {
      ...pending.keys.where(reachable.contains),
      ...reachable.difference(_delivered),
    }.where(_payloads.containsKey).toList();
    _delivered = reachable;
    return send;
  }

  T payload(int id) => _payloads[id] as T;
}

typedef _TreeSnapshot = ({
  Set<int> roots,
  Set<int> attached,
  List<Map<String, Object?>> tree,
});

class _WindowsSemanticsBuilder implements ui.SemanticsUpdateBuilder {
  _WindowsSemanticsBuilder(
    this.delegate,
    this.graph,
    this.snapshot,
    this.record,
  );
  final ui.SemanticsUpdateBuilder delegate;
  final SemanticsTraversalGraph<VoidCallback> graph;
  final _TreeSnapshot Function() snapshot;
  final void Function(
    List<Map<String, Object?>>,
    List<Map<String, Object?>>,
    List<int>,
  )
  record;
  final updates = <Map<String, Object?>>[];
  final pending = <int, VoidCallback>{};

  @override
  void updateNode({
    required int id,
    required ui.SemanticsFlags flags,
    required int actions,
    required int maxValueLength,
    required int currentValueLength,
    required int textSelectionBase,
    required int textSelectionExtent,
    required int platformViewId,
    required int scrollChildren,
    required int scrollIndex,
    required int traversalParent,
    required double scrollPosition,
    required double scrollExtentMax,
    required double scrollExtentMin,
    required ui.Rect rect,
    required String identifier,
    required String label,
    required List<ui.StringAttribute> labelAttributes,
    required String value,
    required List<ui.StringAttribute> valueAttributes,
    required String increasedValue,
    required List<ui.StringAttribute> increasedValueAttributes,
    required String decreasedValue,
    required List<ui.StringAttribute> decreasedValueAttributes,
    required String hint,
    required List<ui.StringAttribute> hintAttributes,
    required String tooltip,
    required ui.TextDirection? textDirection,
    required Float64List transform,
    required Float64List hitTestTransform,
    required Int32List childrenInTraversalOrder,
    required Int32List childrenInHitTestOrder,
    required Int32List additionalActions,
    int headingLevel = 0,
    String linkUrl = '',
    ui.SemanticsRole role = ui.SemanticsRole.none,
    required List<String>? controlsNodes,
    ui.SemanticsValidationResult validationResult =
        ui.SemanticsValidationResult.none,
    ui.SemanticsHitTestBehavior hitTestBehavior =
        ui.SemanticsHitTestBehavior.defer,
    required ui.SemanticsInputType inputType,
    required ui.Locale? locale,
    required String minValue,
    required String maxValue,
  }) {
    updates.add({
      'id': id,
      'children': childrenInTraversalOrder.toList(),
      'hitChildren': childrenInHitTestOrder.toList(),
      'traversalParent': traversalParent,
    });
    pending[id] = () => delegate.updateNode(
      id: id,
      flags: flags,
      actions: actions,
      maxValueLength: maxValueLength,
      currentValueLength: currentValueLength,
      textSelectionBase: textSelectionBase,
      textSelectionExtent: textSelectionExtent,
      platformViewId: platformViewId,
      scrollChildren: scrollChildren,
      scrollIndex: scrollIndex,
      traversalParent: traversalParent,
      scrollPosition: scrollPosition,
      scrollExtentMax: scrollExtentMax,
      scrollExtentMin: scrollExtentMin,
      rect: rect,
      identifier: identifier,
      label: label,
      labelAttributes: labelAttributes,
      value: value,
      valueAttributes: valueAttributes,
      increasedValue: increasedValue,
      increasedValueAttributes: increasedValueAttributes,
      decreasedValue: decreasedValue,
      decreasedValueAttributes: decreasedValueAttributes,
      hint: hint,
      hintAttributes: hintAttributes,
      tooltip: tooltip,
      textDirection: textDirection,
      transform: transform,
      hitTestTransform: hitTestTransform,
      childrenInTraversalOrder: childrenInTraversalOrder,
      childrenInHitTestOrder: childrenInHitTestOrder,
      additionalActions: additionalActions,
      headingLevel: headingLevel,
      linkUrl: linkUrl,
      role: role,
      controlsNodes: controlsNodes,
      validationResult: validationResult,
      hitTestBehavior: hitTestBehavior,
      inputType: inputType,
      locale: locale,
      minValue: minValue,
      maxValue: maxValue,
    );
  }

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) => delegate.updateCustomAction(
    id: id,
    label: label,
    hint: hint,
    overrideId: overrideId,
  );

  @override
  ui.SemanticsUpdate build() {
    final tree = snapshot();
    final outgoing = graph.update(
      pending,
      {
        for (final node in updates)
          node['id'] as int: node['children'] as List<int>,
      },
      roots: tree.roots,
      attached: tree.attached,
    );
    record(updates, tree.tree, outgoing);
    for (final id in outgoing) {
      graph.payload(id)();
    }
    return delegate.build();
  }
}
