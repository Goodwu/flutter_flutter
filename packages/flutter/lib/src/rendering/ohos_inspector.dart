// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// Helpers behind the OHOS Inspector `$attrs` attributes (font size,
/// background color, scrollable). Not exported through
/// `package:flutter/rendering.dart`.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';

import '../semantics/semantics.dart';
import 'box.dart';
import 'object.dart';

/// Lists the spans of [span] that `InlineSpan.getSemanticsInformation` reports,
/// in the same order: every span carrying text plus every placeholder. The
/// returned list therefore lines up with the semantics information entries.
///
/// `Text.rich` nests the caller's spans under a root span carrying the
/// ambient `DefaultTextStyle`; that root carries no text, so it is not part
/// of the list.
@internal
List<InlineSpan> ohosTextRuns(InlineSpan span) {
  final runs = <InlineSpan>[];
  span.visitChildren((InlineSpan visited) {
    runs.add(visited);
    return true;
  });
  return runs;
}

/// The font size reported for a run displayed at [style]: the framework
/// default when a style chain exists without an explicit size, and nothing
/// at all when there is no style.
@internal
double? ohosReportedFontSize(TextStyle? style) {
  return style == null ? null : (style.fontSize ?? kDefaultFontSize);
}

/// The font size a paragraph of [span] reports. That is the style of its root
/// span, except when the root carries no text and only wraps a single run, as
/// the root `Text.rich` adds does: the node is then that run's and shows no
/// Span of its own, so it reports the size the run sets itself.
@internal
double? ohosParagraphFontSize(InlineSpan span) {
  if (span is TextSpan && (span.text?.isEmpty ?? true)) {
    final List<InlineSpan> runs = ohosTextRuns(span);
    final InlineSpan? run = runs.length == 1 ? runs.first : null;
    final double? runSize = run is TextSpan ? run.style?.fontSize : null;
    if (runSize != null) {
      return runSize;
    }
  }
  return ohosReportedFontSize(span.style);
}

/// Marks a text render object that hosts inline placeholders (WidgetSpans); a
/// [RenderParagraph] and a [RenderEditable] implement it.
abstract interface class OhosInlinePlaceholderHost {}

/// Marks a scroll viewport whose OHOS Inspector `scrollable` is true even
/// when its content fits, like an ArkUI Scroll.
abstract interface class OhosAlwaysScrollableViewport {}

/// The color a decoration reports for the OHOS Inspector, or null when it
/// paints none (gradients, images).
Color? ohosDecorationColor(Decoration decoration) {
  return switch (decoration) {
    BoxDecoration(:final Color? color) => color,
    ShapeDecoration(:final Color? color) => color,
    _ => null,
  };
}

/// Whether [renderObject] lays out inside an inline placeholder of a rich-text
/// paragraph (a WidgetSpan). Those subtrees are not ArkUI Spans: their boxes
/// are not registered for the Inspector, only real content in them, such as
/// an image, shows.
@internal
bool ohosIsInlinePlaceholder(RenderObject renderObject) {
  for (RenderObject? ancestor = renderObject.parent; ancestor != null; ancestor = ancestor.parent) {
    if (ancestor is OhosInlinePlaceholderHost) {
      return true;
    }
  }
  return false;
}

// The boxes registered for the Inspector, keyed by the semantics owner of the
// render object that described them, with the color to show and whether that
// render object also wrote the color into its semantics configuration, and
// the paragraphs that report runs, each under a tag. A configuration is
// described when its render object is attached and laid out, so the rects are
// only computed once the frame is, when the sidecar message is sent.
final Expando<Map<RenderObject, (int, bool)>> _ohosBoxColors =
    Expando<Map<RenderObject, (int, bool)>>();
final Expando<Map<RenderObject, int>> _ohosParagraphs = Expando<Map<RenderObject, int>>();
var _ohosNextParagraphTag = 0;

void _ohosBoxColor(RenderObject renderObject, int? color, {bool reported = false}) {
  final SemanticsOwner? owner = renderObject.owner?.semanticsOwner;
  if (owner == null) {
    return;
  }
  final Map<RenderObject, (int, bool)> boxes = _ohosBoxColors[owner] ??=
      <RenderObject, (int, bool)>{};
  final (int, bool)? entry = color == null ? null : (color, reported);
  if (boxes[renderObject] == entry) {
    return;
  }
  if (entry == null) {
    boxes.remove(renderObject);
  } else {
    boxes[renderObject] = entry;
  }
  // Nothing in the semantics tree gets dirty when a decoration appears or
  // goes: the message goes out at the end of the frame unless a semantics
  // update sends one before that.
  owner.ohosExtrasDirty = true;
  _ohosSendAtFrameEnd(owner);
}

