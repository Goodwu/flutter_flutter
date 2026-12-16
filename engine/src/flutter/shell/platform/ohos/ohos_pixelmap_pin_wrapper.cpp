// Copyright 2026 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "flutter/shell/platform/ohos/ohos_pixelmap_pin_wrapper.h"

#include <dlfcn.h>

#include <algorithm>
#include <atomic>
#include <mutex>
#include <utility>

#include "flutter/fml/logging.h"
#include "flutter/fml/time/time_point.h"
#include "flutter/fml/trace_event.h"

namespace flutter {
namespace {

#ifndef NDEBUG
// A platform call slower than one 60 Hz frame is summarized in debug logs so
// local profiling can spot slow devices without flooding release hilog (async
// worker recovery of reclaimed 4K images legitimately exceeds 16 ms).
constexpr double kSlowCallMs = 16.0;
constexpr fml::TimeDelta kSlowCallReportInterval =
    fml::TimeDelta::FromSeconds(1);
#endif
// Rate-limit repeated platform pin/unpin failures in release builds so a
// persistent failure or retry loop never floods hilog.
constexpr fml::TimeDelta kFailureLogInterval = fml::TimeDelta::FromSeconds(5);

// These exports are not declared in the current SDK. The 32-bit mode ABI and
// IsPurgeable out parameter were checked on the target device; replace with
// the platform declarations when available.
using SetPurgeableModeFunction =
    OHOSPixelMapPinWrapper::SetPurgeableModeFunction;
using IsPurgeableFunction = OHOSPixelMapPinWrapper::IsPurgeableFunction;
using PlatformFunction = OHOSPixelMapPinWrapper::PlatformFunction;
using AccessPixelsFunction = OHOSPixelMapPinWrapper::AccessPixelsFunction;
using PlatformFunctions = OHOSPixelMapPinWrapper::PlatformFunctions;

std::atomic<const PlatformFunctions*> g_test_functions_override{nullptr};

struct PublishOutcome {
  Image_ErrorCode error = IMAGE_UNSUPPORTED_OPERATION;
  ImagePinBackend::PinResult result = ImagePinBackend::PinResult::kNotAcquired;
  bool failure_logged = false;
};

void LogPublishFailure(OH_PixelmapNative* pixelmap,
                       Image_ErrorCode access_result,
                       Image_ErrorCode unaccess_result,
                       bool address_valid,
                       Image_ErrorCode cleanup_result) {
  static std::mutex mutex;
  static bool has_reported = false;
  static fml::TimePoint last_report;
  static uint32_t suppressed = 0;
  std::scoped_lock lock(mutex);
  const fml::TimePoint now = fml::TimePoint::Now();
  if (!has_reported || now - last_report >= kFailureLogInterval) {
    FML_LOG(WARNING) << "OHOS image residency: pixelmap=" << pixelmap
                     << " op=publish_pixels reason=pin_return result=failed"
                     << " access_result=" << access_result
                     << " unaccess_result=" << unaccess_result
                     << " address_valid=" << address_valid
                     << " cleanup_unpin_result=" << cleanup_result
                     << " suppressed=" << suppressed;
    has_reported = true;
    last_report = now;
    suppressed = 0;
  } else {
    suppressed++;
  }
}

// The public access pair publishes DMA CPU writes in the platform image
// implementation. It neither copies pixels nor extends the caller's Pin.
PublishOutcome PinAndPublish(const PlatformFunctions& functions,
                             OH_PixelmapNative* pixelmap) {
  if (!pixelmap || !functions.pin || !functions.unpin ||
      !functions.access_pixels || !functions.unaccess_pixels) {
    return {IMAGE_UNSUPPORTED_OPERATION,
            ImagePinBackend::PinResult::kNotAcquired};
  }
  const auto pin_result = functions.pin(pixelmap);
  if (pin_result != IMAGE_SUCCESS) {
    return {pin_result, ImagePinBackend::PinResult::kNotAcquired};
  }

  // Complete the platform pixel-access cycle before admitting GPU readers.
  // UnaccessPixels calls FlushSurfaceBuffer on supported DMA buffers, which
  // is separate from Vulkan layout transitions. Do not dereference or modify
  // the pixels. Firmware may not propagate internal flush failures.
  void* address = nullptr;
  const auto access_result = functions.access_pixels(pixelmap, &address);
  const auto unaccess_result = access_result == IMAGE_SUCCESS
                                   ? functions.unaccess_pixels(pixelmap)
                                   : IMAGE_UNSUPPORTED_OPERATION;
  if (access_result == IMAGE_SUCCESS && unaccess_result == IMAGE_SUCCESS &&
      address != nullptr) {
    FML_DLOG(INFO) << "OHOS image residency: pixelmap=" << pixelmap
                   << " op=publish_pixels reason=pin_return result=paired"
                   << " access_result=" << access_result
                   << " unaccess_result=" << unaccess_result;
    return {IMAGE_SUCCESS, ImagePinBackend::PinResult::kAcquired, false};
  }

  // A failed backend Pin must not leave a newly acquired reference behind.
  // No consumer has been admitted yet, so balance it before reporting
  // failure.
  const auto cleanup_result = functions.unpin(pixelmap);
  LogPublishFailure(pixelmap, access_result, unaccess_result,
                    address != nullptr, cleanup_result);
  const auto error = access_result != IMAGE_SUCCESS     ? access_result
                     : unaccess_result != IMAGE_SUCCESS ? unaccess_result
                                                        : IMAGE_BAD_PARAMETER;
  return {error,
          cleanup_result == IMAGE_SUCCESS
              ? ImagePinBackend::PinResult::kNotAcquired
              : ImagePinBackend::PinResult::kReferenceUnknown,
          true};
}

const PlatformFunctions& LoadPlatformFunctions() {
  if (const PlatformFunctions* overridden =
          g_test_functions_override.load(std::memory_order_acquire)) {
    return *overridden;
  }
  static const PlatformFunctions functions = [] {
    PlatformFunctions result;
    // Keep the dlopen references for process lifetime. Some image-library
    // dependencies perform unsafe shutdown work when unloaded mid-process.
    void* pixelmap = dlopen("libpixelmap.so", RTLD_NOW | RTLD_LOCAL);
    void* source = dlopen("libimage_source.so", RTLD_NOW | RTLD_LOCAL);
    if (source) {
      result.set_purgeable_mode = reinterpret_cast<SetPurgeableModeFunction>(
          dlsym(source, "OH_DecodingOptions_SetPurgeableMode"));
    }
    if (pixelmap) {
      result.is_purgeable = reinterpret_cast<IsPurgeableFunction>(
          dlsym(pixelmap, "OH_PixelmapNative_IsPurgeable"));
      result.pin = reinterpret_cast<PlatformFunction>(
          dlsym(pixelmap, "OH_PixelmapNative_PinPurgeableMemory"));
      result.unpin = reinterpret_cast<PlatformFunction>(
          dlsym(pixelmap, "OH_PixelmapNative_UnpinPurgeableMemory"));
      result.access_pixels = reinterpret_cast<AccessPixelsFunction>(
          dlsym(pixelmap, "OH_PixelmapNative_AccessPixels"));
      result.unaccess_pixels = reinterpret_cast<PlatformFunction>(
          dlsym(pixelmap, "OH_PixelmapNative_UnaccessPixels"));
    }
    if (!result.IsComplete()) {
      FML_LOG(WARNING) << "OHOS image residency: op=load_symbols "
                          "reason=missing_exports result=unmanaged"
                       << " set_mode=" << (result.set_purgeable_mode != nullptr)
                       << " is_purgeable=" << (result.is_purgeable != nullptr)
                       << " pin=" << (result.pin != nullptr)
                       << " unpin=" << (result.unpin != nullptr)
                       << " access=" << (result.access_pixels != nullptr)
                       << " unaccess=" << (result.unaccess_pixels != nullptr);
    } else {
      FML_DLOG(INFO) << "OHOS image residency: platform pin support complete";
    }
    return result;
  }();
  return functions;
}

#ifndef NDEBUG
void ReportSlowCall(const ImagePinBackend* backing,
                    bool pin,
                    double elapsed_ms) {
  static std::mutex mutex;
  static fml::TimePoint last_report;
  static uint32_t slow_calls = 0;
  static double max_elapsed_ms = 0.0;
  std::scoped_lock lock(mutex);
  slow_calls++;
  max_elapsed_ms = std::max(max_elapsed_ms, elapsed_ms);
  const fml::TimePoint now = fml::TimePoint::Now();
  if (now - last_report < kSlowCallReportInterval) {
    return;
  }
  FML_DLOG(WARNING) << "OHOS image residency: slow platform calls="
                    << slow_calls << " max_elapsed_ms=" << max_elapsed_ms
                    << " backing=" << backing
                    << " reason=frame_budget result=success"
                    << " last=" << (pin ? "pin" : "unpin")
                    << " last_elapsed_ms=" << elapsed_ms;
  last_report = now;
  slow_calls = 0;
  max_elapsed_ms = 0.0;
}

void RecordSuccessfulCall(const ImagePinBackend* backing,
                          OH_PixelmapNative* pixelmap,
                          bool is_pin,
                          fml::TimePoint start) {
  const double elapsed_ms = (fml::TimePoint::Now() - start).ToMillisecondsF();
  const char* op = is_pin ? "pin" : "unpin";
  FML_DLOG(INFO) << "OHOS image residency: " << op
                 << " done backing=" << backing
                 << " reason=platform_call pixelmap=" << pixelmap
                 << " result=" << IMAGE_SUCCESS << " elapsed_ms=" << elapsed_ms;
  if (elapsed_ms >= kSlowCallMs) {
    ReportSlowCall(backing, is_pin, elapsed_ms);
  }
}
#endif

void ReportPlatformFailure(const ImagePinBackend* backing,
                           OH_PixelmapNative* pixelmap,
                           const char* op,
                           Image_ErrorCode error) {
  static std::mutex mutex;
  static bool has_reported = false;
  static fml::TimePoint last_report;
  static uint32_t suppressed = 0;
  std::scoped_lock lock(mutex);
  const fml::TimePoint now = fml::TimePoint::Now();
  if (!has_reported || now - last_report >= kFailureLogInterval) {
    FML_LOG(WARNING) << "OHOS image residency: " << op
                     << " failed backing=" << backing
                     << " reason=platform_call pixelmap=" << pixelmap
                     << " result=" << error << " suppressed=" << suppressed;
    has_reported = true;
    last_report = now;
    suppressed = 0;
  } else {
    suppressed++;
  }
}

}  // namespace

void OHOSPixelMapPinWrapper::SetPlatformFunctionsForTesting(
    const PlatformFunctions* override_functions) {
  g_test_functions_override.store(override_functions,
                                  std::memory_order_release);
}

bool OHOSPixelMapPinWrapper::IsSupported() {
  return LoadPlatformFunctions().IsComplete();
}

bool OHOSPixelMapPinWrapper::RequestPurgeable(OH_DecodingOptions* options) {
  const auto& functions = LoadPlatformFunctions();
  if (!functions.IsComplete()) {
    return false;
  }
  // Mode 1 explicitly requests purgeable decoding on the target platform.
  constexpr int32_t kRequestPurgeable = 1;
  const auto error = functions.set_purgeable_mode(options, kRequestPurgeable);
  if (error != IMAGE_SUCCESS) {
    // Preserve the first failure in release without logging once per image.
    static std::atomic<bool> reported{false};
    if (!reported.exchange(true)) {
      FML_LOG(WARNING) << "OHOS image residency: op=request_purgeable"
                       << " reason=request_failed result=" << error;
    }
    FML_DLOG(INFO) << "OHOS image residency: op=request_purgeable options="
                   << options << " reason=request_failed result=" << error;
  }
  return error == IMAGE_SUCCESS;
}

bool OHOSPixelMapPinWrapper::IsPurgeable(OH_PixelmapNative* pixelmap) {
  const auto& functions = LoadPlatformFunctions();
  bool purgeable = false;
  const auto error = functions.is_purgeable
                         ? functions.is_purgeable(pixelmap, &purgeable)
                         : IMAGE_UNSUPPORTED_OPERATION;
  if (error != IMAGE_SUCCESS || !purgeable) {
    FML_DLOG(INFO) << "OHOS image residency: pixelmap=" << pixelmap
                   << " op=admit reason=not_purgeable result=" << error;
    return false;
  }
  return true;
}

OHOSPixelMapPinWrapper::OHOSPixelMapPinWrapper(
    std::shared_ptr<OH_PixelmapNative> pixelmap)
    : pixelmap_(std::move(pixelmap)) {}

ImagePinBackend::PinResult OHOSPixelMapPinWrapper::Pin() {
  const auto& functions = LoadPlatformFunctions();
#ifndef NDEBUG
  const fml::TimePoint start = fml::TimePoint::Now();
#endif
  PublishOutcome outcome;
  {
    TRACE_EVENT0("flutter", "OH_PixelmapNative_PinPurgeableMemory");
    outcome = PinAndPublish(functions, pixelmap_.get());
  }
  if (outcome.result != PinResult::kAcquired) {
    if (!outcome.failure_logged) {
      ReportPlatformFailure(this, pixelmap_.get(), "pin", outcome.error);
    }
    return outcome.result;
  }
#ifndef NDEBUG
  RecordSuccessfulCall(this, pixelmap_.get(), /*is_pin=*/true, start);
#endif
  return outcome.result;
}

bool OHOSPixelMapPinWrapper::Unpin() {
  const auto& functions = LoadPlatformFunctions();
#ifndef NDEBUG
  const fml::TimePoint start = fml::TimePoint::Now();
#endif
  Image_ErrorCode error;
  {
    TRACE_EVENT0("flutter", "OH_PixelmapNative_UnpinPurgeableMemory");
    error = (!pixelmap_ || !functions.unpin) ? IMAGE_UNSUPPORTED_OPERATION
                                             : functions.unpin(pixelmap_.get());
  }
  if (error != IMAGE_SUCCESS) {
    ReportPlatformFailure(this, pixelmap_.get(), "unpin", error);
    return false;
  }
#ifndef NDEBUG
  RecordSuccessfulCall(this, pixelmap_.get(), /*is_pin=*/false, start);
#endif
  return true;
}

}  // namespace flutter
