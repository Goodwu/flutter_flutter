// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// This file is exercised as part of the OHOS a11y automation-test attributes
// feature: fontSize / backgroundColor collected into SemanticsConfiguration
// and merged by SemanticsConfiguration.absorb.
//
// These tests deliberately avoid initializing the widget/tester binding:
// render objects are constructed directly and asked to describe their
// semantics configuration, which keeps them runnable against any cached
// engine artifact.

import 'package:flutter/rendering.dart';
import 'package:flutter/src/rendering/ohos_inspector.dart';
import 'package:flutter/src/semantics/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// Existing render-object tests exercise their semantics configuration directly.
// ignore_for_file: invalid_use_of_protected_member

void main() {
  setUp(() => debugOhosSemanticsEnabledOverride = true);
  tearDown(() => debugOhosSemanticsEnabledOverride = null);

  group('SemanticsConfiguration.absorb merges a11y automation attributes', () {
    test('parent keeps own value, takes child value when unset', () {
      final parent = SemanticsConfiguration()..backgroundColor = 0xFF112233;
      final child = SemanticsConfiguration()..fontSize = 24.0;
      parent.absorb(child);
      expect(parent.backgroundColor, 0xFF112233);
      expect(parent.fontSize, 24.0);
    });

    test('parent fontSize wins when both parent and child set it', () {
      final parent = SemanticsConfiguration()..fontSize = 10.0;
      parent.absorb(SemanticsConfiguration()..fontSize = 24.0);
      expect(parent.fontSize, 10.0);
    });

    test('copy retains automation attributes', () {
      final box = Object();
      final original = SemanticsConfiguration()
        ..fontSize = 24.0
        ..backgroundColor = 0xFFFFFFFF
        ..ohosColorSource = box
        ..textSpans = <SemanticsTextSpan>[(text: 'a', fontSize: 24.0, paragraph: 0)]
        ..isTextSpan = true
        ..scrollable = true;
      final SemanticsConfiguration copy = original.copy();
      expect(copy.fontSize, 24.0);
      expect(copy.backgroundColor, 0xFFFFFFFF);
      expect(copy.ohosColorSource, same(box));
      expect(copy.textSpans, original.textSpans);
      expect(copy.isTextSpan, isTrue);
      expect(copy.scrollable, isTrue);
    });

    test('the first color brings its box along, the first scrollable wins', () {
      final firstBox = Object();
      final secondBox = Object();
      final parent = SemanticsConfiguration();
      parent.absorb(
        SemanticsConfiguration()
          ..backgroundColor = 0xFF112233
          ..ohosColorSource = firstBox,
      );
      expect(parent.backgroundColor, 0xFF112233);
      expect(parent.ohosColorSource, same(firstBox));
      parent.absorb(
        SemanticsConfiguration()
          ..backgroundColor = 0xFF445566
          ..ohosColorSource = secondBox
          ..scrollable = true,
      );
      // The first color won, so its box stays the one the node reports.
      expect(parent.backgroundColor, 0xFF112233);
      expect(parent.ohosColorSource, same(firstBox));
      expect(parent.scrollable, isTrue);
      parent.absorb(SemanticsConfiguration()..scrollable = false);
      expect(parent.scrollable, isTrue);
      expect(SemanticsConfiguration().scrollable, isNull);
    });

    test('runs of the parent and the child are appended, within the cap', () {
      const SemanticsTextSpan a = (text: 'a', fontSize: 24.0, paragraph: 0);
      const SemanticsTextSpan b = (text: 'b', fontSize: 18.0, paragraph: 0);
      final parent = SemanticsConfiguration()..textSpans = <SemanticsTextSpan>[a];
      parent.absorb(SemanticsConfiguration()..textSpans = <SemanticsTextSpan>[b]);
      expect(parent.textSpans, <SemanticsTextSpan>[a, b]);
      parent.absorb(SemanticsConfiguration());
      expect(parent.textSpans, <SemanticsTextSpan>[a, b]);

      final many = List<SemanticsTextSpan>.generate(
        kMaxOhosTextSpans + 5,
        (int i) => (text: '$i', fontSize: 12.0, paragraph: 0),
      );
      final capped = SemanticsConfiguration()
        ..textSpans = <SemanticsTextSpan>[(text: 'first', fontSize: 12.0, paragraph: 0)];
      capped.absorb(SemanticsConfiguration()..textSpans = many);
      expect(capped.textSpans!.length, kMaxOhosTextSpans);
      expect(capped.textSpans!.first.text, 'first');
      expect(capped.textSpans!.last.text, '${kMaxOhosTextSpans - 2}');
    });

    test('a node absorbing two paragraphs keeps both run lists, scrollable takes the first', () {
      SemanticsNode paragraph(String prefix, double size, {bool? scrollable}) {
        return SemanticsNode()..updateWith(
          config: SemanticsConfiguration()
            ..textSpans = <SemanticsTextSpan>[
              (text: '${prefix}1', fontSize: size, paragraph: 0),
              (text: '${prefix}2', fontSize: size / 2, paragraph: 0),
            ]
            ..scrollable = scrollable,
        );
      }

      // A node that merges its descendants into itself.
      SemanticsNode merging(List<SemanticsNode> children) {
        return SemanticsNode()..updateWith(
          config: SemanticsConfiguration()
            ..isSemanticBoundary = true
            ..isMergingSemanticsOfDescendants = true,
          childrenInInversePaintOrder: children,
        );
      }

      final SemanticsData data = merging(<SemanticsNode>[
        paragraph('a', 24, scrollable: true),
        paragraph('b', 30),
      ]).getSemanticsData();
      expect(data.textSpans!.map((SemanticsTextSpan span) => span.text), <String>[
        'a1',
        'a2',
        'b1',
        'b2',
      ]);
      expect(data.textSpans!.map((SemanticsTextSpan span) => span.fontSize), <double>[
        24,
        12,
        30,
        15,
      ]);
      expect(data.scrollable, isTrue);
      expect(merging(<SemanticsNode>[paragraph('a', 24)]).getSemanticsData().scrollable, isNull);
    });
  });

  group('SemanticsNode merges a11y automation attributes', () {
    SemanticsNode node({double? fontSize, int? backgroundColor}) {
      final config = SemanticsConfiguration();
      if (fontSize != null) {
        config.fontSize = fontSize;
      }
      if (backgroundColor != null) {
        config.backgroundColor = backgroundColor;
      }
      return SemanticsNode()..updateWith(config: config);
    }

    SemanticsNode parent(List<SemanticsNode> children, {bool merge = true}) {
      return SemanticsNode()..updateWith(
        config: SemanticsConfiguration()
          ..isSemanticBoundary = true
          ..isMergingSemanticsOfDescendants = merge,
        childrenInInversePaintOrder: children,
      );
    }

    test('uses merged descendant values when parent values are absent', () {
      final SemanticsNode child = node(fontSize: 24, backgroundColor: 0xFF28A87A);
      final SemanticsData data = parent(<SemanticsNode>[child]).getSemanticsData();
      expect(data.fontSize, 24);
      expect(data.backgroundColor, 0xFF28A87A);
    });

    test('keeps parent values when descendants also provide values', () {
      final SemanticsNode child = node(fontSize: 24, backgroundColor: 0xFF28A87A);
      final root = SemanticsNode()
        ..updateWith(
          config: SemanticsConfiguration()
            ..isSemanticBoundary = true
            ..isMergingSemanticsOfDescendants = true
            ..fontSize = 18
            ..backgroundColor = 0xFFFFFFFF,
          childrenInInversePaintOrder: <SemanticsNode>[child],
        );
      final SemanticsData data = root.getSemanticsData();
      expect(data.fontSize, 18);
      expect(data.backgroundColor, 0xFFFFFFFF);
    });

    test('uses the first non-null value in descendant traversal order', () {
      final SemanticsNode first = node(fontSize: 20);
      final SemanticsNode second = node(fontSize: 24, backgroundColor: 0xFF28A87A);
      final SemanticsNode third = node(backgroundColor: 0xFF112233);
      final SemanticsData data = parent(<SemanticsNode>[first, second, third]).getSemanticsData();
      expect(data.fontSize, 20);
      expect(data.backgroundColor, 0xFF28A87A);
    });

    test('merges fields independently from nested descendants', () {
      final SemanticsNode grandchild = node(fontSize: 24, backgroundColor: 0xFF28A87A);
      final SemanticsNode child = parent(<SemanticsNode>[grandchild], merge: false);
      final root = SemanticsNode()
        ..updateWith(
          config: SemanticsConfiguration()
            ..isSemanticBoundary = true
            ..isMergingSemanticsOfDescendants = true
            ..fontSize = 18,
          childrenInInversePaintOrder: <SemanticsNode>[child],
        );
      final SemanticsData data = root.getSemanticsData();
      expect(data.fontSize, 18);
      expect(data.backgroundColor, 0xFF28A87A);
    });

    test('leaves absent fields unset', () {
      final SemanticsData data = parent(<SemanticsNode>[node()]).getSemanticsData();
      expect(data.fontSize, isNull);
      expect(data.backgroundColor, isNull);
    });

    test('does not merge descendants when merging is disabled', () {
      final SemanticsNode child = node(fontSize: 24, backgroundColor: 0xFF28A87A);
      final SemanticsData data = parent(<SemanticsNode>[child], merge: false).getSemanticsData();
      expect(data.fontSize, isNull);
      expect(data.backgroundColor, isNull);
    });

    test('names the box whose color the node reports', () {
      final own = Object();
      final merged = Object();
      final other = Object();
      SemanticsNode colored(int color, Object? box) {
        return SemanticsNode()..updateWith(
          config: SemanticsConfiguration()
            ..backgroundColor = color
            ..ohosColorSource = box,
        );
      }

      // Its own color, its own box.
      expect(colored(0xFF112233, own).ohosColorSource, same(own));
      expect(colored(0xFF112233, null).ohosColorSource, isNull);
      // A merge root without a color of its own names the box of the first
      // colored descendant, in the order the colors are merged.
      expect(
        parent(<SemanticsNode>[SemanticsNode(), colored(0xFF112233, merged)]).ohosColorSource,
        same(merged),
      );
      // A color no registered box reported stays unattributed, whatever the
      // descendants carry.
      final plain = SemanticsNode()
        ..updateWith(config: SemanticsConfiguration()..backgroundColor = 0xFF112233);
      expect(parent(<SemanticsNode>[plain, colored(0xFF445566, other)]).ohosColorSource, isNull);
    });

    test('reflects updates to a merged descendant', () {
      final SemanticsNode child = node(fontSize: 24, backgroundColor: 0xFF28A87A);
      final SemanticsNode root = parent(<SemanticsNode>[child]);
      expect(root.getSemanticsData().fontSize, 24);
      expect(root.getSemanticsData().backgroundColor, 0xFF28A87A);
      child.updateWith(
        config: SemanticsConfiguration()
          ..fontSize = 30
          ..backgroundColor = 0xFF112233,
      );
      expect(root.getSemanticsData().fontSize, 30);
      expect(root.getSemanticsData().backgroundColor, 0xFF112233);
    });

    test('semantics data equality includes both attributes', () {
      final SemanticsNode root = node(fontSize: 24, backgroundColor: 0xFF28A87A);
      final SemanticsData original = root.getSemanticsData();
      final SemanticsData same = root.getSemanticsData();
      expect(same, original);
      expect(same.hashCode, original.hashCode);

      root.updateWith(
        config: SemanticsConfiguration()
          ..fontSize = 30
          ..backgroundColor = 0xFF28A87A,
      );
      expect(root.getSemanticsData(), isNot(original));
      root.updateWith(
        config: SemanticsConfiguration()
          ..fontSize = 24
          ..backgroundColor = 0xFF112233,
      );
      expect(root.getSemanticsData(), isNot(original));
    });

    test('SemanticsData equality and hash cover text runs, span marker and scrollable', () {
      // == compares run lists by content, so equal lists that are distinct
      // objects must be equal and hash the same, and a difference in any of
      // the three attributes must show.
      SemanticsNode node(
        List<SemanticsTextSpan> spans, {
        bool isTextSpan = false,
        bool? scrollable,
      }) {
        return SemanticsNode()..updateWith(
          config: SemanticsConfiguration()
            ..textSpans = spans
            ..isTextSpan = isTextSpan
            ..scrollable = scrollable,
        );
      }

      List<SemanticsTextSpan> runs(String text) => <SemanticsTextSpan>[
        (text: text, fontSize: 24.0, paragraph: 0),
      ];
      final SemanticsData first = node(runs('a')).getSemanticsData();
      final SemanticsData same = node(runs('a')).getSemanticsData();
      expect(identical(first.textSpans, same.textSpans), isFalse);
      expect(same, first);
      expect(same.hashCode, first.hashCode);
      expect(node(runs('b')).getSemanticsData(), isNot(first));
      expect(node(runs('a'), isTextSpan: true).getSemanticsData(), isNot(first));
      expect(node(runs('a'), scrollable: true).getSemanticsData(), isNot(first));
      expect(
        node(runs('a'), isTextSpan: true).getSemanticsData(),
        node(runs('a'), isTextSpan: true).getSemanticsData(),
      );
    });
  });

  test('RenderParagraph reports explicit font size', () {
    final paragraph = RenderParagraph(
      const TextSpan(text: 'Hello', style: TextStyle(fontSize: 24.0)),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 24.0);
  });

  test('RenderParagraph does not report font size outside OHOS', () {
    debugOhosSemanticsEnabledOverride = false;
    final paragraph = RenderParagraph(
      const TextSpan(text: 'Hello', style: TextStyle(fontSize: 24.0)),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, isNull);
  });

  test('RenderParagraph leaves fontSize unset without an explicit style', () {
    final paragraph = RenderParagraph(
      const TextSpan(text: 'Hello'),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, isNull);
  });

  test('RenderParagraph reports its own style size whatever the runs set', () {
    // Like an ArkUI Text: the node reports the root span style (Text.rich
    // nests the caller's spans under the ambient default, Material 14.0),
    // never a size derived from the runs.
    final paragraph = RenderParagraph(
      const TextSpan(
        style: TextStyle(fontSize: 14.0),
        children: <TextSpan>[
          TextSpan(text: 'Hello', style: TextStyle(fontSize: 24.0)),
          TextSpan(text: 'World', style: TextStyle(fontSize: 18.0)),
        ],
      ),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 14.0);
  });

  test('RenderParagraph reports the root span style size', () {
    final paragraph = RenderParagraph(
      const TextSpan(
        style: TextStyle(fontSize: 20.0),
        children: <TextSpan>[
          TextSpan(text: 'Hello'),
          TextSpan(text: 'World'),
        ],
      ),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 20.0);
  });

  test('RenderParagraph reports the default size for runs that set none', () {
    final paragraph = RenderParagraph(
      const TextSpan(
        style: TextStyle(fontSize: 20.0),
        children: <TextSpan>[
          TextSpan(text: 'Hello'),
          TextSpan(text: 'World', style: TextStyle(fontSize: 28.0)),
        ],
      ),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    final List<SemanticsTextSpan> spans = config.textSpans!;
    expect(spans.map((SemanticsTextSpan span) => span.fontSize), <double>[14.0, 28.0]);
  });

  test('RenderParagraph reports runs around an inline widget', () {
    // Inline placeholders keep semantics nodes of their own, so the text
    // runs merge into the paragraph and are reported as virtual spans.
    final paragraph = RenderParagraph(
      const TextSpan(
        children: <InlineSpan>[
          WidgetSpan(child: SizedBox(width: 10, height: 10)),
          TextSpan(text: 'after', style: TextStyle(fontSize: 26.0)),
          TextSpan(text: ' widget', style: TextStyle(fontSize: 13.0)),
        ],
      ),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.childConfigurationsDelegate, isNotNull);
    final List<SemanticsTextSpan> spans = config.textSpans!;
    expect(spans.map((SemanticsTextSpan span) => span.text), <String>['after', ' widget']);
    expect(spans.map((SemanticsTextSpan span) => span.fontSize), <double>[26.0, 13.0]);
  });

  test('RenderParagraph reports each rich text run', () {
    final paragraph = RenderParagraph(
      const TextSpan(
        style: TextStyle(fontSize: 14.0),
        children: <TextSpan>[
          TextSpan(text: 'Hello ', style: TextStyle(fontSize: 24.0)),
          TextSpan(text: 'World', style: TextStyle(fontSize: 18.0)),
        ],
      ),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 14.0);
    final List<SemanticsTextSpan> spans = config.textSpans!;
    expect(spans.map((SemanticsTextSpan span) => span.text), <String>['Hello ', 'World']);
    expect(spans.map((SemanticsTextSpan span) => span.fontSize), <double>[24.0, 18.0]);
  });

  test('RenderParagraph reports no runs for single-run text', () {
    final paragraph = RenderParagraph(
      const TextSpan(text: 'Hello', style: TextStyle(fontSize: 24.0)),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 24.0);
    expect(config.textSpans, isNull);
  });

  test('RenderParagraph reports the size of the only run a text-less root wraps', () {
    // The root Text.rich adds carries no text: a single run under it is the
    // paragraph itself and shows no Span of its own, so the node reports that
    // run's size, not the ambient one of the root.
    final paragraph = RenderParagraph(
      const TextSpan(
        style: TextStyle(fontSize: 14.0),
        children: <TextSpan>[TextSpan(text: 'Hello', style: TextStyle(fontSize: 24.0))],
      ),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 24.0);
    expect(config.textSpans, isNull);
  });

  test('RenderParagraph keeps the root size when that only run sets none', () {
    final paragraph = RenderParagraph(
      const TextSpan(
        style: TextStyle(fontSize: 20.0),
        children: <TextSpan>[TextSpan(text: 'Hello')],
      ),
      textDirection: TextDirection.ltr,
    );
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 20.0);
  });

  group('RenderEditable reports a11y automation font size', () {
    RenderEditable buildEditable(TextStyle? style) {
      return RenderEditable(
        text: TextSpan(text: 'Hello', style: style),
        textDirection: TextDirection.ltr,
        startHandleLayerLink: LayerLink(),
        endHandleLayerLink: LayerLink(),
        offset: ViewportOffset.zero(),
        textSelectionDelegate: _NoopTextSelectionDelegate(),
      );
    }

    test('explicit font size is reported', () {
      final config = SemanticsConfiguration();
      buildEditable(const TextStyle(fontSize: 24.0)).describeSemanticsConfiguration(config);
      expect(config.fontSize, 24.0);
    });

    test('ambient style without explicit size falls back to the framework default', () {
      final config = SemanticsConfiguration();
      buildEditable(
        const TextStyle(color: Color(0xFF000000)),
      ).describeSemanticsConfiguration(config);
      expect(config.fontSize, 14.0);
    });

    test('no style at all leaves fontSize unreported', () {
      final config = SemanticsConfiguration();
      buildEditable(null).describeSemanticsConfiguration(config);
      expect(config.fontSize, isNull);
    });

    test('does not report font size outside OHOS', () {
      debugOhosSemanticsEnabledOverride = false;
      final config = SemanticsConfiguration();
      buildEditable(const TextStyle(fontSize: 24.0)).describeSemanticsConfiguration(config);
      expect(config.fontSize, isNull);
    });

    test('hosts inline placeholders like a paragraph', () {
      // A WidgetSpan of an editable is not an ArkUI Span either: the boxes in
      // it follow the same rule as the ones in a rich-text paragraph.
      expect(buildEditable(null), isA<OhosInlinePlaceholderHost>());
    });
  });

  test('RenderDecoratedBox reports solid background color', () {
    final box = RenderDecoratedBox(decoration: const BoxDecoration(color: Color(0xFF445566)));
    final config = SemanticsConfiguration();
    box.describeSemanticsConfiguration(config);
    expect(config.backgroundColor, 0xFF445566);
  });

  test('RenderDecoratedBox does not report background color outside OHOS', () {
    debugOhosSemanticsEnabledOverride = false;
    final box = RenderDecoratedBox(decoration: const BoxDecoration(color: Color(0xFF445566)));
    final config = SemanticsConfiguration();
    box.describeSemanticsConfiguration(config);
    expect(config.backgroundColor, isNull);
  });

  test('gradient decorations leave the background color unset', () {
    // A decoration without a solid color writes nothing into the real
    // configuration, as the framework always did: writing a transparent
    // value would annotate the box and merge its children into one node.
    // The Inspector gets the transparent box through the sidecar instead
    // (see the sidecar tests).
    final box = RenderDecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(colors: <Color>[Color(0xFF000000), Color(0xFFFFFFFF)]),
      ),
    );
    final config = SemanticsConfiguration();
    box.describeSemanticsConfiguration(config);
    expect(config.backgroundColor, isNull);
    expect(config.hasBeenAnnotated, isFalse);
  });

  test('shape decorations leave the semantics configuration alone', () {
    // Like a decoration without a solid color, a shape decoration only shows
    // as an Inspector box (see the sidecar tests): the framework never wrote
    // its color into the real configuration, and doing so would make its
    // container merge the semantics of what it holds.
    final box = RenderDecoratedBox(
      decoration: const ShapeDecoration(color: Color(0xFF010203), shape: RoundedRectangleBorder()),
    );
    final config = SemanticsConfiguration();
    box.describeSemanticsConfiguration(config);
    expect(config.backgroundColor, isNull);
    expect(config.hasBeenAnnotated, isFalse);
  });

  // The cases below go through the widget pipeline and need the test binding,
  // so they only run against an engine built from this branch (Linux build
  // machine flow).
  testWidgets('ColoredBox reports solid background color (widget pipeline)', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const ColoredBox(color: Color(0xFF112233), child: SizedBox(width: 10, height: 10)),
    );
    final RenderObject box = tester.renderObject(find.byType(ColoredBox));
    final config = SemanticsConfiguration();
    box.describeSemanticsConfiguration(config);
    expect(config.backgroundColor, 0xFF112233);
  });

  testWidgets('ColoredBox does not report background color outside OHOS', (
    WidgetTester tester,
  ) async {
    debugOhosSemanticsEnabledOverride = false;
    await tester.pumpWidget(
      const ColoredBox(color: Color(0xFF112233), child: SizedBox(width: 10, height: 10)),
    );
    final RenderObject box = tester.renderObject(find.byType(ColoredBox));
    final config = SemanticsConfiguration();
    box.describeSemanticsConfiguration(config);
    expect(config.backgroundColor, isNull);
  });

  testWidgets('changing background colors updates semantics', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    Widget buildColor(Color color, {required bool decorated}) {
      final Widget box = decorated
          ? DecoratedBox(
              decoration: BoxDecoration(color: color),
              child: const Text('content'),
            )
          : ColoredBox(color: color, child: const Text('content'));
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Semantics(key: const ValueKey<String>('container'), container: true, child: box),
      );
    }

    try {
      for (final decorated in <bool>[false, true]) {
        await tester.pumpWidget(buildColor(const Color(0xFF112233), decorated: decorated));
        expect(
          tester
              .getSemantics(find.byKey(const ValueKey<String>('container')))
              .getSemanticsData()
              .backgroundColor,
          0xFF112233,
        );
        await tester.pumpWidget(buildColor(const Color(0xFF778899), decorated: decorated));
        expect(
          tester
              .getSemantics(find.byKey(const ValueKey<String>('container')))
              .getSemanticsData()
              .backgroundColor,
          0xFF778899,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    } finally {
      handle.dispose();
    }
  });

  testWidgets('Text falls back to the ambient default font size', (WidgetTester tester) async {
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Text('Hello')),
    );
    final RenderObject paragraph = tester.renderObject(find.byType(RichText));
    final config = SemanticsConfiguration();
    paragraph.describeSemanticsConfiguration(config);
    expect(config.fontSize, 14.0);
  });
}

class _NoopTextSelectionDelegate with TextSelectionDelegate {
  @override
  TextEditingValue textEditingValue = TextEditingValue.empty;

  @override
  void userUpdateTextEditingValue(TextEditingValue value, SelectionChangedCause cause) {}

  @override
  void hideToolbar([bool hideHandles = true]) {}

  @override
  void bringIntoView(TextPosition position) {}

  @override
  void cutSelection(SelectionChangedCause cause) {}

  @override
  Future<void> pasteText(SelectionChangedCause cause) async {}

  @override
  void selectAll(SelectionChangedCause cause) {}

  @override
  void copySelection(SelectionChangedCause cause) {}
}
