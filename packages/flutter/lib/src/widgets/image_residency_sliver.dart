// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../painting/image_residency.dart';
import '../rendering/sliver_multi_box_adaptor.dart'
    show setSliverImageVisibilityForChild, sliverImageResidencyChildExtent;
import '../rendering/viewport.dart'
    show addViewportStableLayoutCallback, removeViewportStableLayoutCallback;
import 'framework.dart';
import 'image_residency_scope.dart';
import 'nested_scroll_view.dart';
import 'sliver.dart';
import 'sliver_prototype_extent_list.dart';

/// The image residency adapter of one standard list: SliverList, SliverGrid,
/// and the fixed, varied and prototype extent lists.
///
/// After the viewport accepts a layout, a laid-out child whose area overlaps
/// the visible part of the list may show; a child in the cache area or in the
/// keep-alive bucket is hidden. Each child gets an [ImageVisibility] holding
/// this fact; images below the child subscribe to it when they attach. Other
/// lists, and lists nested in a tracked list, treat their children as
/// potentially visible.
///
/// A page shown again after its lists could have changed while hidden treats
/// every active item as potentially visible until the next accepted layout.
@internal
class SliverImageResidency {
  SliverImageResidency({
    required BuildContext context,
    required RenderSliverMultiBoxAdaptor renderObject,
    required bool Function() isBuildingItem,
  }) : _context = context,
       _renderObject = renderObject,
       _isBuildingItem = isBuildingItem;

  final BuildContext _context;
  final RenderSliverMultiBoxAdaptor _renderObject;
  final bool Function() _isBuildingItem;
  final Map<RenderBox, ImageVisibility> _items = <RenderBox, ImageVisibility>{};
  final Map<RenderBox, double?> _childExtents = <RenderBox, double?>{};
  final Map<RenderBox, bool> _acceptedVisibility = <RenderBox, bool>{};
  _RetainedItems? _retained;
  ImageResidencyBinding? _binding;
  bool _tracksItems = false;
  bool _needsLayoutRecheck = true;
  double? _acceptedScrollOffset;
  SliverGeometry? _extentsGeometry;
  RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? _viewport;
  ViewportOffset? _viewportOffset;

  /// Whether image residency is enabled for this isolate.
  static bool get isEnabled => ImageResidencyBridge.instance.enabled;

  /// Whether this list publishes item facts to the images of its children.
  bool get tracksItems => _tracksItems;

  RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? get _standardViewport {
    RenderObject? ancestor = _renderObject.parent;
    while (ancestor.runtimeType == RenderSliverPadding) {
      ancestor = ancestor!.parent;
    }
    return ancestor.runtimeType == RenderViewport ||
            ancestor.runtimeType == RenderShrinkWrappingViewport
        ? ancestor! as RenderViewportBase<ContainerParentDataMixin<RenderSliver>>
        : null;
  }

  // Only lists whose visible area is computed here exactly are tracked.
  bool _isSupportedListWith(RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? viewport) =>
      viewport != null &&
      (_context.widget.runtimeType == SliverList ||
          _context.widget.runtimeType == SliverFixedExtentList ||
          _context.widget.runtimeType == SliverVariedExtentList ||
          _context.widget.runtimeType == SliverPrototypeExtentList ||
          _context.widget.runtimeType == SliverGrid) &&
      !_isInsideTrackedList &&
      _context.findAncestorWidgetOfExactType<NestedScrollView>() == null;