// The owners to send the Inspector boxes of at the end of the frame being
// produced.
final Set<SemanticsOwner> _ohosOwnersToFlush = <SemanticsOwner>{};

void _ohosSendAtFrameEnd(SemanticsOwner owner) {
  if (!_ohosOwnersToFlush.add(owner)) {
    return;
  }
  SchedulerBinding.instance.addPostFrameCallback((Duration _) {
    _ohosOwnersToFlush.remove(owner);
    final int? viewId = owner.ohosViewId;
    // A rebuilt tree has nothing to send while it shows the boxes of the last
    // message; counting them leaves out the costly rects.
    if (viewId != null &&
        (owner.ohosExtrasDirty ||
            (owner.ohosTreeRebuilt &&
                ohosCollectInspectorAttributes(owner, withRects: false).boxes.length !=
                    owner.ohosBoxCount))) {
      SemanticsBinding.instance.sendOhosSemanticsAttributes(
        viewId,
        owner,
        ohosCollectInspectorAttributes(owner),
      );
    }
    owner.ohosTreeRebuilt = false;
  }, debugLabel: 'ohos_inspector.sendSemanticsAttributes');
}

/// Called before the semantics tree of [owner] is rebuilt: a box leaves it or
/// joins it when an ancestor stops or resumes visiting its children, which
/// registers nothing and gets no node dirty.
@internal
void ohosSemanticsTreeRebuilt(SemanticsOwner owner) {
  if (ohosHasInspectorBoxes(owner)) {
    owner.ohosTreeRebuilt = true;
    _ohosSendAtFrameEnd(owner);
  }
}

/// Forgets the box [renderObject] registered for the OHOS Inspector, for a
/// decoration that no longer reports one.
@internal
void ohosClearInspectorBox(RenderObject renderObject) {
  _ohosBoxColor(renderObject, null);
}

/// Whether any box is registered for [owner]: a rebuilt tree with none has no
/// box that could have left it or joined it.
@internal
bool ohosHasInspectorBoxes(SemanticsOwner owner) => _ohosBoxColors[owner]?.isNotEmpty ?? false;

/// Writes into [config] the solid background color [renderObject] paints,
/// exactly like the framework always did, so the real semantics tree is left
/// alone, and registers [renderObject] as a box the Inspector shows only when
/// the node that ends up with it does not keep its color, like a sibling's
/// color merged into the same node. A box inside an inline placeholder is not
/// registered.
@internal
void ohosDescribeBackgroundColor(
  SemanticsConfiguration config,
  RenderObject renderObject,
  Color color,
) {
  config.backgroundColor = color.value;
  if (ohosIsInlinePlaceholder(renderObject)) {
    ohosClearInspectorBox(renderObject);
    return;
  }
  _ohosBoxColor(renderObject, color.value, reported: true);
  config.ohosColorSource = renderObject;
}

/// Registers the box the Inspector shows for [renderObject] although nothing
/// of it enters the semantics tree: a decoration without a solid color shows
/// transparent, like a gradient, and one whose color the framework never
/// reported, a shape decoration, shows that color.
@internal
void ohosDescribeInspectorBox(RenderObject renderObject, Color? color) {
  if (!ohosSemanticsEnabled || ohosIsInlinePlaceholder(renderObject)) {
    ohosClearInspectorBox(renderObject);
    return;
  }
  _ohosBoxColor(renderObject, color?.value ?? 0x00000000);
}

/// Registers [paragraph] for the OHOS Inspector and returns the tag its runs
/// carry, so that their rect can be attached when the message is sent. -1
/// when the paragraph has no semantics owner yet.
@internal
int ohosRegisterParagraph(RenderObject paragraph) {
  final SemanticsOwner? owner = paragraph.owner?.semanticsOwner;
  if (owner == null) {
    return -1;
  }
  final Map<RenderObject, int> tags = _ohosParagraphs[owner] ??= <RenderObject, int>{};
  return tags[paragraph] ??= _ohosNextParagraphTag++;
}

