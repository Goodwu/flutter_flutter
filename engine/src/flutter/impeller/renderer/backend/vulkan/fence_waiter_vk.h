// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_FENCE_WAITER_VK_H_
#define FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_FENCE_WAITER_VK_H_

#include <atomic>
#include <condition_variable>
#include <memory>
#include <thread>
#include <vector>

#include "flutter/fml/closure.h"
#include "impeller/renderer/backend/vulkan/device_holder_vk.h"

#ifdef FML_OS_OHOS
#define OHOS_MEMORY_LEVEL_MODRATE 0
#define OHOS_MEMORY_LEVEL_LOW 1
#define OHOS_MEMORY_LEVEL_CRITICAL 2
#endif

namespace impeller {

class ContextVK;
class QueueVK;
class WaitSetEntry;

using WaitSet = std::vector<std::shared_ptr<WaitSetEntry>>;

class FenceWaiterVK {
 public:
  ~FenceWaiterVK();

  bool IsValid() const;

  void Terminate();

  bool AddFence(vk::UniqueFence fence, const fml::closure& callback);
#if defined(FML_OS_OHOS)
  bool IsTerminated();
  // Called after queue submission. On waiter/wait failure returns false and
  // retains keep_alive_on_failure (resource-only, without invoking business
  // completion callbacks a second time) until the fence signals or device idle
  // can be confirmed. If the waiter thread later exits with an error while
  // waiting, error_callback (if provided) settles the caller without releasing
  // GPU resources early.
  bool AddFenceOrWait(const QueueVK& queue,
                      const std::shared_ptr<vk::UniqueFence>& fence,
                      fml::closure completed,
                      fml::closure keep_alive_on_failure = {},
                      fml::closure error_callback = {});
  void KeepAliveUntilDeviceIdle(fml::closure resources);
#endif

#ifdef FML_OS_OHOS
  void setQosOnLowMemory(int64_t lowMemoryLevel);
  void processQosLevel();
#endif

 private:
  friend class ContextVK;

  std::weak_ptr<DeviceHolderVK> device_holder_;
  std::unique_ptr<std::thread> waiter_thread_;
  std::mutex wait_set_mutex_;
  std::condition_variable wait_set_cv_;
  WaitSet wait_set_;
  bool terminate_ = false;
#if defined(FML_OS_OHOS)
  bool exited_ = false;
  bool wait_failed_logged_ = false;
  // Resource-only fences retained when AddFenceOrWait fails; stored separately
  // from wait_set_ so WaitUntilEmpty() never races on wait_set_ during
  // shutdown.
  WaitSet deferred_fences_;
  std::vector<fml::closure> failed_submissions_;

  bool AddFence(const std::shared_ptr<vk::UniqueFence>& fence,
                fml::closure&& callback,
                fml::closure error_callback = {});
  void FailPendingSubmissionsOnExit();
  bool HasPendingSubmissions();
  void DrainCompletedSubmissions();
  // Called by the Context after joining the waiter and its final device wait.
  bool RetirePendingSubmissions(vk::Result idle_result,
                                std::shared_ptr<DeviceHolderVK> device);
#endif

#ifdef FML_OS_OHOS
  std::atomic<int64_t> lowMemoryEventNum_{0};
  std::atomic<int64_t> lowMemoryLevel_{0};
#endif

  explicit FenceWaiterVK(std::weak_ptr<DeviceHolderVK> device_holder);

  void Main();

  bool Wait();
  void WaitUntilEmpty();

  FenceWaiterVK(const FenceWaiterVK&) = delete;

  FenceWaiterVK& operator=(const FenceWaiterVK&) = delete;
};

}  // namespace impeller

#endif  // FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_FENCE_WAITER_VK_H_
