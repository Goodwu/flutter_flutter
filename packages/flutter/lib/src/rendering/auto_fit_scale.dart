// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

/// @docImport 'package:flutter/widgets.dart';
library;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import 'box.dart';
import 'flex.dart';
import 'layer.dart';
import 'object.dart';
import 'proxy_box.dart';
import 'viewport.dart';

/// A render object that automatically scales its child to fit the available
/// height.
///
/// See [AutoFitScale] for a detailed description of the two-stage layout +
/// paint mechanism.
///
/// This class is used internally by the Flutter framework to implement
/// automatic page-content scaling on OHOS. It is not exported through
/// `package:flutter/rendering.dart` and is not part of the public API.
@internal
class RenderAutoFitScale extends RenderProxyBox {
  /// Creates a render object that scales its child to fit.
  RenderAutoFitScale({double minScaleFactor = 0.85, this.debugLabel})
    : _minScaleFactor = minScaleFactor;

  /// Tight constraints must NOT make the child its own relayout boundary:
  /// subtree relayouts (e.g. setState adding list items) have to keep
  /// reaching this node so it can re-detect vertical Flex overflow in later
  /// frames. This node achieves that without perturbing the constraints
  /// themselves (see the Step 1 comment in performLayout), so the child
  /// subtree gets bit-identical geometry to a tree without this node.
  ///
  /// Known scope limitation: the suppression propagates by constraints-object
  /// identity (`identical(constraints, parent._constraints)` in
  /// RenderObject.layout). Intermediate nodes that build a NEW BoxConstraints
  /// object before laying out their child — e.g. Padding / SafeArea /
  /// Container(padding) via `deflate`, or an equal-value `copyWith` — break
  /// the chain, so the child below them can again become a tight relayout
  /// boundary and subtree relayouts stop there. For pages without a Scaffold
  /// (which makes the body constraints non-tight) whose content grows past the
  /// viewport only via setState (no first-frame overflow), no re-detection
  /// happens in that case. This is intentional: the previous
  /// `minHeight - 1e-3` relaxation covered those pages but perturbed
  /// min-taker geometry and defeated Impeller's full-screen background
  /// ClearColor optimization (~2.7ms extra GPU per frame on low-end devices).
  /// See `test/material/auto_fit_scale_test.dart` for the pinned limitation
  /// test.
  @override
  bool get childFormsRelayoutBoundaryUnderTightConstraints => false;

  /// A label used in debug logs to identify which page this AutoFitScale wraps.
  String? debugLabel;

  /// The minimum scale factor that can be applied.
  double get minScaleFactor => _minScaleFactor;
  double _minScaleFactor;
  set minScaleFactor(double value) {
    if (_minScaleFactor == value) {
      return;
    }
    _minScaleFactor = value;
    markNeedsLayout();
  }

  /// The current scale factor applied to the child.
  ///
  /// 1.0 means no scaling. Values less than 1.0 indicate the child was
  /// scaled down to fit. This is computed during [performLayout] and read
  /// during [paint].
  double get scale => _scale;
  double _scale = 1.0;

  /// The last scale value that was logged via [debugPrint], used to avoid
  /// repeated logging when the scale hasn't changed between layout passes.
  double _lastLoggedScale = 1.0;

  /// Overrides the release-mode check used to decide whether visual scaling
  /// is applied. When null (the default), [kReleaseMode] decides.
  ///
  /// `flutter test` always runs in debug mode, but this flag lets tests
  /// exercise the release-only two-stage layout + paint scaling path
  /// without a release build, mirroring the old dynamic DPI scheme's
  /// `debugDynamicDpiEnabled` testing hook.
  @visibleForTesting
  static bool? debugScaleOverride;

  /// Whether the two-stage scaling path should actually apply. True in
  /// release builds, or in debug mode when overridden by tests.
  bool get _shouldScale => debugScaleOverride ?? kReleaseMode;

  @override
  double computeMinIntrinsicHeight(double width) {
    return child?.getMinIntrinsicHeight(width) ?? 0.0;
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    return child?.getMaxIntrinsicHeight(width) ?? 0.0;
  }

  @override
  double? computeDryBaseline(covariant BoxConstraints constraints, TextBaseline baseline) {
    final RenderBox? child = this.child;
    if (child == null) {
      return null;
    }
    return child.getDryBaseline(constraints, baseline);
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    if (child == null) {
      return constraints.smallest;
    }
    // Dry layout cannot run the two-pass overflow detection, so it mirrors
    // the size rule of performLayout using the dry child size instead: a
    // child that fills the available height yields the available area
    // (matching both the fill and the release-scale path), a genuinely
    // smaller child yields its constrained size (matching the no-overflow
    // path). Because a dry child result is always constrained to
    // maxHeight, a clipping Flex and a filling one are indistinguishable
    // here — both map to the available area, which is also what
    // performLayout produces in both cases, so dry and wet layout agree.
    if (!constraints.maxHeight.isFinite) {
      return child!.getDryLayout(constraints);
    }
    final Size dryChild = child!.getDryLayout(constraints);
    if (dryChild.height >= constraints.maxHeight - precisionErrorTolerance) {
      // Fills (or would exceed) the available height — including a
      // silently-clipping Flex, which is clipped to maxHeight in dry
      // layout just as in wet layout.
      return constraints.constrainDimensions(constraints.maxWidth, constraints.maxHeight);
    }
    // A genuinely smaller child: performLayout sizes to the (constrained)
    // child size.
    return constraints.constrain(dryChild);
  }

