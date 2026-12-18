// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include <vulkan/vulkan.h>

#include "flutter/shell/gpu/gpu_surface_vulkan_delegate.h"
#include "flutter/shell/gpu/gpu_surface_vulkan_impeller.h"
#include "flutter/testing/test_vulkan_context.h"
#include "flutter/testing/test_vulkan_surface.h"
#include "gmock/gmock.h"
#include "gtest/gtest.h"
#include "impeller/core/allocator.h"
#include "impeller/entity/vk/entity_shaders_vk.h"
#include "impeller/entity/vk/framebuffer_blend_shaders_vk.h"
#include "impeller/entity/vk/modern_shaders_vk.h"
#include "impeller/renderer/backend/vulkan/context_vk.h"
#include "impeller/renderer/backend/vulkan/surface_context_vk.h"
#include "impeller/renderer/backend/vulkan/swapchain/khr/khr_swapchain_image_vk.h"
#include "impeller/renderer/backend/vulkan/swapchain/surface_vk.h"
#include "impeller/renderer/backend/vulkan/swapchain/swapchain_vk.h"
#include "impeller/renderer/backend/vulkan/texture_vk.h"

namespace flutter {
namespace testing {

std::vector<std::shared_ptr<fml::Mapping>> ShaderLibraryMappings() {
  return {
      std::make_shared<fml::NonOwnedMapping>(impeller_entity_shaders_vk_data,
                                             impeller_entity_shaders_vk_length),
      std::make_shared<fml::NonOwnedMapping>(impeller_modern_shaders_vk_data,
                                             impeller_modern_shaders_vk_length),
      std::make_shared<fml::NonOwnedMapping>(
          impeller_framebuffer_blend_shaders_vk_data,
          impeller_framebuffer_blend_shaders_vk_length),
  };
}

class TestGPUSurfaceVulkanDelegate : public GPUSurfaceVulkanDelegate {
 public:
  TestGPUSurfaceVulkanDelegate()
      : vk_(fml::MakeRefCounted<vulkan::VulkanProcTable>(
            vkGetInstanceProcAddr)),
        test_context_(fml::MakeRefCounted<TestVulkanContext>()),
        test_surface_(TestVulkanSurface::Create(*test_context_, {100, 100})) {}

  const vulkan::VulkanProcTable& vk() override { return *vk_; }

  FlutterVulkanImage AcquireImage(const DlISize& size) override {
    return {
        .struct_size = sizeof(FlutterVulkanImage),
        .image = reinterpret_cast<uint64_t>(test_surface_->GetImage()),
        .format = VK_FORMAT_R8G8B8A8_UNORM,
    };
  }

  bool PresentImage(VkImage image, VkFormat format) override { return true; }

