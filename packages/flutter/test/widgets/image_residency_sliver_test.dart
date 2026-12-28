// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/src/painting/image_residency.dart';
import 'package:flutter/src/widgets/image_residency_scope.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Image residency checks retained rows and restores returning leases in order', (
    WidgetTester tester,
  ) async {
    final ImageResidencyBridge original = ImageResidencyBridge.instance;
    final bridge = _Bridge();
    ImageResidencyBridge.instance = bridge;
    addTearDown(() => ImageResidencyBridge.instance = original);
    final ui.Image image = (await tester.runAsync<ui.Image>(() => createTestImage()))!;
    addTearDown(image.dispose);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final retain = ValueNotifier<bool>(true);
    addTearDown(retain.dispose);

    final page = ImageVisibility();
    addTearDown(page.dispose);
    final ImageResidencyBinding binding = ImageResidencyBinding.forView(
      tester.view.viewId,
    ).withVisibility(page);

    Widget list(List<int> rows) {
      return ImageResidencyScope(
        binding: binding,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              height: 200,
              child: ListView(
                controller: controller,
                padding: EdgeInsets.zero,
                itemExtent: 100,
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: false,
                addSemanticIndexes: false,
                children: <Widget>[
                  for (final id in rows)
                    ValueListenableBuilder<bool>(
                      key: ValueKey<int>(id),
                      valueListenable: retain,
                      builder: (BuildContext context, bool value, Widget? child) {
                        return KeepAlive(keepAlive: value, child: child!);
                      },
                      child: _Row(image: image),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Future<void> jumpTo(int first) async {
      bridge.batches.clear();
      controller.jumpTo(first * 100.0);
      await tester.pump();
      expect(bridge.kept, unorderedEquals(<int>[first, first + 1]));
    }

    // Two rows per viewport, all sharing the same image but with independent leases.
    final rows = List<int>.generate(128, (int i) => i);
    await tester.pumpWidget(list(rows));
    final RenderImage first = tester.renderObject(find.byKey(const ValueKey<int>(0)));
    final data = first.parentData! as _CountingParentData;
    for (var i = 2; i < rows.length; i += 2) {
      await jumpTo(i);
    }
    expect(bridge.acquired, rows.length);
    expect(data.keptAlive, isTrue);

    // 3.47.9-dev: a scroll without a rebuild must not recheck a row that
    // left the viewport many layouts ago. Garbage collection reads keepAlive,
    // not the keptAlive getter used by the residency visibility check.
    data.reads = 0;
    await jumpTo(124);
    // Verbose logs must still include the complete shown and hidden counts.
    expect(data.reads, kImageResidencyLogEnabled ? 1 : 0);
    for (var i = 0; i < 2; i++) {
      await jumpTo(0);
      expect(bridge.batches, <String>['keep 0,keep 1', 'release 124,release 125']);
      await jumpTo(124);
      expect(bridge.batches, <String>['keep 124,keep 125', 'release 0,release 1']);
    }
    expect(bridge.acquired, rows.length);

    // Revalidate a hidden page before its next layout without waking old rows.
    page.setMayBeVisible(false, invalidateLayoutOnHide: true);
    await tester.pump();
    expect(bridge.kept, isEmpty);
    page.setMayBeVisible(true);
    expect(bridge.kept, unorderedEquals(<int>[124, 125]));
    await tester.pump();
    expect(bridge.acquired, rows.length);

    // Swap the first two keys and remove two offscreen rows. The lease order
    // still follows registration, even when the layout order is reversed.
    await tester.pumpWidget(list(<int>[1, 0, ...rows.getRange(2, 126)]));
    expect(bridge.disposed, unorderedEquals(<int>[126, 127]));
    await jumpTo(0);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey<int>(1))).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey<int>(0))).dy),
    );
    expect(bridge.batches, <String>['keep 0,keep 1', 'release 124,release 125']);
    // Exercise the indexed path again after the rebuild's conservative pass.
    await jumpTo(124);
    expect(bridge.batches, <String>['keep 124,keep 125', 'release 0,release 1']);
    await jumpTo(0);
    expect(bridge.batches, <String>['keep 0,keep 1', 'release 124,release 125']);
    expect(bridge.acquired, rows.length);

    // Drop retention without rebuilding the list. Only the two visible leases
    // survive. The next scroll must dispose them and acquire fresh leases.
    retain.value = false;
    await tester.pump();
    expect(bridge.disposed, hasLength(rows.length - 2));
    expect(bridge.kept, unorderedEquals(<int>[0, 1]));
    controller.jumpTo(200);
    await tester.pump();
    expect(bridge.disposed, unorderedEquals(rows));
    expect(bridge.kept, unorderedEquals(<int>[128, 129]));

    // 3.47.9-dev: enabling the bridge inserts a scope into the default view.
    // Unmount that view while leak tracking and the test bridge are still active.
    await tester.pumpWidget(const ViewCollection(views: <Widget>[]), wrapWithView: false);
    expect(bridge.kept, isEmpty);
    expect(bridge.disposed, unorderedEquals(<int>[...rows, 128, 129]));
  });
}

class _Row extends RawImage {
  const _Row({required super.image});

  @override
  RenderImage createRenderObject(BuildContext context) {
    return super.createRenderObject(context)..parentData = _CountingParentData();
  }
}

class _CountingParentData extends SliverMultiBoxAdaptorParentData {
  int reads = 0;

  @override
  bool get keptAlive {
    reads++;
    return super.keptAlive;
  }
}

class _Lease implements ImageResidencyLease {
  _Lease(this.id);
  final int id;
}

class _Bridge implements ImageResidencyBridge {
  int acquired = 0;
  final Set<int> kept = <int>{};
  final List<int> disposed = <int>[];
  final List<String> batches = <String>[];

  @override
  bool get enabled => true;

  @override
  ImageResidencyLease acquire(ui.Image image, {required bool initialKeep, int viewId = -1}) {
    final lease = _Lease(acquired++);
    if (initialKeep) {
      kept.add(lease.id);
    }
    return lease;
  }

  @override
  void dispose(ImageResidencyLease lease) {
    final int id = (lease as _Lease).id;
    kept.remove(id);
    disposed.add(id);
  }

  @override
  bool applyChanges(List<LeaseChange> changes) {
    final batch = <String>[];
    for (final change in changes) {
      final lease = change.lease as _Lease;
      batch.add('${change.kind.name} ${lease.id}');
      switch (change.kind) {
        case LeaseChangeKind.keep:
          kept.add(lease.id);
        case LeaseChangeKind.release:
          kept.remove(lease.id);
        case LeaseChangeKind.remove:
          dispose(lease);
      }
    }
    batches.add(batch.join(','));
    return true;
  }
}
