// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
#ifndef FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_TEXTURE_READ_CACHE_H_
#define FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_TEXTURE_READ_CACHE_H_

#include <functional>
#include <memory>
#include <unordered_map>

namespace impeller {

// Command-buffer lifetime, populated only for sources needing a read lease.
// A different texture costs one hash lookup, not a scan of earlier textures.
class TextureReadCache {
 public:
  using AcquireRead = std::function<std::shared_ptr<void>()>;
  bool HasImageRead(const void* source) const {
    return reads_.find(source) != reads_.end();
  }

  void TrackWithRead(const void* source, std::shared_ptr<void> read) {
    reads_.try_emplace(source, std::move(read));
  }

  bool Acquire(const void* source, const AcquireRead& acquire) {
    if (!acquire || HasImageRead(source)) {
      return true;
    }
    auto read = acquire();
    if (!read) {
      return false;
    }
    TrackWithRead(source, std::move(read));
    return true;
  }
  size_t size() const { return reads_.size(); }

 private:
  std::unordered_map<const void*, std::shared_ptr<void>> reads_;
};

}  // namespace impeller
#endif  // FLUTTER_IMPELLER_RENDERER_BACKEND_VULKAN_TEXTURE_READ_CACHE_H_
