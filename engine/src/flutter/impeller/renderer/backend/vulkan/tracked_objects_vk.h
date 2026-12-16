// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_TRACKED_OBJECTS_VK_H_
#define FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_TRACKED_OBJECTS_VK_H_

#include <memory>

#include "impeller/renderer/backend/vulkan/context_vk.h"
#include "impeller/renderer/backend/vulkan/descriptor_pool_vk.h"
#include "impeller/renderer/backend/vulkan/gpu_tracer_vk.h"
#include "impeller/renderer/backend/vulkan/texture_source_vk.h"
#if defined(FML_OS_OHOS)
#include "impeller/renderer/backend/vulkan/texture_read_cache.h"
#endif

namespace impeller {

/// @brief A per-frame object used to track resource lifetimes and allocate
///        command buffers and descriptor sets.
class TrackedObjectsVK {
 public:
  explicit TrackedObjectsVK(const std::weak_ptr<const ContextVK>& context,
                            const std::shared_ptr<CommandPoolVK>& pool,
                            std::shared_ptr<DescriptorPoolVK> descriptor_pool,
                            std::unique_ptr<GPUProbe> probe);

  ~TrackedObjectsVK();

  bool IsValid() const;

  void Track(const std::shared_ptr<SharedObjectVK>& object);

  void Track(const std::shared_ptr<const DeviceBuffer>& buffer);

  bool Track(const std::shared_ptr<const TextureSourceVK>& texture);

  vk::CommandBuffer GetCommandBuffer() const;

  DescriptorPoolVK& GetDescriptorPool();

  GPUProbe& GetGPUProbe() const;
#if defined(FML_OS_OHOS)
  bool HasImageRead(const TextureSourceVK* texture) const;
  bool HasImageReads() const { return image_reads_.size() != 0; }
  void TrackWithRead(const std::shared_ptr<const TextureSourceVK>& texture,
                     std::shared_ptr<void> read);
  TextureReadCache TakeImageReads() { return std::move(image_reads_); }
#endif

 private:
  std::shared_ptr<DescriptorPoolVK> desc_pool_;
  // `shared_ptr` since command buffers have a link to the command pool.
  std::shared_ptr<CommandPoolVK> pool_;
  vk::UniqueCommandBuffer buffer_;
  std::vector<std::shared_ptr<SharedObjectVK>> tracked_objects_;
  std::vector<std::shared_ptr<const DeviceBuffer>> tracked_buffers_;
  std::vector<std::shared_ptr<const TextureSourceVK>> tracked_textures_;
#if defined(FML_OS_OHOS)
  // Destroyed with the tracked textures only after the command queue fence (or
  // an encoding/submission failure before the GPU owns the command buffer).
  TextureReadCache image_reads_;
#endif
  std::unique_ptr<GPUProbe> probe_;
  bool is_valid_ = false;

  TrackedObjectsVK(const TrackedObjectsVK&) = delete;

  TrackedObjectsVK& operator=(const TrackedObjectsVK&) = delete;
};

}  // namespace impeller

#endif  // FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_TRACKED_OBJECTS_VK_H_
