// Copyright 2014 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Image residency for OHOS: keep the memory of images that may show pinned,
// and allow the engine to unpin images whose containers are known hidden.
//
// This layer is strictly ONE-WAY:
// * [ImageVisibility] records whether one Flutter container may be visible: a
//   route, a tab, or a list item. Native host visibility is pushed directly to
//   the engine per `FlutterView.viewId` without waking Dart.
// * Each [RenderImage] has one [ImageResidencyAttachment]. It subscribes to its
//   containers' visibility sources and sends keep/release/remove batches to the
//   engine.
// * Visibility NEVER skips Canvas recording, NEVER destroys widget subtrees,
//   and NEVER disposes business [ui.Image] handles. Async Pin, onscreen blank
//   placeholder while pinning, retry, and GPU/snapshot read protection all live
//   in the native engine.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'image_residency_bridge.dart' if (dart.library.js_interop) 'image_residency_bridge_web.dart';

/// Startup switch: `--dart-define=flutter.ohos.image_visibility_pin=false`
/// turns image residency management off.
@internal
const bool ohosImagePinEnabled = bool.fromEnvironment(
  'flutter.ohos.image_visibility_pin',
  defaultValue: true,
);

/// Verbose framework logs: `--dart-define=flutter.ohos.image_residency_log=true`.
@internal
const bool kImageResidencyLogEnabled = bool.fromEnvironment('flutter.ohos.image_residency_log');

/// Prints a verbose log. Callers check [kImageResidencyLogEnabled] first so
/// that the message is not built when logging is off.
@internal
void imageResidencyLog(String message) {
  if (kImageResidencyLogEnabled) {
    debugPrint('OHOS image residency: $message');
  }
}

/// A painter that already owns resolved images. The consumer only borrows them.
@internal
abstract interface class ImageResidencyPainter {
  /// Appends every currently resolved image drawn by this painter to [images].
  void collectResidencyImages(List<ui.Image> images);
}

/// One image's opaque lease token issued by the engine bridge.
@internal
abstract interface class ImageResidencyLease {}

/// The kind of one lease update in an engine batch.
@internal
enum LeaseChangeKind {
  /// Request that the backing stays pinned, restoring it if needed.
  keep,

  /// Withdraw this lease's keep request. The engine may unpin the backing.
  release,

  /// End the lease.
  remove,
}

@internal
final class LeaseChange {
  const LeaseChange(this.lease, this.kind);
  final ImageResidencyLease lease;
  final LeaseChangeKind kind;
}

/// The engine side of image residency. Only leases cross this boundary;
/// visibility sources, pages and lists stay in the framework.
@internal
abstract interface class ImageResidencyBridge {
  /// The bridge that issues new leases. Tests may replace it.
  static ImageResidencyBridge get instance => ensureInitialized();
  @visibleForTesting
  static set instance(ImageResidencyBridge bridge) => _instance = bridge;
  static ImageResidencyBridge? _instance;

  /// Resolves the startup switch before any preloaded images are decoded.
  static ImageResidencyBridge ensureInitialized() =>
      _instance ??= createDefaultImageResidencyBridge();

  /// Whether residency is managed. When false, adapters add no visibility
  /// sources, images create no leases, and images keep their default pinned state.
  bool get enabled;

  /// Creates a lease that starts with [initialKeep], without a temporary keep.
  /// Pass a non-negative [viewId] to scope the lease to that native host view.
  ImageResidencyLease acquire(ui.Image image, {required bool initialKeep, int viewId = -1});

  /// Ends [lease] at once.
  void dispose(ImageResidencyLease lease);

  /// Sends [changes] as one synchronous engine batch.
  bool applyChanges(List<LeaseChange> changes);
}

/// Visibility and lifecycle changes reported to the container's list adapters.
@internal
enum ImageVisibilityEvent {
  /// The container may show its content again.
  shown,

  /// Layout below the container may change without being observed, so list
  /// adapters treat their item facts as outdated.
  layoutInvalidated,
}

/// Whether one container may be visible, for the image residency decision.
@internal
final class ImageVisibility {
  ImageVisibility({bool mayBeVisible = true}) : _mayBeVisible = mayBeVisible;

  bool _mayBeVisible;
  bool _closed = false;
  final Set<ImageResidencyAttachment> _attachments = <ImageResidencyAttachment>{};
  final Set<ValueChanged<ImageVisibilityEvent>> _listeners = <ValueChanged<ImageVisibilityEvent>>{};

  /// Whether the container may show its content. Becomes false once closed.
  bool get mayBeVisible => _mayBeVisible && !_closed;

  /// Whether the container ended.
  bool get isClosed => _closed;

  void addListener(ValueChanged<ImageVisibilityEvent> listener) => _listeners.add(listener);

