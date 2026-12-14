// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'image_residency.dart';
import 'image_residency_bridge_web.dart' as disabled;

/// The engine bridge on OHOS; other platforms and the startup opt-out get the
/// disabled bridge.
@internal
ImageResidencyBridge createDefaultImageResidencyBridge() {
  if (Platform.operatingSystem != 'ohos') {
    return disabled.createDefaultImageResidencyBridge();
  }
  // The engine freezes the first configuration of this session.
  if (!ui.ImagePinLease.configure(ohosImagePinEnabled)) {
    return disabled.createDefaultImageResidencyBridge();
  }
  return _NativeImageResidencyBridge();
}

class _NativeImageResidencyBridge implements ImageResidencyBridge {
  @override
  bool get enabled => true;

  @override
  ImageResidencyLease acquire(ui.Image image, {required bool initialKeep, int viewId = -1}) =>
      _NativeLease(ui.ImagePinLease.acquire(image, initialKeep: initialKeep, viewId: viewId));

  @override
  void dispose(ImageResidencyLease lease) => (lease as _NativeLease).handle.dispose();

  @override
  bool applyChanges(List<LeaseChange> changes) {
    if (changes.any((LeaseChange change) => change.lease is! _NativeLease)) {
      return false;
    }
    return ui.ImagePinLease.applyChanges(
      changes.map((LeaseChange change) => (change.lease as _NativeLease).handle).toList(),
      changes.map((LeaseChange change) => change.kind.index).toList(),
    );
  }
}

class _NativeLease implements ImageResidencyLease {
  _NativeLease(this.handle);
  final ui.ImagePinLease handle;
}
