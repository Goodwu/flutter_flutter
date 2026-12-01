// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/src/rendering/ohos_inspector.dart';
import 'package:flutter/src/semantics/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeView extends TestFlutterView {
  _FakeView(ui.FlutterView view, this.viewId)
    : super(
        view: view,
        platformDispatcher: view.platformDispatcher as TestPlatformDispatcher,
        display: view.display as TestDisplay,
      );

  @override
  final int viewId;

  @override
  void render(ui.Scene scene, {Size? size}) {}

  @override
  void updateSemantics(ui.SemanticsUpdate update) {}
}

class _StyleSemantics extends SingleChildRenderObjectWidget {
  const _StyleSemantics({required this.fontSize, required this.color, super.child});

  final double? fontSize;
  final int? color;

  @override
  RenderObject createRenderObject(BuildContext context) => _StyleRender(fontSize, color);

  @override
  void updateRenderObject(BuildContext context, _StyleRender renderObject) {
    renderObject.setStyle(fontSize, color);
  }
}

class _SpansSemantics extends SingleChildRenderObjectWidget {
  const _SpansSemantics({required this.spans, super.child});

  final List<SemanticsTextSpan> spans;

  @override
  RenderObject createRenderObject(BuildContext context) => _SpansRender(spans);
}

class _SpansRender extends RenderProxyBox {
  _SpansRender(this.spans);

  final List<SemanticsTextSpan> spans;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..textSpans = spans;
  }
}

class _StyleRender extends RenderProxyBox {
  _StyleRender(this.fontSize, this.color);
  double? fontSize;
  int? color;

  void setStyle(double? size, int? background) {
    if (fontSize != size || color != background) {
      fontSize = size;
      color = background;
      markNeedsSemanticsUpdate();
    }
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..label = 'child'
      ..textDirection = TextDirection.ltr
      ..fontSize = fontSize
      ..backgroundColor = color;
  }
}

// An Inspector box whose bounds are not finite, as a broken layout produces.
class _NanBoundsSemantics extends SingleChildRenderObjectWidget {
  const _NanBoundsSemantics({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _NanBoundsRender();
}

class _NanBoundsRender extends RenderProxyBox {
  @override
  Rect get paintBounds => const Rect.fromLTRB(double.nan, 0, double.infinity, 0);

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    ohosDescribeInspectorBox(this, const Color(0xFF010203));
  }
}

// An editable whose text is a given span, WidgetSpan included.
class _SpanController extends TextEditingController {
  _SpanController(this.span);

  final TextSpan span;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    return span;
  }
}

// The sidecar attributes of a node without text runs, scroll overrides or
// Inspector boxes.
OhosSemanticsAttributes attrs({double? fontSize, int? backgroundColor}) {
  return (
    fontSize: fontSize,
    backgroundColor: backgroundColor,
    textSpans: null,
    isTextSpan: false,
    scrollable: null,
    boxes: null,
  );
}

// The runs a node reports, without their rects.
List<Map<String, Object?>> runsOf(Map<String, Object?> node) {
  return (node['spans']! as List<Object?>)
      .cast<Map<String, Object?>>()
      .map(
        (Map<String, Object?> span) => <String, Object?>{
          'text': span['text'],
          'fontSize': span['fontSize'],
        },
      )
      .toList();
}

// The Inspector boxes a node reports, as (color, rect) pairs.
List<(int, Rect)> boxesOf(Map<String, Object?> node) {
  return (node['boxes']! as List<Object?>).cast<Map<String, Object?>>().map((
    Map<String, Object?> box,
  ) {
    final List<double> rect = (box['rect']! as List<Object?>).cast<double>();
    return (box['backgroundColor']! as int, Rect.fromLTRB(rect[0], rect[1], rect[2], rect[3]));
  }).toList();
}

// The rects of the runs a node reports.
List<Rect> runRectsOf(Map<String, Object?> node) {
  return (node['spans']! as List<Object?>).cast<Map<String, Object?>>().map((
    Map<String, Object?> span,
  ) {
    final List<double> rect = (span['rect']! as List<Object?>).cast<double>();
    return Rect.fromLTRB(rect[0], rect[1], rect[2], rect[3]);
  }).toList();
}

// The rect the engine computes for [node]: its own rect under the transforms
// up to the root of the semantics tree, which is in physical units.
Rect engineRectOf(SemanticsNode node) {
  final chain = <SemanticsNode>[
    for (SemanticsNode? current = node; current != null; current = current.parent) current,
  ];
  final transform = Matrix4.identity();
  for (final SemanticsNode current in chain.reversed) {
    transform.multiply(current.transform ?? Matrix4.identity());
  }
  return MatrixUtils.transformRect(transform, node.rect);
}

// [rect] of the render tree's logical pixels where the engine has it: the
// semantics tree, and so the Inspector rects, are in physical units.
Rect inPhysicalUnits(WidgetTester tester, Rect rect) {
  final double ratio = tester.view.devicePixelRatio;
  return Rect.fromLTRB(
    rect.left * ratio,
    rect.top * ratio,
    rect.right * ratio,
    rect.bottom * ratio,
  );
}

// The sidecar attributes each node was sent last with, over [messages].
Map<int, Map<String, Object?>> lastAttributesOf(List<Map<String, Object?>> messages) {
  return <int, Map<String, Object?>>{
    for (final Map<String, Object?> message in messages)
      for (final Map<String, Object?> node
          in (message['nodes']! as List<Object?>).cast<Map<String, Object?>>())
        node['id']! as int: node,
  };
}

// The real semantics tree of the test view as text: its nodes, what they say
// and where they are, without the node ids and the object hashes.
String semanticsTreeOf(WidgetTester tester) {
  final SemanticsOwner owner = tester.binding.renderViews
      .singleWhere((RenderView renderView) => renderView.flutterView == tester.view)
      .owner!
      .semanticsOwner!;
  return owner.rootSemanticsNode!.toStringDeep().replaceAll(RegExp('#[0-9a-fA-F]+'), '#');
}

// The semantics node whose label is [label], wherever it is in the tree: the
// runs of a rich text are child nodes of the paragraph's render object, so no
// widget finder reaches them.
SemanticsNode semanticsNodeWithLabel(WidgetTester tester, String label) {
  final SemanticsOwner owner = tester.binding.renderViews
      .singleWhere((RenderView renderView) => renderView.flutterView == tester.view)
      .owner!
      .semanticsOwner!;
  SemanticsNode? found;
  bool visit(SemanticsNode node) {
    if (found != null) {
      return false;
    }
    if (node.label == label) {
      found = node;
      return false;
    }
    node.visitChildren(visit);
    return true;
  }

  visit(owner.rootSemanticsNode!);
  return found!;
}

// The sidecar attributes of the node whose label is [label], in the last batch.
Map<String, Object?> nodeByLabel(
  List<Map<String, Object?>> nodes,
  WidgetTester tester,
  String label,
) {
  final int id = semanticsNodeWithLabel(tester, label).id;
  return nodes.singleWhere((Map<String, Object?> node) => node['id'] == id);
}

