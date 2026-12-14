// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "impeller/renderer/backend/vulkan/fence_waiter_vk.h"

#include <algorithm>
#include <chrono>
#include <utility>
#ifdef FML_OS_OHOS
#include <qos/qos.h>
#include <sys/resource.h>
#endif

#include "flutter/fml/cpu_affinity.h"
#include "flutter/fml/thread.h"
#include "flutter/fml/trace_event.h"
#include "impeller/base/validation.h"
#if defined(FML_OS_OHOS)
#include "impeller/renderer/backend/vulkan/queue_vk.h"
#endif

namespace impeller {

class WaitSetEntry {
 public:
  static std::shared_ptr<WaitSetEntry> Create(vk::UniqueFence p_fence,
                                              const fml::closure& p_callback) {
    return std::shared_ptr<WaitSetEntry>(
        new WaitSetEntry(std::move(p_fence), p_callback));
  }

#if defined(FML_OS_OHOS)
  static std::shared_ptr<WaitSetEntry> Create(
      const std::shared_ptr<vk::UniqueFence>& fence,
      fml::closure callback,
      fml::closure error_callback = {}) {
    return std::shared_ptr<WaitSetEntry>(new WaitSetEntry(
        fence, std::move(callback), std::move(error_callback)));
  }

  fml::closure TakeErrorCallback() { return std::move(error_callback_); }
#endif

  void UpdateSignalledStatus(const vk::Device& device) {
    if (is_signalled_) {
      return;
    }
    is_signalled_ = device.getFenceStatus(GetFence()) == vk::Result::eSuccess;
  }

  const vk::Fence& GetFence() const {
#if defined(FML_OS_OHOS)
    if (shared_fence_) {
      return shared_fence_->get();
    }
#endif
    return fence_.get();
  }

  bool IsSignalled() const { return is_signalled_; }

 private:
  vk::UniqueFence fence_;
#if defined(FML_OS_OHOS)
  std::shared_ptr<vk::UniqueFence> shared_fence_;
  fml::closure error_callback_;
  WaitSetEntry(const std::shared_ptr<vk::UniqueFence>& fence,
               fml::closure callback,
               fml::closure error_callback)
      : shared_fence_(fence),
        error_callback_(std::move(error_callback)),
        callback_(fml::ScopedCleanupClosure{std::move(callback)}) {}
#endif
  fml::ScopedCleanupClosure callback_;
  bool is_signalled_ = false;

  WaitSetEntry(vk::UniqueFence p_fence, const fml::closure& p_callback)
      : fence_(std::move(p_fence)),
        callback_(fml::ScopedCleanupClosure{p_callback}) {}

  WaitSetEntry(const WaitSetEntry&) = delete;

  WaitSetEntry(WaitSetEntry&&) = delete;

  WaitSetEntry& operator=(const WaitSetEntry&) = delete;