  @override
  void performLayout() {
    final RenderBox? child = this.child;
    if (child == null) {
      size = constraints.smallest;
      _scale = 1.0;
      return;
    }

    final double maxHeight = constraints.maxHeight;

    // If maxHeight is infinite, there is nothing to fit — just lay out the
    // child normally.
    if (!maxHeight.isFinite) {
      child.layout(constraints, parentUsesSize: true);
      _scale = 1.0;
      size = child.size;
      return;
    }

    // Step 1 (measurement pass): the constraints are handed to the child
    // UNCHANGED so the subtree gets bit-identical geometry to a tree without
    // this node (children that size to constraints.smallest, e.g. a
    // full-bleed background Material, keep the exact available height —
    // perturbing it by an epsilon used to defeat Impeller's full-screen
    // AsBackgroundColor optimization). Subtree relayout notifications
    // (e.g. setState adding list items) still keep reaching this node for
    // re-detection in later frames: the
    // childFormsRelayoutBoundaryUnderTightConstraints override stops tight
    // constraints from making the subtree its own relayout boundary. The
    // child height overflow is observable via RenderFlex.hasOverflow, and
    // all overflow and size decisions below use the original maxHeight.
    child.layout(constraints, parentUsesSize: true);

    final double? overflowAmount = _findRootVerticalFlexOverflow(child, maxHeight);
    final double naturalHeight = maxHeight + (overflowAmount ?? 0.0);

    // Step 2: No overflow — the child is already laid out with the
    // original constraints, so no additional layout pass is needed. If the child fills the available
    // height (the usual full-bleed route content case, or any child whose
    // overflow-free layout already clamps to maxHeight), keep sizing to
    // the available area. A genuinely smaller child keeps its own
    // (constrained) size instead, so that ancestors anchoring content
    // based on this child's size (e.g. Align.bottomCenter +
    // FractionalTranslation in route transitions) see the same geometry
    // as without this node in the tree. computeDryLayout mirrors this
    // rule with the dry child size.
    final Size childSize;
    if (child.size.height >= maxHeight - precisionErrorTolerance) {
      childSize = constraints.biggest;
    } else {
      childSize = constraints.constrain(child.size);
    }
    if (overflowAmount == null || overflowAmount <= precisionErrorTolerance) {
      _scale = 1.0;
      _lastLoggedScale = 1.0;
      size = childSize;
      return;
    }

    // Compute the scale factor.
    _scale = clampDouble(maxHeight / naturalHeight, _minScaleFactor, 1.0);

    // Log when the computed scale changes (both debug and release), to
    // avoid per-frame spam during animations (e.g. route transitions).
    // The scale is only applied in release mode; in debug the overflow
    // stripes remain visible.
    if (_scale != _lastLoggedScale) {
      debugPrint(
        'AutoFitScale[$debugLabel]: overflow ${overflowAmount.toStringAsFixed(1)}px, '
        'scale=${_scale.toStringAsFixed(2)} (release only)',
      );
      _lastLoggedScale = _scale;
    }

    // In non-release mode (debug/profile, or when not overridden by tests),
    // keep scale at 1.0 so overflow remains visible (red/yellow stripes).
    // The child keeps the layout from Step 1 (original constraints); the
    // widget tree structure is identical between debug and release; only
    // the scaling action differs.
    if (!_shouldScale) {
      _scale = 1.0;
      // Same size semantics (fill → available area, smaller child →
      // constrained child size) as the no-overflow branch above, so
      // debug/profile geometry matches release before scaling applies.
      size = childSize;
      return;
    }

    // Step 3 (release only): Re-layout the child with proportionally larger
    // constraints (both width and height divided by scale), preserving the
    // original minHeight. The larger maxHeight gives internal overflow
    // states (e.g. RenderFlex.hasOverflow) room to clear, and minHeight
    // keeps subtrees that rely on it from collapsing, keeping hit-testing
    // correct. Subtree relayout notifications reach this node regardless of
    // whether the constraints are tight: the override of
    // childFormsRelayoutBoundaryUnderTightConstraints suppresses tight
    // boundaries in the subtree (see the Step 1 comment above). The actual
    // visual shrinking happens in paint().
    final double scaledMaxHeight = maxHeight / _scale;
    final double scaledMaxWidth = constraints.maxWidth / _scale;
    child.layout(
      constraints.copyWith(maxHeight: scaledMaxHeight, maxWidth: scaledMaxWidth),
      parentUsesSize: true,
    );

    // The render object's own size is the available area (screen height),
    // not the child's scaled size. The child is visually scaled to fit
    // within this size during paint.
    size = constraints.constrainDimensions(constraints.maxWidth, maxHeight);
  }