void main() {
  testWidgets('OHOS sends JSON dirty attribute batches to its private channel', (
    WidgetTester tester,
  ) async {
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        messages.add(jsonDecode(utf8.decode(data!.buffer.asUint8List())) as Map<String, Object?>);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    final SemanticsHandle handle = tester.ensureSemantics();
    await tester.pumpWidget(
      const _StyleSemantics(
        fontSize: 18,
        color: 0xff112233,
        child: SizedBox(width: 10, height: 10),
      ),
    );
    expect(messages, isNotEmpty);
    expect(messages.first['version'], 1);
    expect(messages.first['viewId'], tester.view.viewId);
    expect(messages.first['epoch'], isA<int>());
    expect(messages.first['sequence'], isA<int>());
    expect(messages.first['nodes'], contains(containsPair('fontSize', 18.0)));
    final Map<String, Object?> first = messages.last;
    final firstEpoch = first['epoch']! as int;
    final firstSequence = first['sequence']! as int;
    await tester.pumpWidget(
      const _StyleSemantics(fontSize: null, color: null, child: SizedBox(width: 10, height: 10)),
    );
    expect(messages.last['epoch'], firstEpoch);
    expect(messages.last['sequence'], firstSequence + 1);
    // The owner remembers which view sent, which non-OHOS never does.
    expect(tester.binding.pipelineOwner.semanticsOwner?.ohosViewId, tester.view.viewId);
    expect(
      messages.last['nodes'],
      contains(allOf(containsPair('fontSize', null), containsPair('backgroundColor', null))),
    );
    handle.dispose();
    final replacement = SemanticsOwner(onSemanticsUpdate: (_) {});
    expect(replacement.ohosSemanticsEpoch, greaterThan(firstEpoch));
    expect(replacement.nextOhosSemanticsSequence(), 1);
    replacement.dispose();
  });

  // Pumps [widget] with semantics on and returns the sidecar nodes of the
  // last batch.
  Future<List<Map<String, Object?>>> pumpForNodes(WidgetTester tester, Widget widget) async {
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        messages.add(jsonDecode(utf8.decode(data!.buffer.asUint8List())) as Map<String, Object?>);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: widget));
    return (messages.last['nodes']! as List<Object?>).cast<Map<String, Object?>>();
  }

  // Starts recording the sidecar messages, with semantics on, for a test
  // that pumps several frames and looks at more than the last batch.
  List<Map<String, Object?>> recordSidecar(WidgetTester tester) {
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        messages.add(jsonDecode(utf8.decode(data!.buffer.asUint8List())) as Map<String, Object?>);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    return messages;
  }

  List<Map<String, Object?>> nodesOf(Map<String, Object?> message) {
    return (message['nodes']! as List<Object?>).cast<Map<String, Object?>>();
  }

  // The Inspector boxes of every node of [nodes], as (color, rect) pairs.
  List<(int, Rect)> allBoxesOf(List<Map<String, Object?>> nodes) {
    return nodes
        .where((Map<String, Object?> node) => node['boxes'] != null)
        .expand(boxesOf)
        .toList();
  }

  testWidgets('OHOS reports rich text runs as spans', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The paragraph reports its own (ambient, Material-less) default size and
    // each run only the size it sets itself, like an ArkUI Text with Spans.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const Center(
        child: Text.rich(
          TextSpan(
            children: <TextSpan>[
              TextSpan(text: 'Hello ', style: TextStyle(fontSize: 24.0)),
              TextSpan(text: 'World', style: TextStyle(fontSize: 18.0)),
            ],
          ),
        ),
      ),
    );
    final Map<String, Object?> rich = nodes.singleWhere(
      (Map<String, Object?> node) => node['spans'] != null,
    );
    expect(rich['fontSize'], 14.0);
    expect(rich, isNot(containsPair('span', anything)));
    expect(runsOf(rich), <Object?>[
      <String, Object?>{'text': 'Hello ', 'fontSize': 24.0},
      <String, Object?>{'text': 'World', 'fontSize': 18.0},
    ]);
    handle.dispose();
  });

  testWidgets('OHOS reports runs around an inline widget as spans', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const Center(
        child: Text.rich(
          TextSpan(
            children: <InlineSpan>[
              // A colored box inside the placeholder is not an image: it is no
              // Inspector box. Its color stays in the semantics tree, where
              // the framework always put it, so that tree is left as it was.
              WidgetSpan(
                child: SizedBox(width: 10, height: 10, child: ColoredBox(color: Color(0xFF1E88E5))),
              ),
              TextSpan(text: 'a', style: TextStyle(fontSize: 24.0)),
              TextSpan(text: 'b', style: TextStyle(fontSize: 18.0)),
            ],
          ),
        ),
      ),
    );
    expect(nodes.where((Map<String, Object?> node) => node['boxes'] != null), isEmpty);
    final Map<String, Object?> rich = nodes.singleWhere(
      (Map<String, Object?> node) => node['spans'] != null,
    );
    expect(rich['fontSize'], 14.0);
    expect(runsOf(rich), <Object?>[
      <String, Object?>{'text': 'a', 'fontSize': 24.0},
      <String, Object?>{'text': 'b', 'fontSize': 18.0},
    ]);
    handle.dispose();
  });

  testWidgets('OHOS reports tap-recognizer runs as Span nodes', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Runs the framework splits into real nodes (recognizers) show up as Span
    // nodes with their own size, bound to their text, instead of virtual
    // spans.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Text.rich(
          TextSpan(
            children: <TextSpan>[
              TextSpan(
                text: 'link',
                style: const TextStyle(fontSize: 22.0),
                recognizer: TapGestureRecognizer()..onTap = () {},
              ),
              const TextSpan(text: ' tail', style: TextStyle(fontSize: 12.0)),
            ],
          ),
        ),
      ),
    );
    final Map<String, Object?> link = nodeByLabel(nodes, tester, 'link');
    final Map<String, Object?> tail = nodeByLabel(nodes, tester, ' tail');
    expect(link['span'], isTrue);
    expect(link['fontSize'], 22.0);
    expect(tail['span'], isTrue);
    expect(tail['fontSize'], 12.0);
    final Map<String, Object?> paragraph = nodes.singleWhere(
      (Map<String, Object?> node) => node['span'] != true && node['fontSize'] == 14.0,
    );
    expect(paragraph, isNot(containsPair('spans', anything)));
    // Clicking a Span highlights its whole paragraph, as a native one does:
    // each node carries the rect of the paragraph next to its own, and none
    // repeats its run as a virtual Span.
    final RenderParagraph renderParagraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText),
    );
    final Rect paragraphRect = inPhysicalUnits(
      tester,
      renderParagraph.localToGlobal(Offset.zero) & renderParagraph.size,
    );
    final paragraphEdges = <double>[
      paragraphRect.left,
      paragraphRect.top,
      paragraphRect.right,
      paragraphRect.bottom,
    ];
    expect(link['rect'], paragraphEdges);
    expect(tail['rect'], paragraphEdges);
    expect(link, isNot(containsPair('spans', anything)));
    handle.dispose();
  });

  testWidgets('OHOS a single-run rich text reports the size of its run', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Text.rich wraps the caller's span in a root that carries the ambient
    // style and no text: the node is that one run and shows no Span, so it
    // reports the size the text is laid out at.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const Center(
        child: Text.rich(TextSpan(text: 'A', style: TextStyle(fontSize: 24.0))),
      ),
    );
    final Map<String, Object?> node = nodeByLabel(nodes, tester, 'A');
    expect(node['fontSize'], 24.0);
    expect(node, isNot(containsPair('spans', anything)));
    handle.dispose();
  });

  testWidgets('OHOS a merge root keeps the runs of the nodes split out under it', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The recognizer run is a node of its own, which MergeSemantics folds
    // into its root: the root then shows it as a virtual Span between the
    // other two runs, each with its own size.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Directionality(
        textDirection: TextDirection.ltr,
        child: MergeSemantics(
          child: Text.rich(
            TextSpan(
              children: <InlineSpan>[
                const TextSpan(text: 'a', style: TextStyle(fontSize: 10.0)),
                TextSpan(
                  text: 'link',
                  style: const TextStyle(fontSize: 20.0),
                  recognizer: TapGestureRecognizer()..onTap = () {},
                ),
                const TextSpan(text: 'b', style: TextStyle(fontSize: 12.0)),
              ],
            ),
          ),
        ),
      ),
    );
    final Map<String, Object?> merged = nodes.singleWhere(
      (Map<String, Object?> node) => node['spans'] != null,
    );
    expect(merged['span'], isNot(isTrue));
    expect(runsOf(merged), <Object?>[
      <String, Object?>{'text': 'a', 'fontSize': 10.0},
      <String, Object?>{'text': 'link', 'fontSize': 20.0},
      <String, Object?>{'text': 'b', 'fontSize': 12.0},
    ]);
    handle.dispose();
  });

  testWidgets(
    'OHOS recognizer run without an explicit size reports the default, not the paragraph size',
    (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      // A run inheriting the paragraph size reports the default 14 as a real
      // Span node, not the paragraph's own 20; the same goes for a run after a
      // leading placeholder.
      final List<Map<String, Object?>> nodes = await pumpForNodes(
        tester,
        Center(
          child: Text.rich(
            TextSpan(
              children: <InlineSpan>[
                const WidgetSpan(child: SizedBox(width: 10, height: 10)),
                TextSpan(text: 'link1', recognizer: TapGestureRecognizer()..onTap = () {}),
                const WidgetSpan(child: SizedBox(width: 10, height: 10)),
                TextSpan(
                  text: 'link2',
                  style: const TextStyle(fontSize: 24.0),
                  recognizer: TapGestureRecognizer()..onTap = () {},
                ),
                const TextSpan(text: ' tail', style: TextStyle(fontSize: 12.0)),
              ],
            ),
            style: const TextStyle(fontSize: 20.0),
          ),
        ),
      );
      expect(nodeByLabel(nodes, tester, 'link1')['fontSize'], 14.0);
      expect(nodeByLabel(nodes, tester, 'link2')['fontSize'], 24.0);
      expect(nodeByLabel(nodes, tester, ' tail')['fontSize'], 12.0);
      handle.dispose();
    },
  );

  testWidgets('OHOS runs merged next to a recognizer run report their own sizes', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The framework merges the plain runs next to a recognizer run into one
    // node; the Inspector still shows each run with its own size under it.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Text.rich(
          TextSpan(
            children: <TextSpan>[
              const TextSpan(text: 'a', style: TextStyle(fontSize: 10.0)),
              const TextSpan(text: 'b', style: TextStyle(fontSize: 20.0)),
              TextSpan(
                text: 'tap',
                style: const TextStyle(fontSize: 16.0),
                recognizer: TapGestureRecognizer()..onTap = () {},
              ),
            ],
          ),
        ),
      ),
    );
    final Map<String, Object?> merged = nodeByLabel(nodes, tester, 'ab');
    expect(merged['span'], isNot(isTrue));
    // The group is the paragraph's own node: it keeps the paragraph's size.
    expect(merged['fontSize'], 14.0);
    expect(runsOf(merged), <Object?>[
      <String, Object?>{'text': 'a', 'fontSize': 10.0},
      <String, Object?>{'text': 'b', 'fontSize': 20.0},
    ]);
    final Map<String, Object?> tap = nodeByLabel(nodes, tester, 'tap');
    expect(tap['span'], isTrue);
    expect(tap['fontSize'], 16.0);
    expect(tap, isNot(containsPair('spans', anything)));
    handle.dispose();
  });

  testWidgets('OHOS resends a node whose run size changed', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        messages.add(jsonDecode(utf8.decode(data!.buffer.asUint8List())) as Map<String, Object?>);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    Widget rich(double size) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: Text.rich(
          TextSpan(
            children: <TextSpan>[
              TextSpan(
                text: 'a',
                style: TextStyle(fontSize: size),
              ),
              const TextSpan(text: 'b', style: TextStyle(fontSize: 18.0)),
            ],
          ),
        ),
      ),
    );

    await tester.pumpWidget(rich(24));
    messages.clear();
    await tester.pumpWidget(rich(12));
    final List<Map<String, Object?>> nodes = (messages.last['nodes']! as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(
      runsOf(nodes.singleWhere((Map<String, Object?> node) => node['spans'] != null)),
      <Object?>[
        <String, Object?>{'text': 'a', 'fontSize': 12.0},
        <String, Object?>{'text': 'b', 'fontSize': 18.0},
      ],
    );
    handle.dispose();
  });

  testWidgets('OHOS a node with two rich paragraphs keeps both run lists', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      GestureDetector(
        onTap: () {},
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text.rich(
              TextSpan(
                children: <TextSpan>[
                  TextSpan(text: 'a1', style: TextStyle(fontSize: 24.0)),
                  TextSpan(text: 'a2', style: TextStyle(fontSize: 18.0)),
                ],
              ),
            ),
            Text.rich(
              TextSpan(
                children: <TextSpan>[
                  TextSpan(text: 'b1', style: TextStyle(fontSize: 26.0)),
                  TextSpan(text: 'b2', style: TextStyle(fontSize: 13.0)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final Map<String, Object?> tapped = nodes.singleWhere(
      (Map<String, Object?> node) => node['spans'] != null,
    );
    expect(
      runsOf(tapped).map((Map<String, Object?> run) => '${run['text']}:${run['fontSize']}'),
      <String>['a1:24.0', 'a2:18.0', 'b1:26.0', 'b2:13.0'],
    );
    handle.dispose();
  });

  testWidgets('OHOS empty runs are not reported', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const Center(
        child: Text.rich(
          TextSpan(
            children: <TextSpan>[
              TextSpan(text: 'a', style: TextStyle(fontSize: 24.0)),
              TextSpan(text: '', style: TextStyle(fontSize: 14.0)),
              TextSpan(text: 'b', style: TextStyle(fontSize: 12.0)),
            ],
          ),
        ),
      ),
    );
    expect(
      runsOf(nodes.singleWhere((Map<String, Object?> node) => node['spans'] != null)),
      <Object?>[
        <String, Object?>{'text': 'a', 'fontSize': 24.0},
        <String, Object?>{'text': 'b', 'fontSize': 12.0},
      ],
    );
    handle.dispose();
  });

  testWidgets('OHOS runs carry the paragraph rect even when merged into a card', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Semantics(
          container: true,
          label: 'card',
          child: const SizedBox(
            width: 300,
            height: 200,
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Text.rich(
                TextSpan(
                  children: <TextSpan>[
                    TextSpan(text: 'Hello ', style: TextStyle(fontSize: 24.0)),
                    TextSpan(text: 'World', style: TextStyle(fontSize: 18.0)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(find.byType(RichText));
    final Rect paragraphRect = inPhysicalUnits(
      tester,
      paragraph.localToGlobal(Offset.zero) & paragraph.size,
    );
    final Map<String, Object?> card = nodes.singleWhere(
      (Map<String, Object?> node) => node['spans'] != null,
    );
    for (final Map<String, Object?> span
        in (card['spans']! as List<Object?>).cast<Map<String, Object?>>()) {
      final List<double> rect = (span['rect']! as List<Object?>).cast<double>();
      expect(Rect.fromLTRB(rect[0], rect[1], rect[2], rect[3]), paragraphRect);
    }
    // Within the 300x200 card.
    final double ratio = tester.view.devicePixelRatio;
    expect(paragraphRect.width, lessThan(300 * ratio));
    expect(paragraphRect.height, lessThan(200 * ratio));
    handle.dispose();
  });

  testWidgets('OHOS reports a run rect where the semantics tree has it, in physical units', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Like the engine's own node rects, which the semantics tree holds in
    // physical units: a run rect in the logical pixels of the render tree
    // lands too small, toward the origin.
    const ratio = 2.5;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const Center(
        child: Text.rich(
          TextSpan(
            children: <TextSpan>[
              TextSpan(text: 'Hello ', style: TextStyle(fontSize: 24.0)),
              TextSpan(text: 'World', style: TextStyle(fontSize: 18.0)),
            ],
          ),
        ),
      ),
    );
    final SemanticsNode paragraph = semanticsNodeWithLabel(tester, 'Hello World');
    final Rect paragraphRect = engineRectOf(paragraph);
    // 234 wide and 24 high in logical pixels.
    expect(paragraphRect.size, const Size(234 * ratio, 24 * ratio));
    final Map<String, Object?> reported = nodes.singleWhere(
      (Map<String, Object?> node) => node['id'] == paragraph.id,
    );
    expect(runRectsOf(reported), everyElement(paragraphRect));
    handle.dispose();
  });

  testWidgets('OHOS resends the runs of a node that only an ancestor moved', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The engine moves a node with the transforms of its ancestors, but not
    // the rects of the runs it reports: a node that did not get dirty itself
    // is sent again when an ancestor did, with the rects of now.
    final offset = ValueNotifier<Offset>(Offset.zero);
    addTearDown(offset.dispose);
    final List<Map<String, Object?>> messages = recordSidecar(tester);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder<Offset>(
            valueListenable: offset,
            builder: (BuildContext context, Offset value, Widget? child) {
              return Transform.translate(offset: value, child: child);
            },
            child: Semantics(
              container: true,
              label: 'card',
              child: Semantics(
                container: true,
                child: const Text.rich(
                  TextSpan(
                    children: <TextSpan>[
                      TextSpan(text: 'a ', style: TextStyle(fontSize: 24.0)),
                      TextSpan(text: 'b', style: TextStyle(fontSize: 18.0)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final SemanticsNode paragraph = semanticsNodeWithLabel(tester, 'a b');
    final Rect before = engineRectOf(paragraph);
    expect(runRectsOf(lastAttributesOf(messages)[paragraph.id]!), everyElement(before));
    final int count = messages.length;
    offset.value = const Offset(100, 0);
    await tester.pump();
    // The card got dirty; the rich text below it did not, and is sent again.
    final Map<int, Map<String, Object?>> sent = lastAttributesOf(messages.sublist(count));
    expect(sent.keys, contains(semanticsNodeWithLabel(tester, 'card').id));
    expect(sent.keys, contains(paragraph.id));
    final Rect moved = engineRectOf(paragraph);
    expect(moved, before.shift(const Offset(100, 0) * tester.view.devicePixelRatio));
    expect(runRectsOf(lastAttributesOf(messages)[paragraph.id]!), everyElement(moved));
    handle.dispose();
  });

  testWidgets('OHOS runs of a page pushed by a sliding route carry their final rect', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Every frame of the transition gets the node above the transform of the
    // page dirty. The rich text of a list item below it is not dirty once
    // laid out, as a shift within the page clips nothing new, so its runs
    // would otherwise keep a rect from the middle of the transition.
    final List<Map<String, Object?>> messages = recordSidecar(tester);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Navigator(
          key: navigator,
          onGenerateRoute: (RouteSettings settings) => PageRouteBuilder<void>(
            pageBuilder:
                (
                  BuildContext context,
                  Animation<double> animation,
                  Animation<double> secondaryAnimation,
                ) => const Text('home'),
          ),
        ),
      ),
    );
    navigator.currentState!.push(
      PageRouteBuilder<void>(
        pageBuilder:
            (
              BuildContext context,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
            ) => Padding(
              // Room for the shift of the transition, so that it clips nothing.
              padding: const EdgeInsets.all(100),
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: 40,
                itemBuilder: (BuildContext context, int index) => index == 0
                    ? const Text.rich(
                        TextSpan(
                          children: <TextSpan>[
                            TextSpan(text: 'a ', style: TextStyle(fontSize: 24.0)),
                            TextSpan(text: 'b', style: TextStyle(fontSize: 18.0)),
                          ],
                        ),
                      )
                    : Text('item $index'),
              ),
            ),
        transitionsBuilder:
            (
              BuildContext context,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
              Widget? child,
            ) {
              return Transform.translate(
                offset: Offset(100 * (1 - animation.value), 0),
                child: child,
              );
            },
      ),
    );
    await tester.pumpAndSettle();
    final SemanticsNode paragraph = semanticsNodeWithLabel(tester, 'a b');
    expect(
      runRectsOf(lastAttributesOf(messages)[paragraph.id]!),
      everyElement(engineRectOf(paragraph)),
    );
    handle.dispose();
  });

  testWidgets('OHOS inspector attributes leave the real semantics tree alone', (
    WidgetTester tester,
  ) async {
    // What goes to the engine with the semantics update does not depend on
    // whether the sidecar is collected: the same tree either way.
    final SemanticsHandle handle = tester.ensureSemantics();
    Widget tree() => Directionality(
      textDirection: TextDirection.ltr,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const Text.rich(
            TextSpan(
              children: <TextSpan>[
                TextSpan(text: 'a ', style: TextStyle(fontSize: 24.0)),
                TextSpan(text: 'b', style: TextStyle(fontSize: 18.0)),
              ],
            ),
          ),
          const SizedBox(
            width: 200,
            height: 60,
            child: ColoredBox(
              color: Color(0xFF111111),
              child: Center(
                child: SizedBox(
                  width: 100,
                  height: 30,
                  child: ColoredBox(color: Color(0xFF222222)),
                ),
              ),
            ),
          ),
          Text.rich(
            TextSpan(
              children: <TextSpan>[
                TextSpan(
                  text: 'link',
                  style: const TextStyle(fontSize: 22.0),
                  recognizer: TapGestureRecognizer()..onTap = () {},
                ),
                const TextSpan(text: ' tail', style: TextStyle(fontSize: 12.0)),
              ],
            ),
          ),
        ],
      ),
    );
    debugOhosSemanticsEnabledOverride = false;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    await tester.pumpWidget(tree());
    await tester.pumpAndSettle();
    final String off = semanticsTreeOf(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    debugOhosSemanticsEnabledOverride = true;
    await tester.pumpWidget(tree());
    await tester.pumpAndSettle();
    expect(semanticsTreeOf(tester), off);
    handle.dispose();
  });

  testWidgets('OHOS unpaired surrogates in a run are replaced, not dropped', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // A lone surrogate would make the engine reject the whole message; it is
    // replaced with U+FFFD and the other runs stay intact. The run text is
    // reported by a render object directly because a TextSpan refuses
    // ill-formed UTF-16 in debug.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      _SpansSemantics(
        spans: <SemanticsTextSpan>[
          (text: String.fromCharCodes(<int>[0x61, 0xD800, 0x62]), fontSize: 24.0, paragraph: 0),
          // A well-formed pair, an emoji and a CJK extension character, goes
          // through untouched.
          (text: 'c \u{1F600}\u{20000}', fontSize: 18.0, paragraph: 0),
        ],
        child: const SizedBox(width: 10, height: 10),
      ),
    );
    expect(
      runsOf(nodes.singleWhere((Map<String, Object?> node) => node['spans'] != null)),
      <Object?>[
        <String, Object?>{'text': 'a\uFFFDb', 'fontSize': 24.0},
        <String, Object?>{'text': 'c \u{1F600}\u{20000}', 'fontSize': 18.0},
      ],
    );
    handle.dispose();
  });

  testWidgets('OHOS runs leave their rect out until the paragraph is laid out', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // A run whose paragraph has no rect yet must not carry "rect": null, which
    // would make the engine reject the whole message; the engine then falls
    // back to the node's rect.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const _SpansSemantics(
        spans: <SemanticsTextSpan>[(text: 'a', fontSize: 24.0, paragraph: 7)],
        child: SizedBox(width: 10, height: 10),
      ),
    );
    final Map<String, Object?> node = nodes.singleWhere(
      (Map<String, Object?> node) => node['spans'] != null,
    );
    final List<Map<String, Object?>> spans = (node['spans']! as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(spans.single, <String, Object?>{'text': 'a', 'fontSize': 24.0});
    handle.dispose();
  });

  testWidgets('OHOS drops only the runs of a node too large for one message', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    // 64 runs of 20 KB exceed the engine's 1 MiB cap on their own, and the
    // engine drops a message over it whole: that node goes without its runs,
    // in a message of its own, and the small attributes still arrive.
    final sizes = <int>[];
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        sizes.add(data!.lengthInBytes);
        messages.add(jsonDecode(utf8.decode(data.buffer.asUint8List())) as Map<String, Object?>);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    final String text = 'a' * (20 * 1024);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: _StyleSemantics(
          fontSize: 18,
          color: 0xff112233,
          child: _SpansSemantics(
            spans: List<SemanticsTextSpan>.generate(
              64,
              (int i) => (text: text, fontSize: 12.0, paragraph: 7),
            ),
            child: const SizedBox(width: 10, height: 10),
          ),
        ),
      ),
    );
    expect(sizes, everyElement(lessThanOrEqualTo(1024 * 1024)));
    final nodes = <Map<String, Object?>>[
      for (final Map<String, Object?> message in messages) ...nodesOf(message),
    ];
    Map<String, Object?> latestFor(int id) {
      return nodes.lastWhere((Map<String, Object?> node) => node['id'] == id);
    }

    final int runsId = tester.getSemantics(find.byType(_SpansSemantics)).id;
    expect(latestFor(runsId).containsKey('spans'), isFalse);
    // It travelled alone: nothing small was dropped with it.
    final Map<String, Object?> runsMessage = messages.lastWhere(
      (Map<String, Object?> message) =>
          nodesOf(message).any((Map<String, Object?> node) => node['id'] == runsId),
    );
    expect(nodesOf(runsMessage), hasLength(1));
    final Map<String, Object?> styled = latestFor(
      tester.getSemantics(find.byType(_StyleSemantics)).id,
    );
    expect(styled['fontSize'], 18.0);
    expect(styled['backgroundColor'], 0xff112233);
    handle.dispose();
  });

  testWidgets('OHOS an update too large for one message is sent in several', (
    WidgetTester tester,
  ) async {
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final SemanticsHandle handle = tester.ensureSemantics();
    // No node is too big on its own, only the update is: every run arrives,
    // in as many messages as it takes within the engine's caps, each with a
    // sequence of its own.
    final sizes = <int>[];
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        sizes.add(data!.lengthInBytes);
        messages.add(jsonDecode(utf8.decode(data.buffer.asUint8List())) as Map<String, Object?>);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    final String text = 'a' * (20 * 1024);
    final runs = List<SemanticsTextSpan>.generate(
      32,
      (int i) => (text: text, fontSize: 12.0, paragraph: 7),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (var i = 0; i < 3; i++)
              Semantics(
                container: true,
                child: _SpansSemantics(spans: runs, child: const SizedBox(width: 10, height: 10)),
              ),
          ],
        ),
      ),
    );
    expect(sizes.reduce((int total, int size) => total + size), greaterThan(1024 * 1024));
    expect(messages, hasLength(greaterThan(2)));
    expect(sizes, everyElement(lessThanOrEqualTo(1024 * 1024)));
    expect(
      <int>[for (final Map<String, Object?> message in messages) message['sequence']! as int],
      orderedEquals(
        <int>[for (final Map<String, Object?> message in messages) message['sequence']! as int]
          ..sort(),
      ),
    );
    // The last word on each node carries all of its runs.
    final nodes = <Map<String, Object?>>[
      for (final Map<String, Object?> message in messages) ...nodesOf(message),
    ];
    final runNodeIds = <int>[
      for (final Map<String, Object?> node in nodes)
        if (node['spans'] != null) node['id']! as int,
    ];
    expect(runNodeIds.toSet(), hasLength(3));
    for (final int id in runNodeIds.toSet()) {
      final Map<String, Object?> latest = nodes.lastWhere(
        (Map<String, Object?> node) => node['id'] == id,
      );
      expect(latest['spans']! as List<Object?>, hasLength(32));
    }
    handle.dispose();
  });

  testWidgets('OHOS an update with more nodes than one message takes is sent in several', (
    WidgetTester tester,
  ) async {
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final SemanticsHandle handle = tester.ensureSemantics();
    // The engine takes at most 10000 nodes per message; an update with more
    // would be dropped whole and, the nodes being clean afterwards, never
    // sent again.
    final counts = <int>[];
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        final message = jsonDecode(utf8.decode(data!.buffer.asUint8List())) as Map<String, Object?>;
        counts.add(nodesOf(message).length);
        messages.add(message);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    const nodeCount = 10001;
    // Each node needs a size of its own for the framework to form it.
    const columns = 100;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: <Widget>[
            for (var i = 0; i < nodeCount; i++)
              Positioned(
                left: (i % columns) * 2.0,
                top: (i ~/ columns) * 2.0,
                child: Semantics(
                  container: true,
                  label: 'node $i',
                  child: const SizedBox(width: 2, height: 2),
                ),
              ),
          ],
        ),
      ),
    );
    expect(counts, everyElement(lessThanOrEqualTo(10000)));
    expect(counts.reduce((int total, int count) => total + count), greaterThanOrEqualTo(nodeCount));
    handle.dispose();
  });

  testWidgets('OHOS reports at most 64 runs per node', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Text.rich(
          TextSpan(
            children: List<TextSpan>.generate(
              65,
              (int i) => TextSpan(text: '$i', style: const TextStyle(fontSize: 12.0)),
            ),
          ),
        ),
      ),
    );
    expect(
      (nodes.singleWhere((Map<String, Object?> node) => node['spans'] != null)['spans']!
              as List<Object?>)
          .length,
      64,
    );
    handle.dispose();
  });

  testWidgets('OHOS nested colored boxes report both colors', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The outer color stays on the node; the inner box, whose color would be
    // merged away, is reported as a synthetic box under it.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const ColoredBox(
        color: Color(0xFF111111),
        child: Center(
          child: SizedBox(
            width: 100,
            height: 50,
            child: ColoredBox(color: Color(0xFF222222), child: Text('inner')),
          ),
        ),
      ),
    );
    final Map<String, Object?> outer = nodes.singleWhere(
      (Map<String, Object?> node) => node['backgroundColor'] == 0xFF111111,
    );
    final List<(int, Rect)> boxes = boxesOf(outer);
    expect(boxes.map(((int, Rect) box) => box.$1), <int>[0xFF222222]);
    final double ratio = tester.view.devicePixelRatio;
    expect(boxes.single.$2.size, const Size(100, 50) * ratio);
    expect(boxes.single.$2.center, tester.getCenter(find.byType(Text)) * ratio);
    handle.dispose();
  });

  testWidgets('OHOS reports a box where the semantics tree has it, in physical units', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The engine draws a synthetic node where the semantics tree has the node
    // that absorbed it, and that tree is in physical units: a rect in the
    // logical pixels of the render tree lands too small, toward the origin.
    const ratio = 2.5;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const ColoredBox(
        color: Color(0xFF111111),
        child: Center(
          child: SizedBox(
            width: 100,
            height: 50,
            child: ColoredBox(color: Color(0xFF222222), child: Text('inner')),
          ),
        ),
      ),
    );
    final SemanticsNode outer = semanticsNodeWithLabel(tester, 'inner');
    final Rect outerRect = engineRectOf(outer);
    expect(outerRect, Offset.zero & tester.view.physicalSize);
    final Map<String, Object?> reported = nodes.singleWhere(
      (Map<String, Object?> node) => node['id'] == outer.id,
    );
    expect(
      boxesOf(reported).single.$2,
      Rect.fromCenter(center: outerRect.center, width: 100 * ratio, height: 50 * ratio),
    );
    handle.dispose();
  });

  testWidgets('OHOS solid box inside a gradient decoration keeps its color', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Like ArkUI: the gradient box reports the default transparent; the solid
    // box inside is a node of its own, which reports its color itself.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: <Color>[Color(0xFFFF0000), Color(0xFF0000FF)]),
        ),
        child: Center(
          child: SizedBox(
            width: 100,
            height: 50,
            child: ColoredBox(color: Color(0xFF222222), child: Text('inner')),
          ),
        ),
      ),
    );
    final Map<String, Object?> page = nodes.singleWhere(
      (Map<String, Object?> node) => node['boxes'] != null,
    );
    expect(boxesOf(page), <(int, Rect)>[
      (0x00000000, inPhysicalUnits(tester, tester.getRect(find.byType(DecoratedBox)))),
    ]);
    expect(nodeByLabel(nodes, tester, 'inner')['backgroundColor'], 0xFF222222);
    handle.dispose();
  });

  testWidgets('OHOS a solid box inside a gradient decoration is a node of its own', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Like ArkUI, where every component is a node: with nothing else semantic
    // inside, the gradient is what the node shows, transparent, and the solid
    // box below it is a node of its own with its color, where it is. Like a
    // list item, the node is the outer widget, which absorbs both.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Semantics(
        container: true,
        child: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: <Color>[Color(0xFFFF0000), Color(0xFF0000FF)]),
          ),
          child: Center(
            child: SizedBox(width: 100, height: 50, child: ColoredBox(color: Color(0xFF222222))),
          ),
        ),
      ),
    );
    final Map<String, Object?> page = nodes.singleWhere(
      (Map<String, Object?> node) => node['boxes'] != null,
    );
    expect(page['backgroundColor'], 0x00000000);
    expect(boxesOf(page), <(int, Rect)>[
      (0xFF222222, inPhysicalUnits(tester, tester.getRect(find.byType(ColoredBox)))),
    ]);
    handle.dispose();
  });

  testWidgets('OHOS colored list items on a colored page do not repeat their color', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Each item is a node of its own that reports its color: a same-colored
    // box under it would show the color twice.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      ColoredBox(
        color: const Color(0xFF111111),
        child: ListView(
          children: const <Widget>[
            ColoredBox(color: Color(0xFF222222), child: Text('one')),
            ColoredBox(color: Color(0xFF333333), child: Text('two')),
          ],
        ),
      ),
    );
    final Map<String, Object?> one = nodeByLabel(nodes, tester, 'one');
    expect(one['backgroundColor'], 0xFF222222);
    expect(one['boxes'], isNull);
    handle.dispose();
  });

  testWidgets('OHOS sibling colored boxes merged into one node both report their color', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Both boxes are absorbed into the container's node, which keeps only the
    // first color: the second one is reported as a synthetic box.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Semantics(
          container: true,
          label: 'card',
          child: const Column(
            children: <Widget>[
              ColoredBox(color: Color(0xFF111111), child: SizedBox(width: 50, height: 20)),
              ColoredBox(color: Color(0xFF222222), child: SizedBox(width: 50, height: 20)),
            ],
          ),
        ),
      ),
    );
    final Map<String, Object?> card = nodeByLabel(nodes, tester, 'card');
    expect(card['backgroundColor'], 0xFF111111);
    expect(boxesOf(card), <(int, Rect)>[
      (0xFF222222, inPhysicalUnits(tester, tester.getRect(find.byType(ColoredBox).at(1)))),
    ]);
    handle.dispose();
  });

  testWidgets('OHOS two same-colored sibling boxes both report their color', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The node keeps the first box's color. Telling "that color is mine"
    // from "that color merely equals mine" is what keeps the second box.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Semantics(
          container: true,
          label: 'card',
          child: const Column(
            children: <Widget>[
              ColoredBox(color: Color(0xFF222222), child: SizedBox(width: 50, height: 20)),
              ColoredBox(color: Color(0xFF222222), child: SizedBox(width: 50, height: 20)),
            ],
          ),
        ),
      ),
    );
    final Map<String, Object?> card = nodeByLabel(nodes, tester, 'card');
    expect(card['backgroundColor'], 0xFF222222);
    expect(boxesOf(card), <(int, Rect)>[
      (0xFF222222, inPhysicalUnits(tester, tester.getRect(find.byType(ColoredBox).at(1)))),
    ]);
    handle.dispose();
  });

  testWidgets('OHOS a box right on a page reports its color under a transparent wrapper', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // A Material app's default route transition wraps a page in a transparent
    // ColoredBox, so the node a box directly on the page belongs to reports
    // the same transparent color. That is no reason to take the box for
    // reported.
    final List<Map<String, Object?>> messages = recordSidecar(tester);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0x00000000),
          child: Center(
            child: Container(
              decoration: BoxDecoration(border: Border.all()),
              child: const Text('t'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect border = tester.getRect(
      find.ancestor(of: find.text('t'), matching: find.byType(Container)),
    );
    final List<(int, Rect)> boxes = allBoxesOf(nodesOf(messages.last));
    expect(boxes.map(((int, Rect) box) => box.$1), <int>[0x00000000]);
    expect(boxes.single.$2, inPhysicalUnits(tester, border));
    handle.dispose();
  });

  testWidgets('OHOS a colored shape decoration is an Inspector box, not a merge point', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const DecoratedBox(
        decoration: ShapeDecoration(color: Color(0xFFFF0000), shape: RoundedRectangleBorder()),
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[Text('a'), Text('b')]),
      ),
    );
    // Two texts, two nodes: the container never reported its color to the
    // semantics tree and must not start merging what it holds.
    expect(tester.getSemantics(find.text('a')).id, isNot(tester.getSemantics(find.text('b')).id));
    expect(
      nodes.where((Map<String, Object?> node) => node['backgroundColor'] == 0xFFFF0000),
      isEmpty,
    );
    final List<(int, Rect)> boxes = allBoxesOf(nodes);
    expect(boxes.map(((int, Rect) box) => box.$1), <int>[0xFFFF0000]);
    expect(boxes.single.$2, inPhysicalUnits(tester, tester.getRect(find.byType(Column))));
    handle.dispose();
  });

  testWidgets('OHOS a colored box in an inline placeholder merges its texts as before', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The box is no Inspector box, and what it holds is merged the way the
    // framework always merged it, by the color the box reports to the real
    // semantics tree.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Text.rich(
          TextSpan(
            children: <InlineSpan>[
              TextSpan(text: 'link', recognizer: TapGestureRecognizer()..onTap = () {}),
              const WidgetSpan(
                child: ColoredBox(
                  color: Color(0xFF222222),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[Text('a'), Text('b')],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final SemanticsNode merged = tester.getSemantics(find.text('a'));
    expect(merged.label, 'a\nb');
    expect(identical(merged, tester.getSemantics(find.text('b'))), isTrue);
    expect(merged.getSemanticsData().backgroundColor, 0xFF222222);
    expect(nodes.where((Map<String, Object?> node) => node['boxes'] != null), isEmpty);
    handle.dispose();
  });

  testWidgets('OHOS two boxes of a rich-text placeholder are not reported', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Two same-colored boxes that merge into one node: were they registered,
    // the first would still hide behind the node's own color, and only the
    // second one would show.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const Center(
        child: Text.rich(
          TextSpan(
            children: <InlineSpan>[
              TextSpan(text: 'a'),
              WidgetSpan(
                child: ColoredBox(color: Color(0xFF334455), child: SizedBox(width: 12, height: 12)),
              ),
              WidgetSpan(
                child: ColoredBox(color: Color(0xFF334455), child: SizedBox(width: 12, height: 12)),
              ),
              TextSpan(text: 'b'),
            ],
          ),
        ),
      ),
    );
    // What they hold is still merged into one node, which shows the color like
    // the framework always did.
    final SemanticsNode merged = semanticsNodeWithLabel(tester, 'a\nb');
    expect(merged.getSemanticsData().backgroundColor, 0xFF334455);
    expect(allBoxesOf(nodes), isEmpty);
    handle.dispose();
  });

  testWidgets('OHOS boxes of an editable placeholder are not reported either', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // A WidgetSpan of an editable is not an ArkUI Span either: the rule of a
    // rich-text paragraph applies to it. Two same-colored boxes, since without
    // the rule the first would still hide behind the node's own color.
    final TextEditingController controller = _SpanController(
      const TextSpan(
        children: <InlineSpan>[
          TextSpan(text: 'a'),
          WidgetSpan(
            child: ColoredBox(color: Color(0xFF334455), child: SizedBox(width: 12, height: 12)),
          ),
          WidgetSpan(
            child: ColoredBox(color: Color(0xFF334455), child: SizedBox(width: 12, height: 12)),
          ),
          TextSpan(text: 'b'),
        ],
      ),
    );
    addTearDown(controller.dispose);
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      MediaQuery(
        data: const MediaQueryData(),
        child: EditableText(
          controller: controller,
          focusNode: FocusNode(),
          style: const TextStyle(fontSize: 14),
          cursorColor: const Color(0xFF000000),
          backgroundCursorColor: const Color(0xFF9E9E9E),
        ),
      ),
    );
    expect(allBoxesOf(nodes), isEmpty);
    handle.dispose();
  });

  testWidgets('OHOS boxes kept out of the semantics tree are not reported', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // An Offstage subtree and the hidden pages of an IndexedStack are laid
    // out like anything else, so their boxes get registered all the same: the
    // Inspector only shows the ones that are in the semantics tree.
    final page = ValueNotifier<int>(0);
    final boxed = ValueNotifier<bool>(true);
    addTearDown(page.dispose);
    addTearDown(boxed.dispose);
    final List<Map<String, Object?>> messages = recordSidecar(tester);
    Widget colored(int outer, int inner) {
      return ColoredBox(
        color: Color(outer),
        child: Center(
          child: ColoredBox(color: Color(inner), child: const SizedBox(width: 10, height: 10)),
        ),
      );
    }

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: <Widget>[
            const Offstage(
              child: ColoredBox(color: Color(0xFFAA0000), child: SizedBox(width: 30, height: 30)),
            ),
            // A card that keeps its node, through its text, when its box goes
            // offstage. Its slot keeps its size, so nothing changes but the
            // tree.
            Semantics(
              container: true,
              label: 'card',
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(
                    width: 50,
                    height: 20,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: boxed,
                      builder: (BuildContext context, bool value, Widget? child) {
                        return Offstage(
                          offstage: !value,
                          child: DecoratedBox(
                            decoration: BoxDecoration(border: Border.all()),
                            child: const SizedBox.expand(),
                          ),
                        );
                      },
                    ),
                  ),
                  const Text('keep'),
                ],
              ),
            ),
            SizedBox(
              width: 100,
              height: 100,
              child: ValueListenableBuilder<int>(
                valueListenable: page,
                builder: (BuildContext context, int index, Widget? child) {
                  return IndexedStack(
                    index: index,
                    children: <Widget>[
                      colored(0xFFFF0000, 0xFF110011),
                      colored(0xFF0000FF, 0xFF001122),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final int card = semanticsNodeWithLabel(tester, 'card\nkeep').id;
    Map<String, Object?> cardNode() {
      return nodesOf(messages.last).singleWhere((Map<String, Object?> node) => node['id'] == card);
    }

    List<int> boxColors() {
      return allBoxesOf(nodesOf(messages.last)).map(((int, Rect) box) => box.$1).toList();
    }

    // The card's border and the inner box of the page on show: the page's own
    // color is its node's, and the Offstage box and the hidden page are out
    // of the tree.
    expect(boxColors(), unorderedEquals(<int>[0x00000000, 0xFF110011]));
    page.value = 1;
    await tester.pumpAndSettle();
    expect(boxColors(), unorderedEquals(<int>[0x00000000, 0xFF001122]));
    // The card stays in the tree while its box leaves it: it is repeated
    // without "boxes", so that the engine drops the synthetic node it had
    // added for the box.
    boxed.value = false;
    await tester.pumpAndSettle();
    expect(cardNode(), isNot(containsPair('boxes', anything)));
    boxed.value = true;
    await tester.pumpAndSettle();
    expect(boxesOf(cardNode()), hasLength(1));
    handle.dispose();
  });

  testWidgets('OHOS a box that appears or goes without a semantics update is sent', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Swapping the decoration of one render object changes no semantics
    // configuration, so no semantics update follows: the message goes out at
    // the end of the frame, and the engine drops the boxes of a node repeated
    // without them.
    final bordered = ValueNotifier<bool>(true);
    addTearDown(bordered.dispose);
    final List<Map<String, Object?>> messages = recordSidecar(tester);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: bordered,
            builder: (BuildContext context, bool value, Widget? child) {
              return DecoratedBox(
                decoration: value
                    ? BoxDecoration(border: Border.all())
                    : const FlutterLogoDecoration(),
                child: const SizedBox(width: 50, height: 20),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final int owner = tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!.id;
    Map<String, Object?> boxNode() {
      return nodesOf(messages.last).singleWhere((Map<String, Object?> node) => node['id'] == owner);
    }

    expect(boxesOf(boxNode()), hasLength(1));
    int count = messages.length;
    bordered.value = false;
    await tester.pump();
    expect(messages.length, count + 1);
    expect(boxNode(), isNot(containsPair('boxes', anything)));
    count = messages.length;
    bordered.value = true;
    await tester.pump();
    expect(messages.length, count + 1);
    expect(boxesOf(boxNode()), hasLength(1));
    handle.dispose();
  });

  testWidgets('OHOS a node that only gained a box is sent with its current attributes', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The card's configuration does not change when a border appears under
    // it, so no semantics update carries it: its attributes are read for the
    // message all the same.
    final bordered = ValueNotifier<bool>(false);
    addTearDown(bordered.dispose);
    final List<Map<String, Object?>> messages = recordSidecar(tester);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Semantics(
            container: true,
            label: 'card',
            child: ValueListenableBuilder<bool>(
              valueListenable: bordered,
              builder: (BuildContext context, bool value, Widget? child) {
                return DecoratedBox(
                  decoration: value
                      ? BoxDecoration(border: Border.all())
                      : const FlutterLogoDecoration(),
                  child: const SizedBox(width: 50, height: 20),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final int card = semanticsNodeWithLabel(tester, 'card').id;
    expect(
      nodesOf(messages.last).singleWhere((Map<String, Object?> node) => node['id'] == card),
      isNot(containsPair('boxes', anything)),
    );
    bordered.value = true;
    await tester.pump();
    final Map<String, Object?> node = nodesOf(
      messages.last,
    ).singleWhere((Map<String, Object?> node) => node['id'] == card);
    expect(node['backgroundColor'], isNull);
    expect(boxesOf(node), hasLength(1));
    handle.dispose();
  });

  testWidgets('OHOS reports at most 64 boxes per node', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The engine would drop the whole message over that.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: List<Widget>.generate(
            65,
            (int i) => Container(
              decoration: BoxDecoration(border: Border.all()),
              child: const SizedBox(width: 10, height: 2),
            ),
          ),
        ),
      ),
    );
    expect(allBoxesOf(nodes), hasLength(kMaxOhosInspectorBoxes));
    handle.dispose();
  });

  testWidgets('OHOS a box without finite bounds is reported empty', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // A rect that is not finite would make the engine reject the whole
    // message.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      const Center(child: _NanBoundsSemantics(child: SizedBox(width: 10, height: 10))),
    );
    expect(allBoxesOf(nodes), <(int, Rect)>[(0xFF010203, Rect.zero)]);
    handle.dispose();
  });

  testWidgets('OHOS box under MergeSemantics attaches to the merge root', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The container's node is merged into the MergeSemantics node, the only
    // one the engine has: the inner box must hang there, not on a lost id.
    final List<Map<String, Object?>> nodes = await pumpForNodes(
      tester,
      MergeSemantics(
        child: Semantics(
          container: true,
          child: const ColoredBox(
            color: Color(0xFF111111),
            child: Center(
              child: ColoredBox(color: Color(0xFF222222), child: Text('inner')),
            ),
          ),
        ),
      ),
    );
    final List<Map<String, Object?>> withBoxes = nodes
        .where((Map<String, Object?> node) => node['boxes'] != null)
        .toList();
    expect(withBoxes, hasLength(1));
    expect(withBoxes.single['id'], tester.getSemantics(find.byType(MergeSemantics)).id);
    handle.dispose();
  });

  testWidgets('OHOS nested colored boxes leave label and tap on one node', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // The real semantics tree is untouched: the text keeps its label and the
    // tap action of the GestureDetector above it; the card color rides on the
    // sidecar.
    await pumpForNodes(
      tester,
      ColoredBox(
        color: const Color(0xFFEEEEEE),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: const SizedBox(
              width: 200,
              height: 60,
              child: ColoredBox(
                color: Color(0xFF222222),
                child: Center(child: Text('Open')),
              ),
            ),
          ),
        ),
      ),
    );
    final SemanticsNode open = tester.getSemantics(find.text('Open'));
    expect(open.label, 'Open');
    expect(open.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });

  for (final (String name, BoxDecoration decoration) in <(String, BoxDecoration)>[
    ('border', BoxDecoration(border: Border.all(color: const Color(0xFF999999)))),
    (
      'gradient',
      const BoxDecoration(
        gradient: LinearGradient(colors: <Color>[Color(0xFFFF0000), Color(0xFF0000FF)]),
      ),
    ),
  ]) {
    testWidgets('OHOS $name-decorated containers leave sibling texts as separate nodes', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      // The decoration is not written into the real configuration, so its
      // texts stay separate nodes; the Inspector gets the transparent box
      // through the sidecar instead.
      final List<Map<String, Object?>> nodes = await pumpForNodes(
        tester,
        DecoratedBox(
          decoration: decoration,
          child: const Column(children: <Widget>[Text('a'), Text('b')]),
        ),
      );
      expect(tester.getSemantics(find.text('a')).id, isNot(tester.getSemantics(find.text('b')).id));
      expect(tester.getSemantics(find.text('a')).label, 'a');
      expect(tester.getSemantics(find.text('b')).label, 'b');
      final List<int> boxColors = nodes
          .where((Map<String, Object?> node) => node['boxes'] != null)
          .expand(boxesOf)
          .map(((int, Rect) box) => box.$1)
          .toList();
      expect(boxColors, <int>[0x00000000]);
      handle.dispose();
    });
  }

  // Each scrollable case is its own test so the node is described from a
  // fresh tree, like the first frame of an app.
  final items = List<Widget>.generate(20, (int i) => Text('item $i'));
  final scrollables = <String, (Widget, bool, bool)>{
    // (widget, expected scrollable, whether the content fits): a list whose
    // content overflows is scrollable, whether or not scrolling is enabled; a
    // list whose content fits is not.
    'overflowing list': (ListView(children: items), true, false),
    'overflowing disabled list': (
      ListView(physics: const NeverScrollableScrollPhysics(), children: items),
      true,
      false,
    ),
    'fitting list': (ListView(children: const <Widget>[SizedBox.shrink()]), false, true),
    // Scroll, Grid and PageView report scrollable even when the content fits,
    // shrink-wrapped or inside sliver groups too.
    'fitting scroll': (const SingleChildScrollView(child: SizedBox(height: 10)), true, true),
    'fitting grid': (
      GridView.count(
        crossAxisCount: 2,
        mainAxisExtent: 10,
        children: List<Widget>.generate(4, (int i) => const SizedBox.shrink()),
      ),
      true,
      true,
    ),
    'fitting shrink-wrapped grid': (
      GridView.count(
        shrinkWrap: true,
        crossAxisCount: 2,
        mainAxisExtent: 10,
        children: List<Widget>.generate(4, (int i) => const SizedBox.shrink()),
      ),
      true,
      true,
    ),
    'fitting grid in a sliver group': (
      CustomScrollView(
        slivers: <Widget>[
          SliverMainAxisGroup(
            slivers: <Widget>[
              SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisExtent: 10,
                ),
                delegate: SliverChildListDelegate(
                  List<Widget>.generate(4, (int i) => const SizedBox.shrink()),
                ),
              ),
            ],
          ),
        ],
      ),
      true,
      true,
    ),
    'fitting page view': (PageView(children: const <Widget>[SizedBox.shrink()]), true, true),
    'overflowing grid': (
      GridView.count(
        crossAxisCount: 2,
        children: List<Widget>.generate(4, (int i) => const SizedBox.shrink()),
      ),
      true,
      false,
    ),
    'overflowing horizontal list': (
      ListView(
        scrollDirection: Axis.horizontal,
        children: List<Widget>.generate(4, (int i) => const SizedBox(width: 200)),
      ),
      true,
      false,
    ),
    // A wheel viewport reports scrollable when it fits, like the others.
    'fitting wheel': (
      ListWheelScrollView(itemExtent: 10, children: const <Widget>[SizedBox.shrink()]),
      true,
      true,
    ),
  };
  for (final MapEntry<String, (Widget, bool, bool)> entry in scrollables.entries) {
    testWidgets('OHOS scrollable follows ArkUI: ${entry.key}', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final List<Map<String, Object?>> nodes = await pumpForNodes(
        tester,
        Center(child: SizedBox(width: 300, height: 40, child: entry.value.$1)),
      );
      // The expectation rests on the content fitting or not, so check it. A
      // wheel scrolls through a Scrollable subclass, hence by subtype.
      final ScrollableState scrollable = tester.state<ScrollableState>(
        find.bySubtype<Scrollable>().first,
      );
      final fits = scrollable.position.maxScrollExtent == scrollable.position.minScrollExtent;
      handle.dispose();
      expect(fits, entry.value.$3);
      expect(
        nodes
            .where((Map<String, Object?> node) => node['scrollable'] != null)
            .map((Map<String, Object?> node) => node['scrollable']),
        <Object?>[entry.value.$2],
      );
    });
  }

  testWidgets('OHOS scrollable follows a viewport replaced under a fitting scroll', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final messages = <Map<String, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (data) async {
        messages.add(jsonDecode(utf8.decode(data!.buffer.asUint8List())) as Map<String, Object?>);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    final controller = ScrollController();
    addTearDown(controller.dispose);
    // A grid reports scrollable even when it fits, a list does not; the
    // position, and with it the scroll semantics, stay across the swap.
    Widget view(bool grid) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: 300,
          height: 40,
          child: CustomScrollView(
            controller: controller,
            slivers: <Widget>[
              if (grid)
                SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisExtent: 10,
                  ),
                  delegate: SliverChildListDelegate(
                    List<Widget>.generate(4, (int i) => const SizedBox.shrink()),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildListDelegate(
                    List<Widget>.generate(4, (int i) => const SizedBox.shrink()),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    List<Object?> scrollables() {
      return (messages.last['nodes']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .where((Map<String, Object?> node) => node['scrollable'] != null)
          .map((Map<String, Object?> node) => node['scrollable'])
          .toList();
    }

    await tester.pumpWidget(view(true));
    expect(scrollables(), <Object?>[true]);
    await tester.pumpWidget(view(false));
    expect(scrollables(), <Object?>[false]);
    handle.dispose();
  });

  testWidgets('OHOS batches contain merged nodes and their view IDs', (WidgetTester tester) async {
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    final batches = <(int, Map<int, OhosSemanticsAttributes>)>[];
    SemanticsBinding.instance.onOhosSemanticsAttributes =
        (int viewId, Map<int, OhosSemanticsAttributes> nodes) {
          batches.add((viewId, Map<int, OhosSemanticsAttributes>.of(nodes)));
        };
    addTearDown(() => SemanticsBinding.instance.onOhosSemanticsAttributes = null);
    final SemanticsHandle handle = tester.ensureSemantics();
    final second = _FakeView(tester.view, 202);

    Widget view(ui.FlutterView view, double? size, int? color) => View(
      view: view,
      child: MergeSemantics(
        child: _StyleSemantics(
          fontSize: size,
          color: color,
          child: const SizedBox(width: 10, height: 10),
        ),
      ),
    );

    await tester.pumpWidget(
      wrapWithView: false,
      ViewCollection(
        views: <Widget>[view(tester.view, 18, 0xff112233), view(second, 29, 0xff445566)],
      ),
    );
    final (int, Map<int, OhosSemanticsAttributes>) firstBatch = batches.singleWhere(
      (batch) => batch.$1 == tester.view.viewId,
    );
    final (int, Map<int, OhosSemanticsAttributes>) secondBatch = batches.singleWhere(
      (batch) => batch.$1 == 202,
    );
    final MapEntry<int, OhosSemanticsAttributes> firstEntry = firstBatch.$2.entries.singleWhere(
      (entry) => entry.value == attrs(fontSize: 18.0, backgroundColor: 0xff112233),
    );
    expect(secondBatch.$2.values, contains(attrs(fontSize: 29.0, backgroundColor: 0xff445566)));
    final SemanticsNode root = tester.binding.renderViews
        .singleWhere((renderView) => renderView.flutterView == tester.view)
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!;
    SemanticsNode? merged;
    bool findMerged(SemanticsNode node) {
      if (node.mergeAllDescendantsIntoThisNode) {
        merged = node;
      }
      return true;
    }

    root.visitChildren(findMerged);
    expect(firstEntry.key, merged!.id);

    batches.clear();
    await tester.pumpWidget(
      wrapWithView: false,
      ViewCollection(views: <Widget>[view(tester.view, null, null), view(second, 29, 0xff445566)]),
    );
    expect(
      batches.singleWhere((batch) => batch.$1 == tester.view.viewId).$2[firstEntry.key],
      attrs(),
    );
    handle.dispose();
    debugOhosSemanticsEnabledOverride = null;
  });

  testWidgets('OHOS a view of a ViewCollection reports boxes and run rects', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    // Such a view sends from its own element, as in a multi-window app; the
    // other tests go through the root pipeline owner, which runApp still uses
    // for the default view.
    final second = _FakeView(tester.view, 202);
    final bordered = ValueNotifier<bool>(true);
    addTearDown(bordered.dispose);
    final List<Map<String, Object?>> messages = recordSidecar(tester);
    Widget page() {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ValueListenableBuilder<bool>(
              valueListenable: bordered,
              builder: (BuildContext context, bool value, Widget? child) {
                return DecoratedBox(
                  decoration: value
                      ? BoxDecoration(border: Border.all())
                      : const FlutterLogoDecoration(),
                  child: const SizedBox(width: 40, height: 10),
                );
              },
            ),
            const Text.rich(
              TextSpan(
                children: <TextSpan>[
                  TextSpan(text: 'a', style: TextStyle(fontSize: 24.0)),
                  TextSpan(text: 'b', style: TextStyle(fontSize: 18.0)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    await tester.pumpWidget(
      wrapWithView: false,
      ViewCollection(
        views: <Widget>[
          View(
            view: tester.view,
            child: Directionality(textDirection: TextDirection.ltr, child: page()),
          ),
          View(
            view: second,
            child: Directionality(textDirection: TextDirection.ltr, child: page()),
          ),
        ],
      ),
    );
    final List<Map<String, Object?>> nodes = nodesOf(
      messages.lastWhere((Map<String, Object?> message) => message['viewId'] == 202),
    );
    final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
      find.byType(RichText).at(1),
    );
    final Rect paragraphRect = inPhysicalUnits(
      tester,
      paragraph.localToGlobal(Offset.zero) & paragraph.size,
    );
    final Map<String, Object?> rich = nodes.singleWhere(
      (Map<String, Object?> node) => node['spans'] != null,
    );
    for (final Map<String, Object?> span
        in (rich['spans']! as List<Object?>).cast<Map<String, Object?>>()) {
      final List<double> rect = (span['rect']! as List<Object?>).cast<double>();
      expect(Rect.fromLTRB(rect[0], rect[1], rect[2], rect[3]), paragraphRect);
    }
    expect(allBoxesOf(nodes), hasLength(1));
    // A box that goes in both views at once: each view sends its node again
    // without "boxes", so that the engine drops the synthetic node it had
    // added for the box.
    final boxNode =
        nodes.singleWhere((Map<String, Object?> node) => node['boxes'] != null)['id']! as int;
    final int count = messages.length;
    bordered.value = false;
    await tester.pump();
    final List<Map<String, Object?>> cleared = messages.sublist(count);
    expect(
      cleared.map((Map<String, Object?> message) => message['viewId']),
      unorderedEquals(<int>[tester.view.viewId, second.viewId]),
    );
    for (final message in cleared) {
      final List<Map<String, Object?>> clearedNodes = nodesOf(message);
      expect(clearedNodes.map((Map<String, Object?> node) => node['id']), contains(boxNode));
      expect(allBoxesOf(clearedNodes), isEmpty);
    }
    handle.dispose();
  });

  testWidgets('observer and transport exceptions do not block semantics updates', (
    WidgetTester tester,
  ) async {
    debugOhosSemanticsEnabledOverride = true;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    SemanticsBinding.instance.onOhosSemanticsAttributes = (_, _) => throw StateError('observer');
    addTearDown(() => SemanticsBinding.instance.onOhosSemanticsAttributes = null);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/ohos_inspector_sidecar_experiment',
      (_) => throw StateError('transport'),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'flutter/ohos_inspector_sidecar_experiment',
        null,
      ),
    );
    final SemanticsHandle handle = tester.ensureSemantics();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Semantics(label: 'still works', child: const SizedBox(width: 10, height: 10)),
      ),
    );
    expect(find.bySemanticsLabel('still works'), findsOneWidget);
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('non-OHOS does not emit attribute batches', (WidgetTester tester) async {
    debugOhosSemanticsEnabledOverride = false;
    addTearDown(() => debugOhosSemanticsEnabledOverride = null);
    var called = false;
    SemanticsBinding.instance.onOhosSemanticsAttributes = (_, _) => called = true;
    addTearDown(() => SemanticsBinding.instance.onOhosSemanticsAttributes = null);
    final SemanticsHandle handle = tester.ensureSemantics();
    await tester.pumpWidget(
      const _StyleSemantics(
        fontSize: 12,
        color: 0xff000000,
        child: SizedBox(width: 10, height: 10),
      ),
    );
    expect(called, isFalse);
    // Nor does the rest of the OHOS bookkeeping: the call itself is behind
    // the platform switch, not only what it sends.
    expect(tester.binding.pipelineOwner.semanticsOwner?.ohosViewId, isNull);
    handle.dispose();
  });
}