  bool get _isInsideTrackedList {
    var found = false;
    _context.visitAncestorElements((Element ancestor) {
      if (ancestor is SliverMultiBoxAdaptorElement && sliverImageResidencyTracksItems(ancestor)) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  void _clearAcceptedLayout({bool clearExtents = false}) {
    _needsLayoutRecheck = true;
    _acceptedScrollOffset = null;
    _acceptedVisibility.clear();
    if (clearExtents) {
      _retained = null;
      _extentsGeometry = null;
      _childExtents.clear();
    }
  }

  /// Rebinds to the page visibility sources inherited by the list. Called when it
  /// mounts, moves, or its inherited scope changes.
  void updateScope() {
    final ImageResidencyBinding? binding = ImageResidencyScope.maybeOf(_context);
    final RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? standardViewport =
        binding != null && ImageResidencyBridge.instance.enabled ? _standardViewport : null;
    final bool supported = _isSupportedListWith(standardViewport);
    final RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? viewport = supported
        ? standardViewport
        : null;
    setSliverImageVisibilityForChild(_renderObject, _itemVisibilityFor);
    if (binding == _binding &&
        _tracksItems == supported &&
        identical(_viewport, viewport) &&
        identical(_viewportOffset, viewport?.offset)) {
      return;
    }
    for (final ImageVisibility visibility in _binding?.visibilitySources ?? <ImageVisibility>[]) {
      visibility.removeListener(_onPageVisibilityChanged);
    }
    _binding = binding;
    _tracksItems = supported;
    for (final ImageVisibility visibility in binding?.visibilitySources ?? <ImageVisibility>[]) {
      visibility.addListener(_onPageVisibilityChanged);
    }
    _updateViewport(viewport);
    _clearAcceptedLayout(clearExtents: true);
    // Facts of the previous position no longer apply. Keep active children
    // until descendants rebind or a new layout is accepted. KeepAlive children
    // already have an authoritative non-painted fact.
    ImageResidencyBatch.run(() {
      for (final MapEntry<RenderBox, ImageVisibility> entry in _items.entries) {
        entry.value.setMayBeVisible(!(supported && _isKeptAlive(entry.key)));
      }
    });
    if (supported) {
      _renderObject.markNeedsLayout();
    }
  }

  void _updateViewport([
    RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? resolvedViewport,
  ]) {
    final RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? viewport = _tracksItems
        ? (resolvedViewport ?? _standardViewport)
        : null;
    final ViewportOffset? offset = viewport?.offset;
    if (identical(_viewport, viewport) && identical(_viewportOffset, offset)) {
      return;
    }
    if (_viewport != null) {
      removeViewportStableLayoutCallback(_viewport!, _commitAcceptedLayout);
    }
    _viewportOffset?.removeListener(_onViewportOffsetChanged);
    _viewport = viewport;
    _viewportOffset = offset;
    if (viewport != null) {
      addViewportStableLayoutCallback(viewport, _commitAcceptedLayout);
    }
    offset?.addListener(_onViewportOffsetChanged);
    _clearAcceptedLayout();
  }

  void _onViewportOffsetChanged() => _clearAcceptedLayout();

  /// Drops the accepted visibility snapshot for one child whose index moved
  /// during keyed rebuild, without discarding snapshots of unmoved siblings.
  void invalidateChildSnapshot(RenderBox child) {
    _acceptedVisibility.remove(child);
  }

  // Returns the visibility for images below [child], or null if the images do not
  // follow this list: they are in a nested scrollable, residency is off, or
  // [child] is a prototype measured without an index.
  //
  // Unsupported lists also return visibility sources; their items count as
  // potentially visible until the list becomes supported, such as after a move.
  ImageVisibility? _itemVisibilityFor(RenderBox child, Object? scrollScope) {
    final ImageResidencyBinding? binding = _binding;
    if (binding == null ||
        !identical(binding.scrollScope, scrollScope) ||
        !ImageResidencyBridge.instance.enabled) {
      return null;
    }
    final parentData = child.parentData! as SliverMultiBoxAdaptorParentData;
    // A real item attaches before it receives its index, while it is built.
    if (parentData.index == null && !_isBuildingItem()) {
      return null;
    }
    final ImageVisibility? existing = _items[child];
    if (existing != null) {
      return existing;
    }
    final bool initialMayBeVisible;
    if (_tracksItems && _isKeptAlive(child)) {
      initialMayBeVisible = false;
    } else if (_tracksItems &&
        _renderObject.attached &&
        _renderObject.geometry != null &&
        identical(_extentsGeometry, _renderObject.geometry) &&
        _acceptedScrollOffset == _renderObject.constraints.scrollOffset &&
        _acceptedVisibility.containsKey(child)) {
      // Reuse the complete snapshot from the last accepted layout without
      // mixing cached extents with mutable transient layoutOffset values.
      initialMayBeVisible = _acceptedVisibility[child]!;
    } else {
      initialMayBeVisible = true;
    }
    _retained?.add(child);
    return _items[child] = ImageVisibility(mayBeVisible: initialMayBeVisible);
  }

  static bool _isKeptAlive(RenderBox child) {
    return child.parentData is SliverMultiBoxAdaptorParentData &&
        (child.parentData! as SliverMultiBoxAdaptorParentData).keptAlive;
  }

  void _onPageVisibilityChanged(ImageVisibilityEvent event) {
    if (!_tracksItems) {
      return;
    }
    switch (event) {
      case ImageVisibilityEvent.layoutInvalidated:
        _clearAcceptedLayout();
      case ImageVisibilityEvent.shown:
        if (_needsLayoutRecheck &&
            (_binding?.visibilitySources.every((ImageVisibility s) => s.mayBeVisible) ?? false)) {
          _retained = null;
          ImageResidencyBatch.run(() {
            for (final MapEntry<RenderBox, ImageVisibility> entry in _items.entries) {
              if (identical(entry.key.parent, _renderObject)) {
                entry.value.setMayBeVisible(!_isKeptAlive(entry.key));
              }
            }
            _renderObject.markNeedsLayout();
          });
        }
    }
  }

  /// Marks the item facts as possibly outdated, without changing any visibility.
  void markNeedsLayoutRecheck() {
    _retained = null;
    _needsLayoutRecheck = true;
  }

  /// Forgets a child that left the list.
  void forgetRenderBox(RenderObject? child) {
    _childExtents.remove(child);
    _acceptedVisibility.remove(child);
    final ImageVisibility? itemVisibility = _items.remove(child);
    _retained?.remove(child);
    if (itemVisibility != null) {
      // A GlobalKey move can still attach the child's images elsewhere during
      // this frame; dispose the visibility source afterwards.
      SchedulerBinding.instance.addPostFrameCallback((Duration _) => itemVisibility.dispose());
    }
  }

  /// Collects child extents while this sliver still owns their size. The
  /// viewport's final callback reads only these values, never a grandchild's
  /// [RenderBox.size].
  void didFinishLayout() {
    if (!_tracksItems) {
      return;
    }
    _updateViewport();
    _childExtents.clear();
    RenderBox? child = _renderObject.firstChild;
    while (child != null) {
      _childExtents[child] = sliverImageResidencyChildExtent(_renderObject, child);
      child = _renderObject.childAfter(child);
    }
    _extentsGeometry = _renderObject.geometry;
  }

  // The main-axis extent of the list that is visible in the viewport.
  //
  // Matches RenderSliverMultiBoxAdaptor.paint: only items skipped by paintChild
  // are released. A shrink-wrapping viewport paints with an unbounded
  // remainingPaintExtent and clips afterward, so an item may still paint into
  // the clip rect through transforms or overflow and must stay conservatively
  // kept.
  double _visibleMainAxisExtent() => _renderObject.constraints.remainingPaintExtent;

  bool _isPaintedBy(RenderViewportBase<ContainerParentDataMixin<RenderSliver>> viewport) {
    RenderSliver sliver = _renderObject;
    if (sliver.geometry == null) {
      return true;
    }
    if (!sliver.geometry!.visible) {
      return false;
    }
    while (sliver.parent is RenderSliverPadding) {
      sliver = sliver.parent! as RenderSliver;
      if (sliver.geometry == null) {
        return true;
      }
      if (!sliver.geometry!.visible) {
        return false;
      }
    }
    return identical(sliver.parent, viewport);
  }

  // Whether an item may be painted into the visible area. Matches
  // RenderSliverMultiBoxAdaptor.paint on the main axis only: cross-axis layout
  // boxes cannot prove a child with Transform/overflow is invisible.
  bool _overlapsVisibleArea(double mainStart, double mainSize, double visibleExtent) {
    if (!visibleExtent.isFinite || !mainStart.isFinite || !mainSize.isFinite) {
      return true;
    }
    if (visibleExtent <= 0.0) {
      return false;
    }
    return mainStart < visibleExtent && mainStart + mainSize > 0.0;
  }

  bool _mayChildBeVisible(
    RenderBox child, {
    required bool sliverIsPainted,
    required bool extentsAreCurrent,
    required double visibleExtent,
  }) {
    final parentData = child.parentData! as SliverMultiBoxAdaptorParentData;
    if (parentData.keptAlive || !sliverIsPainted) {
      return false;
    }
    final double? extent = _childExtents[child];
    final double? layoutOffset = parentData.layoutOffset;
    // An early return or an unknown custom layout cannot prove an item
    // hidden without a same-geometry extent. Conservatively keep it.
    return !extentsAreCurrent ||
        extent == null ||
        layoutOffset == null ||
        _overlapsVisibleArea(
          layoutOffset - _renderObject.constraints.scrollOffset,
          extent,
          visibleExtent,
        );
  }

  // 3.47.9-dev: only index lists where even two layouts of candidates
  // are smaller than the registered set. Keep the original logging counts.
  void _forEachLayoutItem(void Function(RenderBox, ImageVisibility) visit) {
    final _RetainedItems? retained = _retained;
    if (retained == null) {
      if (!kImageResidencyLogEnabled && _items.length > 2 * _acceptedVisibility.length) {
        _retained = _RetainedItems(_items.keys, _acceptedVisibility.keys);
      }
    } else if (_items.length <= _acceptedVisibility.length) {
      // Don't rebuild the index as the cache edge moves by one row.
      _retained = null;
    } else {
      retained.forEachChange(_items, _acceptedVisibility, visit);
      return;
    }
    _items.forEach(visit);
  }

  void _commitAcceptedLayout() {
    final RenderViewportBase<ContainerParentDataMixin<RenderSliver>>? viewport = _viewport;
    if (!_tracksItems || viewport == null || !_renderObject.attached) {
      return;
    }
    // A callback left in an old viewport's snapshot must not accept the new
    // position's facts. The new viewport gets its own final callback instead.
    if (!identical(_standardViewport, viewport)) {
      _updateViewport();
      return;
    }
    if (!identical(_viewportOffset, viewport.offset)) {
      _updateViewport();
    }
    if (_renderObject.geometry == null) {
      return;
    }
    final bool sliverIsPainted = _isPaintedBy(viewport);
    final bool extentsAreCurrent = identical(_extentsGeometry, _renderObject.geometry);
    final double visibleExtent = _visibleMainAxisExtent();
    _acceptedVisibility.clear();
    RenderBox? laidOutChild = _renderObject.firstChild;
    while (laidOutChild != null) {
      _acceptedVisibility[laidOutChild] = _mayChildBeVisible(
        laidOutChild,
        sliverIsPainted: sliverIsPainted,
        extentsAreCurrent: extentsAreCurrent,
        visibleExtent: visibleExtent,
      );
      laidOutChild = _renderObject.childAfter(laidOutChild);
    }
    _acceptedScrollOffset = _renderObject.constraints.scrollOffset;
    var factCount = 0;
    var shown = 0;
    ImageResidencyBatch.run(() {
      _forEachLayoutItem((RenderBox child, ImageVisibility visibility) {
        // A child removed or moved during layout no longer belongs to this list.
        if (!identical(child.parent, _renderObject)) {
          return;
        }
        final bool mayBeVisible =
            _acceptedVisibility[child] ??
            _mayChildBeVisible(
              child,
              sliverIsPainted: sliverIsPainted,
              extentsAreCurrent: extentsAreCurrent,
              visibleExtent: visibleExtent,
            );
        visibility.setMayBeVisible(mayBeVisible);
        factCount += 1;
        if (mayBeVisible) {
          shown += 1;
        }
      });
      _needsLayoutRecheck = false;
    });
    if (kImageResidencyLogEnabled && factCount > 0) {
      imageResidencyLog(
        'list ${describeIdentity(_renderObject)} layout: '
        'shown=$shown hidden=${factCount - shown}',
      );
    }
  }

  void deactivate() {
    if (_viewport != null) {
      removeViewportStableLayoutCallback(_viewport!, _commitAcceptedLayout);
    }
    _viewportOffset?.removeListener(_onViewportOffsetChanged);
    _viewport = null;
    _viewportOffset = null;
    _clearAcceptedLayout(clearExtents: true);
  }

  void unmount() {
    deactivate();
    setSliverImageVisibilityForChild(_renderObject, null);
    for (final ImageVisibility visibility in _binding?.visibilitySources ?? <ImageVisibility>[]) {
      visibility.removeListener(_onPageVisibilityChanged);
    }
    ImageResidencyBatch.run(() {
      for (final ImageVisibility itemVisibility in _items.values) {
        itemVisibility.dispose();
      }
    });
    _items.clear();
  }
}

// Items outside both layouts are already hidden in the KeepAlive bucket.
// Include newly registered items even if they left before the final layout.
class _RetainedItems {
  _RetainedItems(Iterable<RenderBox> items, Iterable<RenderBox> active) {
    for (final child in items) {
      _order[child] = _nextOrder++;
    }
    _pending.addAll(active);
  }

  final Map<RenderBox, int> _order = <RenderBox, int>{};
  final Set<RenderBox> _pending = <RenderBox>{};
  int _nextOrder = 0;

  void add(RenderBox child) {
    _order[child] = _nextOrder++;
    _pending.add(child);
  }

  void remove(RenderObject? child) {
    _order.remove(child);
    _pending.remove(child);
  }

  void forEachChange(
    Map<RenderBox, ImageVisibility> items,
    Map<RenderBox, bool> active,
    void Function(RenderBox, ImageVisibility) visit,
  ) {
    _pending.addAll(active.keys);
    final changes = <RenderBox>[];
    for (final RenderBox child in _pending) {
      final ImageVisibility? visibility = items[child];
      if (visibility != null && visibility.mayBeVisible != active[child]) {
        changes.add(child);
      }
    }
    _pending
      ..clear()
      ..addAll(active.keys);
    // Keep the original registration order within the bridge batch.
    changes.sort((a, b) => _order[a]!.compareTo(_order[b]!));
    for (final child in changes) {
      visit(child, items[child]!);
    }
  }
}
