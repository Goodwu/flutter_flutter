// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "fml/status.h"

#include "impeller/renderer/backend/vulkan/command_queue_vk.h"

#include "impeller/base/validation.h"
#include "impeller/renderer/backend/vulkan/command_buffer_vk.h"
#include "impeller/renderer/backend/vulkan/context_vk.h"
#include "impeller/renderer/backend/vulkan/fence_waiter_vk.h"
#include "impeller/renderer/backend/vulkan/tracked_objects_vk.h"
#include "impeller/renderer/command_buffer.h"
#if defined(FML_OS_OHOS)
#include <atomic>
#include "impeller/renderer/image_residency_render_scope.h"
#endif

namespace impeller {

#if defined(FML_OS_OHOS)
namespace {
struct CompletionNotifier {
  explicit CompletionNotifier(CommandBuffer::CompletionCallback cb)
      : callback(std::move(cb)) {}

  void Invoke(CommandBuffer::Status status) {
    if (callback && !invoked.exchange(true, std::memory_order_acq_rel)) {
      callback(status);
    }
  }

  CommandBuffer::CompletionCallback callback;
  std::atomic<bool> invoked{false};
};
}  // namespace
#endif

CommandQueueVK::CommandQueueVK(const std::weak_ptr<ContextVK>& context)
    : context_(context) {}

CommandQueueVK::~CommandQueueVK() = default;

fml::Status CommandQueueVK::Submit(
    const std::vector<std::shared_ptr<CommandBuffer>>& buffers,
    const CompletionCallback& completion_callback,
    bool block_on_schedule) {
#if defined(FML_OS_OHOS)
  return Submit(buffers, completion_callback, fml::closure{});
}

fml::Status CommandQueueVK::Submit(
    const std::vector<std::shared_ptr<CommandBuffer>>& buffers,
    const CompletionCallback& completion_callback,
    const fml::closure& on_submitted) {
#endif
  if (buffers.empty()) {
    return fml::Status(fml::StatusCode::kInvalidArgument,
                       "No command buffers provided.");
  }
#if defined(FML_OS_OHOS)
  auto notifier =
      completion_callback
          ? std::make_shared<CompletionNotifier>(completion_callback)
          : nullptr;
#endif
  // Success or failure, you only get to submit once.
  fml::ScopedCleanupClosure reset([&]() {
#if defined(FML_OS_OHOS)
    ScopedImageResidencyRender::MarkFailed();
    if (notifier) {
      notifier->Invoke(CommandBuffer::Status::kError);
    }
#else
    if (completion_callback) {
      completion_callback(CommandBuffer::Status::kError);
    }
#endif
  });

  std::vector<vk::CommandBuffer> vk_buffers;
  std::vector<std::shared_ptr<TrackedObjectsVK>> tracked_objects;
  vk_buffers.reserve(buffers.size());
  tracked_objects.reserve(buffers.size());
  for (const std::shared_ptr<CommandBuffer>& buffer : buffers) {
    CommandBufferVK& command_buffer = CommandBufferVK::Cast(*buffer);
    if (!command_buffer.EndCommandBuffer()) {
      return fml::Status(fml::StatusCode::kCancelled,
                         "Failed to end command buffer.");
    }
    vk_buffers.push_back(command_buffer.GetCommandBuffer());
    tracked_objects.push_back(std::move(command_buffer.tracked_objects_));
  }

  auto context = context_.lock();
  if (!context) {
    VALIDATION_LOG << "Device lost.";
    return fml::Status(fml::StatusCode::kCancelled, "Device lost.");
  }
  auto [fence_result, fence] = context->GetDevice().createFenceUnique({});
  if (fence_result != vk::Result::eSuccess) {
    VALIDATION_LOG << "Failed to create fence: " << vk::to_string(fence_result);
    return fml::Status(fml::StatusCode::kCancelled, "Failed to create fence.");
  }

#if defined(FML_OS_OHOS)
  if (context->GetFenceWaiter()->IsTerminated()) {
    return fml::Status(fml::StatusCode::kCancelled,
                       "Fence waiter is terminated.");
  }
  vk::SubmitInfo submit_info;
  submit_info.setCommandBuffers(vk_buffers);
  auto status = context->GetGraphicsQueue()->Submit(submit_info, *fence);
  if (status != vk::Result::eSuccess) {
    VALIDATION_LOG << "Failed to submit queue: " << vk::to_string(status);
    // Device loss provides no guarantee that the submission left the resources
    // untouched. Keep GPU resources alive through device-fault teardown.
    if (status == vk::Result::eErrorDeviceLost) {
      context->GetFenceWaiter()->KeepAliveUntilDeviceIdle(
          [fence = std::make_shared<vk::UniqueFence>(std::move(fence)),
           tracked_objects = std::move(tracked_objects)] {});
    }
    return fml::Status(fml::StatusCode::kCancelled, "Failed to submit queue: ");
  }
  if (on_submitted) {
    on_submitted();
  }
  auto kept_objects =
      std::make_shared<std::vector<std::shared_ptr<TrackedObjectsVK>>>(
          std::move(tracked_objects));
  auto on_complete = [notifier, kept_objects]() mutable {
    // Ensure tracked objects are destructed before calling any final
    // callbacks.
    if (kept_objects) {
      kept_objects->clear();
      kept_objects.reset();
    }
    if (notifier) {
      notifier->Invoke(CommandBuffer::Status::kCompleted);
    }
  };
  auto keep_alive_on_failure = [kept_objects =
                                    std::move(kept_objects)]() mutable {
    kept_objects.reset();
  };
  fml::closure on_waiter_error;
  if (notifier) {
    on_waiter_error = [notifier]() {
      notifier->Invoke(CommandBuffer::Status::kError);
    };
  }
  if (!context->GetFenceWaiter()->AddFenceOrWait(
          *context->GetGraphicsQueue(),
          std::make_shared<vk::UniqueFence>(std::move(fence)),
          std::move(on_complete), std::move(keep_alive_on_failure),
          std::move(on_waiter_error))) {
    return fml::Status(fml::StatusCode::kCancelled,
                       "Failed to observe Vulkan submission completion.");
  }
  reset.Release();
  return fml::Status();
#else
  vk::SubmitInfo submit_info;
  submit_info.setCommandBuffers(vk_buffers);
  auto status = context->GetGraphicsQueue()->Submit(submit_info, *fence);
  if (status != vk::Result::eSuccess) {
    VALIDATION_LOG << "Failed to submit queue: " << vk::to_string(status);
    return fml::Status(fml::StatusCode::kCancelled, "Failed to submit queue: ");
  }

  // Submit will proceed, call callback with true when it is done and do not
  // call when `reset` is collected.
  auto added_fence = context->GetFenceWaiter()->AddFence(
      std::move(fence), [completion_callback, tracked_objects = std::move(
                                                  tracked_objects)]() mutable {
        // Ensure tracked objects are destructed before calling any final
        // callbacks.
        tracked_objects.clear();
        if (completion_callback) {
          completion_callback(CommandBuffer::Status::kCompleted);
        }
      });
  if (!added_fence) {
    return fml::Status(fml::StatusCode::kCancelled, "Failed to add fence.");
  }
  reset.Release();
  return fml::Status();
#endif
}

}  // namespace impeller
