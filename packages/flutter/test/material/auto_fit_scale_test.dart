// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/src/rendering/auto_fit_scale.dart';
import 'package:flutter/src/widgets/basic.dart' show AutoFitScale;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('creates RenderAutoFitScale with correct properties', (WidgetTester tester) async {
    await tester.pumpWidget(
      const AutoFitScale(
        minScaleFactor: 0.7,
        debugLabel: 'test-page',
        child: SizedBox(height: 100, width: 100),
      ),
    );

    final RenderAutoFitScale renderObject = tester.allRenderObjects
        .whereType<RenderAutoFitScale>()
        .first;

    expect(renderObject.minScaleFactor, equals(0.7));
    expect(renderObject.debugLabel, equals('test-page'));
  });

  testWidgets('updates RenderAutoFitScale when properties change', (WidgetTester tester) async {
    await tester.pumpWidget(const AutoFitScale(debugLabel: 'page-1', child: SizedBox(height: 100)));

    await tester.pumpWidget(
      const AutoFitScale(minScaleFactor: 0.5, debugLabel: 'page-2', child: SizedBox(height: 100)),
    );

    final RenderAutoFitScale renderObject = tester.allRenderObjects
        .whereType<RenderAutoFitScale>()
        .first;

    expect(renderObject.minScaleFactor, equals(0.5));
    expect(renderObject.debugLabel, equals('page-2'));
  });

  testWidgets('does not crash with empty child', (WidgetTester tester) async {
    await tester.pumpWidget(const AutoFitScale());
    expect(tester.takeException(), isNull);
  });

  // Regression test for the epsilon-relaxed measurement pass: the child is
  // laid out with maxHeight nudged by 1e-3, and the pre-release scale
  // re-layout must not fall epsilon-short of the child's natural content
  // height (which previously caused a spurious "RenderFlex overflowed by
  // 0.00100 pixels" exception) while still detecting a real overflow.
  testWidgets('re-detects overflow after setState and reports no spurious overflow', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    RenderAutoFitScale.debugScaleOverride = true;
    addTearDown(() {
      // Safety net: runs even if an expect() above throws, so the static
      // overrides never leak into later tests in this test process.
      RenderAutoFitScale.debugScaleOverride = null;
      debugDefaultTargetPlatformOverride = null;
    });

    final Scenario8HostState state = await pumpScenario8(tester, surface: const Size(360, 640));

    final RenderAutoFitScale renderObject = tester.allRenderObjects
        .whereType<RenderAutoFitScale>()
        .first;

    // Toggle to 5 items: fits, no overflow, scaling active or not.
    state.setItemCount(5);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(renderObject.scale, equals(1.0));

    // Toggle to 6 items: real overflow (≈16px on a 360x640 surface with
    // 100px rows), scale is applied (release-only path via the test
    // override) and no spurious epsilon overflow may be reported.
    state.setItemCount(6);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(renderObject.scale, lessThan(1.0));

    // Toggle back to 3 items: the relayout notification must still reach
    // RenderAutoFitScale after the shrink so the scale returns to 1.0.
    // Keep debugScaleOverride active until after this assertion: without it
    // the debug-only path clamps scale to 1.0 regardless of detection.
    state.setItemCount(3);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(renderObject.scale, equals(1.0));

    // Reset the debug variables before the test body ends; _verifyInvariants
    // runs before addTearDown callbacks.
    RenderAutoFitScale.debugScaleOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('direct AutoFitScale -> Column keeps re-detecting growth and shrink', (
    WidgetTester tester,
  ) async {
    // Positive companion to the pinned limitation test: with no Scaffold and
    // no intermediate deflate layer, the tight constraints are relayed to the
    // root Column by object identity, so a setState-driven growth past the
    // viewport must still reach RenderAutoFitScale and apply a scale < 1.0,
    // and shrinking back must restore scale 1.0.
    RenderAutoFitScale.debugScaleOverride = true;
    addTearDown(() {
      RenderAutoFitScale.debugScaleOverride = null;
    });
    await tester.binding.setSurfaceSize(const Size(360, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final hostKey = GlobalKey<_Scenario8ColumnState>();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AutoFitScale(
          debugLabel: 'direct-column',
          child: _Scenario8Column(key: hostKey),
        ),
      ),
    );

    final RenderAutoFitScale renderObject = tester.allRenderObjects
        .whereType<RenderAutoFitScale>()
        .first;
    expect(renderObject.scale, equals(1.0));

    // Grow from 3 items (fits) to 8 items (800px > 600px viewport):
    // scale = 600 / 800 = 0.75, clamped to minScaleFactor 0.85.
    hostKey.currentState!.setItemCount(8);
    await tester.pump();
    expect(renderObject.scale, lessThan(1.0));
    expect(renderObject.scale, equals(0.85));

    // Shrink back to 3 items: notification must still reach this node.
    hostKey.currentState!.setItemCount(3);
    await tester.pump();
    expect(renderObject.scale, equals(1.0));

    // Drain any debug overflow diagnostics reported along the way.
    while (tester.takeException() != null) {}
  });

  testWidgets('does not scale a scrollable viewport when its list items overflow internally', (
    WidgetTester tester,
  ) async {
    // A ListView resolves its own vertical overflow by scrolling; local
    // Column overflows inside its items must NOT be treated as page-level
    // overflow (which would wrap the whole scrollable in a TransformLayer).
    //
    // Force the release scaling path so this test fails if the visitor ever
    // descends into the viewport: it would find the item Column overflow
    // (20px) and scale to 600/620 ≈ 0.9677 instead of staying at 1.0.
    RenderAutoFitScale.debugScaleOverride = true;
    addTearDown(() {
      RenderAutoFitScale.debugScaleOverride = null;
    });
    await tester.binding.setSurfaceSize(const Size(360, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AutoFitScale(
          debugLabel: 'scroll',
          child: ListView(
            children: const <Widget>[
              _FixedItem(),
              _FixedItem(),
              _FixedItem(),
              _FixedItem(),
              _FixedItem(),
              _FixedItem(),
            ],
          ),
        ),
      ),
    );

    final RenderAutoFitScale renderObject = tester.allRenderObjects
        .whereType<RenderAutoFitScale>()
        .first;

    // The viewport fills maxHeight and the overflow-capacity gate passes,
    // but the visitor must stop at the RenderViewportBase instead of
    // descending into the item Columns: no page-level overflow is detected.
    expect(renderObject.size.height, equals(600.0));
    expect(renderObject.scale, equals(1.0));
    // Each item's inner Column overflows by 20px — reported as the normal
    // debug overflow diagnostics, not swallowed by AutoFitScaling. Drain
    // them so the test binding ends clean.
    var overflowDiagnostics = 0;
    while (tester.takeException() != null) {
      overflowDiagnostics++;
    }
    expect(overflowDiagnostics, greaterThan(0));
  });

  testWidgets(
    'does not scale a SingleChildScrollView when a fixed-height child overflows internally',
    (WidgetTester tester) async {
      // SingleChildScrollView uses _RenderSingleChildViewport, which implements
      // RenderAbstractViewport but does NOT extend RenderViewportBase. The
      // visitor must stop at the RenderAbstractViewport interface; otherwise it
      // descends into the Stack and finds the fixed-height item Column overflow
      // (20px), scaling the whole scrollable to 600/620 ≈ 0.9677.
      //
      // The item gets an explicit width so its Column has non-zero width
      // and the overflow is actually reported by RenderFlex.paint (a
      // zero-width Flex returns early from paint without reporting).
      RenderAutoFitScale.debugScaleOverride = true;
      addTearDown(() {
        RenderAutoFitScale.debugScaleOverride = null;
      });
      await tester.binding.setSurfaceSize(const Size(360, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: AutoFitScale(
            debugLabel: 'single-child-scroll',
            child: SingleChildScrollView(
              child: Stack(children: <Widget>[SizedBox(width: 200.0, child: _FixedItem())]),
            ),
          ),
        ),
      );

      final RenderAutoFitScale renderObject = tester.allRenderObjects
          .whereType<RenderAutoFitScale>()
          .first;

      expect(renderObject.size.height, equals(600.0));
      expect(renderObject.scale, equals(1.0));

      // The inner Column really overflows by 20px and its debug
      // diagnostic is reported (not swallowed by AutoFitScale);
      // drain the pending overflow error so the binding ends clean.
      var overflowDiagnostics = 0;
      while (tester.takeException() != null) {
        overflowDiagnostics++;
      }
      expect(overflowDiagnostics, greaterThan(0));
    },
  );

  testWidgets('known limitation: growth below an intermediate deflate layer is not re-detected', (
    WidgetTester tester,
  ) async {
    // Pinned behavior for the documented scope limitation: the tight-boundary
    // suppression propagates by constraints-object identity. Padding (via
    // constraints.deflate) hands its child a NEW tight constraints object
    // (values also change), so the chain breaks and the Column becomes a tight
    // relayout boundary. A page with NO Scaffold whose root Column only starts
    // overflowing after setState then never reaches RenderAutoFitScale again.
    //
    // Note: pages wrapped in a Scaffold are unaffected (the Scaffold body
    // constraints have minHeight = 0, i.e. non-tight), and a first-frame
    // overflow is still detected. If a future change widens the propagation,
    // this test should be updated to expect scaling.
    RenderAutoFitScale.debugScaleOverride = true;
    addTearDown(() {
      RenderAutoFitScale.debugScaleOverride = null;
    });
    await tester.binding.setSurfaceSize(const Size(360, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final hostKey = GlobalKey<_Scenario8ColumnState>();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AutoFitScale(
          debugLabel: 'padding-growth',
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _Scenario8Column(key: hostKey),
          ),
        ),
      ),
    );

    final RenderAutoFitScale renderObject = tester.allRenderObjects
        .whereType<RenderAutoFitScale>()
        .first;
    expect(renderObject.scale, equals(1.0));

    // Grow from 3 items (fits) to 8 items (overflows the 600px viewport).
    hostKey.currentState!.setItemCount(8);
    await tester.pump();
    expect(renderObject.scale, equals(1.0));

    // Drain the Debug overflow diagnostics reported by the inner Column.
    while (tester.takeException() != null) {}
  });
}

