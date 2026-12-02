// Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE_HW file.

import 'dart:developer';

import 'package:flutter/foundation.dart';

/// Setting to true will cause extensive logging about split-view behavior,
/// including configuration parsing, state transitions, overlay rearrangements,
/// and popup barrier management.
///
/// Defaults to [kDebugMode] so logs appear automatically in debug runs.
/// Can be explicitly toggled at runtime to debug split-view issues.
bool debugSplitView = kDebugMode;

/// Logs a split-view debug message via [debugPrint].
///
/// Returns true so it can be used inside an assert.
bool splitViewDebug(String Function() messageFunc) {
  if (!debugSplitView) {
    return true;
  }
  debugPrint('SplitView: ${messageFunc()}');
  return true;
}

/// Emits a split-view trace event to the platform timeline.
///
/// Guarded by `!kReleaseMode` to match the Flutter SDK core (for example
/// `flushLayout`, `flushPaint`, `buildScope`, `compositeFrame`), so release
/// builds pay nothing at all. Profile builds keep the trace because
/// [kReleaseMode] is false there. On OHOS, trace events are forwarded to
/// HiTrace and can be observed via `hitrace` or DevEco Studio Profiler.
///
/// The [name] should be a short label (e.g. `'State'`, `'Overlay'`).
/// The optional [arguments] map provides structured key-value details.
///
/// On OHOS, this uses [Timeline.startSync]/[Timeline.finishSync] instead of
/// [Timeline.instantSync] because the OHOS systrace recorder maps instant
/// events to [OH_HiTrace_CountTrace] (a counter trace), which does not appear
/// as a regular duration slice in DevEco Studio Profiler. A zero-duration
/// begin/end pair produces a proper HiTrace slice that is visible in the
/// profiler timeline view.
void splitViewTrace(String name, {Map<String, Object?>? arguments}) {
  if (kReleaseMode) {
    return;
  }
  Timeline.startSync('SplitView.$name', arguments: arguments);
  Timeline.finishSync();
}