 private:
  fml::RefPtr<vulkan::VulkanProcTable> vk_;
  fml::RefPtr<TestVulkanContext> test_context_;
  std::unique_ptr<TestVulkanSurface> test_surface_;
};

TEST(GPUSurfaceVulkanImpeller, DisposesThreadLocalResources) {
  impeller::ContextVK::Settings context_settings;
  context_settings.proc_address_callback = vkGetInstanceProcAddr;
  context_settings.shader_libraries_data = ShaderLibraryMappings();
  auto context = impeller::ContextVK::Create(std::move(context_settings));

  TestGPUSurfaceVulkanDelegate delegate;

  std::unique_ptr<Surface> surface =
      std::make_unique<GPUSurfaceVulkanImpeller>(&delegate, context);

  // Add a command pool to the global map.
  auto pool = context->GetCommandPoolRecycler()->Get();
  EXPECT_EQ(impeller::CommandPoolRecyclerVK::GetGlobalPoolCount(*context), 1);

  // Check that AcquireFrame disposes thread local resources and removes
  // the pool from the global map.
  auto frame = surface->AcquireFrame(DlISize(100, 100));
  EXPECT_EQ(impeller::CommandPoolRecyclerVK::GetGlobalPoolCount(*context), 0);
}

class MockSwapchainVK : public impeller::SwapchainVK {
 public:
  MOCK_METHOD(bool, IsValid, (), (const, override));
  MOCK_METHOD(std::unique_ptr<impeller::Surface>,
              AcquireNextDrawable,
              (),
              (override));
  MOCK_METHOD(impeller::vk::Format, GetSurfaceFormat, (), (const, override));
  MOCK_METHOD(void,
              AddFinalCommandBuffer,
              (std::shared_ptr<impeller::CommandBuffer> cmd_buffer),
              (const, override));
  MOCK_METHOD(void,
              UpdateSurfaceSize,
              (const impeller::ISize& size),
              (override));
  MOCK_METHOD(int, GetCurrentImageIndex, (), (override));
  MOCK_METHOD(int, GetImagesCount, (), (override));
  MOCK_METHOD(void,
              SetRenderArea,
              (std::optional<impeller::IRect>),
              (override));
};

// Regression test for https://github.com/flutter/flutter/issues/194406.
//
// Each GPUSurfaceVulkanImpeller owns a private AiksContext, so submitting a
// frame with frame_boundary = false (such as an HCPP overlay surface frame)
// must still reset its transient host buffers.
TEST(GPUSurfaceVulkanImpeller,
     AlwaysResetsHostBufferRegardlessOfFrameBoundary) {
  impeller::ContextVK::Settings context_settings;
  context_settings.proc_address_callback = vkGetInstanceProcAddr;
  context_settings.shader_libraries_data = ShaderLibraryMappings();
  std::shared_ptr<impeller::ContextVK> context =
      impeller::ContextVK::Create(std::move(context_settings));
  ASSERT_NE(context, nullptr);

  // Allocate the mock swapchain image on the same device as the surface.
  const DlISize size(100, 100);
  impeller::TextureDescriptor desc;
  desc.format = impeller::PixelFormat::kR8G8B8A8UNormInt;
  desc.size = impeller::ISize{size.width, size.height};
  desc.storage_mode = impeller::StorageMode::kDevicePrivate;
  desc.mip_count = 1;
  desc.compression_type = impeller::CompressionType::kLossless;
  desc.usage = impeller::TextureUsage::kRenderTarget;
  auto texture = context->GetResourceAllocator()->CreateTexture(desc);
  ASSERT_NE(texture, nullptr);
  auto image = std::make_shared<impeller::KHRSwapchainImageVK>(
      desc, context->GetDevice(),
      impeller::TextureVK::Cast(*texture).GetImage());
  ASSERT_TRUE(image->IsValid());
  std::shared_ptr<impeller::SwapchainTransientsVK> transients =
      std::make_shared<impeller::SwapchainTransientsVK>(context, desc,
                                                        /*enable_msaa=*/true);

  std::shared_ptr<::testing::NiceMock<MockSwapchainVK>> swapchain =
      std::make_shared<::testing::NiceMock<MockSwapchainVK>>();
  ON_CALL(*swapchain, IsValid()).WillByDefault(::testing::Return(true));
  ON_CALL(*swapchain, GetImagesCount()).WillByDefault(::testing::Return(1));
  EXPECT_CALL(*swapchain, AcquireNextDrawable())
      .Times(2)
      .WillRepeatedly(
          [transients, image]() -> std::unique_ptr<impeller::Surface> {
            return impeller::SurfaceVK::WrapSwapchainImage(
                transients, image, []() { return true; });
          });
  auto surface_context = context->CreateSurfaceContext();
  ASSERT_NE(surface_context, nullptr);
  ASSERT_TRUE(surface_context->SetSwapchain(swapchain));

  auto gpu_surface = std::make_unique<GPUSurfaceVulkanImpeller>(
      /*delegate=*/nullptr, surface_context);
  gpu_surface->SetOhosDelegate(nullptr);
  std::unique_ptr<Surface> surface = std::move(gpu_surface);
  ASSERT_TRUE(surface->IsValid());

  impeller::HostBuffer& data_host_buffer =
      surface->GetAiksContext()->GetContentContext().GetTransientsDataBuffer();
  EXPECT_EQ(data_host_buffer.GetStateForTest().current_frame, 0u);

  std::unique_ptr<SurfaceFrame> frame = surface->AcquireFrame(size);
  ASSERT_NE(frame, nullptr);
  frame->set_submit_info({.frame_boundary = false});
  ASSERT_TRUE(frame->Submit());
  EXPECT_EQ(data_host_buffer.GetStateForTest().current_frame, 1u);

  frame = surface->AcquireFrame(size);
  ASSERT_NE(frame, nullptr);
  frame->set_submit_info({.frame_boundary = true});
  ASSERT_TRUE(frame->Submit());
  EXPECT_EQ(data_host_buffer.GetStateForTest().current_frame, 2u);
  EXPECT_EQ(context->WaitIdle(), impeller::vk::Result::eSuccess);
}

}  // namespace testing
}  // namespace flutter
