// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_RESOURCE_H_
#define FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_RESOURCE_H_

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>

namespace flutter {

using ImagePinTask = std::function<void()>;
using ImagePinFrameCheck = std::function<bool()>;
using ImagePinRedrawCallback =
    std::function<void(ImagePinFrameCheck on_frame_done)>;
using ImagePinTasks = std::vector<ImagePinTask>;

/// Runs a committed batch's side effects with no registry or resource lock
/// held.
void RunImagePinTasks(ImagePinTasks tasks);

/// Synchronous platform calls for one backing. The resource serializes calls
/// and owns all state; the backend keeps the native backing alive.
class ImagePinBackend {
 public:
  enum class PinResult {
    /// Platform reference acquired and pixels published.
    kAcquired,
    /// Pin failed before holding a reference, or cleanup Unpin balanced it.
    /// The resource remains released and subsequent requests may retry.
    kNotAcquired,
    /// Pin succeeded, pixel publication failed, and cleanup Unpin also failed.
    /// Reference balance is unknown; further platform calls must stop.
    kReferenceUnknown,
  };

  virtual ~ImagePinBackend() = default;
  /// Acquires a reference, restoring content if necessary.
  virtual PinResult Pin() = 0;
  /// Releases a previously acquired reference.
  virtual bool Unpin() = 0;
};

/// Combines component residency leases and active GPU/CPU read leases for one
/// purgeable backing into a single platform Pin/Unpin state machine.
///
/// Key invariants:
/// - Component leases drive deterministic keep/unpin without blocking drawing.
/// - Both Pin and Unpin run on the worker dispatcher when configured.
/// - Onscreen frames use TryAcquireReadIfResident() so unpinned images never
///   stall the raster thread; Pin completion triggers native redraw callbacks.
/// - Snapshots and readbacks use blocking AcquireRead() for complete pixels.
/// - Unpin failures retain the held reference instead of bricking future reads.
class ImagePinResource final
    : public std::enable_shared_from_this<ImagePinResource> {
 public:
  class ReadLease {
   private:
    struct Passkey {
      explicit Passkey() = default;
    };
    friend class ImagePinResource;

   public:
    ReadLease(Passkey, std::shared_ptr<ImagePinResource> resource);
    ~ReadLease();
    ReadLease(const ReadLease&) = delete;
    ReadLease& operator=(const ReadLease&) = delete;

   private:
    const std::shared_ptr<ImagePinResource> resource_;
  };

  using LeaseId = uint64_t;
  using PinDispatcher = std::function<void(ImagePinTask)>;
  using DelayedDispatcher =
      std::function<void(uint64_t delay_ms, ImagePinTask)>;
  enum class ChangeKind { kKeep, kRelease, kRemove };
  struct Change {
    LeaseId lease;
    ChangeKind kind;
  };

  /// Creates a resource for an eligible backing; null backend means unmanaged.
  static std::shared_ptr<ImagePinResource> Make(
      std::shared_ptr<ImagePinBackend> backend);

  /// Sets the worker and delayed dispatchers once, typically right after
  /// decode.
  void SetDispatchers(PinDispatcher dispatcher,
                      DelayedDispatcher delayed_dispatcher = {});

  /// Registers a registry-issued id. Side effects are appended to the batch.
  void AddLease(LeaseId id, bool keep, ImagePinTasks& tasks);
  /// Applies a validated batch with at most one change per lease, then
  /// reconciles once. Removing an ended lease is harmless; other changes fail.
  bool ApplyChanges(const std::vector<Change>& changes, ImagePinTasks& tasks);

  /// Blocking read protection for offscreen snapshots and byte readback.
  /// Restores synchronously if needed and retains a reference until released.
  std::shared_ptr<ReadLease> AcquireRead();

  /// Non-blocking read protection for interactive onscreen frames.
  /// Returns a ReadLease immediately when resident. Otherwise, when
  /// `allow_recovery` is true, establishes an onscreen read demand,
  /// queues async Pin, registers `on_resident` (replacing any prior entry for
  /// `target_id`), and returns nullptr. Retries for onscreen-only demand are
  /// bounded.
  std::shared_ptr<ReadLease> TryAcquireReadIfResident(
      ImagePinRedrawCallback on_resident = {},
      bool allow_recovery = true,
      uintptr_t target_id = 0);

  /// Whether content is currently held and available to read without waiting.
  bool IsResident() const;

 private:
  enum class Reference { kHeld, kPinning, kReleased };
  struct OnscreenReadyCallback {
    uintptr_t target_id;
    ImagePinRedrawCallback task;
    bool allow_recovery = false;
  };
  explicit ImagePinResource(std::shared_ptr<ImagePinBackend> backend);
  bool NeedsReferenceLocked() const;
  bool HasRecoverableCallbackLocked() const;
  void PromoteOnscreenRecoveryOnZeroKeepLocked();
  std::shared_ptr<void> MakeRecoveryTeardownGuardLocked(uint64_t generation);
  std::shared_ptr<ReadLease> AcquireHeldReadLocked(bool allow_recovery,
                                                   uintptr_t target_id);
  void UpsertOnscreenReadyCallbackLocked(ImagePinRedrawCallback on_resident,
                                         bool allow_recovery,
                                         uintptr_t target_id);
  void RegisterOnscreenRecoveryLocked(ImagePinRedrawCallback on_resident,
                                      bool allow_recovery,
                                      uintptr_t target_id);
  void EnqueueWorkerPinLocked(ImagePinTasks& tasks);
  void EnqueueWorkerUnpinLocked(ImagePinTasks& tasks);
  bool CanStartPinLocked(ImagePinTasks& tasks);
  bool CompletePinLocked(ImagePinBackend::PinResult pin_result,
                         ImagePinTasks& tasks);
  bool EnsureResident();
  void ReleaseRead();
  bool OnOnscreenRecoveryFrameFinished(uint64_t generation,
                                       uintptr_t target_id);
  void ReleaseOnscreenRecovery(uint64_t generation);
  void ReconcileLocked(ImagePinTasks& tasks);
  void DrainOnscreenReadyLocked(ImagePinTasks& tasks);
  void HandleUnpinResultLocked(bool released,
                               const char* reason,
                               ImagePinTasks& tasks);
  void EnqueueDelayedLocked(ImagePinTasks& tasks,
                            uint64_t delay_ms,
                            std::function<void(ImagePinResource&)> fn);
  void ScheduleRetryLocked(ImagePinTasks& tasks);
  void ScheduleUnpinRetryLocked(ImagePinTasks& tasks);
  void FailLocked(const char* operation, Reference resulting_reference);
  void LogStateLocked(const char* operation,
                      const char* reason,
                      const char* result) const;
  void RunPin();
  void RunUnpin();
  void RunScheduledRetry();
  void RunScheduledUnpinRetry();

  const std::shared_ptr<ImagePinBackend> backend_;
  // Lock order: platform_mutex_ then mutex_. Never call the platform or run
  // tasks under mutex_. A caller waiting on platform_mutex_ rechecks state.
  std::mutex platform_mutex_;
  mutable std::mutex mutex_;
  PinDispatcher dispatcher_;
  DelayedDispatcher delayed_dispatcher_;
  std::map<LeaseId, bool> leases_;
  std::vector<OnscreenReadyCallback> onscreen_ready_callbacks_;
  size_t keep_count_ = 0;
  size_t read_count_ = 0;
  uint32_t retry_attempts_ = 0;
  uint32_t unpin_retry_attempts_ = 0;
  // Unmanaged images (such as CustomPainter or unmounted precacheImage) that
  // have never received a standard component lease stay conservatively pinned.
  uint64_t onscreen_recovery_generation_ = 0;
  bool managed_by_leases_ = false;
  bool onscreen_recovery_ = false;
  std::unordered_map<uintptr_t, bool> onscreen_recovery_watchers_;
  bool retry_queued_ = false;
  bool unpin_retry_queued_ = false;
  bool failed_ = false;
  // A queued Unpin still owns the platform reference until it actually runs.
  bool unpin_queued_ = false;
  Reference reference_ = Reference::kHeld;
};

}  // namespace flutter

#endif  // FLUTTER_DISPLAY_LIST_IMAGE_IMAGE_PIN_RESOURCE_H_
