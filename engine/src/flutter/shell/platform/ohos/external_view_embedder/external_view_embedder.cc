/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

#include "flutter/shell/platform/ohos/external_view_embedder/external_view_embedder.h"

#include <algorithm>
#include <optional>
#include <utility>

#include "flutter/display_list/dl_color.h"
#include "flutter/display_list/geometry/dl_path.h"
#include "flutter/flow/view_slicer.h"
#include "flutter/fml/logging.h"
#include "flutter/fml/make_copyable.h"
#include "flutter/fml/time/time_point.h"
#include "flutter/fml/trace_event.h"
#include "flutter/impeller/display_list/aiks_context.h"
#include "flutter/impeller/geometry/path_source.h"  // PathTransformer
#include "flutter/impeller/geometry/round_superellipse.h"  // RoundSuperellipsePathSource
#include "flutter/impeller/typographer/backends/skia/typographer_context_skia.h"

namespace flutter {
namespace {
// kClipPath 的 path verb 编码,C++/ArkTS 双端共享协议。
// 每个 verb 后跟若干浮点参数(点坐标),参数个数见注释。
// 修改任一编码必须同步修改 ArkTS 端 PlatformViewsControllerHybrid 的 PathVerb。
constexpr int PATH_VERB_CLOSE = 0;  // 0 args
constexpr int PATH_VERB_MOVE = 1;   // 2 args: x, y
constexpr int PATH_VERB_LINE = 2;   // 2 args: x, y
constexpr int PATH_VERB_QUAD = 3;   // 4 args: cpx, cpy, x, y
constexpr int PATH_VERB_CUBIC = 4;  // 6 args: cp1x, cp1y, cp2x, cp2y, x, y

// 4x4 列主序矩阵 DlMatrix::m[16] 的语义化索引,用于日志/解析。
// m[0]=scaleX m[5]=scaleY m[12]=translateX m[13]=translateY。
constexpr int MATRIX_ENTRY_COUNT = 16;

// Flat double-array layout of OnDisplayMutatorsHybrid, a protocol shared by
// C++ and ArkTS.
// Changing any offset here has to be mirrored in
// PlatformViewsControllerHybrid.onDisplayMutatorsHybrid on the ArkTS side.
//   [0]                      opacity
//   [1..1+MATRIX_ENTRY_COUNT) final_matrix m[0..15]
//   [next]                   clipRectsCount
//   [next, 4 each]           clipRects: x, y, w, h
//   [next]                   clipRRectCount
//   [next, 4 each]           clipRRect bounds: x, y, w, h
//   [next, 1 each]           clipRRect radii
//   [next]                   clipPathCount
//   [next, 5 each]           clipPath: bounds(4) + cmdLen(1)
//   [next, var]              clipPath commands (verb + args)
constexpr int RECT_FIELD_COUNT = 4;         // x, y, w, h
constexpr int PATH_HEADER_FIELD_COUNT = 5;  // bounds(4) + cmdLen(1)
constexpr int PATH_COMMAND_RESERVE_FACTOR =
    16;  // Upper estimate of the command count per path

/// 接收 DlPath 的 verb 回调,把每个 point 经矩阵变换后累积成数值序列
/// (verb + 浮点参数)。用于把 kClipPath 的实际几何序列化下发到 ArkTS。
struct PathCommandsCollector : public impeller::PathReceiver {
  std::vector<double> commands;
  // Endpoint of the most recent verb; ConicTo needs it as the implicit
  // start point for degree-elevation to cubic.
  impeller::Point last_point_{};