  void removeListener(ValueChanged<ImageVisibilityEvent> listener) => _listeners.remove(listener);

  void _notify(ImageVisibilityEvent event) {
    for (final ValueChanged<ImageVisibilityEvent> listener in _listeners.toList()) {
      if (_listeners.contains(listener)) {
        listener(event);
      }
    }
  }

  /// Sets whether the container may be visible.
  void setMayBeVisible(bool value, {bool invalidateLayoutOnHide = false}) {
    if (_closed || _mayBeVisible == value) {
      return;
    }
    ImageResidencyBatch.run(() {
      _mayBeVisible = value;
      if (value) {
        _notify(ImageVisibilityEvent.shown);
      } else if (invalidateLayoutOnHide) {
        _notify(ImageVisibilityEvent.layoutInvalidated);
      }
      _attachments.forEach(ImageResidencyBatch._add);
    });
  }

  /// Tells list adapters below that their layout facts may be outdated.
  void invalidateLayout() {
    if (!_closed) {
      _notify(ImageVisibilityEvent.layoutInvalidated);
    }
  }

  /// Ends the container. Its images remove their residency leases (without
  /// disposing business images or unmounting widget subtrees).
  void dispose() {
    if (_closed) {
      return;
    }
    ImageResidencyBatch.run(() {
      _closed = true;
      _attachments.forEach(ImageResidencyBatch._add);
      _attachments.clear();
      _listeners.clear();
    });
  }
}

/// The enclosing view id, visibility sources inherited from an image's widget
/// ancestors (routes, tabs), and its scrollable. `ImageResidencyScope` supplies
/// it.
@immutable
@internal
final class ImageResidencyBinding {
  const ImageResidencyBinding._(this.visibilitySources, {this.viewId, this.scrollScope});

  /// Creates the root binding for [viewId]. Native host visibility for this
  /// view is gated directly in the engine without waking Dart.
  factory ImageResidencyBinding.forView(int viewId) =>
      ImageResidencyBinding._(const <ImageVisibility>[], viewId: viewId);

  /// The binding of images outside any residency scope; they stay kept.
  static const ImageResidencyBinding unscoped = ImageResidencyBinding._(<ImageVisibility>[]);

  /// The enclosing [ui.FlutterView.viewId], or null when outside a [View].
  final int? viewId;

  /// Page and container visibility sources, outermost first.
  final List<ImageVisibility> visibilitySources;

  /// The nearest scrollable, compared by identity only.
  final Object? scrollScope;

  /// Whether this binding participates in a managed residency tree (either
  /// inside a [View] or under an explicit [ImageVisibility] scope).
  bool get isScoped => viewId != null || visibilitySources.isNotEmpty;

  ImageResidencyBinding withVisibility(ImageVisibility visibility) => ImageResidencyBinding._(
    List<ImageVisibility>.unmodifiable(<ImageVisibility>[...visibilitySources, visibility]),
    viewId: viewId,
    scrollScope: scrollScope,
  );

  ImageResidencyBinding inScrollScope(Object scope) =>
      ImageResidencyBinding._(visibilitySources, viewId: viewId, scrollScope: scope);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImageResidencyBinding &&
          viewId == other.viewId &&
          identical(scrollScope, other.scrollScope) &&
          listEquals(visibilitySources, other.visibilitySources);

  @override
  int get hashCode =>
      Object.hash(viewId, Object.hashAll(visibilitySources), identityHashCode(scrollScope));
}

/// Groups lease changes into deterministic engine batches.
///
/// Acquisitions and [LeaseChangeKind.keep] commit immediately so newly visible
/// images are protected without delay. Widget-driven [LeaseChangeKind.release]
/// changes defer deterministically to the end of the current/scheduled Flutter
/// frame (after build and layout finish mounting incoming routes, tabs,
/// overlays, or reordered slivers) instead of using wall-clock timers.
@internal
abstract final class ImageResidencyBatch {
  static int _depth = 0;
  static final Set<ImageResidencyAttachment> _pending = <ImageResidencyAttachment>{};
  static final Set<ImageResidencyAttachment> _deferredReleases = <ImageResidencyAttachment>{};
  static final Set<ImageResidencyAttachment> _nextFrameReleases = <ImageResidencyAttachment>{};
  static bool _microtaskScheduled = false;
  static bool _postFrameScheduled = false;
  static bool _nextFrameScheduled = false;

  static void run(VoidCallback update) {
    _depth++;
    try {
      update();
    } finally {
      if (--_depth == 0) {
        _flush();
      }
    }
  }

  static void _add(ImageResidencyAttachment attachment) => run(() => _pending.add(attachment));

  static void _removeAttachment(ImageResidencyAttachment attachment) {
    _pending.remove(attachment);
    _deferredReleases.remove(attachment);
    _nextFrameReleases.remove(attachment);
  }

