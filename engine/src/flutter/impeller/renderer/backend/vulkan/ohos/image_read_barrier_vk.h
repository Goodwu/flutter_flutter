// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#ifndef FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_OHOS_IMAGE_READ_BARRIER_VK_H_
#define FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_OHOS_IMAGE_READ_BARRIER_VK_H_

#include <atomic>
#include <memory>
#include <mutex>

namespace impeller {
class ContextVK;
class TextureSourceVK;

// One instance per managed external texture. Prepare the layout for sampling
// after import or byte readback. Pin alone does not change the Vulkan layout.
class ImageReadBarrierVK final {
 public:
  explicit ImageReadBarrierVK(std::weak_ptr<ContextVK> context,
                              std::weak_ptr<const TextureSourceVK> source,
                              const void* resource = nullptr);
  bool Prepare(std::shared_ptr<void> read);

 private:
  const std::weak_ptr<ContextVK> context_;
  // The source owns the acquire callback and this helper. Keep a weak reference
  // here. The preparation command buffer retains the source and its read.
  const std::weak_ptr<const TextureSourceVK> source_;
  const void* const resource_;
  std::atomic<bool> initial_layout_prepared_ = false;
  std::mutex mutex_;
};
}  // namespace impeller
#endif  // FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_OHOS_IMAGE_READ_BARRIER_VK_H_