  void MoveTo(const impeller::Point& p, bool /*will_be_closed*/) override {
    commands.push_back(PATH_VERB_MOVE);
    commands.push_back(p.x);
    commands.push_back(p.y);
    last_point_ = p;
  }
  void LineTo(const impeller::Point& p) override {
    commands.push_back(PATH_VERB_LINE);
    commands.push_back(p.x);
    commands.push_back(p.y);
    last_point_ = p;
  }
  void QuadTo(const impeller::Point& cp, const impeller::Point& p) override {
    commands.push_back(PATH_VERB_QUAD);
    commands.push_back(cp.x);
    commands.push_back(cp.y);
    commands.push_back(p.x);
    commands.push_back(p.y);
    last_point_ = p;
  }
  bool ConicTo(const impeller::Point& cp,
               const impeller::Point& p,
               impeller::Scalar weight) override {
    // ArkUI Path 不支持 Conic(有理二次贝塞尔)。
    // 度提升为 Cubic: Q1=(P0+2w·Cp)/(1+2w), Q2=(2w·Cp+P)/(1+2w),
    // 然后丢弃接近 1 的有理三次权重。误差从 QuadTo 的 ~6% 降至 ~2%
    // (90° 弧, weight≈0.707)。ArkTS 侧已支持 PATH_VERB_CUBIC。
    float denom = 1.0f + 2.0f * weight;
    float s = 2.0f * weight / denom;  // control-point blend factor
    float t = 1.0f / denom;           // endpoint blend factor
    impeller::Point c1 = {last_point_.x * t + cp.x * s,
                          last_point_.y * t + cp.y * s};
    impeller::Point c2 = {cp.x * s + p.x * t, cp.y * s + p.y * t};
    CubicTo(c1, c2, p);  // updates last_point_
    return true;
  }
  void CubicTo(const impeller::Point& cp1,
               const impeller::Point& cp2,
               const impeller::Point& p) override {
    commands.push_back(PATH_VERB_CUBIC);
    commands.push_back(cp1.x);
    commands.push_back(cp1.y);
    commands.push_back(cp2.x);
    commands.push_back(cp2.y);
    commands.push_back(p.x);
    commands.push_back(p.y);
    last_point_ = p;
  }
  void Close() override { commands.push_back(PATH_VERB_CLOSE); }
};

/// Check whether a 2D affine matrix's linear part is diagonal (no rotation or
/// shear). Scale and translate matrices are diagonal; rotation composites like
/// T(c)·R(θ)·T(−c) are not (their off-diagonal elements are ±sinθ).
///
/// Used to decide whether a kTransform mutator should be accumulated into
/// |clip_path_root| — the "rotation-free" transform used for kClipPath/kClipRSE
/// geometry serialization.  By excluding rotation-bearing mutators, the path
/// coordinates stay in the node's local (unrotated) space, and ArkTS .rotate()
/// is the sole source of on-screen rotation — preventing the double-rotation
/// deformation (§28).
bool IsDiagonal2D(const DlMatrix& m) {
  // Column-major: off-diagonal 2D elements are m[1] (row 1, col 0)
  // and m[4] (row 0, col 1).
  return std::abs(m.m[1]) < 1e-6f && std::abs(m.m[4]) < 1e-6f;
}
}  // namespace

std::shared_ptr<OHOSExternalViewEmbedder> OHOSExternalViewEmbedder::Create(
    const std::shared_ptr<OHOSContext>& ohos_context,
    const std::shared_ptr<PlatformViewOHOSNapi>& napi_facade,
    const std::shared_ptr<OhosSurfaceFactory>& surface_factory,
    const TaskRunners& task_runners,
    const FrameRequester& request_frame) {
  // Not make_shared: the constructor is private, and this expression is the
  // one place allowed to call it.
  auto embedder = std::shared_ptr<OHOSExternalViewEmbedder>(
      new OHOSExternalViewEmbedder(ohos_context, napi_facade, surface_factory,
                                   task_runners, request_frame));
  return embedder;
}

OHOSExternalViewEmbedder::OHOSExternalViewEmbedder(
    const std::shared_ptr<OHOSContext>& ohos_context,
    const std::shared_ptr<PlatformViewOHOSNapi>& napi_facade,
    const std::shared_ptr<OhosSurfaceFactory>& surface_factory,
    const TaskRunners& task_runners,
    const FrameRequester& request_frame)
    : ExternalViewEmbedder(),
      ohos_context_(ohos_context),
      napi_facade_(napi_facade),
      surface_factory_(surface_factory),
      task_runners_(task_runners),
      request_frame_(request_frame) {}

OHOSExternalViewEmbedder::~OHOSExternalViewEmbedder() = default;

void OHOSExternalViewEmbedder::PrerollCompositeEmbeddedView(
    int64_t view_id,
    std::unique_ptr<EmbeddedViewParams> params) {
  // 为平台视图创建一个独立的绘制切片（slice）
  DlRect view_bounds = DlRect::MakeSize(frame_size_);
  std::unique_ptr<EmbedderViewSlice> view =
      std::make_unique<DisplayListEmbedderViewSlice>(view_bounds);
  slices_.insert_or_assign(view_id, std::move(view));
  // 记录合成顺序（Z 序）
  composition_order_.push_back(view_id);
  // 缓存视图参数（尺寸、位置、mutator 栈），仅变化时更新
  if (view_params_.count(view_id) == 1 &&
      view_params_.at(view_id) == *params.get()) {
    return;
  }
  view_params_.insert_or_assign(view_id, EmbeddedViewParams(*params.get()));
}

DlCanvas* OHOSExternalViewEmbedder::CompositeEmbeddedView(int64_t view_id) {
  if (slices_.count(view_id) == 1) {
    return slices_.at(view_id)->canvas();
  }
  return nullptr;
}

DlRect OHOSExternalViewEmbedder::GetViewRect(
    int64_t view_id,
    const std::unordered_map<int64_t, EmbeddedViewParams>& view_params) {
  const EmbeddedViewParams& params = view_params.at(view_id);
  return params.finalBoundingRect();
}

OHOSExternalViewEmbedder::FoldedMutators
OHOSExternalViewEmbedder::FoldMutatorsToFinal(
    const EmbeddedViewParams& params) {
  FoldedMutators out;
  DlMatrix root_transform;
  // clip_path_root: 只累积对角 2D(无旋转/剪切)的 kTransform。
  // 用于 kClipPath/kClipRSE 的 path 几何序列化——确保 path 坐标不含旋转分量,
  // 旋转仅由 ArkTS .rotate(angleDeg) 施加一次,避免双重旋转导致多边形变形(§28)。
  DlMatrix clip_path_root;
  // In the layer tree, every layer above the platform view (TransformLayer,
  // OpacityLayer, ClipRectLayer) stacks a mutator onto it. The mutators form
  // a stack (MutatorsStack), ordered from the bottom up.
  const MutatorsStack& stack = params.mutatorsStack();
  for (auto it = stack.Begin(); it != stack.End(); ++it) {
    const std::shared_ptr<Mutator>& mutator = *it;
    switch (mutator->GetType()) {
      case MutatorType::kTransform: {
        const DlMatrix& m = mutator->GetMatrix();
        root_transform = root_transform * m;
        // 只累积无旋转的变换(scale/translate,如栈底 dpr)到 clip_path_root。
        // 旋转复合(如 T(c)·R(θ)·T(−c))的 2×2 部分非对角 → 跳过。
        bool diagonal = IsDiagonal2D(m);
        if (diagonal) {
          clip_path_root = clip_path_root * m;
        }
        break;
      }
      case MutatorType::kOpacity: {
        out.opacity *= std::clamp(mutator->GetAlphaFloat(), 0.0f, 1.0f);
        break;
      }
      case MutatorType::kClipRect: {
        const DlRect& raw = mutator->GetRect();
        // 用 root_transform（含栈底 dpr + 全部 kTransform）折叠成最终 px，
        // 保证每个 clip 都带 dpr——修复 reset 丢 dpr 导致"半屏"裁剪的根因。
        DlRect transformed = raw.TransformBounds(root_transform);
        out.clip_rects.push_back(transformed);
        break;
      }
      case MutatorType::kClipRRect: {
        const DlRoundRect& rrect = mutator->GetRRect();
        // Folded into final px with root_transform (which holds the dpr at
        // the bottom of the stack and every kTransform; clips do not clear
        // it), as for kClipRect. That fixes the root cause of the old
        // algorithm, which used for each clip only the transform outside
        // it and reset on every clip, and so lost the dpr with several
        // clips in a row. The radii do not go through TransformBounds (see
        // the coordinate-space rule: rrect.GetRadii() returns layer-tree
        // points/vp), so they never lost the dpr and need no change.
        out.clip_rrect_bounds.push_back(
            rrect.GetBounds().TransformBounds(root_transform));
        // Store the corner radius (top_left.x; all 4 corners are equal
        // in the common case; otherwise degrades to the top-left corner).
        out.clip_rrect_radii.push_back(rrect.GetRadii().top_left.width);
        break;
      }
      case MutatorType::kClipRSE: {
        // Take the ellipse (squircle) geometry out of the mutator and wrap
        // it in a Path source that Dispatch can walk, so that the curve
        // outline is serialized into a Path exactly, for the ArkTS side to
        // rebuild the ArkUI Path.
        const DlRoundSuperellipse& rse = mutator->GetRSE();
        impeller::RoundSuperellipsePathSource source(rse);
        // Rotation taken out: clip_path_root holds only scale/translate (the
        // dpr and the like), no rotation. The rotation is applied once by
        // ArkTS .rotate(); pre-rotating the path as well would rotate twice
        // and distort the shape (§28).
        out.clip_path_bounds.push_back(
            rse.GetBounds().TransformBounds(clip_path_root));
        PathCommandsCollector collector;
        impeller::PathTransformer transformer(collector, clip_path_root);
        source.Dispatch(transformer);
        out.clip_path_commands.push_back(std::move(collector.commands));
        break;
      }
      case MutatorType::kClipPath: {
        const DlPath& path = mutator->GetPath();
        // Serialize the actual path geometry: collect it into the numeric
        // sequence of verbs and arguments, from which the ArkTS side rebuilds
        // the ArkUI Path commands (any shape: triangles, polygons, ...).
        // Rotation taken out: clip_path_root holds only diagonal transforms
        // (scale/translate), no rotation. The rotation is applied once by
        // ArkTS .rotate(angleDeg); pre-rotating the path as well would make
        // ArkTS .rotate() rotate a second time, the clip and the content
        // would differ in angle and the polygon would be distorted (§28).
        // clip_path_root is not reset (same as root_transform), so that
        // several clips in a row keep the dpr.
        out.clip_path_bounds.push_back(
            path.GetBounds().TransformBounds(clip_path_root));
        PathCommandsCollector collector;
        impeller::PathTransformer transformer(collector, clip_path_root);
        path.Dispatch(transformer);
        out.clip_path_commands.push_back(std::move(collector.commands));
        break;
      }
      default: {
        break;
      }
    }
  }

  out.final_matrix = params.transformMatrix();
  out.opacity = std::clamp(out.opacity, 0.0f, 1.0f);
  return out;
}

bool OHOSExternalViewEmbedder::FrameHasPlatformLayers() {
  return !composition_order_.empty();
}

bool OHOSExternalViewEmbedder::OverlayWindowIsRegistered() {
  std::lock_guard<std::mutex> lock(overlay_mutex_);
  return static_cast<bool>(overlay_window_);
}

Surface* OHOSExternalViewEmbedder::EnsureOverlaySurface(
    GrDirectContext* context,
    bool* was_created) {
  fml::RefPtr<OHOSNativeWindow> target;
  {
    std::lock_guard<std::mutex> lock(overlay_mutex_);
    target = overlay_window_;
  }

  if (!target) {
    return nullptr;
  }

  if (overlay_window_dirty_.exchange(false) ||
      target != applied_overlay_window_) {
    overlay_gpu_surface_.reset();
    overlay_ohos_surface_.reset();
    applied_overlay_window_ = target;
  }

  if (overlay_gpu_surface_) {
    return overlay_gpu_surface_.get();
  }

  overlay_ohos_surface_ = surface_factory_->CreateSurface();
  if (overlay_ohos_surface_) {
    // Has to precede SetDisplayWindow, which creates the swapchain. Backends
    // that cannot apply it, such as GL, ignore it.
    overlay_ohos_surface_->EnableHcppImageCount();
  }
  if (!overlay_ohos_surface_ ||
      !overlay_ohos_surface_->SetDisplayWindow(applied_overlay_window_)) {
    FML_LOG(ERROR) << "HCPP: failed to bind overlay native window.";
    overlay_ohos_surface_.reset();
    return nullptr;
  }
  // Wraps the OHOS native window (OHNativeWindow) in a Surface the engine
  // can draw into.
  overlay_gpu_surface_ = overlay_ohos_surface_->CreateGPUSurface(context);
  FML_LOG(INFO) << "HCPP embedder: overlay surface created="
                << (overlay_gpu_surface_ != nullptr);
  // The release check runs for as long as an overlay surface exists: its
  // chain starts with each one created here.
  if (overlay_gpu_surface_) {
    ScheduleOverlayReleaseCheck();
  }
  if (was_created != nullptr) {
    *was_created = true;
  }
  return overlay_gpu_surface_.get();
}

void OHOSExternalViewEmbedder::SubmitFlutterView(
    int64_t flutter_view_id,
    GrDirectContext* context,
    const std::shared_ptr<impeller::AiksContext>& aiks_context,
    std::unique_ptr<SurfaceFrame> frame) {
  if (!FrameHasPlatformLayers()) {
    frame->Submit();
    if (overlay_had_content_last_frame_) {
      bool overlay_surface_created = false;
      Surface* overlay_surface =
          EnsureOverlaySurface(context, &overlay_surface_created);
      if (overlay_surface != nullptr) {
        const int frame_count =
            overlay_surface_created ? kOverlayFramesOnNewSurface : 1;
        UpdateOverlayContentState(
            false, SubmitOverlayClears(*overlay_surface, frame_count, nullptr));
      }
    }
    overlay_content_pending_.store(false);
    task_runners_.GetPlatformTaskRunner()->PostTask(fml::MakeCopyable(
        [napi_facade = napi_facade_,
         views_visible_last_frame = views_visible_last_frame_]() {
          for (int64_t view_id : views_visible_last_frame) {
            napi_facade->HidePlatformViewHybrid(view_id);
          }
          napi_facade->OnEndFrameHybrid();
        }));
    views_visible_last_frame_.clear();
    return;
  }

  std::unordered_map<int64_t, DlRect> view_rects;
  for (int64_t platform_id : composition_order_) {
    view_rects[platform_id] = GetViewRect(platform_id, view_params_);
  }

  // 每个 PV 各自从自己的 stack 算各自的可见区
  for (auto& kv : view_rects) {
    const auto& params = view_params_.at(kv.first);
    const MutatorsStack& stack = params.mutatorsStack();
    DlMatrix accumulator;
    bool has_viewport_clip = false;
    DlRect viewport_clip;
    for (auto it = stack.Begin(); it != stack.End(); ++it) {
      if ((*it)->GetType() == MutatorType::kTransform) {
        accumulator = accumulator * (*it)->GetMatrix();
      } else if ((*it)->GetType() == MutatorType::kClipRect) {
        DlRect cr = (*it)->GetRect().TransformBounds(accumulator);
        viewport_clip =
            has_viewport_clip ? viewport_clip.IntersectionOrEmpty(cr) : cr;
        has_viewport_clip = true;
      }
    }
    if (has_viewport_clip) {
      kv.second = kv.second.IntersectionOrEmpty(viewport_clip);
    }
  }

  // Clip the background canvas ("punch holes") and compute the overlay regions.
  std::unordered_map<int64_t, DlRect> overlay_layers =
      SliceViews(frame->Canvas(), composition_order_, slices_, view_rects);

  // GL submits the main frame here, before the overlay surface is created or
  // acquired. The two surfaces share one EGL context, and a GL frame's Submit
  // presents the surface that its AcquireFrame made current, without making it
  // current again. Once the overlay's frames were acquired and submitted, the
  // overlay EGL surface is the current one, and the main frame presented after
  // them fails with EGL_BAD_SURFACE. The order is GL's alone: the other
  // backends have no current surface and keep the original one, the overlay
  // first and the main frame last.
  const bool submit_main_frame_before_overlay =
      ohos_context_ != nullptr &&
      ohos_context_->RenderingApi() == OHOSRenderingAPI::kOpenGLES;
  if (submit_main_frame_before_overlay) {
    frame->Submit();
  }

  bool overlay_has_content = false;
  const bool overlay_has_content_this_frame = !overlay_layers.empty();
  const bool need_clear =
      overlay_has_content_this_frame || overlay_had_content_last_frame_;
  bool overlay_surface_created = false;
  Surface* overlay_surface =
      need_clear ? EnsureOverlaySurface(context, &overlay_surface_created)
                 : nullptr;
  if (overlay_surface == nullptr && !overlay_layers.empty()) {
    // Background holes were punched above, so the Flutter content that
    // belongs above the platform view(s) is silently lost until the overlay
    // surface arrives. That is the norm for a frame or two after the overlay
    // was released and its XComponent is being replaced, so this is a warning
    // and logged once per drop window, not per frame.
    const bool first_dropped_frame = !overlay_drop_logged_;
    if (first_dropped_frame) {
      overlay_drop_logged_ = true;
      FML_LOG(WARNING) << "HCPP overlay surface unavailable; dropping "
                       << overlay_layers.size()
                       << " overlay region(s) above platform view(s).";
    }

    // What matters below is whether the pending mark was still clear: the
    // window's registration may have read it in exactly that state.
    const bool mark_was_clear = !overlay_content_pending_.exchange(true);
    if (!OverlayWindowIsRegistered()) {
      task_runners_.GetPlatformTaskRunner()->PostTask(
          [napi_facade = napi_facade_]() {
            napi_facade->ShowOverlaySurfaceHybrid();
          });
    } else if (mark_was_clear) {
      RequestOverlayFrame();
    }
  } else {
    overlay_drop_logged_ = false;
  }

  OverlayClearOutcome clear_outcome = OverlayClearOutcome::kRejected;
  if (overlay_surface != nullptr && need_clear) {
    const int frame_count =
        overlay_surface_created ? kOverlayFramesOnNewSurface : 1;
    // The lambda is used within this call only, so capturing |this| is safe.
    clear_outcome = SubmitOverlayClears(
        *overlay_surface, frame_count,
        [this, &overlay_layers, &view_rects,
         &overlay_has_content](DlCanvas* overlay_canvas) {
          for (size_t i = 0; i < composition_order_.size(); i++) {
            int64_t view_id = composition_order_[i];
            auto overlay = overlay_layers.find(view_id);
            if (overlay == overlay_layers.end()) {
              continue;
            }

            int restore_count = overlay_canvas->GetSaveCount();
            overlay_canvas->Save();
            overlay_canvas->ClipRect(overlay->second);

            for (size_t j = i + 1; j < composition_order_.size(); j++) {
              DlRect view_rect = view_rects[composition_order_[j]];
              overlay_canvas->ClipRect(view_rect, DlClipOp::kDifference);
            }

            slices_.at(view_id)->render_into(overlay_canvas);
            overlay_canvas->RestoreToCount(restore_count);
            overlay_has_content = true;
          }
        });
  }

  // Track whether the overlay regions were actually RENDERED this frame (vs
  // merely computed). When the overlay surface is unavailable the regions
  // were dropped, so their touch Block rects must not be published either —
  // a published-but-invisible HitTestMode.Block swallows touches aimed at
  // the native content the user actually sees (finding: overlay rect vs
  // dropped pixels divergence). The same holds for a painted frame that the
  // backend did not take, as the present result says of an out-of-date or
  // lost swapchain: nothing new is on screen either.
  const bool overlay_frame_taken =
      clear_outcome == OverlayClearOutcome::kAccepted;
  const bool overlay_rendered = overlay_has_content && overlay_frame_taken;
  if (overlay_has_content) {
    // What was painted is still to be drawn unless it reached the screen on
    // an XComponent that stays. Content drawn while the released overlay's
    // XComponent is still on the tree is lost with that XComponent:
    // the mark stays, so that the fresh window schedules the frame that draws
    // it again.
    overlay_content_pending_.store(!overlay_frame_taken ||
                                   overlay_xcomponent_return_.load());
  } else if (overlay_layers.empty()) {
    overlay_content_pending_.store(false);
  }

  // Always submit, even for passes that were not painted: the Vulkan
  // AcquireFrame eagerly holds a swapchain image that only Submit returns
  // (see PostPrerollAction note). Skipping the submit leaks it.
  // GL already submitted the main frame above (before the overlay work);
  // Vulkan and other backends (and the null ohos_context_ used by unit-test
  // fakes) keep the original order — MAIN frame LAST, after the overlay
  // frame above.
  if (!submit_main_frame_before_overlay) {
    frame->Submit();
  }

  // What counts is whether a frame of the overlay reached the screen: regions
  // that only were computed, and then dropped, leave the content mark as it
  // was; a painted frame the backend did not take is left to the clear's
  // outcome.
  UpdateOverlayContentState(overlay_rendered, clear_outcome);

  task_runners_.GetPlatformTaskRunner()->PostTask(fml::MakeCopyable(
      [composition_order = composition_order_, view_params = view_params_,
       napi_facade = napi_facade_, device_pixel_ratio = device_pixel_ratio_,
       views_visible_last_frame = views_visible_last_frame_, overlay_rendered,
       overlay_layers = overlay_layers]() mutable -> void {
        for (int64_t view_id : composition_order) {
          DlRect view_rect = GetViewRect(view_id, view_params);
          const EmbeddedViewParams& params = view_params.at(view_id);

          napi_facade->OnDisplayPlatformViewHybrid(
              view_id, view_rect.GetX(), view_rect.GetY(), view_rect.GetWidth(),
              view_rect.GetHeight(),
              params.sizePoints().width * device_pixel_ratio,
              params.sizePoints().height * device_pixel_ratio);

          FoldedMutators folded = FoldMutatorsToFinal(params);
          std::vector<double> data;
          // 头部 = opacity(1) + matrix(16) + clipRectsCount(1) = 18;
          // +2 = clipRRectCount + clipPathCount。
          const size_t kMutatorsHeaderSize =
              1 + MATRIX_ENTRY_COUNT + 1;  // opacity + matrix + clipRectsCount
          data.reserve(
              kMutatorsHeaderSize +
              RECT_FIELD_COUNT * folded.clip_rects.size() +
              RECT_FIELD_COUNT * folded.clip_rrect_bounds.size() +
              folded.clip_rrect_radii.size() + 2 +
              PATH_HEADER_FIELD_COUNT * folded.clip_path_bounds.size() +
              folded.clip_path_commands.size() * PATH_COMMAND_RESERVE_FACTOR);
          data.push_back(folded.opacity);
          for (int i = 0; i < MATRIX_ENTRY_COUNT; ++i) {
            data.push_back(folded.final_matrix.m[i]);
          }
          data.push_back(static_cast<double>(folded.clip_rects.size()));
          for (const DlRect& c : folded.clip_rects) {
            data.push_back(c.GetX());
            data.push_back(c.GetY());
            data.push_back(c.GetWidth());
            data.push_back(c.GetHeight());
          }
          data.push_back(static_cast<double>(folded.clip_rrect_bounds.size()));
          for (const DlRect& c : folded.clip_rrect_bounds) {
            data.push_back(c.GetX());
            data.push_back(c.GetY());
            data.push_back(c.GetWidth());
            data.push_back(c.GetHeight());
          }

          for (float r : folded.clip_rrect_radii) {
            data.push_back(r);
          }
          // clipPath: count + bounds (4 values) + cmdLen + commands
          // (variable length) per path. The bounds are the path's bounding
          // rect in px, for ArkTS to derive pathWidth/pathHeight; a verb is
          // a "path operation code" saying which elementary drawing actions
          // (move to, line to, curve to, close) make up the path, each
          // followed by its point coordinates as arguments. The ArkTS side
          // reads the commands by cmdLen, works out each verb's argument
          // count from its code and rebuilds the SVG commands.
          data.push_back(static_cast<double>(folded.clip_path_bounds.size()));
          for (size_t i = 0; i < folded.clip_path_bounds.size(); ++i) {
            const DlRect& b = folded.clip_path_bounds[i];
            data.push_back(b.GetX());
            data.push_back(b.GetY());
            data.push_back(b.GetWidth());
            data.push_back(b.GetHeight());
            const auto& cmds = folded.clip_path_commands[i];
            data.push_back(static_cast<double>(cmds.size()));
            for (double v : cmds) {
              data.push_back(v);
            }
          }
          napi_facade->OnDisplayMutatorsHybrid(view_id, data);
          views_visible_last_frame.erase(view_id);
        }

        for (int64_t view_id : views_visible_last_frame) {
          napi_facade->HidePlatformViewHybrid(view_id);
        }

        // 下发 SliceViews 算出的全部 overlay rect。仅在 overlay 像素确实渲染
        // 进 overlay surface 时下发：surface 不可用（窗口未注册/被销毁）时本帧
        // 区域已被丢弃，若仍下发，ArkTS 侧会挂出对应 HitTestMode.Block，
        // 在用户实际看到原生内容/破洞的区域吞触摸。丢弃帧不下发 →
        // onEndFrameHybrid flush 空 rects → Block 卸载，触摸直达下层。
        if (overlay_rendered) {
          for (const auto& kv : overlay_layers) {
            const DlRect& r = kv.second;
            napi_facade->OnDisplayOverlayHybrid(kv.first, r.GetX(), r.GetY(),
                                                r.GetWidth(), r.GetHeight());
          }
        }

        napi_facade->OnEndFrameHybrid();
      }));

  views_visible_last_frame_.clear();
  views_visible_last_frame_.insert(composition_order_.begin(),
                                   composition_order_.end());
}

PostPrerollResult OHOSExternalViewEmbedder::PostPrerollAction(
    const fml::RefPtr<fml::RasterThreadMerger>& raster_thread_merger) {
  return PostPrerollResult::kSuccess;
}

DlCanvas* OHOSExternalViewEmbedder::GetRootCanvas() {
  return nullptr;
}

void OHOSExternalViewEmbedder::Reset() {
  composition_order_.clear();
  slices_.clear();
}

// Android's BeginFrame tells Java to reset its per-frame bookkeeping sets
// (the ImageView pool and the platform-view attach difference). OHOS has
// neither consumer: overlay XComponent, permanent DISPLAY nodes, and the
// visibility difference kept by the C++ side itself.
void OHOSExternalViewEmbedder::BeginFrame(
    GrDirectContext* context,
    const fml::RefPtr<fml::RasterThreadMerger>& raster_thread_merger) {}

void OHOSExternalViewEmbedder::PrepareFlutterView(DlISize frame_size,
                                                  double device_pixel_ratio) {
  Reset();

  if (frame_size_ != frame_size) {
    const bool overlay_is_empty =
        !overlay_had_content_last_frame_ &&
        (overlay_ohos_surface_ || overlay_gpu_surface_);
    if (overlay_is_empty) {
      ReleaseOverlaySurfaceOffTree();
      FML_LOG(INFO) << "HCPP embedder: overlay surface released at the "
                       "surface size change";
    } else {
      // DestroyOverlaySurface() clears the mark; a stale frame that holds
      // content still has to be cleared once at the new size.
      const bool stale_frame_holds_overlay_content =
          overlay_had_content_last_frame_;
      DestroyOverlaySurface();
      overlay_had_content_last_frame_ = stale_frame_holds_overlay_content;
    }
  }
  frame_size_ = frame_size;
  device_pixel_ratio_ = device_pixel_ratio;
}

void OHOSExternalViewEmbedder::CancelFrame() {
  Reset();
}

void OHOSExternalViewEmbedder::EndFrame(
    bool should_resubmit_frame,
    const fml::RefPtr<fml::RasterThreadMerger>& raster_thread_merger) {
  std::vector<int64_t> stale_ids;
  for (const auto& kv : view_params_) {
    if (std::find(composition_order_.begin(), composition_order_.end(),
                  kv.first) == composition_order_.end()) {
      stale_ids.push_back(kv.first);
    }
  }
  for (int64_t id : stale_ids) {
    view_params_.erase(id);
  }
}

bool OHOSExternalViewEmbedder::SupportsDynamicThreadMerging() {
  return false;
}

void OHOSExternalViewEmbedder::Teardown() {
  DestroyOverlaySurface();
}

void OHOSExternalViewEmbedder::SetOverlayWindow(
    fml::RefPtr<OHOSNativeWindow> overlay_window) {
  if (overlay_window) {
    // Whatever window it is, the overlay XComponent is back on the tree.
    overlay_window_expected_.store(false);
  }
  std::lock_guard<std::mutex> lock(overlay_mutex_);
  if (overlay_window_ == overlay_window) {
    return;
  }
  overlay_window_ = std::move(overlay_window);
  overlay_window_dirty_.store(true);
}

void OHOSExternalViewEmbedder::TearDownOverlayWindow() {
  SetOverlayWindow(nullptr);
  DestroyOverlaySurface();
}

void OHOSExternalViewEmbedder::ReleaseOverlaySurfaceForReclaim() {
  // The system keeps showing the overlay's last frame while the page is away,
  // until another one is presented, and keeps a buffer for as long as the
  // overlay XComponent is on the tree. So a clear is owed after the reclaim
  // whenever the overlay held content: the first frame back recreates it and
  // presents a transparent frame in its place, and the release check then lets
  // the XComponent go as after any other clear.
  const bool overlay_surface_existed =
      overlay_ohos_surface_ || overlay_gpu_surface_;
  if (overlay_surface_existed && !overlay_had_content_last_frame_) {
    // An empty overlay owes no clear, so its XComponent is let go right here:
    // once the surface is gone the release check has nothing left to act on.
    ReleaseOverlaySurfaceOffTree();
    FML_LOG(INFO) << "HCPP embedder: overlay surface released at the "
                     "background reclaim";
    return;
  }
  DestroyOverlaySurface();
  overlay_had_content_last_frame_ = overlay_surface_existed;
}

void OHOSExternalViewEmbedder::DestroyOverlaySurface() {
  overlay_gpu_surface_.reset();
  overlay_ohos_surface_.reset();
  applied_overlay_window_ = nullptr;
  overlay_had_content_last_frame_ = false;
  // |overlay_clear_rejected_| stays: the content mark may be restored by the
  // caller, and with it the clear that is still to be retried.
  overlay_clear_rejection_logged_ = false;
}

bool OHOSExternalViewEmbedder::SubmitOverlayFrame(SurfaceFrame& overlay_frame) {
  if (!overlay_frame.Submit()) {
    return false;
  }
  // Present() reports success for several present errors, so a backend that
  // reports the raw result of the presentation tells a cleared frame from a
  // dropped one; any other backend is taken at Submit()'s word.
  const std::optional<SurfacePresentResult> present_result =
      overlay_ohos_surface_->ConsumeLastPresentResult();
  return !present_result.has_value() ||
         present_result == SurfacePresentResult::kPresented ||
         present_result == SurfacePresentResult::kSuboptimal;
}

OHOSExternalViewEmbedder::OverlayClearOutcome
OHOSExternalViewEmbedder::SubmitOverlayClears(
    Surface& overlay_surface,
    int frame_count,
    const std::function<void(DlCanvas*)>& draw) {
  OverlayClearOutcome clear_outcome = OverlayClearOutcome::kRejected;
  for (int frame_index = 0; frame_index < frame_count; frame_index++) {
    std::unique_ptr<SurfaceFrame> overlay_frame =
        overlay_surface.AcquireFrame(frame_size_);
    if (overlay_frame == nullptr) {
      break;
    }
    overlay_frame->Canvas()->Clear(DlColor::kTransparent());
    if (draw) {
      draw(overlay_frame->Canvas());
    }
    overlay_frame->set_submit_info({.frame_boundary = false});
    // The passes carry the same picture, so the clear is done once any of
    // them was accepted.
    if (SubmitOverlayFrame(*overlay_frame)) {
      clear_outcome = OverlayClearOutcome::kAccepted;
    }
  }
  return clear_outcome;
}

void OHOSExternalViewEmbedder::UpdateOverlayContentState(
    bool overlay_has_content,
    OverlayClearOutcome clear_outcome) {
  if (overlay_has_content) {
    overlay_had_content_last_frame_ = true;
    overlay_clear_rejected_ = false;
    overlay_clear_rejection_logged_ = false;
    return;
  }
  if (!overlay_had_content_last_frame_) {
    return;
  }
  // This frame owed the overlay a clear, and the stale frame it may still
  // show must not be left behind by a later release. The content mark only
  // goes once that clear was accepted (see SubmitOverlayFrame). A rejected
  // clear, or no overlay surface to attempt it with, leaves the mark, so
  // that a later frame retries.
  const bool clear_accepted = clear_outcome == OverlayClearOutcome::kAccepted;
  overlay_had_content_last_frame_ = !clear_accepted;
  overlay_clear_rejected_ = !clear_accepted;
  if (clear_accepted) {
    overlay_emptied_at_ = fml::TimePoint::Now();
    overlay_clear_rejection_logged_ = false;
  } else if (!overlay_clear_rejection_logged_) {
    overlay_clear_rejection_logged_ = true;
    FML_LOG(WARNING) << "HCPP embedder: the overlay's clear was not taken; "
                        "a later frame retries it";
  }
}

void OHOSExternalViewEmbedder::RequestOverlayFrame() {
  if (!request_frame_) {
    return;
  }
  task_runners_.GetPlatformTaskRunner()->PostTask(
      [request_frame = request_frame_]() { request_frame(); });
}

void OHOSExternalViewEmbedder::ScheduleOverlayReleaseCheck() {
  // One check pending at a time: a surface created while the check for the
  // one before is still pending is watched by that check.
  if (overlay_release_check_armed_) {
    return;
  }
  overlay_release_check_armed_ = true;
  // The task only holds a weak reference: the embedder may be gone by the
  // time it runs, and it must not keep the overlay's owner alive meanwhile.
  task_runners_.GetRasterTaskRunner()->PostDelayedTask(
      [weak_embedder = weak_from_this()] {
        auto embedder = weak_embedder.lock();
        if (!embedder) {
          return;
        }
        embedder->overlay_release_check_armed_ = false;
        embedder->CheckOverlayRelease();
      },
      kOverlayReleaseInterval);
}

void OHOSExternalViewEmbedder::CheckOverlayRelease() {
  // Between two frames the overlay state is at rest. The overlay is released
  // only once its latest accepted frame is the transparent clear and that
  // frame is old enough to be on screen: releasing right after the clear
  // could still expose stale overlay pixels. A clear that a later frame still
  // has to retry keeps the content mark, which holds the overlay here.
  // Without an overlay surface there is nothing to release, and no check is
  // pending until a surface is created again.
  if (overlay_gpu_surface_ == nullptr) {
    return;
  }
  if (overlay_had_content_last_frame_) {
    // A clear the backend did not take is retried by the frame that follows.
    // On a page that shows nothing new there is no such frame: ask for one,
    // at most once per check.
    if (overlay_clear_rejected_) {
      RequestOverlayFrame();
    }
  } else if (fml::TimePoint::Now() - overlay_emptied_at_ >=
             kOverlayReleaseInterval) {
    ReleaseOverlaySurfaceOffTree();
    FML_LOG(INFO) << "HCPP embedder: overlay surface released after staying "
                     "empty";
    return;
  }
  // The overlay is looked at again in a period: the checks run for as long
  // as a surface exists.
  ScheduleOverlayReleaseCheck();
}

void OHOSExternalViewEmbedder::ReleaseOverlaySurfaceOffTree() {
  DestroyOverlaySurface();
  overlay_xcomponent_return_.store(true);
  task_runners_.GetPlatformTaskRunner()->PostTask(
      [napi_facade = napi_facade_]() {
        napi_facade->HideOverlaySurfaceHybrid();
      });
}

void OHOSExternalViewEmbedder::RequestOverlayXComponent() {
  overlay_window_expected_.store(true);
  // Posted, not called in place: this is called from the callback in which
  // ArkUI takes the old XComponent off the tree, and a state change made
  // there is rejected as made during render. The task runs once that
  // callback has returned.
  task_runners_.GetPlatformTaskRunner()->PostTask(
      [napi_facade = napi_facade_]() {
        napi_facade->ShowOverlaySurfaceHybrid();
      });
  ScheduleOverlayXComponentCheck(kOverlayXComponentChecks);
}

void OHOSExternalViewEmbedder::ScheduleOverlayXComponentCheck(int checks_left) {
  // The task only holds a weak reference: the embedder may be gone by the
  // time it runs, and it must not keep the overlay's owner alive meanwhile.
  task_runners_.GetPlatformTaskRunner()->PostDelayedTask(
      [weak_embedder = weak_from_this(), checks_left] {
        auto embedder = weak_embedder.lock();
        if (!embedder) {
          return;
        }
        embedder->CheckOverlayXComponent(checks_left);
      },
      kOverlayXComponentCheckDelay);
}

void OHOSExternalViewEmbedder::CheckOverlayXComponent(int checks_left) {
  if (!overlay_window_expected_.load()) {
    return;
  }
  if (checks_left <= 1) {
    FML_LOG(WARNING) << "HCPP overlay XComponent not back, "
                     << "the next frame with overlay "
                     << "regions asks again";
    return;
  }
  napi_facade_->ShowOverlaySurfaceHybrid();
  ScheduleOverlayXComponentCheck(checks_left - 1);
}

// Multi-window (Windowing) embedder — see the header comment.

OhosEmbedderRootSurface::OhosEmbedderRootSurface(
    std::shared_ptr<impeller::Context> impeller_context)
    : impeller_context_(std::move(impeller_context)) {}

std::unique_ptr<SurfaceFrame> OhosEmbedderRootSurface::AcquireFrame(
    const DlISize& size) {
  if (size.IsEmpty()) {
    return nullptr;
  }
  // Token frame: no-op callbacks; the display-list fallback keeps
  // Canvas() non-null.
  SurfaceFrame::FramebufferInfo framebuffer_info;
  framebuffer_info.supports_readback = true;
  return std::make_unique<SurfaceFrame>(
      nullptr,                                                // no skia surface
      framebuffer_info,                                       //
      [](SurfaceFrame&, DlCanvas*) -> bool { return true; },  // encode
      [](SurfaceFrame&) -> bool { return true; },             // submit
      size,                                                   // frame size
      nullptr,  // no context switch
      /*display_list_fallback=*/true);
}

std::shared_ptr<impeller::AiksContext> OhosEmbedderRootSurface::GetAiksContext()
    const {
  if (!aiks_context_ && impeller_context_) {
    // Mirrors GPUSurfaceVulkanImpeller's construction; created at most once.
    aiks_context_ = std::make_shared<impeller::AiksContext>(
        impeller_context_, impeller::TypographerContextSkia::Make());
  }
  return aiks_context_;
}

OHOSWindowingViewEmbedder::OHOSWindowingViewEmbedder(
    DidUpdateViewSizeCallback on_did_update_view_size)
    : on_did_update_view_size_(std::move(on_did_update_view_size)) {}

OHOSWindowingViewEmbedder::~OHOSWindowingViewEmbedder() = default;

void OHOSWindowingViewEmbedder::RegisterViewSurface(
    int64_t view_id,
    std::unique_ptr<Surface> surface) {
  if (!surface) {
    UnregisterViewSurface(view_id);
    return;
  }
  view_surfaces_[view_id] = std::move(surface);
}

void OHOSWindowingViewEmbedder::SetViewSizedToContent(int64_t view_id,
                                                      bool sized_to_content) {
  if (sized_to_content) {
    sized_to_content_views_.insert(view_id);
  } else {
    sized_to_content_views_.erase(view_id);
    last_reported_frame_size_.erase(view_id);
  }
}

void OHOSWindowingViewEmbedder::UnregisterViewSurface(int64_t view_id) {
  view_surfaces_.erase(view_id);
  // A re-registered view re-reports its first frame size (the map key is
  // gone), matching win32's DidUpdateViewSize on the fresh surface.
  last_reported_frame_size_.erase(view_id);
}

void OHOSWindowingViewEmbedder::CollectView(int64_t view_id) {
  view_surfaces_.erase(view_id);
  sized_to_content_views_.erase(view_id);
  last_reported_frame_size_.erase(view_id);
}

DlCanvas* OHOSWindowingViewEmbedder::GetRootCanvas() {
  return pending_builder_ ? pending_builder_.get() : nullptr;
}

void OHOSWindowingViewEmbedder::CancelFrame() {
  pending_builder_ = nullptr;
}

void OHOSWindowingViewEmbedder::BeginFrame(
    GrDirectContext* context,
    const fml::RefPtr<fml::RasterThreadMerger>& raster_thread_merger) {
  pending_builder_ = nullptr;
  pending_size_ = {0, 0};
}

void OHOSWindowingViewEmbedder::PrepareFlutterView(DlISize frame_size,
                                                   double device_pixel_ratio) {
  // One recording per view, spanning PrepareFlutterView..SubmitFlutterView.
  pending_size_ = frame_size;
  // The layer tree performs branch culling, so no rtree is needed.
  pending_builder_ = std::make_unique<DisplayListBuilder>(
      DlRect::MakeSize(frame_size), /*prepare_rtree=*/false);
}

void OHOSWindowingViewEmbedder::SubmitFlutterView(
    int64_t flutter_view_id,
    GrDirectContext* context,
    const std::shared_ptr<impeller::AiksContext>& aiks_context,
    std::unique_ptr<SurfaceFrame> frame) {
  TRACE_EVENT0("flutter", "OHOSWindowingViewEmbedder::SubmitFlutterView");

  auto it = view_surfaces_.find(flutter_view_id);
  if (it == view_surfaces_.end()) {
    FML_DLOG(INFO) << "SubmitFlutterView: view " << flutter_view_id
                   << " has no registered surface yet; skipping frame.";
    frame->Submit();
    return;
  }

  if (!pending_builder_) {
    FML_DLOG(WARNING) << "SubmitFlutterView: no pending recording for view "
                      << flutter_view_id << "; skipping frame.";
    frame->Submit();
    return;
  }

  // Sized-to-content content-size report (win32 OnFrameGenerated ->
  // DidUpdateViewSize parity): pending_size_ IS this view's Dart content
  // size for the frame. Fires BEFORE the present attempts, like win32 —
  // reporting after would deadlock at the birth size if AcquireFrame keeps
  // failing at the grown size (no report => no window resize => no bigger
  // surface ever). Only fires on change; win32 dedups in
  // HostWindowTooltip::DidUpdateViewSize.
  if (on_did_update_view_size_ &&
      sized_to_content_views_.count(flutter_view_id) == 1) {
    auto& last = last_reported_frame_size_[flutter_view_id];
    if (last.first != pending_size_.width ||
        last.second != pending_size_.height) {
      last = {pending_size_.width, pending_size_.height};
      on_did_update_view_size_(flutter_view_id, pending_size_.width,
                               pending_size_.height);
    }
  }

  // Replay the recording onto the view's real frame and submit.
  auto view_frame = it->second->AcquireFrame(pending_size_);
  if (!view_frame) {
    FML_DLOG(INFO) << "SubmitFlutterView: no frame available for view "
                   << flutter_view_id << "; skipping.";
    frame->Submit();
    return;
  }
  view_frame->Canvas()->DrawDisplayList(pending_builder_->Build());
  // Carry the submit info (presentation time, damage) from the token root
  // frame so the per-window present path sees it.
  view_frame->set_submit_info(frame->submit_info());
  view_frame->Submit();

  // The root frame is a no-op token (see AcquireFrame above).
  frame->Submit();
}

void OHOSWindowingViewEmbedder::EndFrame(
    bool should_resubmit_frame,
    const fml::RefPtr<fml::RasterThreadMerger>& raster_thread_merger) {
  pending_builder_ = nullptr;
}

void OHOSWindowingViewEmbedder::Teardown() {
  view_surfaces_.clear();
  pending_builder_ = nullptr;
}

}  // namespace flutter
