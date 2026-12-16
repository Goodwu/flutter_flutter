// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_POLICY_H_
#define FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_POLICY_H_

#include <atomic>
#include <cstdint>
#include <mutex>
#include <unordered_set>

namespace flutter {

class ImagePinRegistry;

// One Engine's startup policy and per-view native host visibility table,
// attached to the Engine and its root UI isolate (not shared with child or
// platform isolates). A spawned Engine copies only StartupAllowed(), then
// makes its own first Dart configuration choice.
class ImagePinPolicy {
 public:
  // Publish platform purgeable support before starting Dart. The first startup
  // choice and first Dart configuration are each fixed for the Engine lifetime.
  void SetStartupAllowed(bool allowed) {
    std::scoped_lock lock(startup_mutex_);
    if (startup_.load() != -1 || effective_.load() != -1) {
      return;
    }
    startup_.store(allowed ? 1 : 0);
  }

  bool StartupAllowed() const { return startup_.load() != 0; }

  bool Configure(bool requested) {
    std::scoped_lock lock(startup_mutex_);
    if (effective_.load() != -1) {
      return IsEnabled();
    }
    const bool enabled = StartupAllowed() && requested;
    effective_.store(enabled ? 1 : 0);
    return enabled;
  }

  bool IsEnabled() const { return effective_.load() == 1; }
  bool MayCreateResource() const { return IsEnabled(); }

  // Updates per-view native host visibility and immediately reconciles all
  // active leases scoped to `view_id` in attached registries without waking the
  // Dart UI thread. Also gates onscreen recovery on hidden views.
  bool SetViewHostVisible(int64_t view_id, bool visible);

  void ForgetView(int64_t view_id) {
    if (view_id > 0) {
      SetViewHostVisible(view_id, true);
    }
  }

  bool IsViewHostVisible(int64_t view_id) const {
    if (view_id < 0 || !has_hidden_views_.load(std::memory_order_acquire)) {
      return true;
    }
    std::scoped_lock lock(hidden_views_mutex_);
    return IsViewHostVisibleLocked(view_id);
  }

  void AttachRegistry(ImagePinRegistry* registry);
  void DetachRegistry(ImagePinRegistry* registry);

 private:
  friend class ImagePinRegistry;

  bool IsViewHostVisibleLocked(int64_t view_id) const {
    return view_id < 0 || hidden_views_.find(view_id) == hidden_views_.end();
  }

  std::atomic<int> startup_{-1};
  std::atomic<int> effective_{-1};
  std::mutex startup_mutex_;

  // Lock order: hidden_views_mutex_ -> ImagePinRegistry::mutex_ ->
  // ImagePinResource::mutex_. Never run ImagePinTasks while holding locks.
  std::atomic<bool> has_hidden_views_{false};
  mutable std::mutex hidden_views_mutex_;
  std::unordered_set<int64_t> hidden_views_;
  std::unordered_set<ImagePinRegistry*> registries_;
};

}  // namespace flutter

#endif  // FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_POLICY_H_
