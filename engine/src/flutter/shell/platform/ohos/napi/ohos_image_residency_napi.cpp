// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "flutter/shell/platform/ohos/napi/ohos_image_residency_napi.h"

#include <mutex>
#include <unordered_map>
#include <utility>

#include "flutter/shell/common/engine.h"
#include "flutter/shell/common/rasterizer.h"
#include "flutter/shell/platform/ohos/napi/platform_view_ohos_napi.h"

namespace flutter {
namespace {

std::mutex& LiveResidencyHoldersMutex() {
  static auto* mutex = new std::mutex();
  return *mutex;
}

std::unordered_map<int64_t, LiveResidencyEntry>& LiveResidencyHolders() {
  static auto* holders = new std::unordered_map<int64_t, LiveResidencyEntry>();
  return *holders;
}

std::optional<LiveResidencyEntry> LookupLiveResidencyEntry(napi_env env,
                                                           int64_t holder_id) {
  if (holder_id == 0) {
    return std::nullopt;
  }
  std::scoped_lock lock(LiveResidencyHoldersMutex());
  auto it = LiveResidencyHolders().find(holder_id);
  if (it == LiveResidencyHolders().end() || it->second.env != env) {
    return std::nullopt;
  }
  return it->second;
}

}  // namespace

void RegisterLiveResidencyHolder(napi_env env,
                                 int64_t holder_id,
                                 OHOSShellHolder* holder) {
  if (holder_id == 0 || !holder) {
    return;
  }
  auto handle = holder->GetImageResidencyHostHandle();
  auto facade = holder->GetNapiFacade();
  std::scoped_lock lock(LiveResidencyHoldersMutex());
  LiveResidencyHolders()[holder_id] =
      LiveResidencyEntry{env, std::move(facade), std::move(handle)};
}

std::optional<LiveResidencyEntry> UnregisterLiveResidencyHolder(
    int64_t holder_id) {
  std::optional<LiveResidencyEntry> removed;
  if (holder_id != 0) {
    std::scoped_lock lock(LiveResidencyHoldersMutex());
    auto it = LiveResidencyHolders().find(holder_id);
    if (it != LiveResidencyHolders().end()) {
      removed = std::move(it->second);
      LiveResidencyHolders().erase(it);
    }
  }
  return removed;
}

void RestoreLiveResidencyHolder(int64_t holder_id,
                                std::optional<LiveResidencyEntry> entry) {
  if (holder_id != 0 && entry.has_value()) {
    std::scoped_lock lock(LiveResidencyHoldersMutex());
    LiveResidencyHolders()[holder_id] = std::move(*entry);
  }
}

bool PlatformViewOHOSNapi::VerifyResidencyOwner(
    napi_env env,
    const std::weak_ptr<PlatformViewOHOSNapi>& napi_facade,
    napi_value candidate) {
  bool owner_matches = false;
  if (auto facade = napi_facade.lock(); facade && facade->ref_napi_obj_) {
    napi_value expected = nullptr;
    if (napi_get_reference_value(env, facade->ref_napi_obj_, &expected) ==
        napi_ok) {
      napi_strict_equals(env, expected, candidate, &owner_matches);
    }
  }
  return owner_matches;
}

napi_value PlatformViewOHOSNapi::nativeSetImageResidencyHostVisible(
    napi_env env,
    napi_callback_info info) {
  constexpr size_t kMinArgs = 3;
  constexpr size_t kMaxArgs = 4;
  constexpr size_t kArgHolder = 0;
  constexpr size_t kArgViewId = 1;
  constexpr size_t kArgVisible = 2;
  constexpr size_t kArgOwner = 3;
  size_t argc = kMaxArgs;
  napi_value args[kMaxArgs] = {nullptr, nullptr, nullptr, nullptr};
  int64_t shell_holder = 0;
  int64_t view_id = 0;
  bool visible = true;
  if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok ||
      (argc != kMinArgs && argc != kMaxArgs) ||
      napi_get_value_int64(env, args[kArgHolder], &shell_holder) != napi_ok ||
      shell_holder == 0 ||
      napi_get_value_int64(env, args[kArgViewId], &view_id) != napi_ok ||
      view_id < 0 ||
      napi_get_value_bool(env, args[kArgVisible], &visible) != napi_ok) {
    return nullptr;
  }
  // Copy safe handles under lock, then verify JS owner identity and dispatch
  // outside the lock to prevent address-reuse cross-talk and re-entrancy.
  auto entry = LookupLiveResidencyEntry(env, shell_holder);
  if (!entry || !entry->handle.policy) {
    return nullptr;
  }
  const bool owner_matches =
      argc < kMaxArgs ||
      VerifyResidencyOwner(env, entry->napi_facade, args[kArgOwner]);
  // Always record the latest host visibility even before Dart Configure()
  // completes so views hidden during startup are observed on first acquire;
  // only schedule UI/Rasterizer recovery work once C++ enables residency.
  if (!owner_matches ||
      !entry->handle.policy->SetViewHostVisible(view_id, visible) ||
      !entry->handle.policy->IsEnabled()) {
    return nullptr;
  }
  if (visible && entry->handle.ui_runner) {
    // Flush any dirty layout accumulated while native VSync was paused so list
    // adapters commit updated item visibility immediately on foreground resume.
    auto engine = entry->handle.engine;
    entry->handle.ui_runner->PostTask([engine] {
      if (engine) {
        engine->ScheduleFrame(/*regenerate_layer_trees=*/true);
      }
    });
  }
  if (!entry->handle.raster_runner) {
    return nullptr;
  }
  auto rasterizer = entry->handle.rasterizer;
  entry->handle.raster_runner->PostTask([rasterizer, view_id, visible] {
    if (!rasterizer) {
      return;
    }
    if (visible) {
      rasterizer->OnImageResidencyHostVisible(view_id);
    } else {
      rasterizer->OnImageResidencyHostHidden(view_id);
    }
  });
  return nullptr;
}

}  // namespace flutter
