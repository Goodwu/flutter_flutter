// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#ifndef FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_REGISTRY_H_
#define FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_REGISTRY_H_

#include "flutter/display_list/image/image_pin_policy.h"
#include "flutter/display_list/image/image_pin_resource.h"

namespace flutter {

//------------------------------------------------------------------------------
/// @brief      The leases of one Dart isolate (one engine session).
///
///             A lease id carries the session in its upper 32 bits, so an id
///             from another session, or one that was never issued, is rejected
///             before any count changes. Ids are never reused.
///
///             Dart reports component visibility (`dart_keep`) scoped to a
///             `view_id` (-1 when unscoped), while native host visibility is
///             pushed directly from `ImagePinPolicy` (`host_visible`). The
///             registry computes `effective_keep = dart_keep && host_visible`
///             and forwards only effective transitions to `ImagePinResource`.
///
///             Ready callbacks and platform work collected by a mutation run
///             after the entire batch has committed and all locks are released.
///
class ImagePinRegistry final {
 public:
  using LeaseId = uint64_t;
  using Kind = ImagePinResource::ChangeKind;
  struct Change {
    LeaseId lease;
    Kind kind;
  };
  explicit ImagePinRegistry(std::shared_ptr<ImagePinPolicy> policy = nullptr);
  ~ImagePinRegistry();

  /// Adds a lease on `resource` scoped to `view_id` (-1 when unscoped).
  /// Returns 0 when the registry is closed.
  LeaseId Acquire(std::shared_ptr<ImagePinResource> resource,
                  bool initial_keep,
                  int64_t view_id = -1);

  /// Applies the changes, grouped by backing; each backing is updated once.
  /// Returns false if an id is invalid (nothing is applied) or names a lease
  /// that already ended (the other changes are applied).
  bool ApplyChanges(const std::vector<Change>& changes);

  /// Removes every lease, detaches from policy, and rejects later acquisitions.
  /// Called when the isolate shuts down.
  void Close();

 private:
  friend class ImagePinPolicy;

  struct Entry {
    std::shared_ptr<ImagePinResource> resource;
    int64_t view_id = -1;
    bool dart_keep = false;
    bool host_visible = true;

    bool effective_keep() const { return dart_keep && host_visible; }
  };

  struct Group {
    std::shared_ptr<ImagePinResource> resource;
    std::vector<ImagePinResource::Change> changes;
  };

  static std::map<LeaseId, Kind> MergeChanges(
      const std::vector<Change>& changes);
  void CollectHostVisibilityTasks(int64_t view_id,
                                  bool visible,
                                  ImagePinTasks& tasks);
  bool ApplyChangesLocked(const std::vector<Change>& changes,
                          ImagePinTasks& tasks);
  bool IsIssuedLocked(LeaseId lease, Kind kind) const;

  const std::shared_ptr<ImagePinPolicy> policy_;
  // Guards registration and the whole batch, including resource bookkeeping.
  mutable std::mutex mutex_;
  std::map<LeaseId, Entry> entries_;
  const uint64_t session_;
  uint64_t next_id_ = 1;
  bool closed_ = false;
};

}  // namespace flutter
#endif  // FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_REGISTRY_H_
