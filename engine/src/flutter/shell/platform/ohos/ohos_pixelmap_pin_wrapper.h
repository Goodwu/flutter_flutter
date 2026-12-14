// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_SHELL_PLATFORM_OHOS_OHOS_PIXELMAP_PIN_WRAPPER_H_
#define FLUTTER_SHELL_PLATFORM_OHOS_OHOS_PIXELMAP_PIN_WRAPPER_H_

#include <multimedia/image_framework/image/image_source_native.h>
#include <multimedia/image_framework/image/pixelmap_native.h>

#include "flutter/display_list/image/image_pin_resource.h"

namespace flutter {

/// Calls the synchronous platform Pin/Unpin APIs. The resource owns the state
/// and serializes calls; this wrapper retains the PixelMap during worker tasks.
class OHOSPixelMapPinWrapper final : public ImagePinBackend {
 public:
  using SetPurgeableModeFunction = Image_ErrorCode (*)(OH_DecodingOptions*,
                                                       int32_t);
  using IsPurgeableFunction = Image_ErrorCode (*)(OH_PixelmapNative*, bool*);
  using PlatformFunction = Image_ErrorCode (*)(OH_PixelmapNative*);
  using AccessPixelsFunction = Image_ErrorCode (*)(OH_PixelmapNative*, void**);

  struct PlatformFunctions {
    SetPurgeableModeFunction set_purgeable_mode = nullptr;
    IsPurgeableFunction is_purgeable = nullptr;
    PlatformFunction pin = nullptr;
    PlatformFunction unpin = nullptr;
    AccessPixelsFunction access_pixels = nullptr;
    PlatformFunction unaccess_pixels = nullptr;

    bool IsComplete() const {
      return set_purgeable_mode && is_purgeable && pin && unpin &&
             access_pixels && unaccess_pixels;
    }
  };

  /// Overrides the resolved platform symbol table for unit testing; pass
  /// nullptr to restore dynamic symbol loading.
  static void SetPlatformFunctionsForTesting(
      const PlatformFunctions* override_functions);

  /// Returns true when all required OHOS purgeable PixelMap symbols exist.
  static bool IsSupported();
  /// Requests purgeable decoding only when all required exports are available.
  static bool RequestPurgeable(OH_DecodingOptions* options);
  /// Queries actual eligibility; a query failure leaves the image unmanaged.
  static bool IsPurgeable(OH_PixelmapNative* pixelmap);

  explicit OHOSPixelMapPinWrapper(std::shared_ptr<OH_PixelmapNative> pixelmap);
  PinResult Pin() override;
  bool Unpin() override;

 private:
  const std::shared_ptr<OH_PixelmapNative> pixelmap_;
};

}  // namespace flutter

#endif  // FLUTTER_SHELL_PLATFORM_OHOS_OHOS_PIXELMAP_PIN_WRAPPER_H_
