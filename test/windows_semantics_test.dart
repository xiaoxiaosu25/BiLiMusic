import 'package:bilimusic/platform/windows_semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows 首屏只提交根可达节点，孤立节点不能变为原生根', () {
    final graph = SemanticsTraversalGraph<String>();
    expect(
      graph.update(
        {0: 'root', 1: 'content', 80: 'omitted overlay'},
        {
          0: [1],
          1: [],
          80: [],
        },
        roots: {0},
        attached: {0, 1, 80},
      ),
      [0, 1],
    );
    expect(
      graph.update(
        {80: 'dirty overlay'},
        {80: []},
        roots: {0},
        attached: {0, 1, 80},
      ),
      isEmpty,
    );
    expect(
      graph.update(
        {1: 'updated content'},
        {1: []},
        roots: {0},
        attached: {0, 1, 80},
      ),
      [1],
    );
  });

  test('未提交或已移除的子树重新挂接时补发完整节点', () {
    final graph = SemanticsTraversalGraph<String>();
    graph.update(
      {0: 'root', 1: 'content', 2: 'overlay', 3: 'overlay action'},
      {
        0: [1],
        1: [],
        2: [3],
        3: [],
      },
      roots: {0},
      attached: {0, 1, 2, 3},
    );
    expect(
      graph.update(
        {1: 'content with overlay'},
        {
          1: [2],
        },
        roots: {0},
        attached: {0, 1, 2, 3},
      ),
      [1, 2, 3],
    );
    expect(graph.payload(3), 'overlay action');
    expect(
      graph.update(
        {1: 'hidden overlay'},
        {1: []},
        roots: {0},
        attached: {0, 1, 2, 3},
      ),
      [1],
    );
    expect(
      graph.update(
        {1: 'shown overlay'},
        {
          1: [2],
        },
        roots: {0},
        attached: {0, 1, 2, 3},
      ),
      [1, 2, 3],
    );
  });

  test('关闭页面和语义 owner 重建释放旧节点，ID 重用采用新资料', () {
    final graph = SemanticsTraversalGraph<String>();
    graph.update(
      {0: 'root', 1: 'old page'},
      {
        0: [1],
        1: [],
      },
      roots: {0},
      attached: {0, 1},
    );
    expect(
      graph.update({0: 'empty root'}, {0: []}, roots: {0}, attached: {0}),
      [0],
    );
    graph.reset();
    expect(
      graph.update(
        {0: 'new root', 1: 'new page'},
        {
          0: [1],
          1: [],
        },
        roots: {0},
        attached: {0, 1},
      ),
      [0, 1],
    );
    expect(graph.payload(1), 'new page');
  });
}
