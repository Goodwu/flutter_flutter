// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_SHELL_PLATFORM_OHOS_NAPI_OHOS_IMAGE_RESIDENCY_NAPI_H_
#define FLUTTER_SHELL_PLATFORM_OHOS_NAPI_OHOS_IMAGE_RESIDENCY_NAPI_H_

#include <napi/native_api.h>

#include <cstdint>
#include <memory>
#include <optional>

#include "flutter/shell/platform/ohos/ohos_shell_holder.h"

namespace flutter {

class PlatformViewOHOSNapi;

struct LiveResidencyEntry {
  napi_env env = nullptr;
  std::weak_ptr<PlatformViewOHOSNapi> napi_facade;
  OHOSShellHolder::ImageResidencyHostHandle handle;
};

void RegisterLiveResidencyHolder(napi_env env,
                                 int64_t holder_id,
                                 OHOSShellHolder* holder);

std::optional<LiveResidencyEntry> UnregisterLiveResidencyHolder(
    int64_t holder_id);

void RestoreLiveResidencyHolder(int64_t holder_id,
                                std::optional<LiveResidencyEntry> entry);

}  // namespace flutter

#endif  // FLUTTER_SHELL_PLATFORM_OHOS_NAPI_OHOS_IMAGE_RESIDENCY_NAPI_H_
