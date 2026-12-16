// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/foundation.dart';

import '../painting/image_residency.dart';
import 'framework.dart';
import 'image_residency_scope.dart';

/// Supplies the images of one Flutter page, such as a route or a tab, with
/// the page's conservative visibility.
///
/// Containers pass [visibility] so parent transitions update all sibling pages
/// in a single [ImageResidencyBatch]. A hidden page does not lay out, so hiding
/// it also tells the lists below that their item facts may become outdated.
@internal
class ImageResidencyPage extends StatefulWidget {
  const ImageResidencyPage({super.key, required this.visibility, required this.child});

  /// Whether the page may show.
  final ValueListenable<bool> visibility;

  final Widget child;

  @override
  State<ImageResidencyPage> createState() => _ImageResidencyPageState();
}

class _ImageResidencyPageState extends State<ImageResidencyPage> {
  final ImageVisibility _pageVisibility = ImageVisibility();
  ImageResidencyBinding _binding = ImageResidencyBinding.unscoped;

  @override
  void initState() {
    super.initState();
    widget.visibility.addListener(_applyVisibility);
    _applyVisibility();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _binding = ImageResidencyScope.of(context).withVisibility(_pageVisibility);
  }

  @override
  void didUpdateWidget(ImageResidencyPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visibility != widget.visibility) {
      oldWidget.visibility.removeListener(_applyVisibility);
      widget.visibility.addListener(_applyVisibility);
      _applyVisibility();
    }
  }

  void _applyVisibility() {
    final bool mayBeVisible = widget.visibility.value;
    if (kImageResidencyLogEnabled && mayBeVisible != _pageVisibility.mayBeVisible) {
      imageResidencyLog('page ${describeIdentity(this)} ${mayBeVisible ? 'shown' : 'hidden'}');
    }
    _pageVisibility.setMayBeVisible(mayBeVisible, invalidateLayoutOnHide: true);
  }

  @override
  void dispose() {
    widget.visibility.removeListener(_applyVisibility);
    _pageVisibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ImageResidencyScope(binding: _binding, child: widget.child);
}

/// Supplies one page's residency visibility from a plain boolean (for stateless
/// multi-page containers such as [IndexedStack]).
@internal
class ImageResidencyBoolPage extends StatefulWidget {
  const ImageResidencyBoolPage({super.key, required this.visible, required this.child});

  /// Whether this page may show.
  final bool visible;

  final Widget child;

  @override
  State<ImageResidencyBoolPage> createState() => _ImageResidencyBoolPageState();
}

class _ImageResidencyBoolPageState extends State<ImageResidencyBoolPage> {
  final ImageVisibility _pageVisibility = ImageVisibility();
  ImageResidencyBinding _binding = ImageResidencyBinding.unscoped;

  @override
  void initState() {
    super.initState();
    _applyVisibility();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _binding = ImageResidencyScope.of(context).withVisibility(_pageVisibility);
  }

  @override
  void didUpdateWidget(ImageResidencyBoolPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      _applyVisibility();
    }
  }

  void _applyVisibility() {
    ImageResidencyBatch.run(() {
      _pageVisibility.setMayBeVisible(widget.visible, invalidateLayoutOnHide: true);
    });
  }

  @override
  void dispose() {
    _pageVisibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ImageResidencyScope(binding: _binding, child: widget.child);
}
