import 'dart:async';

import 'package:bilimusic/data/discovery_requests.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('慢任务不占用其他完成后空出的槽位，取消后停止派发', () async {
    final cancel = CancelToken();
    final started = <int>[];
    final gates = List.generate(9, (_) => Completer<void>());
    var active = 0;
    final batch = runDiscoveryReads(
      List.generate(gates.length, (index) => index),
      cancel,
      (item) async {
        started.add(item);
        expect(++active, lessThanOrEqualTo(3));
        await gates[item].future;
        active--;
      },
    );
    expect(started, [0, 1, 2]);
    gates[1].complete();
    await Future<void>.delayed(Duration.zero);
    expect(started, [0, 1, 2, 3]);
    gates[3].complete();
    await Future<void>.delayed(Duration.zero);
    expect(started, [0, 1, 2, 3, 4]);
    cancel.cancel();
    for (final i in [0, 2, 4]) {
      gates[i].complete();
    }
    await batch;
    expect(started, [0, 1, 2, 3, 4]);
    expect(active, 0);
  });

  test('取消可释放等待，即使适配器晚到', () async {
    final parent = CancelToken();
    final delayed = Completer<int>();
    late CancelToken child;
    final request = boundedDiscoveryRead(parent, const Duration(seconds: 8), (
      token,
    ) {
      child = token;
      return delayed.future;
    });
    final failed = expectLater(request, throwsA(isA<DioException>()));
    parent.cancel();
    await failed;
    expect(child.isCancelled, isTrue);
    delayed.complete(1);
  });
}
