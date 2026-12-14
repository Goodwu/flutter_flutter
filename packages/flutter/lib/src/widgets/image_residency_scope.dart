// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/foundation.dart';

import '../painting/image_residency.dart';
import 'framework.dart';

/// Supplies page and host visibility sources without adding a render object.
@internal
class ImageResidencyScope extends InheritedWidget {
  const ImageResidencyScope({super.key, required this.binding, required super.child});

  final ImageResidencyBinding binding;

  static ImageResidencyBinding? maybeOf(BuildContext context) {
    if (!ImageResidencyBridge.instance.enabled) {
      return null;
    }
    return context.dependOnInheritedWidgetOfExactType<ImageResidencyScope>()?.binding;
  }

  static ImageResidencyBinding of(BuildContext context) =>
      maybeOf(context) ?? ImageResidencyBinding.unscoped;

  @override
  bool updateShouldNotify(ImageResidencyScope oldWidget) => binding != oldWidget.binding;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<ImageResidencyBinding>('binding', binding));
  }
}
