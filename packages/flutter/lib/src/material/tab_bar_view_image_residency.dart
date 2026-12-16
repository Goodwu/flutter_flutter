// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/widgets.dart';

import '../painting/image_residency.dart';
import '../widgets/image_residency_page.dart';

/// Translates TabBarView's page position and transitions into page visibility.
@internal
class TabBarViewImageResidency {
  TabBarViewImageResidency._();

  static TabBarViewImageResidency? maybeCreate() =>
      ImageResidencyBridge.instance.enabled ? TabBarViewImageResidency._() : null;

  Set<int>? _visible;
  final Map<int, ValueNotifier<bool>> _tabVisibilities = <int, ValueNotifier<bool>>{};

  void update({
    required int? currentIndex,
    required int? previousIndex,
    required double? page,
    required int tabCount,
    required double viewportFraction,
    required bool prepareTransition,
    required bool warping,
    ScrollNotification? scrollNotification,
  }) {
    if (currentIndex == null) {
      return;
    }
    final double position = page ?? currentIndex.toDouble();
    final double radius = (1.0 / viewportFraction + 1.0) / 2.0;
    final visible = <int>{};
    if (tabCount > 0 && position.isFinite && radius.isFinite && radius > 0.0) {
      // Match RenderSliverMultiBoxAdaptor.paint conservatively without shrinking
      // near-integer intersections (e.g. viewportFraction = 0.9999999).
      final int first = math.max(0, (position - radius).floor() + 1);
      final int last = math.min(tabCount - 1, (position + radius).ceil() - 1);
      for (var index = first; index <= last; index += 1) {
        visible.add(index);
      }
    }
    // The idle notification follows ScrollEndNotification after a drag. It
    // must not restore the previous tab's image leases after settling.
    final bool scrolling =
        scrollNotification != null &&
        scrollNotification is! ScrollEndNotification &&
        (scrollNotification is! UserScrollNotification ||
            scrollNotification.direction != ScrollDirection.idle);
    if (prepareTransition || warping || scrolling) {
      visible.add(currentIndex);
      if (previousIndex != null) {
        visible.add(previousIndex);
      }
    }
    if (!setEquals(visible, _visible)) {
      _visible = visible;
      ImageResidencyBatch.run(() {
        for (final MapEntry<int, ValueNotifier<bool>> entry in _tabVisibilities.entries) {
          entry.value.value = visible.contains(entry.key);
        }
      });
    }
  }

  Widget wrap(int index, Widget child) {
    final ValueNotifier<bool> visibility = _tabVisibilities.putIfAbsent(
      index,
      () => ValueNotifier<bool>(_visible == null || _visible!.contains(index)),
    );
    return ImageResidencyPage(visibility: visibility, child: child);
  }

  void dispose() {
    for (final ValueNotifier<bool> visibility in _tabVisibilities.values) {
      visibility.dispose();
    }
    _tabVisibilities.clear();
  }
}
