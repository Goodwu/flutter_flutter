// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'image_residency.dart';

/// The bridge for Web, platforms other than OHOS, and the startup opt-out.
@internal
ImageResidencyBridge createDefaultImageResidencyBridge() => DisabledImageResidencyBridge();

/// A bridge that manages nothing: images keep their default pinned state.
@internal
class DisabledImageResidencyBridge implements ImageResidencyBridge {
  @override
  bool get enabled => false;

  @override
  ImageResidencyLease acquire(ui.Image image, {required bool initialKeep, int viewId = -1}) =>
      const _UnmanagedLease();

  @override
  void dispose(ImageResidencyLease lease) {}

  @override
  bool applyChanges(List<LeaseChange> changes) => true;
}

class _UnmanagedLease implements ImageResidencyLease {
  const _UnmanagedLease();
}
