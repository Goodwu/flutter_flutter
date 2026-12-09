/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

#ifndef FLUTTER_SHELL_PLATFORM_OHOS_EXTERNAL_VIEW_EMBEDDER_EXTERNAL_VIEW_EMBEDDER_H_
#define FLUTTER_SHELL_PLATFORM_OHOS_EXTERNAL_VIEW_EMBEDDER_EXTERNAL_VIEW_EMBEDDER_H_

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "flutter/common/task_runners.h"
#include "flutter/display_list/dl_builder.h"
#include "flutter/flow/embedded_views.h"
#include "flutter/flow/surface.h"
#include "flutter/fml/time/time_delta.h"
#include "flutter/fml/time/time_point.h"
#include "flutter/shell/platform/ohos/context/ohos_context.h"
#include "flutter/shell/platform/ohos/napi/platform_view_ohos_napi.h"
#include "flutter/shell/platform/ohos/surface/ohos_native_window.h"
#include "flutter/shell/platform/ohos/surface/ohos_surface.h"

namespace flutter {

/// Allows to embed OpenHarmony native views into a Flutter application, in the
/// "Hybrid Composition++" (HCPP) fashion.
///
/// The native platform view corresponding to |flutter::PlatformViewLayer| is
/// hosted by ArkUI as an independent, system-composited layer
/// (BuilderNode RENDER_TYPE_DISPLAY). The Flutter content below the lowest
/// platform view is rendered to the main XComponent surface (the "background"
/// slice), and the Flutter content above platform views is composited to a
/// single transparent overlay XComponent surface (the "overlay" slice).
///
/// This mirrors the semantics of Android's |AndroidExternalViewEmbedder2|:
/// - SurfaceControl              -> ArkUI RENDER_TYPE_DISPLAY node
/// - overlay SurfaceControl      -> transparent overlay XComponent
/// - SurfaceFlinger              -> ArkUI RenderService
/// - JNI (onDisplayPlatformView) -> NAPI (OnDisplayPlatformViewHybrid)
///
class OHOSExternalViewEmbedder final
    : public ExternalViewEmbedder,
      public std::enable_shared_from_this<OHOSExternalViewEmbedder> {
 public:
  // Asks the platform view for a frame. Called on the platform task runner.
  using FrameRequester = std::function<void()>;

  // Creates the embedder. The periodic overlay release check is not started
  // here: it starts with the overlay surface (see ScheduleOverlayReleaseCheck)
  // and ends by itself once the embedder is gone, so it needs no counterpart
  // in the destructor.
  // |request_frame| is how the embedder asks for a frame that nobody else
  // will produce (see CheckOverlayRelease and SubmitFlutterView); it may be
  // null.
  static std::shared_ptr<OHOSExternalViewEmbedder> Create(
      const std::shared_ptr<OHOSContext>& ohos_context,
      const std::shared_ptr<PlatformViewOHOSNapi>& napi_facade,
      const std::shared_ptr<OhosSurfaceFactory>& surface_factory,
      const TaskRunners& task_runners,
      const FrameRequester& request_frame = nullptr);

  ~OHOSExternalViewEmbedder() override;

  void PrerollCompositeEmbeddedView(
      int64_t view_id,
      std::unique_ptr<flutter::EmbeddedViewParams> params) override;

  DlCanvas* CompositeEmbeddedView(int64_t view_id) override;

  void SubmitFlutterView(
      int64_t flutter_view_id,
      GrDirectContext* context,
      const std::shared_ptr<impeller::AiksContext>& aiks_context,
      std::unique_ptr<SurfaceFrame> frame) override;

  PostPrerollResult PostPrerollAction(
      const fml::RefPtr<fml::RasterThreadMerger>& raster_thread_merger)
      override;

  DlCanvas* GetRootCanvas() override;

  void BeginFrame(GrDirectContext* context,
                  const fml::RefPtr<fml::RasterThreadMerger>&
                      raster_thread_merger) override;

  void PrepareFlutterView(DlISize frame_size,
                          double device_pixel_ratio) override;

  void CancelFrame() override;

  void EndFrame(bool should_resubmit_frame,
                const fml::RefPtr<fml::RasterThreadMerger>&
                    raster_thread_merger) override;

  bool SupportsDynamicThreadMerging() override;

  void Teardown() override;

  // Registers/updates the overlay XComponent's native window. Called from the
  // NAPI layer once ArkUI has created the overlay surface. Passing nullptr
  // clears it (overlay disabled -> graceful degrade to no-overlay).
  void SetOverlayWindow(fml::RefPtr<OHOSNativeWindow> overlay_window);

  // Clears the registered overlay window and destroys the cached overlay
  // surfaces — everything that touches the overlay native window. Intended to
  // run on the raster thread (and be synchronously waited for by the caller)
  // when the overlay XComponent is being destroyed, so that the underlying
  // OHNativeWindow can be unreferenced right after without racing in-flight
  // raster uses.
  void TearDownOverlayWindow();

  // Destroys the cached overlay GPU surfaces but KEEPS the registered overlay
  // window. Used by the background reclaim when the main surface releases its
  // onscreen resources, so the overlay's fullscreen buffers go with it. Must
  // run on the raster thread, after the main surface's TeardownOnScreenContext
  // (which clears the GL context the overlay EGL surface may still hold).
  // Unlike TearDownOverlayWindow, the next overlay frame recreates the surface
  // on demand through EnsureOverlaySurface. View teardown does not need this
  // call: the rasterizer's TeardownExternalViewEmbedder already invokes
  // Teardown(), which destroys the overlay surfaces.
  // A clear is owed afterwards whenever the overlay held content: the first
  // frame back recreates the surface and clears the frame the system still
  // shows. An empty overlay's XComponent is let go instead (see the
  // definition).
  void ReleaseOverlaySurfaceForReclaim();

  // Overlay regions still have to be drawn: a frame had them but
  // no overlay surface, or painted them onto a frame the backend did not
  // take, or drew them onto an overlay XComponent that is on its way off the
  // tree (see ReleaseOverlaySurfaceOffTree), and nothing has made that good
  // since. The platform view schedules the frame that draws them once a
  // window is registered. Safe to call from any thread.
  bool OverlayContentPending() const { return overlay_content_pending_.load(); }

  // Whether the overlay XComponent is to be put back on the tree once it has
  // left it. Set when the released overlay's XComponent is taken off the
  // tree; taken, and cleared, by the platform view once that XComponent is
  // gone. Safe to call from any thread.
  bool TakeOverlayXComponentReturn() {
    return overlay_xcomponent_return_.exchange(false);
  }

  // Asks for a fresh overlay XComponent to be put back on the tree, for the
  // platform view to call once TakeOverlayXComponentReturn() was taken and
  // the old one is gone. The first request is a task posted to the platform
  // thread, not a call made in place (see the definition). The request is
  // confirmed: unless a window is registered again (see SetOverlayWindow), it
  // is repeated, a bounded number of times. Platform thread only.
  void RequestOverlayXComponent();

  // Gets the on-screen rect of a platform view, taking the mutator stack into
  // account, in physical pixels relative to the Flutter view.
  static DlRect GetViewRect(
      int64_t view_id,
      const std::unordered_map<int64_t, EmbeddedViewParams>& view_params);

  struct FoldedMutators {
    DlMatrix final_matrix;
    std::vector<DlRect> clip_rects;
    std::vector<DlRect> clip_rrect_bounds;
    std::vector<float> clip_rrect_radii;
    std::vector<DlRect> clip_path_bounds;
    std::vector<std::vector<double>> clip_path_commands;
    float opacity = 1.0f;
  };
  static FoldedMutators FoldMutatorsToFinal(const EmbeddedViewParams& params);

 private:
  const std::shared_ptr<OHOSContext> ohos_context_;

  // Allows to call methods in ArkTS via NAPI.
  const std::shared_ptr<PlatformViewOHOSNapi> napi_facade_;

  // Allows to create GPU surfaces for the overlay layer.
  const std::shared_ptr<OhosSurfaceFactory> surface_factory_;

  const TaskRunners task_runners_;
  std::mutex overlay_mutex_;
  fml::RefPtr<OHOSNativeWindow> overlay_window_;
  std::atomic_bool overlay_window_dirty_{false};
  fml::RefPtr<OHOSNativeWindow> applied_overlay_window_;
  std::unique_ptr<OHOSSurface> overlay_ohos_surface_;
  std::unique_ptr<Surface> overlay_gpu_surface_;
  bool overlay_had_content_last_frame_ = false;
  // The latest clear was not taken by the backend; a later frame retries it.
  // |overlay_clear_rejection_logged_| holds the warning down to one per such
  // episode.
  bool overlay_clear_rejected_ = false;
  bool overlay_clear_rejection_logged_ = false;
  // Set while overlay regions are being dropped due to a missing overlay
  // surface; used to log the warning once per drop window instead of per
  // frame.
  bool overlay_drop_logged_ = false;

  // Set while a periodic overlay release check is pending, so that there is
  // never more than one chain of them.
  bool overlay_release_check_armed_ = false;

  std::atomic_bool overlay_content_pending_{false};

  std::atomic_bool overlay_xcomponent_return_{false};

  std::atomic_bool overlay_window_expected_{false};

  const FrameRequester request_frame_;

  static constexpr int kOverlayFramesOnNewSurface = 2;

  static constexpr fml::TimeDelta kOverlayReleaseInterval =
      fml::TimeDelta::FromSeconds(2);

  static constexpr fml::TimeDelta kOverlayXComponentCheckDelay =
      fml::TimeDelta::FromMilliseconds(100);
  static constexpr int kOverlayXComponentChecks = 5;

  // When the overlay's content was last cleared. Only read while the overlay
  // surface exists and holds no content; every route into that state stamps
  // it, so a stamp left behind by a destroyed overlay is never consulted.
  // Raster thread only.
  fml::TimePoint overlay_emptied_at_;

  // The size of the root canvas (physical pixels).
  DlISize frame_size_;

  // The device pixel ratio used to size platform view layers.
  double device_pixel_ratio_ = 1.0;

  // The order of composition. Each entry is a unique platform view id.
  std::vector<int64_t> composition_order_;

  // The EmbedderViewSlice keyed by platform view id.
  std::unordered_map<int64_t, std::unique_ptr<EmbedderViewSlice>> slices_;

  // The params (size, position, mutator stack) keyed by platform view id.
  std::unordered_map<int64_t, EmbeddedViewParams> view_params_;

  // Platform views visible in the last frame.
  std::unordered_set<int64_t> views_visible_last_frame_;

  // Use Create(), which also starts the periodic overlay release check.
  OHOSExternalViewEmbedder(
      const std::shared_ptr<OHOSContext>& ohos_context,
      const std::shared_ptr<PlatformViewOHOSNapi>& napi_facade,
      const std::shared_ptr<OhosSurfaceFactory>& surface_factory,
      const TaskRunners& task_runners,
      const FrameRequester& request_frame);

  // Resets per-frame state.
  void Reset();

  // Whether the layer tree in the current frame has platform layers.
  bool FrameHasPlatformLayers();

  // Returns the overlay GPU surface, creating it if it does not exist.
  // |was_created|, when given, is set if it was created in this call. A
  // surface created here is what starts the release check.
  Surface* EnsureOverlaySurface(GrDirectContext* context,
                                bool* was_created = nullptr);

  // Whether an overlay window is registered, i.e. whether the overlay
  // XComponent is on the tree with its surface. Raster thread only.
  bool OverlayWindowIsRegistered();

  // Submits |overlay_frame| and reports whether the producer side accepted
  // it: the raw result of the presentation where the backend reports one,
  // Submit()'s own result anywhere else.
  bool SubmitOverlayFrame(SurfaceFrame& overlay_frame);

  // What became of the transparent clear that an emptied overlay needs.
  enum class OverlayClearOutcome {
    // Nothing was accepted: the clear was attempted and the producer side did
    // not take it, or there was no overlay surface to attempt it with. This
    // is also the value before any attempt.
    kRejected,
    kAccepted,
  };

  // Acquires up to |frame_count| frames of |overlay_surface|, clears each to
  // transparent, has |draw| paint onto it when given, and submits it. Reports
  // whether the producer side took at least one of them. Raster thread only.
  OverlayClearOutcome SubmitOverlayClears(
      Surface& overlay_surface,
      int frame_count,
      const std::function<void(DlCanvas*)>& draw);

  // Applies the outcome of the frame just submitted to the overlay content
  // state. |overlay_has_content| tells whether a frame of the overlay reached
  // the screen, not merely computed or painted onto a frame the backend did
  // not take: regions that were dropped leave the state as it was.
  // |clear_outcome| only matters when the overlay had content and this frame
  // got none onto the screen; the content mark then only goes once the clear
  // was accepted, whatever the backend. Raster thread only.
  void UpdateOverlayContentState(bool overlay_has_content,
                                 OverlayClearOutcome clear_outcome);

  // Posts the next overlay release check to the raster thread, unless one is
  // pending already. The checks only run while an overlay surface exists: they
  // start with each surface created and, once one ran, it posts its successor
  // for as long as the surface is still there.
  void ScheduleOverlayReleaseCheck();

  // One run of that check, on the raster thread between two frames. Releases
  // the overlay once it has shown nothing but its transparent clear for
  // |kOverlayReleaseInterval|; any other state keeps the overlay, to be
  // looked at again by the next check. Without an overlay surface there is
  // nothing to release, and no next check. A clear that the backend did not
  // take is retried by the frame that follows, so one is requested here when
  // the page shows nothing new and produces no frame of its own.
  void CheckOverlayRelease();

  // Has the frame requester given to Create() schedule a frame on the
  // platform task runner. Raster thread only.
  void RequestOverlayFrame();

  // Destroys the overlay surface and has the overlay XComponent leave the
  // tree, which is what makes the system let go of the frame the surface
  // showed last. A fresh XComponent is put back once the old one is gone (see
  // PlatformViewOHOS::ClearHybridCompositionOverlayWindowSync). Raster thread
  // only.
  void ReleaseOverlaySurfaceOffTree();

  // Posts the next confirmation of a request for the overlay XComponent to
  // the platform thread, |checks_left| more times including that one.
  void ScheduleOverlayXComponentCheck(int checks_left);

  // One run of that confirmation, on the platform thread: nothing to do once
  // a window is registered again, otherwise the request is repeated.
  void CheckOverlayXComponent(int checks_left);

  // Destroys the overlay GPU surface and resets the overlay state. Raster
  // thread only.
  void DestroyOverlaySurface();

  FML_DISALLOW_COPY_AND_ASSIGN(OHOSExternalViewEmbedder);
};

// ============================================================================
// Multi-window (Windowing) embedder — one of two runtime-selected
// embedders (see PlatformViewOHOS::CreateExternalViewEmbedder).
// ============================================================================

// The always-valid root surface installed as the rasterizer's implicit
// surface. It only satisfies the stock rasterizer's root-surface contract
// (shared GPU context): AcquireFrame returns a token frame whose canvas
// is never the raster canvas (see Rasterizer::DrawToSurfaceUnsafe) and
// whose submit is a no-op.
class OhosEmbedderRootSurface : public Surface {
 public:
  explicit OhosEmbedderRootSurface(
      std::shared_ptr<impeller::Context> impeller_context);

