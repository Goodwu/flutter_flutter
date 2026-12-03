/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

#ifndef FLUTTER_SHELL_PLATFORM_OHOS_TEST_STUBS_FAKE_HANDLE_H_
#define FLUTTER_SHELL_PLATFORM_OHOS_TEST_STUBS_FAKE_HANDLE_H_

#include <cstddef>

namespace flutter::testing {

// Aligned storage standing in for an opaque native handle (unit test spec
// C2: never cast an integer literal to a pointer). T is the handle type and
// may point to an incomplete NDK type. One address per (T, kTag) pair.
template <typename T, size_t kTag = 0>
class FakeHandle {
 public:
  static T get() {
    alignas(alignof(std::max_align_t)) static std::byte storage_[64];
    return reinterpret_cast<T>(storage_);
  }
};

}  // namespace flutter::testing

#endif  // FLUTTER_SHELL_PLATFORM_OHOS_TEST_STUBS_FAKE_HANDLE_H_