  /// Visits every root-level vertical [RenderFlex] (Column) in the subtree
  /// rooted at [node], skipping horizontal Flexes (Rows) and non-Flex
  /// intermediates on the way down.
  ///
  /// A root-level vertical Flex is one with no vertical Flex ancestor within
  /// this subtree. Once a vertical Flex is found, its own subtree is not
  /// descended into: local overflows nested inside it (e.g. within
  /// fixed-height SizedBoxes) are not considered for height-based scaling,
  /// matching the old dynamic DPI scheme's `_isRootVerticalFlex` semantics.
  ///
  /// Unlike a single "first match" search, all sibling root-level vertical
  /// Flexes are visited (e.g. a Stack or Row containing multiple Columns), so
  /// an overflow in any of them is detected.
  void _visitRootVerticalFlexes(RenderObject node, void Function(RenderFlex flex) visitor) {
    if (node is RenderAbstractViewport) {
      // Scrollables resolve their own vertical overflow by scrolling. A
      // local Column overflow inside a list item is not a page-capacity
      // overflow, and descending into the viewport would trigger page-level
      // scaling for it — both wrong and costly (the resulting
      // TransformLayer scales the whole scrollable and widens its culling).
      //
      // Use the RenderAbstractViewport interface rather than
      // RenderViewportBase: scroll viewports that implement the interface
      // directly (e.g. SingleChildScrollView's _RenderSingleChildViewport,
      // ListWheelViewport, TwoDimensionalViewport) are not subclasses of
      // RenderViewportBase and must stop the traversal too.
      return;
    }
    if (node is RenderFlex && node.direction == Axis.vertical) {
      visitor(node);
      return;
    }
    node.visitChildren((RenderObject child) => _visitRootVerticalFlexes(child, visitor));
  }

  /// Returns the largest overflow amount among all root-level vertical
  /// [RenderFlex]es that have overflow, or null if none overflows.
  ///
  /// Taking the max (equivalent to the smallest scale factor) matches the
  /// old dynamic DPI scheme's aggregation across all samples.
  ///
  /// A child that does not fill [maxHeight] truncates *inside* a
  /// fixed-height descendant (e.g. a 280px bottom sheet whose inner Column
  /// exits 280) rather than at the page level: the screen still has room,
  /// so that is not a screen-capacity overflow and no overflow is
  /// reported. Page-level truncation always fills maxHeight.
  double? _findRootVerticalFlexOverflow(RenderObject node, double maxHeight) {
    double? maxOverflow;
    _visitRootVerticalFlexes(node, (RenderFlex flex) {
      if (flex.hasOverflow && flex.overflow > (maxOverflow ?? 0.0)) {
        maxOverflow = flex.overflow;
      }
    });
    if (node is RenderBox && node.size.height < maxHeight - precisionErrorTolerance) {
      // Fixed-height inner overflow, not a page-level problem.
      return null;
    }
    return maxOverflow;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty || child!.size.isEmpty) {
      return;
    }
    if (_scale < 1.0) {
      // Apply a uniform transform to visually shrink the child in both
      // dimensions, preserving aspect ratio.
      layer = context.pushTransform(
        needsCompositing,
        offset,
        Matrix4.diagonal3Values(_scale, _scale, 1.0),
        super.paint,
        oldLayer: layer is TransformLayer ? layer! as TransformLayer : null,
      );
    } else {
      layer = null;
      super.paint(context, offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (size.isEmpty || (child?.size.isEmpty ?? false)) {
      return false;
    }
    if (_scale < 1.0) {
      // addWithPaintTransform applies the inverse transform to the hit
      // position internally, so the callback receives the child's local
      // coordinate.
      return result.addWithPaintTransform(
        transform: Matrix4.diagonal3Values(_scale, _scale, 1.0),
        position: position,
        hitTest: (BoxHitTestResult result, Offset position) {
          return super.hitTestChildren(result, position: position);
        },
      );
    }
    return super.hitTestChildren(result, position: position);
  }

  @override
  bool paintsChild(RenderBox child) {
    assert(child.parent == this);
    return !size.isEmpty && !child.size.isEmpty;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (!paintsChild(child)) {
      transform.setZero();
    } else if (_scale < 1.0) {
      transform.multiply(Matrix4.diagonal3Values(_scale, _scale, 1.0));
    }
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DoubleProperty('minScaleFactor', _minScaleFactor));
    properties.add(DoubleProperty('scale', _scale));
  }
}
