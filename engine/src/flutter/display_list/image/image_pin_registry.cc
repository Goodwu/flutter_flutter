// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#include "flutter/display_list/image/image_pin_registry.h"

#include <atomic>
#include <utility>

#include "flutter/fml/logging.h"

namespace flutter {
namespace {
std::atomic<uint64_t> next_session{1};
constexpr uint64_t kSessionShift = 32;
constexpr uint64_t kSequenceMask = 0xffffffff;
// Dart integers and the FFI parser use signed 64-bit values.
constexpr uint64_t kMaximumSession = 0x7fffffff;
constexpr uint32_t kMaxInvalidLeaseWarnings = 8;
}  // namespace

bool ImagePinPolicy::SetViewHostVisible(int64_t view_id, bool visible) {
  if (view_id < 0) {
    return false;
  }
  ImagePinTasks tasks;
  bool changed = false;
  {
    std::scoped_lock lock(hidden_views_mutex_);
    changed = visible ? hidden_views_.erase(view_id) != 0
                      : hidden_views_.insert(view_id).second;
    has_hidden_views_.store(!hidden_views_.empty(), std::memory_order_release);
    if (changed) {
      for (ImagePinRegistry* registry : registries_) {
        registry->CollectHostVisibilityTasks(view_id, visible, tasks);
      }
    }
  }
  RunImagePinTasks(std::move(tasks));
  return changed;
}

void ImagePinPolicy::AttachRegistry(ImagePinRegistry* registry) {
  if (!registry) {
    return;
  }
  std::scoped_lock lock(hidden_views_mutex_);
  registries_.insert(registry);
}

void ImagePinPolicy::DetachRegistry(ImagePinRegistry* registry) {
  if (!registry) {
    return;
  }
  std::scoped_lock lock(hidden_views_mutex_);
  registries_.erase(registry);
}

ImagePinRegistry::ImagePinRegistry(std::shared_ptr<ImagePinPolicy> policy)
    : policy_(std::move(policy)), session_(next_session.fetch_add(1)) {
  if (policy_) {
    policy_->AttachRegistry(this);
  }
}

ImagePinRegistry::~ImagePinRegistry() {
  Close();
}

ImagePinRegistry::LeaseId ImagePinRegistry::Acquire(
    std::shared_ptr<ImagePinResource> resource,
    bool initial_keep,
    int64_t view_id) {
  ImagePinTasks tasks;
  LeaseId id = 0;
  {
    std::unique_lock<std::mutex> policy_lock;
    bool host_visible = true;
    if (policy_ && view_id >= 0) {
      policy_lock = std::unique_lock<std::mutex>(policy_->hidden_views_mutex_);
      host_visible = policy_->IsViewHostVisibleLocked(view_id);
    }
    std::scoped_lock lock(mutex_);
    if (!closed_ && resource && session_ <= kMaximumSession &&
        next_id_ <= kSequenceMask) {
      id = (session_ << kSessionShift) | next_id_++;
      const bool effective_keep = initial_keep && host_visible;
      entries_.emplace(id,
                       Entry{resource, view_id, initial_keep, host_visible});
      resource->AddLease(id, effective_keep, tasks);
      FML_DLOG(INFO) << "OHOS image residency: session=" << session_
                     << " resource=" << resource.get() << " lease=" << id
                     << " view=" << view_id
                     << " op=acquire reason=attachment result=accepted"
                     << " dart_keep=" << initial_keep
                     << " effective_keep=" << effective_keep;
    }
  }
  RunImagePinTasks(std::move(tasks));
  return id;
}

void ImagePinRegistry::CollectHostVisibilityTasks(int64_t view_id,
                                                  bool visible,
                                                  ImagePinTasks& tasks) {
  std::scoped_lock lock(mutex_);
  if (closed_) {
    return;
  }
  std::map<ImagePinResource*, Group> groups;
  for (auto& [id, entry] : entries_) {
    if (entry.view_id != view_id || entry.host_visible == visible) {
      continue;
    }
    const bool was_effective = entry.effective_keep();
    entry.host_visible = visible;
    const bool now_effective = entry.effective_keep();
    if (was_effective != now_effective) {
      auto& group = groups[entry.resource.get()];
      group.resource = entry.resource;
      group.changes.push_back(
          {id, now_effective ? Kind::kKeep : Kind::kRelease});
    }
  }
  for (auto& [backing, group] : groups) {
    group.resource->ApplyChanges(group.changes, tasks);
  }
}

bool ImagePinRegistry::ApplyChanges(const std::vector<Change>& changes) {
  ImagePinTasks tasks;
  bool accepted;
  {
    std::scoped_lock lock(mutex_);
    accepted = ApplyChangesLocked(changes, tasks);
  }
  RunImagePinTasks(std::move(tasks));
  return accepted;
}

std::map<ImagePinRegistry::LeaseId, ImagePinRegistry::Kind>
ImagePinRegistry::MergeChanges(const std::vector<Change>& changes) {
  std::map<LeaseId, Kind> merged;
  for (const auto& change : changes) {
    auto found = merged.find(change.lease);
    // A remove is final within the batch.
    if (found == merged.end() || found->second != Kind::kRemove) {
      merged[change.lease] = change.kind;
    }
  }
  return merged;
}

bool ImagePinRegistry::IsIssuedLocked(LeaseId lease, Kind kind) const {
  const uint64_t sequence = lease & kSequenceMask;
  return (lease >> kSessionShift) == session_ && sequence != 0 &&
         sequence < next_id_ &&
         (kind == Kind::kKeep || kind == Kind::kRelease ||
          kind == Kind::kRemove);
}

bool ImagePinRegistry::ApplyChangesLocked(const std::vector<Change>& changes,
                                          ImagePinTasks& tasks) {
  const auto merged = MergeChanges(changes);
  // Validate the entire batch before changing any entry.
  for (const auto& [id, kind] : merged) {
    if (!IsIssuedLocked(id, kind)) {
      static std::atomic<uint32_t> warning_count{0};
      if (warning_count.fetch_add(1, std::memory_order_relaxed) <
          kMaxInvalidLeaseWarnings) {
        FML_LOG(WARNING) << "OHOS image residency: session=" << session_
                         << " lease=" << id
                         << " op=apply reason=invalid_lease result=rejected";
      } else {
        FML_DLOG(WARNING) << "OHOS image residency: session=" << session_
                          << " lease=" << id
                          << " op=apply reason=invalid_lease result=rejected";
      }
      return false;
    }
  }
  std::map<ImagePinResource*, Group> groups;
  bool accepted = true;
  for (const auto& [id, kind] : merged) {
    auto found = entries_.find(id);
    if (found == entries_.end()) {
      accepted &= kind == Kind::kRemove;
      continue;
    }
    Entry& entry = found->second;
    if (kind == Kind::kRemove) {
      auto& group = groups[entry.resource.get()];
      group.resource = entry.resource;
      group.changes.push_back({id, Kind::kRemove});
      FML_DLOG(INFO) << "OHOS image residency: session=" << session_
                     << " resource=" << group.resource.get() << " lease=" << id
                     << " view=" << entry.view_id
                     << " op=change kind=2 reason=lease_batch result=accepted";
      entries_.erase(found);
      continue;
    }
    const bool was_effective = entry.effective_keep();
    entry.dart_keep = (kind == Kind::kKeep);
    const bool now_effective = entry.effective_keep();
    if (was_effective != now_effective) {
      auto& group = groups[entry.resource.get()];
      group.resource = entry.resource;
      group.changes.push_back(
          {id, now_effective ? Kind::kKeep : Kind::kRelease});
    }
    FML_DLOG(INFO) << "OHOS image residency: session=" << session_
                   << " resource=" << entry.resource.get() << " lease=" << id
                   << " view=" << entry.view_id
                   << " op=change kind=" << static_cast<int>(kind)
                   << " effective=" << now_effective
                   << " reason=lease_batch result=accepted";
  }
  for (auto& [backing, group] : groups) {
    accepted &= group.resource->ApplyChanges(group.changes, tasks);
  }
  return accepted;
}

void ImagePinRegistry::Close() {
  if (policy_) {
    policy_->DetachRegistry(this);
  }
  ImagePinTasks tasks;
  size_t count = 0;
  {
    std::scoped_lock lock(mutex_);
    if (closed_) {
      return;
    }
    closed_ = true;
    std::map<ImagePinResource*, Group> groups;
    for (const auto& [id, entry] : entries_) {
      auto& group = groups[entry.resource.get()];
      group.resource = entry.resource;
      group.changes.push_back({id, Kind::kRemove});
      count++;
    }
    entries_.clear();
    for (auto& [backing, group] : groups) {
      group.resource->ApplyChanges(group.changes, tasks);
    }
  }
  RunImagePinTasks(std::move(tasks));
  FML_DLOG(INFO) << "OHOS image residency: session=" << session_
                 << " op=close reason=isolate_shutdown result=removed leases="
                 << count;
}

}  // namespace flutter