// The bounds of [object] in the coordinate space of the semantics tree once it
// is laid out, which the engine reports in physical units like the rects of
// its nodes: the target is the root render object on purpose, as a null one
// stops short of the [RenderView]'s own transform, the device pixel ratio.
// Null before the object is laid out.
Rect? _ohosBounds(RenderObject object) {
  if (object is! RenderBox || !object.attached || !object.hasSize) {
    return null;
  }
  return MatrixUtils.transformRect(
    object.getTransformTo(object.owner!.rootNode),
    object.paintBounds,
  );
}

// The render objects [ancestor] visits for semantics.
Set<RenderObject> _ohosSemanticsChildren(RenderObject ancestor) {
  final children = <RenderObject>{};
  ancestor.visitChildrenForSemantics(children.add);
  return children;
}

// Whether [object] is part of the semantics tree: every ancestor admits it
// through `visitChildrenForSemantics`. A configuration is described when its
// render object is attached and laid out, whatever an Offstage, the hidden
// child of an IndexedStack or an ExcludeSemantics keeps out of the tree, so
// the Inspector has to tell those apart here.
bool _ohosInSemanticsTree(RenderObject object, Map<RenderObject, Set<RenderObject>> childrenOf) {
  var child = object;
  for (RenderObject? ancestor = object.parent; ancestor != null; ancestor = ancestor.parent) {
    if (!(childrenOf[ancestor] ??= _ohosSemanticsChildren(ancestor)).contains(child)) {
      return false;
    }
    child = ancestor;
  }
  return true;
}

// The decoration of [node] above [object] that reports no color, the
// outermost one: what a solid box below it was merged through.
RenderObject? _ohosDecorationAbove(
  RenderObject object,
  SemanticsNode node,
  Map<RenderObject, (int, bool)> registered,
) {
  RenderObject? decoration;
  for (RenderObject? ancestor = object.parent; ancestor != null; ancestor = ancestor.parent) {
    final (int, bool)? entry = registered[ancestor];
    if (entry != null && !entry.$2 && identical(ancestor.ohosOwningSemanticsNode, node)) {
      decoration = ancestor;
    }
  }
  return decoration;
}

/// What the Inspector shows for [owner] outside the semantics tree: the
/// registered boxes that are part of the semantics tree and whose color their
/// node does not report (no solid color, or one the node took from another
/// box), each attached to the node that absorbed it, and the rect of every
/// registered paragraph by tag. Objects that left the owner are forgotten.
/// Without [withRects] the boxes come with an empty rect and the paragraphs
/// with none, which counts the boxes without the transforms.
@internal
OhosInspectorExtras ohosCollectInspectorAttributes(SemanticsOwner owner, {bool withRects = true}) {
  final boxes = <OhosInspectorBox>[];
  final backgrounds = <SemanticsNode, int>{};
  final semanticsChildren = <RenderObject, Set<RenderObject>>{};
  final Map<RenderObject, (int, bool)>? registered = _ohosBoxColors[owner];
  registered?.removeWhere((RenderObject object, (int, bool) entry) {
    if (object.owner?.semanticsOwner != owner) {
      return true;
    }
    final SemanticsNode? node = object.ohosOwningSemanticsNode;
    if (node == null) {
      return false;
    }
    final Object? source = node.ohosColorSource;
    if (!entry.$2) {
      // A decoration the color of a box below it was merged through: the node
      // stands for it and shows its color, as a component of its own would.
      if (source is RenderObject &&
          !identical(source, object) &&
          identical(_ohosDecorationAbove(source, node, registered), object)) {
        backgrounds[node] = entry.$1;
        return false;
      }
    } else if (identical(source, object) &&
        _ohosDecorationAbove(object, node, registered) == null) {
      // The node reports this box's color and got it from this box: nothing to
      // add. The color a sibling box lost when both were merged into the node
      // is long gone from the tree, so that box still shows.
      return false;
    }
    if (!_ohosInSemanticsTree(object, semanticsChildren)) {
      return false;
    }
    final Rect? rect = withRects ? _ohosBounds(object) : Rect.zero;
    if (rect == null) {
      return false;
    }
    boxes.add((node: node, rect: rect, color: entry.$1));
    return false;
  });
  final paragraphRects = <int, Rect>{};
  final Map<RenderObject, int>? tags = _ohosParagraphs[owner];
  tags?.removeWhere((RenderObject paragraph, int tag) {
    if (paragraph.owner?.semanticsOwner != owner) {
      return true;
    }
    final Rect? rect = withRects ? _ohosBounds(paragraph) : null;
    if (rect != null) {
      paragraphRects[tag] = rect;
    }
    return false;
  });
  return (boxes: boxes, paragraphRects: paragraphRects, backgrounds: backgrounds);
}