  static void _flush() {
    if (_pending.isEmpty) {
      return;
    }
    final List<ImageResidencyAttachment> attachments = _pending.toList();
    _pending.clear();
    final SchedulerBinding? scheduler = _schedulerOrNull();
    final ready = <ImageResidencyAttachment>[];
    for (final attachment in attachments) {
      if (scheduler != null && attachment._wantsDeferredRelease) {
        _deferRelease(attachment, scheduler);
        continue;
      }
      _deferredReleases.remove(attachment);
      _nextFrameReleases.remove(attachment);
      ready.add(attachment);
    }
    _submitAttachments(ready);
  }

  static SchedulerBinding? _schedulerOrNull() {
    try {
      return SchedulerBinding.instance;
    } catch (_) {
      return null;
    }
  }

  static void _deferRelease(ImageResidencyAttachment attachment, SchedulerBinding scheduler) {
    final SchedulerPhase phase = scheduler.schedulerPhase;
    if (phase == SchedulerPhase.postFrameCallbacks) {
      // A release triggered during frame N's post-frame callbacks (e.g.
      // inserting a new OverlayEntry or switching tabs) must wait for frame N+1
      // to build and lay out before releasing outgoing leases.
      _nextFrameReleases.add(attachment);
      if (!_nextFrameScheduled) {
        _nextFrameScheduled = true;
        scheduleMicrotask(_promoteNextFrameReleases);
      }
      return;
    }
    _deferredReleases.add(attachment);
    if (phase != SchedulerPhase.idle || scheduler.hasScheduledFrame) {
      _schedulePostFrameFlush(scheduler);
    } else if (!_microtaskScheduled) {
      // A synchronous widget action (e.g. ScrollPosition.jumpTo) may notify
      // listeners just before calling markNeedsLayout() / scheduleFrame() in
      // the same Dart turn; decide at the microtask boundary.
      _microtaskScheduled = true;
      scheduleMicrotask(_resolveIdleDeferredReleases);
    }
  }

  static void _schedulePostFrameFlush(SchedulerBinding scheduler) {
    if (_postFrameScheduled) {
      return;
    }
    _postFrameScheduled = true;
    scheduler.addPostFrameCallback((Duration _) => _flushDeferredReleases());
  }

  static void _scheduleOrFlushDeferred() {
    final SchedulerBinding? scheduler = _schedulerOrNull();
    if (scheduler != null &&
        (scheduler.hasScheduledFrame || scheduler.schedulerPhase != SchedulerPhase.idle)) {
      _schedulePostFrameFlush(scheduler);
      return;
    }
    _flushDeferredReleases();
  }

  static void _resolveIdleDeferredReleases() {
    _microtaskScheduled = false;
    if (_deferredReleases.isEmpty) {
      return;
    }
    _scheduleOrFlushDeferred();
  }

  static void _promoteNextFrameReleases() {
    _nextFrameScheduled = false;
    if (_nextFrameReleases.isEmpty) {
      return;
    }
    _deferredReleases.addAll(_nextFrameReleases);
    _nextFrameReleases.clear();
    _scheduleOrFlushDeferred();
  }

  static void _flushDeferredReleases() {
    _postFrameScheduled = false;
    if (_deferredReleases.isEmpty) {
      return;
    }
    final List<ImageResidencyAttachment> attachments = _deferredReleases.toList();
    _deferredReleases.clear();
    _submitAttachments(attachments);
  }

  static void _submitAttachments(Iterable<ImageResidencyAttachment> attachments) {
    final changesByBridge = <ImageResidencyBridge, List<LeaseChange>>{};
    for (final attachment in attachments) {
      final LeaseChange? change = attachment._takeLeaseChange();
      if (change != null) {
        (changesByBridge[attachment._leaseBridge] ??= <LeaseChange>[]).add(change);
      }
    }
    _submitChanges(changesByBridge);
  }

  static void _submitChanges(Map<ImageResidencyBridge, List<LeaseChange>> changesByBridge) {
    for (final MapEntry<ImageResidencyBridge, List<LeaseChange>> entry in changesByBridge.entries) {
      final List<LeaseChange> changes = entry.value;
      if (kImageResidencyLogEnabled) {
        imageResidencyLog('engine batch: ${_describe(changes)}');
      }
      entry.key.applyChanges(changes);
    }
  }

  static String _describe(List<LeaseChange> changes) {
    final counts = <LeaseChangeKind, int>{};
    for (final change in changes) {
      counts[change.kind] = (counts[change.kind] ?? 0) + 1;
    }
    return LeaseChangeKind.values
        .map((LeaseChangeKind kind) => '${kind.name}=${counts[kind] ?? 0}')
        .join(' ');
  }
}