  ~OhosEmbedderRootSurface() override = default;

  // |Surface|
  bool IsValid() override { return true; }

  // |Surface|
  std::unique_ptr<SurfaceFrame> AcquireFrame(const DlISize& size) override;

  // |Surface| (this backend does not support root surface transformations.)
  DlMatrix GetRootTransformation() const override { return {}; }

  // |Surface| (Impeller != Skia.)
  GrDirectContext* GetContext() override { return nullptr; }

  // |Surface|
  // Lazily created over the shared impeller context; per-view frames carry
  // their own contexts and never render through this one.
  std::shared_ptr<impeller::AiksContext> GetAiksContext() const override;

  // |Surface| (mirror GPUSurfaceVulkanImpeller: no raster cache on this
  // path.)
  bool EnableRasterCache() const override { return false; }

 private:
  std::shared_ptr<impeller::Context> impeller_context_;
  mutable std::shared_ptr<impeller::AiksContext> aiks_context_;
};

// OHOS multi-window ExternalViewEmbedder: owns one on-screen surface per
// window (including the implicit view's main window) and presents each view
// to its own window.
//
// The rasterizer records each view's layer tree onto the GetRootCanvas()
// DisplayListBuilder; SubmitFlutterView replays it onto that view's
// swapchain frame — one display-list indirection, not a new GPU pipeline.
//
// PrepareFlutterView receives frame size and DPR, but the view id only at
// SubmitFlutterView, so per-view recording state lives between the two
// calls.
//
// Threading: every override and the surface registry run on the raster task
// runner only.
class OHOSWindowingViewEmbedder : public ExternalViewEmbedder {
 public:
  // Notified on the RASTER thread whenever a sized-to-content view's frame
  // size (= the Dart content size) changes; the receiver must hop threads
  // itself. win32 parity: FlutterWindowsView::OnFrameGenerated ->
  // sizing_delegate_->DidUpdateViewSize (flutter_windows_view.cc:174).
  using DidUpdateViewSizeCallback =
      std::function<void(int64_t view_id, double width, double height)>;

