// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_SWAPCHAIN_KHR_KHR_SWAPCHAIN_IMPL_VK_H_
#define FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_SWAPCHAIN_KHR_KHR_SWAPCHAIN_IMPL_VK_H_

#include <cstdint>
#include <memory>
#include <optional>
#include <string>

#include "impeller/geometry/size.h"
#include "impeller/renderer/backend/vulkan/swapchain/swapchain_transients_vk.h"
#include "impeller/renderer/backend/vulkan/vk.h"

namespace impeller {

class Context;
class KHRSwapchainImageVK;
class Surface;
struct KHRFrameSynchronizerVK;

//------------------------------------------------------------------------------
/// @brief      An instance of a swapchain that does NOT adapt to going out of
///             date with the underlying surface. Errors will be indicated when
///             the next drawable is acquired from this implementation of the
///             swapchain. If the error is due the swapchain going out of date,
///             the caller must recreate another instance by optionally
///             stealing this implementations guts.
///
class KHRSwapchainImplVK final
    : public std::enable_shared_from_this<KHRSwapchainImplVK> {
 public:
  static std::shared_ptr<KHRSwapchainImplVK> Create(
      const std::shared_ptr<Context>& context,
      vk::UniqueSurfaceKHR surface,
      const ISize& size,
      bool enable_msaa = true,
      vk::SwapchainKHR old_swapchain = VK_NULL_HANDLE,
      bool is_hcpp = false);

  ~KHRSwapchainImplVK();

  bool IsValid() const;

  struct AcquireResult {
    std::unique_ptr<Surface> surface;
    bool out_of_date = false;

    explicit AcquireResult(bool p_out_of_date = false)
        : out_of_date(p_out_of_date) {}

    explicit AcquireResult(std::unique_ptr<Surface> p_surface)
        : surface(std::move(p_surface)) {}
  };

  AcquireResult AcquireNextDrawable();

  vk::Format GetSurfaceFormat() const;

  std::shared_ptr<Context> GetContext() const;

  std::pair<vk::UniqueSurfaceKHR, vk::UniqueSwapchainKHR> DestroySwapchain();

  const ISize& GetSize() const;

  void AddFinalCommandBuffer(std::shared_ptr<CommandBuffer> cmd_buffer);

  std::optional<ISize> GetCurrentUnderlyingSurfaceSize() const;

  uint32_t GetCurrentImageIndex() { return current_image_index_; };

  uint32_t GetImagesCount() const {
    return static_cast<uint32_t>(images_.size());
  };

  void SetRenderArea(std::optional<IRect> area) { render_area_ = area; };

  /// @brief Return the result of the last presentation and clear it. A result
  ///        exists once Present reached vkQueuePresentKHR.
  std::optional<vk::Result> ConsumeLastPresentResult() {
    const std::optional<vk::Result> result = last_present_result_;
    last_present_result_.reset();
    return result;
  }

 private:
  // Buffer-chain observability: logs every acquire/present failure with
  // the failure reason and the acquire sequence number, so any surviving
  // log line is complete evidence; also emits the failure trace slice
  // (code + seq) so call sites do not repeat trace boilerplate.
  void RecordAcquireFailure(const std::string& reason, int32_t code);
  void RecordPresentFailure(const std::string& reason, int32_t code);

  // Indexes the failing frame within the current failure episode; reset
  // after every fully presented frame, so the counter stays bounded and
  // cannot overflow.
  uint64_t acquire_seq_ = 0;

  std::weak_ptr<Context> context_;
  vk::UniqueSurfaceKHR surface_;
  vk::Format surface_format_ = vk::Format::eUndefined;
  vk::UniqueSwapchainKHR swapchain_;
  uint32_t current_image_index_ = 0;
  std::shared_ptr<SwapchainTransientsVK> transients_;
  std::vector<std::shared_ptr<KHRSwapchainImageVK>> images_;
  std::vector<std::unique_ptr<KHRFrameSynchronizerVK>> synchronizers_;
  std::vector<vk::UniqueSemaphore> present_semaphores_;
  size_t current_frame_ = 0u;
  ISize size_;
  std::optional<IRect> render_area_;
  std::optional<vk::Result> last_present_result_;
  bool support_present_damage_ = false;
  bool enable_msaa_ = true;
  bool is_valid_ = false;
#if defined(FML_OS_OHOS)
  // Tracks an acquired swapchain image that has not yet been successfully
  // presented, forcing recreation on the next acquire if presentation fails.
  bool needs_recreate_ = false;
#endif

  KHRSwapchainImplVK(const std::shared_ptr<Context>& context,
                     vk::UniqueSurfaceKHR surface,
                     const ISize& size,
                     bool enable_msaa,
                     vk::SwapchainKHR old_swapchain,
                     bool is_hcpp);

  bool Present(const std::shared_ptr<KHRSwapchainImageVK>& image,
               uint32_t index);

  KHRSwapchainImplVK(const KHRSwapchainImplVK&) = delete;

  KHRSwapchainImplVK& operator=(const KHRSwapchainImplVK&) = delete;
};

}  // namespace impeller

#endif  // FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_SWAPCHAIN_KHR_KHR_SWAPCHAIN_IMPL_VK_H_
