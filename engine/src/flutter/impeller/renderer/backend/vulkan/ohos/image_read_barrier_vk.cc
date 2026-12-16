// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#include "impeller/renderer/backend/vulkan/ohos/image_read_barrier_vk.h"

#include "flutter/fml/trace_event.h"
#include "fml/logging.h"
#include "impeller/renderer/backend/vulkan/command_buffer_vk.h"
#include "impeller/renderer/backend/vulkan/command_queue_vk.h"
#include "impeller/renderer/backend/vulkan/context_vk.h"
#include "impeller/renderer/backend/vulkan/texture_source_vk.h"

namespace impeller {
namespace {
void RecordShaderReadBarrier(const CommandBufferVK& command_vk,
                             const TextureSourceVK& source,
                             vk::ImageLayout old_layout) {
  vk::ImageMemoryBarrier barrier;
  barrier.srcAccessMask =
      vk::AccessFlagBits::eHostWrite | vk::AccessFlagBits::eMemoryWrite;
  barrier.dstAccessMask = vk::AccessFlagBits::eShaderRead;
  barrier.oldLayout = old_layout;
  barrier.newLayout = vk::ImageLayout::eShaderReadOnlyOptimal;
  barrier.image = source.GetImage();
  barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  barrier.subresourceRange.aspectMask = vk::ImageAspectFlagBits::eColor;
  barrier.subresourceRange.levelCount = 1;
  barrier.subresourceRange.layerCount = 1;
  // A separate command buffer keeps this outside the consumer's active render
  // pass. The same graphics queue orders it before the later consumer submit.
  command_vk.GetCommandBuffer().pipelineBarrier(
      vk::PipelineStageFlagBits::eHost |
          vk::PipelineStageFlagBits::eAllCommands,
      vk::PipelineStageFlagBits::eAllCommands, {}, nullptr, nullptr, barrier);
}
}  // namespace

ImageReadBarrierVK::ImageReadBarrierVK(
    std::weak_ptr<ContextVK> context,
    std::weak_ptr<const TextureSourceVK> source,
    const void* resource)
    : context_(std::move(context)),
      source_(std::move(source)),
      resource_(resource) {}

bool ImageReadBarrierVK::Prepare(std::shared_ptr<void> read) {
  if (!read) {
    return false;
  }
  auto source = source_.lock();
  if (!source) {
    return false;
  }
  const auto shader_layout = vk::ImageLayout::eShaderReadOnlyOptimal;
  // DMA image byte reads are dispatched to the raster runner, so their layout
  // changes and consumer submission are serialized with sampled encoding.
  // The initial release/acquire publication also prevents concurrent first
  // readers from inspecting the layout before its preparation is submitted.
  if (initial_layout_prepared_.load(std::memory_order_acquire) &&
      source->GetLayout() == shader_layout) {
    return true;
  }
  TRACE_EVENT0("impeller", "ImageReadBarrierVK::Prepare");
  std::scoped_lock lock(mutex_);
  if (initial_layout_prepared_.load(std::memory_order_relaxed) &&
      source->GetLayout() == shader_layout) {
    return true;
  }
  auto context = context_.lock();
  auto command = context ? context->CreateCommandBuffer() : nullptr;
  if (!command) {
    return false;
  }
  command->SetLabel("OHOS image read preparation");
  auto& command_vk = CommandBufferVK::Cast(*command);
  if (!command_vk.TrackWithRead(source, std::move(read))) {
    return false;
  }
  const auto old_layout = source->GetLayout();
  RecordShaderReadBarrier(command_vk, *source, old_layout);
  auto& queue = static_cast<CommandQueueVK&>(*context->GetCommandQueue());
  auto on_submitted = [&] {
    source->SetLayoutWithoutEncoding(shader_layout);
    initial_layout_prepared_.store(true, std::memory_order_release);
  };
  if (!queue.Submit({command}, {}, on_submitted).ok()) {
    return false;
  }
  FML_DLOG(INFO) << "OHOS image residency: resource=" << resource_
                 << " op=read_prepare reason=sample_layout"
                 << " image=" << static_cast<VkImage>(source->GetImage())
                 << " old_layout=" << vk::to_string(old_layout)
                 << " new_layout=" << vk::to_string(shader_layout)
                 << " result=submitted";
  return true;
}
}  // namespace impeller