/// One-way residency state of one [RenderImage].
///
/// Subscribes to container visibility sources and updates its native lease.
/// Never gates [RenderImage.paint], never schedules Dart retry timers, and
/// never rejects or disposes business images.
@internal
final class ImageResidencyAttachment {
  ImageResidencyAttachment();

  ImageVisibility? _itemVisibility;
  final Set<ImageVisibility> _visibilitySources = <ImageVisibility>{};

  ui.Image? _image;
  int? _viewId;
  ImageResidencyLease? _lease;
  ImageResidencyBridge _leaseBridge = ImageResidencyBridge.instance;

  bool _keepRequested = true;

  @visibleForTesting
  ImageResidencyLease? get lease => _lease;

  bool get _isMembershipClosed =>
      _visibilitySources.any((ImageVisibility visibility) => visibility.isClosed);

  /// Current Framework keep demand for the live lease.
  @visibleForTesting
  bool get keepRequested => _lease != null && _keepRequested && !_isMembershipClosed;

  bool get _allContainersMayBeVisible =>
      _visibilitySources.every((ImageVisibility visibility) => visibility.mayBeVisible);

  /// Updates the image and visibility scope. Always succeeds without touching
  /// the caller's [ui.Image] ownership.
  void update(
    ui.Image? image,
    ImageResidencyBinding binding, {
    ImageVisibility? itemVisibility,
    bool attached = true,
  }) {
    _resubscribe(binding, itemVisibility, attached: attached);
    final ImageResidencyBridge bridge = ImageResidencyBridge.instance;
    if (image == null || !bridge.enabled || _isMembershipClosed) {
      _disposeLease();
      _image = null;
      return;
    }
    if (!attached && _lease == null && binding.isScoped) {
      // Wait for attach to learn list item visibility before first lease.
      _image = image;
    } else if (_needsNewLease(image, bridge, binding.viewId)) {
      _acquireLease(image, bridge, binding.viewId);
    } else {
      ImageResidencyBatch._add(this);
    }
  }

  /// Ends the residency lease of this render object.
  void dispose() {
    for (final ImageVisibility visibility in _visibilitySources) {
      visibility._attachments.remove(this);
    }
    _visibilitySources.clear();
    ImageResidencyBatch._removeAttachment(this);
    _disposeLease();
    _image = null;
  }

  void _resubscribe(
    ImageResidencyBinding binding,
    ImageVisibility? itemVisibility, {
    required bool attached,
  }) {
    if (attached) {
      _itemVisibility = itemVisibility;
    }
    final next = <ImageVisibility>{...binding.visibilitySources, ?_itemVisibility};
    for (final ImageVisibility visibility in _visibilitySources.difference(next)) {
      visibility._attachments.remove(this);
    }
    for (final ImageVisibility visibility in next.difference(_visibilitySources)) {
      visibility._attachments.add(this);
    }
    _visibilitySources
      ..clear()
      ..addAll(next);
  }

  bool _needsNewLease(ui.Image image, ImageResidencyBridge bridge, int? viewId) {
    final bool sameBacking =
        identical(image, _image) || (_image != null && image.isCloneOf(_image!));
    return !sameBacking || _lease == null || !identical(bridge, _leaseBridge) || _viewId != viewId;
  }

  void _acquireLease(ui.Image image, ImageResidencyBridge bridge, int? viewId) {
    final ImageResidencyLease? oldLease = _lease;
    final ImageResidencyBridge oldBridge = _leaseBridge;
    _leaseBridge = bridge;
    _image = image;
    _viewId = viewId;
    _keepRequested = _allContainersMayBeVisible;
    _lease = bridge.acquire(image, initialKeep: _keepRequested, viewId: viewId ?? -1);
    if (oldLease != null) {
      oldBridge.dispose(oldLease);
    }
  }

  void _disposeLease() {
    final ImageResidencyLease? oldLease = _lease;
    _lease = null;
    _viewId = null;
    _keepRequested = false;
    if (oldLease != null) {
      _leaseBridge.dispose(oldLease);
    }
  }

  bool get _wantsDeferredRelease {
    if (_isMembershipClosed || _lease == null) {
      return false;
    }
    return _keepRequested && !_allContainersMayBeVisible;
  }

  LeaseChange? _takeLeaseChange() {
    if (_isMembershipClosed) {
      final ImageResidencyLease? oldLease = _lease;
      _lease = null;
      _viewId = null;
      _keepRequested = false;
      return oldLease == null ? null : LeaseChange(oldLease, LeaseChangeKind.remove);
    }
    final bool keep = _allContainersMayBeVisible;
    if (_keepRequested == keep) {
      return null;
    }
    _keepRequested = keep;
    final ImageResidencyLease? lease = _lease;
    return lease == null
        ? null
        : LeaseChange(lease, keep ? LeaseChangeKind.keep : LeaseChangeKind.release);
  }
}