  explicit OHOSWindowingViewEmbedder(
      DidUpdateViewSizeCallback on_did_update_view_size = nullptr);

  ~OHOSWindowingViewEmbedder() override;

  // Registers the on-screen render surface for a view; a null surface
  // unregisters. Raster task runner only.
  void RegisterViewSurface(int64_t view_id, std::unique_ptr<Surface> surface);

  // Unregisters (and destroys) a view's surface. Raster task runner only;
  // must happen before the owning OHOSSurface is torn down.
  void UnregisterViewSurface(int64_t view_id);

  // Marks a view as sized-to-content (tooltip; win32 is_sized_to_content
  // parity): its per-frame content-size changes fire the ctor callback.
  // Raster task runner only; call BEFORE RegisterViewSurface so the first
  // frame's size is reported.
  void SetViewSizedToContent(int64_t view_id, bool sized_to_content);

  // |ExternalViewEmbedder|
  // The engine is discarding this view; drop its surface too.
  void CollectView(int64_t view_id) override;

  // |ExternalViewEmbedder|
  DlCanvas* GetRootCanvas() override;

  // |ExternalViewEmbedder|
  void CancelFrame() override;

  // |ExternalViewEmbedder|
  void BeginFrame(GrDirectContext* context,
                  const fml::RefPtr<fml::RasterThreadMerger>&
                      raster_thread_merger) override;

