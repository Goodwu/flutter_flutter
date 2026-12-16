// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'image_residency.dart';
import 'image_residency_bridge_web.dart' as disabled;

/// The engine bridge on OHOS; other platforms, older dart:ui SDKs, and the
/// startup opt-out get the disabled bridge.
@internal
ImageResidencyBridge createDefaultImageResidencyBridge() {
  if (Platform.operatingSystem != 'ohos') {
    return disabled.createDefaultImageResidencyBridge();
  }
  final Object? host = _lookupOhosImagePinBridge();
  if (host == null) {
    return disabled.createDefaultImageResidencyBridge();
  }
  // The engine freezes the first configuration of this session.
  final dynamic dynamicHost = host;
  // ignore: avoid_dynamic_calls
  if (dynamicHost.configure(ohosImagePinEnabled) != true) {
    return disabled.createDefaultImageResidencyBridge();
  }
  return _NativeImageResidencyBridge(host);
}

Object? _lookupOhosImagePinBridge() {
  try {
    final dynamic dispatcher = ui.PlatformDispatcher.instance;
    // ignore: avoid_dynamic_calls
    return dispatcher.ohosImagePinBridge as Object?;
  } on NoSuchMethodError {
    return null;
  }
}

class _NativeImageResidencyBridge implements ImageResidencyBridge {
  _NativeImageResidencyBridge(this._host);

  final dynamic _host;

  @override
  bool get enabled => true;

  @override
  ImageResidencyLease acquire(ui.Image image, {required bool initialKeep, int viewId = -1}) {
    // ignore: avoid_dynamic_calls
    return _NativeLease(_host.acquire(image, initialKeep, viewId) as Object);
  }

  @override
  void dispose(ImageResidencyLease lease) {
    // ignore: avoid_dynamic_calls
    _host.dispose((lease as _NativeLease).handle);
  }

  @override
  bool applyChanges(List<LeaseChange> changes) {
    if (changes.any((LeaseChange change) => change.lease is! _NativeLease)) {
      return false;
    }
    final handles = <Object>[
      for (final LeaseChange change in changes) (change.lease as _NativeLease).handle,
    ];
    final kinds = <int>[for (final LeaseChange change in changes) change.kind.index];
    // ignore: avoid_dynamic_calls
    return _host.applyChanges(handles, kinds) == true;
  }
}

class _NativeLease implements ImageResidencyLease {
  _NativeLease(this.handle);
  final Object handle;
}
