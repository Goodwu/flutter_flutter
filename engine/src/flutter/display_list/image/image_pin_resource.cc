// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "flutter/display_list/image/image_pin_resource.h"

#include <utility>

#include "flutter/fml/logging.h"
#include "flutter/fml/trace_event.h"

namespace flutter {

namespace {
constexpr uint64_t kRetryDelaysMs[] = {50, 150, 400, 1000};
constexpr uint64_t kUnpinRetryDelaysMs[] = {200, 500, 1500};
constexpr uint64_t kTailRetryDelayMs = 2000;
constexpr uint64_t kOnscreenTailRetryDelayMs = 1000;
constexpr size_t kMaxOnscreenTailRetries = 10;
constexpr size_t kMaxOnscreenReadyCallbacks = 8;
}  // namespace

void RunImagePinTasks(ImagePinTasks tasks) {
  for (auto& task : tasks) {
    if (task) {
      task();
    }
  }
}

std::shared_ptr<ImagePinResource> ImagePinResource::Make(
    std::shared_ptr<ImagePinBackend> backend) {
  if (!backend) {
    return nullptr;
  }
  return std::shared_ptr<ImagePinResource>(
      new ImagePinResource(std::move(backend)));
}

ImagePinResource::ImagePinResource(std::shared_ptr<ImagePinBackend> backend)
    : backend_(std::move(backend)) {}

void ImagePinResource::SetDispatchers(PinDispatcher dispatcher,
                                      DelayedDispatcher delayed_dispatcher) {
  std::scoped_lock lock(mutex_);
  if (!dispatcher_ && dispatcher) {
    dispatcher_ = std::move(dispatcher);
  }
  if (!delayed_dispatcher_ && delayed_dispatcher) {
    delayed_dispatcher_ = std::move(delayed_dispatcher);
  }
}

void ImagePinResource::AddLease(LeaseId id, bool keep, ImagePinTasks& tasks) {
  std::scoped_lock lock(mutex_);
  managed_by_leases_ = true;
  auto [it, inserted] = leases_.emplace(id, keep);
  FML_DCHECK(inserted);
  if (!inserted) {
    return;
  }
  if (keep) {
    keep_count_++;
    onscreen_recovery_ = false;
    onscreen_recovery_watchers_.clear();
  }
  ReconcileLocked(tasks);
}

bool ImagePinResource::ApplyChanges(const std::vector<Change>& changes,
                                    ImagePinTasks& tasks) {
  std::scoped_lock lock(mutex_);
  const bool had_keep = keep_count_ > 0;
  bool accepted = true;
  for (const auto& change : changes) {
    auto found = leases_.find(change.lease);
    if (found == leases_.end()) {
      accepted &= change.kind == ChangeKind::kRemove;
      continue;
    }
    const bool keep = change.kind == ChangeKind::kKeep;
    if (found->second != keep) {
      found->second = keep;
      if (keep) {
        keep_count_++;
      } else {
        keep_count_--;
      }
    }
    if (change.kind == ChangeKind::kRemove) {
      leases_.erase(found);
    }
  }
  if (keep_count_ > 0) {
    onscreen_recovery_ = false;
    onscreen_recovery_watchers_.clear();
  } else if (had_keep && keep_count_ == 0) {
    PromoteOnscreenRecoveryOnZeroKeepLocked();
  }
  ReconcileLocked(tasks);
  return accepted;
}

bool ImagePinResource::NeedsReferenceLocked() const {
  return !managed_by_leases_ || onscreen_recovery_ || keep_count_ > 0 ||
         read_count_ > 0;
}

bool ImagePinResource::HasRecoverableCallbackLocked() const {
  for (const auto& entry : onscreen_ready_callbacks_) {
    if (entry.task && entry.allow_recovery) {
      return true;
    }
  }
  return false;
}

void ImagePinResource::PromoteOnscreenRecoveryOnZeroKeepLocked() {
  // If a visible onscreen consumer already rendered a placeholder waiting on
  // an in-flight Pin, promote it to zero-Keep onscreen recovery so its redraw
  // callback is not dropped when the last Keep withdraws (via kRelease or
  // kRemove) mid-Pin. Rasterizer frame-liveness cleanup releases it
  // immediately if no longer sampled.
  if (reference_ != Reference::kHeld && HasRecoverableCallbackLocked()) {
    onscreen_recovery_ = true;
    onscreen_recovery_watchers_.clear();
    onscreen_recovery_generation_++;
    LogStateLocked("pin", "onscreen_recovery_promoted", "requested");
  } else {
    onscreen_recovery_ = false;
    onscreen_recovery_watchers_.clear();
  }
}

std::shared_ptr<void> ImagePinResource::MakeRecoveryTeardownGuardLocked(
    uint64_t generation) {
  if (!onscreen_recovery_ || keep_count_ != 0 ||
      !HasRecoverableCallbackLocked()) {
    return {};
  }
  std::weak_ptr<ImagePinResource> weak_self = weak_from_this();
  return std::shared_ptr<void>(nullptr, [weak_self, generation](void*) {
    if (auto self = weak_self.lock()) {
      self->ReleaseOnscreenRecovery(generation);
    }
  });
}

void ImagePinResource::DrainOnscreenReadyLocked(ImagePinTasks& tasks) {
  const uint64_t gen = onscreen_recovery_generation_;
  std::shared_ptr<void> teardown_guard = MakeRecoveryTeardownGuardLocked(gen);
  const bool has_guard = teardown_guard.use_count() != 0;
  std::weak_ptr<ImagePinResource> weak_self =
      has_guard ? weak_from_this() : std::weak_ptr<ImagePinResource>{};
  for (auto& entry : onscreen_ready_callbacks_) {
    if (!entry.task) {
      continue;
    }
    auto callback = std::move(entry.task);
    const bool attach_check = entry.allow_recovery && has_guard;
    const uintptr_t target_id = entry.target_id;
    if (attach_check) {
      onscreen_recovery_watchers_[target_id] = false;
    }
    auto guard = attach_check ? teardown_guard : std::shared_ptr<void>{};
    tasks.push_back([callback = std::move(callback), guard = std::move(guard),
                     weak_self, gen, target_id, attach_check]() {
      ImagePinFrameCheck on_frame_done;
      if (attach_check) {
        on_frame_done = [guard, weak_self, gen, target_id]() -> bool {
          auto self = weak_self.lock();
          return self && self->OnOnscreenRecoveryFrameFinished(gen, target_id);
        };
      }
      callback(std::move(on_frame_done));
    });
  }
  onscreen_ready_callbacks_.clear();
}

bool ImagePinResource::OnOnscreenRecoveryFrameFinished(uint64_t generation,
                                                       uintptr_t target_id) {
  std::scoped_lock lock(mutex_);
  if (!onscreen_recovery_ || onscreen_recovery_generation_ != generation ||
      keep_count_ > 0 || !managed_by_leases_) {
    return false;
  }
  // Each watching target tracks its own sampling liveness; when the last
  // watching target stops sampling, its check returns false and teardown_guard
  // destruction invokes ReleaseOnscreenRecovery(generation).
  auto it = onscreen_recovery_watchers_.find(target_id);
  if (it == onscreen_recovery_watchers_.end() || !it->second) {
    if (it != onscreen_recovery_watchers_.end()) {
      onscreen_recovery_watchers_.erase(it);
    }
    return false;
  }
  it->second = false;
  return true;
}

void ImagePinResource::ReleaseOnscreenRecovery(uint64_t generation) {
  ImagePinTasks tasks;
  {
    std::scoped_lock lock(mutex_);
    if (!onscreen_recovery_ || onscreen_recovery_generation_ != generation) {
      return;
    }
    onscreen_recovery_ = false;
    onscreen_recovery_watchers_.clear();
    LogStateLocked("unpin", "onscreen_recovery_surface_ended",
                   "release_demand");
    ReconcileLocked(tasks);
  }
  RunImagePinTasks(std::move(tasks));
}

void ImagePinResource::EnqueueDelayedLocked(
    ImagePinTasks& tasks,
    uint64_t delay_ms,
    std::function<void(ImagePinResource&)> fn) {
  std::weak_ptr<ImagePinResource> weak_self = weak_from_this();
  tasks.push_back([weak_self, delay_ms, schedule = delayed_dispatcher_,
                   fn = std::move(fn)]() mutable {
    schedule(delay_ms, [weak_self, fn = std::move(fn)]() {
      if (auto self = weak_self.lock()) {
        fn(*self);
      }
    });
  });
}

void ImagePinResource::HandleUnpinResultLocked(bool released,
                                               const char* reason,
                                               ImagePinTasks& tasks) {
  if (released) {
    unpin_retry_attempts_ = 0;
    LogStateLocked("unpin", reason, "success");
    return;
  }
  // An Unpin failure leaves the platform reference held; do not brick future
  // reads on a healthy resident backing.
  reference_ = Reference::kHeld;
  FML_DLOG(WARNING) << "OHOS image residency: resource=" << this
                    << " backing=" << backend_.get()
                    << " op=unpin reason=" << reason << " result=retained"
                    << " keep_leases=" << keep_count_
                    << " readers=" << read_count_;
  if (NeedsReferenceLocked()) {
    DrainOnscreenReadyLocked(tasks);
  } else {
    ScheduleUnpinRetryLocked(tasks);
  }
}

void ImagePinResource::ScheduleRetryLocked(ImagePinTasks& tasks) {
  if (failed_ || retry_queued_ || !NeedsReferenceLocked() ||
      !delayed_dispatcher_) {
    return;
  }
  constexpr size_t kTableSize =
      sizeof(kRetryDelaysMs) / sizeof(kRetryDelaysMs[0]);
  const bool onscreen_only =
      managed_by_leases_ && keep_count_ == 0 && read_count_ == 0;
  if (onscreen_only &&
      retry_attempts_ >= kTableSize + kMaxOnscreenTailRetries) {
    onscreen_recovery_ = false;
    onscreen_recovery_watchers_.clear();
    onscreen_ready_callbacks_.clear();
    retry_attempts_ = 0;
    FML_LOG(WARNING) << "OHOS image residency: resource=" << this
                     << " backing=" << backend_.get()
                     << " op=pin_retry reason=onscreen_recovery_exhausted"
                     << " result=stopped";
    return;
  }
  const uint64_t tail_delay_ms =
      onscreen_only ? kOnscreenTailRetryDelayMs : kTailRetryDelayMs;
  const uint64_t delay_ms = retry_attempts_ < kTableSize
                                ? kRetryDelaysMs[retry_attempts_]
                                : tail_delay_ms;
  retry_attempts_++;
  retry_queued_ = true;
  LogStateLocked("pin_retry", "transient_failure", "scheduled");
  EnqueueDelayedLocked(tasks, delay_ms, [](ImagePinResource& self) {
    self.RunScheduledRetry();
  });
}

void ImagePinResource::ScheduleUnpinRetryLocked(ImagePinTasks& tasks) {
  constexpr size_t kUnpinTableSize =
      sizeof(kUnpinRetryDelaysMs) / sizeof(kUnpinRetryDelaysMs[0]);
  if (failed_ || unpin_retry_queued_ || NeedsReferenceLocked() ||
      reference_ != Reference::kHeld || !delayed_dispatcher_ ||
      unpin_retry_attempts_ >= kUnpinTableSize) {
    return;
  }
  const uint64_t delay_ms = kUnpinRetryDelaysMs[unpin_retry_attempts_++];
  unpin_retry_queued_ = true;
  LogStateLocked("unpin_retry", "transient_failure", "scheduled");
  EnqueueDelayedLocked(tasks, delay_ms, [](ImagePinResource& self) {
    self.RunScheduledUnpinRetry();
  });
}

void ImagePinResource::FailLocked(const char* operation,
                                  Reference resulting_reference) {
  failed_ = true;
  unpin_queued_ = false;
  retry_queued_ = false;
  unpin_retry_queued_ = false;
  onscreen_recovery_ = false;
  onscreen_recovery_watchers_.clear();
  reference_ = resulting_reference;
  onscreen_ready_callbacks_.clear();
  FML_LOG(ERROR) << "OHOS image residency: resource=" << this
                 << " backing=" << backend_.get() << " op=" << operation
                 << " reason=backend_failure result=failed"
                 << " keep_leases=" << keep_count_
                 << " readers=" << read_count_;
}

void ImagePinResource::LogStateLocked(const char* operation,
                                      const char* reason,
                                      const char* result) const {
  FML_DLOG(INFO) << "OHOS image residency: resource=" << this
                 << " backing=" << backend_.get() << " op=" << operation
                 << " reason=" << reason << " result=" << result
                 << " leases=" << leases_.size()
                 << " keep_leases=" << keep_count_ << " readers=" << read_count_
                 << " recovery=" << onscreen_recovery_ << " failed=" << failed_
                 << " reference="
                 << (reference_ == Reference::kHeld      ? "held"
                     : reference_ == Reference::kPinning ? "pinning"
                                                         : "released");
}

void ImagePinResource::EnqueueWorkerPinLocked(ImagePinTasks& tasks) {
  reference_ = Reference::kPinning;
  LogStateLocked("pin", onscreen_recovery_ ? "onscreen_recovery" : "keep",
                 "queued");
  tasks.push_back([self = shared_from_this(), dispatch = dispatcher_] {
    if (dispatch) {
      dispatch([self] { self->RunPin(); });
    } else {
      self->RunPin();
    }
  });
}

void ImagePinResource::EnqueueWorkerUnpinLocked(ImagePinTasks& tasks) {
  unpin_queued_ = true;
  LogStateLocked("unpin", "no_demand", "queued");
  tasks.push_back([self = shared_from_this(), dispatch = dispatcher_] {
    if (dispatch) {
      dispatch([self] { self->RunUnpin(); });
    } else {
      self->RunUnpin();
    }
  });
}

void ImagePinResource::ReconcileLocked(ImagePinTasks& tasks) {
  if (failed_) {
    onscreen_ready_callbacks_.clear();
    return;
  }
  if (NeedsReferenceLocked()) {
    unpin_retry_attempts_ = 0;
    if (reference_ == Reference::kHeld) {
      // Reconciliation (including read completion) is not a new sample.
      DrainOnscreenReadyLocked(tasks);
    } else if (reference_ == Reference::kReleased && !retry_queued_) {
      EnqueueWorkerPinLocked(tasks);
    }
    return;
  }
  retry_attempts_ = 0;
  onscreen_ready_callbacks_.clear();
  if (reference_ == Reference::kHeld && !unpin_queued_ &&
      !unpin_retry_queued_) {
    EnqueueWorkerUnpinLocked(tasks);
  }
}

void ImagePinResource::RunScheduledRetry() {
  ImagePinTasks tasks;
  {
    std::scoped_lock lock(mutex_);
    retry_queued_ = false;
    ReconcileLocked(tasks);
  }
  RunImagePinTasks(std::move(tasks));
}

void ImagePinResource::RunScheduledUnpinRetry() {
  ImagePinTasks tasks;
  {
    std::scoped_lock lock(mutex_);
    unpin_retry_queued_ = false;
    ReconcileLocked(tasks);
  }
  RunImagePinTasks(std::move(tasks));
}

bool ImagePinResource::CanStartPinLocked(ImagePinTasks& tasks) {
  if (failed_ || reference_ == Reference::kHeld) {
    if (!failed_) {
      DrainOnscreenReadyLocked(tasks);
    }
    LogStateLocked("pin", failed_ ? "failed" : "already_held", "skipped");
    return false;
  }
  if (!NeedsReferenceLocked()) {
    reference_ = Reference::kReleased;
    LogStateLocked("pin", "no_demand", "skipped");
    return false;
  }
  if (retry_queued_) {
    LogStateLocked("pin", "retry_backoff_pending", "skipped");
    return false;
  }
  return true;
}

bool ImagePinResource::CompletePinLocked(ImagePinBackend::PinResult pin_result,
                                         ImagePinTasks& tasks) {
  if (pin_result == ImagePinBackend::PinResult::kNotAcquired) {
    reference_ = Reference::kReleased;
    FML_DLOG(WARNING) << "OHOS image residency: resource=" << this
                      << " backing=" << backend_.get()
                      << " op=pin reason=backend_failure result=retryable"
                      << " keep_leases=" << keep_count_
                      << " readers=" << read_count_
                      << " attempt=" << retry_attempts_;
    ScheduleRetryLocked(tasks);
    return false;
  }
  if (pin_result == ImagePinBackend::PinResult::kReferenceUnknown) {
    FailLocked("pin", Reference::kHeld);
    return false;
  }
  if (NeedsReferenceLocked()) {
    retry_attempts_ = 0;
    unpin_retry_attempts_ = 0;
    reference_ = Reference::kHeld;
    LogStateLocked("pin", "demand_retained", "success");
    DrainOnscreenReadyLocked(tasks);
    return false;
  }
  retry_attempts_ = 0;
  reference_ = Reference::kReleased;
  return true;
}

void ImagePinResource::RunPin() {
  ImagePinTasks tasks;
  {
    std::scoped_lock platform(platform_mutex_);
    bool should_pin = false;
    {
      std::scoped_lock lock(mutex_);
      should_pin = CanStartPinLocked(tasks);
    }
    if (should_pin) {
      const ImagePinBackend::PinResult pin_result = backend_->Pin();
      bool should_unpin = false;
      {
        std::scoped_lock lock(mutex_);
        should_unpin = CompletePinLocked(pin_result, tasks);
      }
      if (should_unpin) {
        const bool released = backend_->Unpin();
        std::scoped_lock lock(mutex_);
        HandleUnpinResultLocked(released, "demand_ended_during_pin", tasks);
      }
    }
  }
  RunImagePinTasks(std::move(tasks));
}

void ImagePinResource::RunUnpin() {
  ImagePinTasks tasks;
  {
    std::scoped_lock platform(platform_mutex_);
    bool unpin = false;
    {
      std::scoped_lock lock(mutex_);
      if (failed_ || !unpin_queued_) {
        LogStateLocked("unpin", failed_ ? "failed" : "already_handled",
                       "skipped");
      } else {
        unpin_queued_ = false;
        if (NeedsReferenceLocked()) {
          DrainOnscreenReadyLocked(tasks);
          LogStateLocked("unpin", "renewed_demand", "skipped");
        } else {
          // New keep/read requests now queue a Pin behind platform_mutex_.
          reference_ = Reference::kReleased;
          unpin = true;
        }
      }
    }
    if (unpin) {
      const bool released = backend_->Unpin();
      std::scoped_lock lock(mutex_);
      HandleUnpinResultLocked(released, "no_demand", tasks);
    }
  }
  RunImagePinTasks(std::move(tasks));
}

ImagePinResource::ReadLease::ReadLease(
    Passkey,
    std::shared_ptr<ImagePinResource> resource)
    : resource_(std::move(resource)) {}

ImagePinResource::ReadLease::~ReadLease() {
  resource_->ReleaseRead();
}

std::shared_ptr<ImagePinResource::ReadLease> ImagePinResource::AcquireRead() {
  {
    std::scoped_lock lock(mutex_);
    if (failed_) {
      return nullptr;
    }
    read_count_++;
  }
  if (!EnsureResident()) {
    ReleaseRead();
    return nullptr;
  }
  FML_DLOG(INFO) << "OHOS image residency: resource=" << this
                 << " backing=" << backend_.get()
                 << " op=read_begin reason=blocking_consumer result=ready";
  return std::make_shared<ReadLease>(ReadLease::Passkey{}, shared_from_this());
}

std::shared_ptr<ImagePinResource::ReadLease>
ImagePinResource::AcquireHeldReadLocked(bool allow_recovery,
                                        uintptr_t target_id) {
  read_count_++;
  if (allow_recovery) {
    if (keep_count_ > 0) {
      onscreen_recovery_ = false;
      onscreen_recovery_watchers_.clear();
    } else if (onscreen_recovery_) {
      auto it = onscreen_recovery_watchers_.find(target_id);
      if (it != onscreen_recovery_watchers_.end()) {
        it->second = true;
      }
    }
  }
  return std::make_shared<ReadLease>(ReadLease::Passkey{}, shared_from_this());
}

void ImagePinResource::UpsertOnscreenReadyCallbackLocked(
    ImagePinRedrawCallback on_resident,
    bool allow_recovery,
    uintptr_t target_id) {
  for (auto& entry : onscreen_ready_callbacks_) {
    if (entry.target_id == target_id) {
      entry.task = std::move(on_resident);
      entry.allow_recovery = allow_recovery;
      return;
    }
  }
  if (onscreen_ready_callbacks_.size() >= kMaxOnscreenReadyCallbacks) {
    auto evict = onscreen_ready_callbacks_.begin();
    for (auto it = onscreen_ready_callbacks_.begin();
         it != onscreen_ready_callbacks_.end(); ++it) {
      if (!it->allow_recovery) {
        evict = it;
        break;
      }
    }
    onscreen_ready_callbacks_.erase(evict);
  }
  onscreen_ready_callbacks_.push_back(
      {target_id, std::move(on_resident), allow_recovery});
}

void ImagePinResource::RegisterOnscreenRecoveryLocked(
    ImagePinRedrawCallback on_resident,
    bool allow_recovery,
    uintptr_t target_id) {
  // Only establish an onscreen-only recovery demand when no component Keep
  // lease currently drives Pin and a redraw callback is present to bound
  // its lifetime; when keep_count_ > 0, the component lease owns recovery
  // so withdrawing the last Keep cleanly cancels or promotes Pin.
  if (allow_recovery && on_resident && keep_count_ == 0 &&
      !onscreen_recovery_) {
    onscreen_recovery_ = true;
    onscreen_recovery_watchers_.clear();
    onscreen_recovery_generation_++;
    LogStateLocked("pin", "onscreen_recovery", "requested");
  }
  if (!on_resident || !NeedsReferenceLocked()) {
    return;
  }
  UpsertOnscreenReadyCallbackLocked(std::move(on_resident), allow_recovery,
                                    target_id);
  if (onscreen_recovery_ && keep_count_ == 0 &&
      !HasRecoverableCallbackLocked()) {
    onscreen_recovery_ = false;
    onscreen_recovery_watchers_.clear();
  }
}

std::shared_ptr<ImagePinResource::ReadLease>
ImagePinResource::TryAcquireReadIfResident(ImagePinRedrawCallback on_resident,
                                           bool allow_recovery,
                                           uintptr_t target_id) {
  ImagePinTasks tasks;
  std::shared_ptr<ReadLease> lease;
  {
    std::scoped_lock lock(mutex_);
    if (failed_) {
      return nullptr;
    }
    if (reference_ == Reference::kHeld) {
      lease = AcquireHeldReadLocked(allow_recovery, target_id);
    } else {
      RegisterOnscreenRecoveryLocked(std::move(on_resident), allow_recovery,
                                     target_id);
      ReconcileLocked(tasks);
    }
  }
  RunImagePinTasks(std::move(tasks));
  return lease;
}

void ImagePinResource::ReleaseRead() {
  ImagePinTasks tasks;
  {
    std::scoped_lock lock(mutex_);
    FML_DCHECK(read_count_ > 0);
    read_count_--;
    FML_DLOG(INFO) << "OHOS image residency: resource=" << this
                   << " backing=" << backend_.get()
                   << " op=read_end reason=consumer_completed result=released"
                   << " readers=" << read_count_;
    ReconcileLocked(tasks);
  }
  RunImagePinTasks(std::move(tasks));
}

bool ImagePinResource::EnsureResident() {
  {
    std::scoped_lock lock(mutex_);
    if (failed_ || reference_ == Reference::kHeld) {
      return !failed_;
    }
  }
  ImagePinTasks tasks;
  bool pinned = false;
  {
    TRACE_EVENT0("flutter", "ImagePinResource::EnsureResident");
    std::scoped_lock platform(platform_mutex_);
    {
      std::scoped_lock lock(mutex_);
      if (failed_ || reference_ == Reference::kHeld) {
        return !failed_;
      }
      reference_ = Reference::kPinning;
    }
    const ImagePinBackend::PinResult pin_result = backend_->Pin();
    std::scoped_lock lock(mutex_);
    if (pin_result == ImagePinBackend::PinResult::kAcquired) {
      pinned = true;
      retry_attempts_ = 0;
      unpin_retry_attempts_ = 0;
      reference_ = Reference::kHeld;
      LogStateLocked("pin", "scoped_read", "success");
      DrainOnscreenReadyLocked(tasks);
    } else if (pin_result == ImagePinBackend::PinResult::kNotAcquired) {
      reference_ = Reference::kReleased;
      FML_DLOG(WARNING) << "OHOS image residency: resource=" << this
                        << " backing=" << backend_.get()
                        << " op=pin reason=scoped_read_failure result=retryable"
                        << " keep_leases=" << keep_count_
                        << " readers=" << read_count_;
      ScheduleRetryLocked(tasks);
    } else {
      FailLocked("pin", Reference::kHeld);
    }
  }
  RunImagePinTasks(std::move(tasks));
  return pinned;
}

bool ImagePinResource::IsResident() const {
  std::scoped_lock lock(mutex_);
  return !failed_ && reference_ == Reference::kHeld;
}

}  // namespace flutter