  // |ExternalViewEmbedder|
  // OHOS windows are pure Flutter content; no embedded platform views.
  void PrerollCompositeEmbeddedView(
      int64_t platform_view_id,
      std::unique_ptr<EmbeddedViewParams> params) override {}

  // |ExternalViewEmbedder|
  DlCanvas* CompositeEmbeddedView(int64_t platform_view_id) override {
    return nullptr;
  }

  // |ExternalViewEmbedder|
  void PrepareFlutterView(DlISize frame_size,
                          double device_pixel_ratio) override;

  // |ExternalViewEmbedder|
  void SubmitFlutterView(
      int64_t flutter_view_id,
      GrDirectContext* context,
      const std::shared_ptr<impeller::AiksContext>& aiks_context,
      std::unique_ptr<SurfaceFrame> frame) override;

  // |ExternalViewEmbedder|
  void EndFrame(bool should_resubmit_frame,
                const fml::RefPtr<fml::RasterThreadMerger>&
                    raster_thread_merger) override;

  // |ExternalViewEmbedder|
  void Teardown() override;

 private:
  // Per-view on-screen surfaces keyed by view id.
  std::unordered_map<int64_t, std::unique_ptr<Surface>> view_surfaces_;

  // Sized-to-content bookkeeping (win32 sizing_delegate parity): which views
  // report content-size changes, and the last size reported per view (the
  // change filter — win32 dedups in HostWindowTooltip::DidUpdateViewSize;
  // keeping a copy here avoids crossing threads on unchanged frames).
  DidUpdateViewSizeCallback on_did_update_view_size_;
  std::unordered_set<int64_t> sized_to_content_views_;
  std::unordered_map<int64_t, std::pair<double, double>>
      last_reported_frame_size_;

  // Per-view recording state; reset in BeginFrame/EndFrame/CancelFrame.
  std::unique_ptr<DisplayListBuilder> pending_builder_;
  DlISize pending_size_ = {0, 0};
};

}  // namespace flutter

#endif  // FLUTTER_SHELL_PLATFORM_OHOS_EXTERNAL_VIEW_EMBEDDER_EXTERNAL_VIEW_EMBEDDER_H_