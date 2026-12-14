// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "flutter/lib/ui/painting/image.h"

#include "flutter/fml/build_config.h"
#include "flutter/fml/logging.h"
#include "flutter/fml/trace_event.h"
#include "flutter/lib/ui/ui_dart_state.h"
#include "third_party/tonic/converter/dart_converter.h"

namespace flutter {
namespace {

UIDartState* CurrentRootResidencyState() {
  auto* state = UIDartState::Current();
  if (!state || !state->IsRootIsolate() || state->IsShuttingDown() ||
      !state->GetTaskRunners().GetUITaskRunner()) {
    return nullptr;
  }
  return state;
}

#if defined(FML_OS_OHOS)
bool ReadChanges(Dart_Handle leases,
                 Dart_Handle kinds,
                 std::vector<ImagePinRegistry::Change>* changes) {
  intptr_t count = 0;
  intptr_t kind_count = 0;
  if (Dart_IsError(Dart_ListLength(leases, &count)) ||
      Dart_IsError(Dart_ListLength(kinds, &kind_count)) ||
      count != kind_count) {
    return false;
  }
  changes->reserve(count);
  constexpr int64_t kMaxChangeKind =
      static_cast<int64_t>(ImagePinRegistry::Kind::kRemove);
  for (intptr_t i = 0; i < count; i++) {
    int64_t id = 0;
    int64_t kind = 0;
    if (Dart_IsError(Dart_IntegerToInt64(Dart_ListGetAt(leases, i), &id)) ||
        Dart_IsError(Dart_IntegerToInt64(Dart_ListGetAt(kinds, i), &kind)) ||
        id <= 0 || kind < 0 || kind > kMaxChangeKind) {
      return false;
    }
    changes->push_back(
        {static_cast<uint64_t>(id), static_cast<ImagePinRegistry::Kind>(kind)});
  }
  return true;
}
#endif  // FML_OS_OHOS

}  // namespace

bool CanvasImage::configureResidency(bool enabled) {
#if defined(FML_OS_OHOS)
  if (auto* state = CurrentRootResidencyState()) {
    return state->ConfigureImageResidency(enabled);
  }
#else
  (void)enabled;
#endif
  return false;
}

Dart_Handle CanvasImage::acquireResidency(bool initial_keep, int64_t view_id) {
  auto* state = CurrentRootResidencyState();
  if (!state) {
    // Child isolates and shutting-down sessions do not own residency leases.
    return Dart_Null();
  }
  if (!image_) {
    return tonic::ToDart(uint64_t{0});
  }
#if defined(FML_OS_OHOS)
  auto resource = image_->GetResidencyResource();
  if (!resource || !state->IsImageResidencyEnabled()) {
    // An unmanaged image or disabled startup needs no native lease.
    return Dart_Null();
  }
  return tonic::ToDart(
      state->image_pin_registry().Acquire(resource, initial_keep, view_id));
#else
  (void)initial_keep;
  (void)view_id;
  return Dart_Null();
#endif  // FML_OS_OHOS
}

bool CanvasImage::applyResidencyChanges(Dart_Handle leases, Dart_Handle kinds) {
  auto* state = CurrentRootResidencyState();
  if (!state) {
    return false;
  }
#if defined(FML_OS_OHOS)
  std::vector<ImagePinRegistry::Change> changes;
  if (!ReadChanges(leases, kinds, &changes)) {
    // dart:ui validates batches first; this indicates an engine bug.
    FML_LOG(WARNING) << "OHOS image residency: rejected a malformed batch";
    return false;
  }
  if (!changes.empty()) {
    TRACE_EVENT0("flutter", "Image::applyResidencyChanges");
  }
  return state->image_pin_registry().ApplyChanges(changes);
#else
  return false;
#endif  // FML_OS_OHOS
}

}  // namespace flutter