/// A stateful Column host (no Scaffold) whose item count grows via setState.
///
/// Reused by both AutoFitScale -> Column tests, which share the 100px row
/// height and initial itemCount 3 premise:
/// - the direct relay test (no intermediate layer, positive path), and
/// - the known-limitation test (Padding layer in between, negative path).
class _Scenario8Column extends StatefulWidget {
  const _Scenario8Column({super.key});

  @override
  State<_Scenario8Column> createState() => _Scenario8ColumnState();
}

class _Scenario8ColumnState extends State<_Scenario8Column> {
  int itemCount = 3;
  void setItemCount(int v) => setState(() => itemCount = v);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List<Widget>.generate(
        itemCount,
        (int i) => SizedBox(height: 100, child: Text('row $i')),
      ),
    );
  }
}

/// A fixed-height list item whose inner Column overflows by 20px.
class _FixedItem extends StatelessWidget {
  const _FixedItem();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 100.0,
      child: Column(children: <Widget>[SizedBox(height: 60.0), SizedBox(height: 60.0)]),
    );
  }
}

/// Host for the scenario-8 style toggle test: a page whose [Column] grows and
/// shrinks via [setState] (the mechanism that must keep reaching
/// [RenderAutoFitScale] for re-detection after layout).
class Scenario8Host extends StatefulWidget {
  const Scenario8Host({super.key});

  @override
  State<Scenario8Host> createState() => Scenario8HostState();
}

class Scenario8HostState extends State<Scenario8Host> {
  int itemCount = 3;
  void setItemCount(int v) => setState(() => itemCount = v);

  Widget buildRow(int index) => SizedBox(
    height: 100,
    child: CupertinoButton.filled(onPressed: () {}, child: Text('button $index')),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('scenario8')),
      body: Column(children: <Widget>[...List<Widget>.generate(itemCount, buildRow)]),
    );
  }
}

Future<Scenario8HostState> pumpScenario8(
  WidgetTester tester, {
  required Size surface,
  int initialItemCount = 3,
}) async {
  await tester.binding.setSurfaceSize(surface);
  await tester.pumpWidget(const MaterialApp(home: Scenario8Host()));
  await tester.pump();
  final Scenario8HostState state = tester.state(find.byType(Scenario8Host));
  state.setItemCount(initialItemCount);
  await tester.pump();
  return state;
}