  WaitSetEntry& operator=(WaitSetEntry&&) = delete;
};

FenceWaiterVK::FenceWaiterVK(std::weak_ptr<DeviceHolderVK> device_holder)
    : device_holder_(std::move(device_holder)) {
  waiter_thread_ = std::make_unique<std::thread>([&]() { Main(); });
}

FenceWaiterVK::~FenceWaiterVK() {
  Terminate();
}

bool FenceWaiterVK::AddFence(vk::UniqueFence fence,
                             const fml::closure& callback) {
  if (!fence || !callback) {
    return false;
  }
  {
    // Maintain the invariant that terminate_ is accessed only under the lock.
    std::scoped_lock lock(wait_set_mutex_);
    if (terminate_) {
      return false;
    }
    wait_set_.emplace_back(WaitSetEntry::Create(std::move(fence), callback));
  }
  wait_set_cv_.notify_one();
  return true;
}

#if defined(FML_OS_OHOS)
bool FenceWaiterVK::IsTerminated() {
  std::scoped_lock lock(wait_set_mutex_);
  return terminate_;
}
bool FenceWaiterVK::AddFence(const std::shared_ptr<vk::UniqueFence>& fence,
                             fml::closure&& callback,
                             fml::closure error_callback) {
  if (!fence || !*fence || !callback) {
    return false;
  }
  {
    std::scoped_lock lock(wait_set_mutex_);
    if (terminate_ || exited_) {
      return false;
    }
    wait_set_.emplace_back(WaitSetEntry::Create(fence, std::move(callback),
                                                std::move(error_callback)));
  }
  wait_set_cv_.notify_one();
  return true;
}

bool FenceWaiterVK::AddFenceOrWait(
    const QueueVK& queue,
    const std::shared_ptr<vk::UniqueFence>& fence,
    fml::closure completed,
    fml::closure keep_alive_on_failure,
    fml::closure error_callback) {
  if (AddFence(fence, std::move(completed), std::move(error_callback))) {
    return true;
  }
  const auto result = queue.WaitIdle();
  if (result == vk::Result::eSuccess) {
    completed();
    // If the background waiter previously exited, also retire any earlier
    // fences whose GPU work has now completed.
    DrainCompletedSubmissions();
    return true;
  }
  // Retain only GPU resources (never re-invoke business completion callbacks
  // after returning false, since callers report kError immediately).
  fml::closure retained = keep_alive_on_failure
                              ? std::move(keep_alive_on_failure)
                              : std::move(completed);
  bool log_error = false;
  {
    std::scoped_lock lock(wait_set_mutex_);
    if (!wait_failed_logged_) {
      wait_failed_logged_ = true;
      log_error = true;
    }
    deferred_fences_.emplace_back(
        WaitSetEntry::Create(fence, std::move(retained)));
  }
  if (log_error) {
    FML_LOG(ERROR) << "Vulkan completion wait failed: "
                   << vk::to_string(result);
  } else {
    FML_DLOG(ERROR) << "Vulkan completion wait failed: "
                    << vk::to_string(result);
  }
  return false;
}

void FenceWaiterVK::KeepAliveUntilDeviceIdle(fml::closure resources) {
  std::scoped_lock lock(wait_set_mutex_);
  failed_submissions_.push_back(std::move(resources));
}

bool FenceWaiterVK::HasPendingSubmissions() {
  std::scoped_lock lock(wait_set_mutex_);
  return !wait_set_.empty() || !deferred_fences_.empty() ||
         !failed_submissions_.empty();
}

void FenceWaiterVK::DrainCompletedSubmissions() {
  auto device_holder = device_holder_.lock();
  if (!device_holder || !device_holder->GetDevice()) {
    return;
  }
  WaitSet retired_fences;
  {
    std::scoped_lock lock(wait_set_mutex_);
    // Only retire entries whose own VkFence is signalled; never call
    // vkDeviceWaitIdle() here because concurrent queue submissions could be
    // retired before their GPU reads complete.
    const auto& device = device_holder->GetDevice();
    auto drain_set = [&](WaitSet& set) {
      for (auto it = set.begin(); it != set.end();) {
        if ((*it)->IsSignalled() ||
            device.getFenceStatus((*it)->GetFence()) == vk::Result::eSuccess) {
          retired_fences.push_back(std::move(*it));
          it = set.erase(it);
        } else {
          ++it;
        }
      }
    };
    if (!deferred_fences_.empty()) {
      drain_set(deferred_fences_);
    }
    // Only touch wait_set_ after the waiter thread has exited (never while
    // WaitUntilEmpty() may be running during termination).
    if (exited_ && !wait_set_.empty()) {
      drain_set(wait_set_);
    }
  }
  // Run fence callbacks outside the lock.
  retired_fences.clear();
}

bool FenceWaiterVK::RetirePendingSubmissions(
    vk::Result idle_result,
    std::shared_ptr<DeviceHolderVK> device) {
  WaitSet pending_fences;
  WaitSet deferred_fences;
  std::vector<fml::closure> failed_submissions;
  {
    std::scoped_lock lock(wait_set_mutex_);
    FML_DCHECK(terminate_);
    pending_fences.swap(wait_set_);
    deferred_fences.swap(deferred_fences_);
    failed_submissions.swap(failed_submissions_);
  }
  if (idle_result == vk::Result::eSuccess ||
      idle_result == vk::Result::eErrorDeviceLost ||
      (pending_fences.empty() && deferred_fences.empty() &&
       failed_submissions.empty())) {
    return true;
  }
  FML_LOG(ERROR) << "Retaining Vulkan submissions after device idle failure: "
                 << vk::to_string(idle_result);
  // Only the process can reclaim these when the device never confirms idle.
  // Destroying either set here could release a Pin while the GPU is reading.
  struct PendingSubmissions {
    std::shared_ptr<DeviceHolderVK> device;
    WaitSet pending_fences;
    WaitSet deferred_fences;
    std::vector<fml::closure> failed_submissions;
  };
  new PendingSubmissions{std::move(device), std::move(pending_fences),
                         std::move(deferred_fences),
                         std::move(failed_submissions)};
  return false;
}
void FenceWaiterVK::FailPendingSubmissionsOnExit() {
  std::vector<fml::closure> error_callbacks;
  {
    std::scoped_lock lock(wait_set_mutex_);
    exited_ = true;
    for (const auto& entry : wait_set_) {
      if (auto on_error = entry->TakeErrorCallback()) {
        error_callbacks.push_back(std::move(on_error));
      }
    }
  }
  for (auto& on_error : error_callbacks) {
    on_error();
  }
}
#endif

static std::vector<vk::Fence> GetFencesForWaitSet(const WaitSet& set) {
  std::vector<vk::Fence> fences;
  for (const auto& entry : set) {
    if (!entry->IsSignalled()) {
      fences.emplace_back(entry->GetFence());
    }
  }
  return fences;
}

void FenceWaiterVK::Main() {
  fml::Thread::SetCurrentThreadName(
      fml::Thread::ThreadConfig{"IplrVkFenceWait"});
  // Since this thread mostly waits on fences, it doesn't need to be fast.
  fml::RequestAffinity(fml::CpuAffinity::kEfficiency);

  while (true) {
    // We'll read the terminate_ flag within the lock below.
    bool terminate = false;

#ifdef FML_OS_OHOS
    if (lowMemoryEventNum_ > 0) {
      processQosLevel();
      lowMemoryEventNum_--;
    }
#endif

    {
      std::unique_lock lock(wait_set_mutex_);

      // If there are no fences to wait on, wait on the condition variable.
      wait_set_cv_.wait(lock,
                        [&]() { return !wait_set_.empty() || terminate_; });

      // Still under the lock, check if the waiter has been terminated.
      terminate = terminate_;
    }

    if (terminate) {
      WaitUntilEmpty();
#if defined(FML_OS_OHOS)
      FailPendingSubmissionsOnExit();
#endif
      break;
    }

    if (!Wait()) {
#if defined(FML_OS_OHOS)
      FailPendingSubmissionsOnExit();
#endif
      break;
    }
  }
}

void FenceWaiterVK::WaitUntilEmpty() {
  // Note, there is no lock because once terminate_ is set to true, no other
  // fence can be added to the wait set. Just in case, here's a FML_DCHECK:
  FML_DCHECK(terminate_) << "Fence waiter must be terminated.";
  while (!wait_set_.empty() && Wait()) {
    // Intentionally empty.
  }
}

bool FenceWaiterVK::Wait() {
  // Snapshot the wait set and wait on the fences.
  WaitSet wait_set;
  {
    std::scoped_lock lock(wait_set_mutex_);
    wait_set = wait_set_;
  }

  using namespace std::literals::chrono_literals;

  // Check if the context had died in the meantime.
  auto device_holder = device_holder_.lock();
  if (!device_holder) {
    return false;
  }

  const auto& device = device_holder->GetDevice();
  // Wait for one or more fences to be signaled. Any additional fences added
  // to the waiter will be serviced in the next pass. If a fence that is going
  // to be signaled at an abnormally long deadline is the only one in the set,
  // a timeout will bail out the wait.
  auto fences = GetFencesForWaitSet(wait_set);
  if (fences.empty()) {
    return true;
  }

  auto result = device.waitForFences(
      /*fenceCount=*/fences.size(),
      /*pFences=*/fences.data(),
      /*waitAll=*/false,
      /*timeout=*/std::chrono::nanoseconds{100ms}.count());
  if (!(result == vk::Result::eSuccess || result == vk::Result::eTimeout)) {
    VALIDATION_LOG << "Fence waiter encountered an unexpected error. Tearing "
                      "down the waiter thread.";
    return false;
  }

  // One or more fences have been signaled. Find out which ones and update
  // their signaled statuses.
  {
    TRACE_EVENT0("impeller", "CheckFenceStatus");
    for (auto& entry : wait_set) {
      entry->UpdateSignalledStatus(device);
    }
    wait_set.clear();
  }

  // Quickly acquire the wait set lock and erase signaled entries. Make sure
  // the mutex is unlocked before calling the destructors of the erased
  // entries. These might touch allocators.
  WaitSet erased_entries;
  {
    static constexpr auto is_signalled = [](const auto& entry) {
      return entry->IsSignalled();
    };
    std::scoped_lock lock(wait_set_mutex_);

    // TODO(matanlurey): Iterate the list 1x by copying is_signaled into erased.
    std::copy_if(wait_set_.begin(), wait_set_.end(),
                 std::back_inserter(erased_entries), is_signalled);
    wait_set_.erase(
        std::remove_if(wait_set_.begin(), wait_set_.end(), is_signalled),
        wait_set_.end());
  }

  {
    TRACE_EVENT0("impeller", "ClearSignaledFences");
    // Erase the erased entries which will invoke callbacks.
    erased_entries.clear();  // Bit redundant because of scope but hey.
  }

  return true;
}

void FenceWaiterVK::Terminate() {
  {
    std::scoped_lock lock(wait_set_mutex_);
    if (terminate_) {
      return;
    }
    terminate_ = true;
  }
  wait_set_cv_.notify_one();
  waiter_thread_->join();
}

#ifdef FML_OS_OHOS
void FenceWaiterVK::setQosOnLowMemory(int64_t lowMemoryLevel) {
  lowMemoryLevel_ = lowMemoryLevel;
  lowMemoryEventNum_++;
}

void FenceWaiterVK::processQosLevel() {
  if (lowMemoryLevel_ == OHOS_MEMORY_LEVEL_CRITICAL) {
    if (OH_QoS_SetThreadQoS(QoS_Level::QOS_USER_INTERACTIVE) != 0) {
      FML_LOG(ERROR) << "Failed to set qos level QOS_USER_INTERACTIVE in "
                        "IplrVkFenceWait thread.";
    }
  } else {
    if (OH_QoS_SetThreadQoS(QoS_Level::QOS_DEADLINE_REQUEST) != 0 ||
        ::setpriority(PRIO_PROCESS, gettid(), -20) !=
            0) {  // -20实际代表线程默认优先级
      FML_LOG(ERROR) << "Failed to set qos level QOS_DEADLINE_REQUEST in "
                        "IplrVkFenceWait thread.";
    }
  }
}
#endif

}  // namespace impeller
