// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_IMPELLER_RENDERER_IMAGE_RESIDENCY_RENDER_SCOPE_H_
#define FLUTTER_IMPELLER_RENDERER_IMAGE_RESIDENCY_RENDER_SCOPE_H_

#include <cstdint>
#include <functional>
#include <optional>
#include <utility>

#include "flutter/fml/closure.h"

namespace impeller {

using ImageResidencyFrameCheck = std::function<bool()>;
using ImageResidencyRedrawCallback =
    std::function<void(ImageResidencyFrameCheck)>;

// Per-frame residency context set by Rasterizer around both Raster() and
// Submit(). Carries the per-surface redraw callback, target id, and onscreen
// recovery gate across external view embedders without mutating shared
// impeller::Context instances, and records real GPU surface submit outcomes.
class ScopedImageResidencyRecovery {
 public:
  explicit ScopedImageResidencyRecovery(
      bool allowed,
      ImageResidencyRedrawCallback redraw = {},
      uintptr_t target_id = 0)
      : allowed_(allowed),
        redraw_(std::move(redraw)),
        target_id_(target_id),
        previous_(std::exchange(current_, this)) {}
  ~ScopedImageResidencyRecovery() { current_ = previous_; }

  ScopedImageResidencyRecovery(const ScopedImageResidencyRecovery&) = delete;
  ScopedImageResidencyRecovery& operator=(const ScopedImageResidencyRecovery&) =
      delete;

  static bool IsAllowed() { return current_ ? current_->allowed_ : true; }
  static ImageResidencyRedrawCallback GetRedrawCallback() {
    return current_ ? current_->redraw_ : ImageResidencyRedrawCallback{};
  }
  static uintptr_t GetTargetId() { return current_ ? current_->target_id_ : 0; }
  static void MarkFailed() {
    if (current_) {
      current_->failed_ = true;
    }
  }
  static void MarkHiddenPlaceholderUsed() {
    if (current_) {
      current_->hidden_placeholder_used_ = true;
    }
  }
  static void RecordSubmit(bool succeeded) {
    if (!current_) {
      return;
    }
    current_->submit_attempted_ = true;
    if (!succeeded) {
      current_->submit_failed_ = true;
    }
  }

  bool Failed() const { return failed_; }
  bool HiddenPlaceholderUsed() const { return hidden_placeholder_used_; }
  std::optional<bool> SubmitResult() const {
    if (!submit_attempted_) {
      return std::nullopt;
    }
    return !submit_failed_;
  }

 private:
  inline static thread_local ScopedImageResidencyRecovery* current_ = nullptr;
  const bool allowed_;
  const ImageResidencyRedrawCallback redraw_;
  const uintptr_t target_id_;
  ScopedImageResidencyRecovery* const previous_;
  bool failed_ = false;
  bool hidden_placeholder_used_ = false;
  bool submit_attempted_ = false;
  bool submit_failed_ = false;
};

// Only onscreen replay with a redraw path can replace nonresident samples.
// This also covers the intermediate passes of that replay's filters.
class ScopedImageResidencyRender {
 public:
  explicit ScopedImageResidencyRender(bool is_onscreen,
                                      ImageResidencyRedrawCallback redraw = {},
                                      uintptr_t target_id = 0)
      : redraw(std::move(redraw)),
        target_id(target_id),
        allow_placeholder(is_onscreen && this->redraw),
        previous_(std::exchange(current_, this)) {}
  ~ScopedImageResidencyRender() { current_ = previous_; }

  ScopedImageResidencyRender(const ScopedImageResidencyRender&) = delete;
  ScopedImageResidencyRender& operator=(const ScopedImageResidencyRender&) =
      delete;

  static const ScopedImageResidencyRender* Get() { return current_; }
  static void MarkFailed() {
    if (current_) {
      current_->failed_ = true;
    }
  }
  bool Failed() const { return failed_; }

  const ImageResidencyRedrawCallback redraw;
  const uintptr_t target_id;
  const bool allow_placeholder;

 private:
  inline static thread_local ScopedImageResidencyRender* current_ = nullptr;
  ScopedImageResidencyRender* const previous_;
  bool failed_ = false;
};

}  // namespace impeller

#endif  // FLUTTER_IMPELLER_RENDERER_IMAGE_RESIDENCY_RENDER_SCOPE_H_
