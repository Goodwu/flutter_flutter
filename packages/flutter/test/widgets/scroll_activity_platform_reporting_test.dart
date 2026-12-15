// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// Verifies the OHOS platform scroll reporting (`Scroll.type` and
// `Scroll.Activity` start|end) is gated by `ScrollPosition.isUserDrivenActivity`:
// only a user-gesture-driven scroll notifies the platform, a programmatic
// scroll (animateTo / jumpTo) stays silent, and a position disposed mid-scroll
// flushes a paired `end` so an in-flight `start` cannot leak past its lifetime.
//
// Every call on `SystemChannels.platform` is recorded while the target platform
// is forced to OHOS, so the start/end pairing can be asserted precisely.
//
// `debugDefaultTargetPlatformOverride` is reset inside the test body (not via
// addTearDown) because the binding's `_verifyInvariants` runs after the body
// returns but before addTearDown callbacks.
void main() {
  final platformCalls = <MethodCall>[];

  Widget buildListView({ScrollController? controller, ScrollPhysics? physics}) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ListView.builder(
        controller: controller,
        physics: physics,
        itemCount: 50,
        itemBuilder: (BuildContext context, int index) =>
            SizedBox(height: 100.0, child: Text('item $index')),
      ),
    );
  }

  // The ordered `Scroll.Activity` arguments ('start' / 'end') sent so far.
  List<String> activityEvents() {
    return platformCalls
        .where((MethodCall call) => call.method == 'Scroll.Activity')
        .map((MethodCall call) => call.arguments as String)
        .toList();
  }

  // The number of `Scroll.type` calls sent so far.
  int typeCallCount() {
    return platformCalls.where((MethodCall call) => call.method == 'Scroll.type').length;
  }

  setUp(() {
    platformCalls.clear();
  });

  testWidgets('user drag reports a paired Scroll.Activity start then end', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      platformCalls.add(call);
      return null;
    });
    final controller = ScrollController();
    try {
      await tester.pumpWidget(buildListView(controller: controller));
      await tester.pumpAndSettle();
      // Discard any calls produced while the viewport settled on first layout.
      platformCalls.clear();

      // A fling goes through onDown (hold) -> onStart (drag, arms the flag
      // and reports start) -> onEnd (ballistic) -> settle (idle, reports
      // end).
      await tester.fling(find.byType(ListView), const Offset(0, -500), 1000);
      await tester.pumpAndSettle();

      expect(activityEvents(), <String>['start', 'end']);
      expect(typeCallCount(), 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      controller.dispose();
    }
  });

  testWidgets('programmatic animateTo and jumpTo do not notify the platform', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      platformCalls.add(call);
      return null;
    });
    final controller = ScrollController();
    try {
      await tester.pumpWidget(buildListView(controller: controller));
      await tester.pumpAndSettle();
      platformCalls.clear();

      // animateTo arms a DrivenScrollActivity with isUserDrivenActivity =
      // false, so didStartScroll's gate skips the platform report. The
      // returned future is completed by pumpAndSettle (awaiting it directly
      // without pumping would deadlock the test).
      final Future<void> animation = controller.animateTo(
        500.0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.linear,
      );
      await tester.pumpAndSettle();
      await animation;
      expect(activityEvents(), isEmpty);
      expect(typeCallCount(), 0);

      platformCalls.clear();

      // jumpTo is another programmatic entry point; it also presets the
      // flag to false before its didStartScroll / didEndScroll pair.
      controller.jumpTo(100.0);
      await tester.pumpAndSettle();
      expect(activityEvents(), isEmpty);
      expect(typeCallCount(), 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      controller.dispose();
    }
  });

  testWidgets('a position disposed mid-scroll flushes a paired end', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      platformCalls.add(call);
      return null;
    });
    final controller = ScrollController();
    try {
      await tester.pumpWidget(buildListView(controller: controller));
      await tester.pumpAndSettle();
      platformCalls.clear();

      // Fling to start a user-driven ballistic. `fling` releases the pointer
      // itself, so no gesture is held open afterwards. A short pump keeps the
      // position mid-ballistic: the flag is armed, a start has been
      // reported, and no end has fired yet.
      await tester.fling(find.byType(ListView), const Offset(0, -300), 1000);
      await tester.pump(const Duration(milliseconds: 50));

      expect(activityEvents(), contains('start'));
      expect(activityEvents().where((String e) => e == 'end'), isEmpty);

      // Unmount the ListView mid-scroll. Scrollable.dispose() disposes the
      // position, whose dispose() flushes the still-open platform interval
      // so the in-flight start gets a matching end instead of leaking past
      // the position's lifetime.
      await tester.pumpWidget(
        const Directionality(textDirection: TextDirection.ltr, child: SizedBox.shrink()),
      );
      await tester.pump();

      expect(activityEvents(), <String>['start', 'end']);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      controller.dispose();
    }
  });

  testWidgets('absorb transfers the reporting interval to the new position without duplicating', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      platformCalls.add(call);
      return null;
    });
    final controller = ScrollController();
    try {
      // Build with ClampingScrollPhysics.
      await tester.pumpWidget(
        buildListView(controller: controller, physics: const ClampingScrollPhysics()),
      );
      await tester.pumpAndSettle();
      platformCalls.clear();

      // Fling to start a user-driven ballistic: the flag is armed and a
      // start has been reported, but no end has fired yet.
      await tester.fling(find.byType(ListView), const Offset(0, -300), 1000);
      await tester.pump(const Duration(milliseconds: 50));
      expect(activityEvents(), contains('start'));
      expect(activityEvents().where((String e) => e == 'end'), isEmpty);

      // Rebuild with a different ScrollPhysics runtimeType. This makes
      // Scrollable._shouldUpdatePosition return true, so _updatePosition()
      // creates a new ScrollPosition that absorbs the old one: the
      // _platformReportedScrollStart flag transfers to the new position
      // (which will report the matching end when the inherited ballistic
      // settles) and is cleared on the old position, whose scheduled
      // microtask dispose is therefore a no-op.
      await tester.pumpWidget(
        buildListView(controller: controller, physics: const BouncingScrollPhysics()),
      );
      await tester.pumpAndSettle();

      // Exactly one start and one end: the end comes from the new position
      // (interval transferred across the recreation), and the old position
      // did not double-report an end from its dispose.
      expect(activityEvents(), <String>['start', 'end']);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      controller.dispose();
    }
  });

  testWidgets('a user-driven scroll interrupted by animateTo keeps start/end paired', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      platformCalls.add(call);
      return null;
    });
    final controller = ScrollController();
    try {
      await tester.pumpWidget(buildListView(controller: controller));
      await tester.pumpAndSettle();
      platformCalls.clear();

      // Fling to start a user-driven ballistic: the flag is armed and a
      // start has been reported, but no end has fired yet.
      await tester.fling(find.byType(ListView), const Offset(0, -300), 1000);
      await tester.pump(const Duration(milliseconds: 50));
      expect(activityEvents(), contains('start'));
      expect(activityEvents().where((String e) => e == 'end'), isEmpty);

      // animateTo interrupts the in-flight ballistic. It presets
      // isUserDrivenActivity = false but does not clear
      // _platformReportedScrollStart, so the start reported by the drag is
      // still owed an end. The DrivenScrollActivity takes over without
      // firing didStartScroll/didEndScroll (scrolling -> scrolling); when it
      // completes and settles to idle, didEndScroll fires against
      // _platformReportedScrollStart (still true), sending the matching end.
      final Future<void> animation = controller.animateTo(
        100.0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.linear,
      );
      await tester.pumpAndSettle();
      await animation;

      // Exactly one start and one end: the programmatic interruption did not
      // orphan the user-driven start nor emit an unpaired end.
      expect(activityEvents(), <String>['start', 'end']);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      controller.dispose();
    }
  });
}
