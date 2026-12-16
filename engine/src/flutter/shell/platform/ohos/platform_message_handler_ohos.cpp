/*
 * Copyright 2013 The Flutter Authors. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE file.
 *
 */

#include "flutter/shell/platform/ohos/platform_message_handler_ohos.h"
#include <atomic>
#include <cmath>
#include <cstring>
#include <initializer_list>
#include <unordered_set>
#include "flutter/fml/make_copyable.h"
#include "rapidjson/document.h"

namespace flutter {
namespace {

constexpr char kInspectorSidecarChannel[] =
    "flutter/ohos_inspector_sidecar_experiment";
constexpr size_t kInspectorSidecarMaxBytes = 1024 * 1024;
constexpr size_t kInspectorSidecarMaxNodes = 10000;
constexpr size_t kInspectorSidecarMaxSpansPerNode = 64;
constexpr size_t kInspectorSidecarMaxBoxesPerNode = 64;
// A rect is [left, top, right, bottom]: how many edges, and where each one is.
constexpr size_t kInspectorRectEdges = 4;
constexpr size_t kInspectorRectLeft = 0;
constexpr size_t kInspectorRectTop = 1;
constexpr size_t kInspectorRectRight = 2;
constexpr size_t kInspectorRectBottom = 3;
// A page that overflows is rejected on every update: warn once per this many.
constexpr uint32_t kInspectorSidecarWarnInterval = 100;

// JSON members must be exactly the required names plus any of the optional
// ones; unknown or duplicated members reject the message.
bool HasKnownMembers(const rapidjson::Value& object,
                     std::initializer_list<const char*> required,
                     std::initializer_list<const char*> optional) {
  if (!object.IsObject() || object.MemberCount() < required.size() ||
      object.MemberCount() > required.size() + optional.size()) {
    return false;
  }
  const auto is_named = [](const rapidjson::Value& object, const char* name) {
    size_t count = 0;
    for (auto member = object.MemberBegin(); member != object.MemberEnd();
         ++member) {
      if (member->name.GetStringLength() == std::strlen(name) &&
          std::memcmp(member->name.GetString(), name, std::strlen(name)) == 0) {
        ++count;
      }
    }
    return count;
  };
  for (const char* name : required) {
    if (is_named(object, name) != 1) {
      return false;
    }
  }
  for (const char* name : optional) {
    if (is_named(object, name) > 1) {
      return false;
    }
  }
  for (auto member = object.MemberBegin(); member != object.MemberEnd();
       ++member) {
    const auto matches = [&member](const char* name) {
      return member->name.GetStringLength() == std::strlen(name) &&
             std::memcmp(member->name.GetString(), name, std::strlen(name)) ==
                 0;
    };
    bool known = false;
    for (const char* name : required) {
      known = known || matches(name);
    }
    for (const char* name : optional) {
      known = known || matches(name);
    }
    if (!known) {
      return false;
    }
  }
  return true;
}

bool HasExactMembers(const rapidjson::Value& object,
                     std::initializer_list<const char*> names) {
  return HasKnownMembers(object, names, {});
}

// A [left, top, right, bottom] rect of finite numbers.
bool ParseInspectorRect(const rapidjson::Value& rect, SkRect* parsed) {
  if (!rect.IsArray() || rect.Size() != kInspectorRectEdges) {
    return false;
  }
  double edges[kInspectorRectEdges];
  for (size_t i = 0; i < kInspectorRectEdges; ++i) {
    const auto& edge = rect[i];
    if (!edge.IsNumber() || !std::isfinite(edge.GetDouble())) {
      return false;
    }
    edges[i] = edge.GetDouble();
  }
  *parsed =
      SkRect::MakeLTRB(edges[kInspectorRectLeft], edges[kInspectorRectTop],
                       edges[kInspectorRectRight], edges[kInspectorRectBottom]);
  return true;
}

// Rich-text runs of one node: {"text", "fontSize"}, each with an optional rect.
bool ParseInspectorTextSpans(const rapidjson::Value& spans,
                             InspectorSidecarNode* parsed) {
  if (!spans.IsArray() || spans.Size() > kInspectorSidecarMaxSpansPerNode) {
    return false;
  }
  for (const auto& span : spans.GetArray()) {
    // The paragraph rect is optional; text and fontSize are not.
    if (!HasKnownMembers(span, {"text", "fontSize"}, {"rect"}) ||
        !span["text"].IsString()) {
      return false;
    }
    const auto& font_size = span["fontSize"];
    if (!font_size.IsNull() &&
        (!font_size.IsNumber() || !std::isfinite(font_size.GetDouble()) ||
         font_size.GetDouble() < 0)) {
      return false;
    }
    InspectorTextSpan text_span;
    // GetStringLength keeps the text after an embedded NUL (from "\u0000").
    text_span.text.assign(span["text"].GetString(),
                          span["text"].GetStringLength());
    text_span.fontSize =
        font_size.IsNull() ? std::nan("") : font_size.GetDouble();
    if (span.HasMember("rect") &&
        !ParseInspectorRect(span["rect"], &text_span.rect)) {
      return false;
    }
    text_span.hasRect = span.HasMember("rect");
    parsed->spans.push_back(std::move(text_span));
  }
  return true;
}

bool ParseInspectorBoxes(const rapidjson::Value& boxes,
                         InspectorSidecarNode* parsed) {
  if (!boxes.IsArray() || boxes.Size() > kInspectorSidecarMaxBoxesPerNode) {
    return false;
  }
  for (const auto& box : boxes.GetArray()) {
    if (!HasExactMembers(box, {"rect", "backgroundColor"}) ||
        !box["backgroundColor"].IsUint()) {
      return false;
    }
    InspectorBox inspector_box;
    if (!ParseInspectorRect(box["rect"], &inspector_box.rect)) {
      return false;
    }
    inspector_box.backgroundColor =
        static_cast<int64_t>(box["backgroundColor"].GetUint());
    parsed->boxes.push_back(inspector_box);
  }
  return true;
}

// The base members are there or null, and typed: fontSize a finite,
// non-negative number, backgroundColor an unsigned integer, "span" and
// "scrollable" booleans.
bool HasValidSidecarMemberTypes(const rapidjson::Value& node) {
  const auto& font_size = node["fontSize"];
  if (!font_size.IsNull() &&
      (!font_size.IsNumber() || !std::isfinite(font_size.GetDouble()) ||
       font_size.GetDouble() < 0)) {
    return false;
  }
  const auto& background_color = node["backgroundColor"];
  if (!background_color.IsNull() && !background_color.IsUint()) {
    return false;
  }
  if (node.HasMember("span") && !node["span"].IsBool()) {
    return false;
  }
  return !node.HasMember("scrollable") || node["scrollable"].IsBool();
}

bool ParseInspectorSidecarNode(const rapidjson::Value& node,
                               std::unordered_set<int32_t>& ids,
                               InspectorSidecarNode* parsed) {
  // "spans", "span", "scrollable", "boxes" and "rect" are optional; the base
  // members are not.
  if (!HasKnownMembers(node, {"id", "fontSize", "backgroundColor"},
                       {"spans", "span", "scrollable", "boxes", "rect"}) ||
      !node["id"].IsInt() || node["id"].GetInt() < 0 ||
      !ids.insert(node["id"].GetInt()).second) {
    return false;
  }
  if (!HasValidSidecarMemberTypes(node)) {
    return false;
  }
  const auto& font_size = node["fontSize"];
  const auto& background_color = node["backgroundColor"];
  const int8_t kUnset = -1;
  const int8_t kFalse = 0;
  const int8_t kTrue = 1;
  *parsed = {node["id"].GetInt(),
             font_size.IsNull() ? std::nan("") : font_size.GetDouble(),
             background_color.IsNull()
                 ? -1
                 : static_cast<int64_t>(background_color.GetUint()),
             {},
             node.HasMember("span") && node["span"].GetBool(),
             !node.HasMember("scrollable")
                 ? kUnset
                 : (node["scrollable"].GetBool() ? kTrue : kFalse),
             {}};
  // The rect of a Span node's paragraph, which the Inspector shows it over:
  // only a Span node carries one.
  if (node.HasMember("rect")) {
    if (!parsed->is_span || !ParseInspectorRect(node["rect"], &parsed->rect)) {
      return false;
    }
    parsed->has_rect = true;
  }
  return (!node.HasMember("spans") ||
          ParseInspectorTextSpans(node["spans"], parsed)) &&
         (!node.HasMember("boxes") ||
          ParseInspectorBoxes(node["boxes"], parsed));
}

}  // namespace

bool ParseInspectorSidecar(const char* data,
                           size_t size,
                           InspectorSidecarUpdate* update) {
  if (!update || !data || size == 0 || size > kInspectorSidecarMaxBytes ||
      std::memchr(data, '\0', size) != nullptr) {
    return false;
  }
  rapidjson::Document document;
  document.Parse<rapidjson::kParseValidateEncodingFlag |
                 rapidjson::kParseIterativeFlag>(data, size);
  if (document.HasParseError() ||
      !HasExactMembers(document,
                       {"version", "viewId", "epoch", "sequence", "nodes"}) ||
      !document["version"].IsInt() || document["version"].GetInt() != 1 ||
      !document["viewId"].IsInt64() || document["viewId"].GetInt64() != 0 ||
      !document["epoch"].IsUint64() || !document["sequence"].IsUint64() ||
      !document["nodes"].IsArray() ||
      document["nodes"].Size() > kInspectorSidecarMaxNodes) {
    return false;
  }
  InspectorSidecarUpdate parsed{
      document["epoch"].GetUint64(), document["sequence"].GetUint64(), {}};
  parsed.nodes.reserve(document["nodes"].Size());
  std::unordered_set<int32_t> ids;
  for (const auto& node : document["nodes"].GetArray()) {
    InspectorSidecarNode parsed_node;
    if (!ParseInspectorSidecarNode(node, ids, &parsed_node)) {
      return false;
    }
    parsed.nodes.push_back(parsed_node);
  }
  *update = std::move(parsed);
  return true;
}

bool ValidateInspectorSidecar(const char* data, size_t size) {
  InspectorSidecarUpdate update;
  return ParseInspectorSidecar(data, size, &update);
}

PlatformMessageHandlerOHOS::PlatformMessageHandlerOHOS(
    const std::shared_ptr<PlatformViewOHOSNapi>& napi_facede,
    fml::RefPtr<fml::TaskRunner> platform_task_runner)
    : napi_facade_(napi_facede),
      platform_task_runner_(std::move(platform_task_runner)) {}

void PlatformMessageHandlerOHOS::SetSemanticsBridge(
    std::weak_ptr<SemanticsBridge> bridge,
    std::shared_ptr<std::mutex> mutex) {
  std::lock_guard lock(bridge_config_mutex_);
  bridge_ = std::move(bridge);
  bridge_mutex_ = std::move(mutex);
}

void PlatformMessageHandlerOHOS::OnPreEngineRestart() {
  std::weak_ptr<SemanticsBridge> bridge;
  std::shared_ptr<std::mutex> mutex;
  {
    std::lock_guard lock(bridge_config_mutex_);
    ++(*sidecar_generation_);
    bridge = bridge_;
    mutex = bridge_mutex_;
  }
  if (mutex) {
    std::lock_guard lock(*mutex);
    if (auto live_bridge = bridge.lock()) {
      live_bridge->ResetInspectorSidecar();
    }
  }
}

void PlatformMessageHandlerOHOS::HandleInspectorSidecar(
    PlatformMessage& message) {
  const uint64_t generation = sidecar_generation_->load();
  const auto& data = message.data();
  InspectorSidecarUpdate update;
  if (ParseInspectorSidecar(reinterpret_cast<const char*>(data.GetMapping()),
                            data.GetSize(), &update)) {
    std::weak_ptr<SemanticsBridge> bridge;
    std::shared_ptr<std::mutex> mutex;
    {
      std::lock_guard lock(bridge_config_mutex_);
      bridge = bridge_;
      mutex = bridge_mutex_;
    }
    platform_task_runner_->PostTask([bridge, mutex, generation,
                                     current = sidecar_generation_,
                                     update = std::move(update)]() {
      if (!mutex) {
        return;
      }
      std::lock_guard lock(*mutex);
      if (generation != current->load()) {
        return;
      }
      if (auto live_bridge = bridge.lock()) {
        live_bridge->ApplyInspectorSidecar(update);
      }
    });
  } else {
    // Worth a warning: the framework cannot tell a dropped message from an
    // applied one. Throttled, since a page that overflows does so on every
    // update.
    static std::atomic<uint32_t> rejections{0};
    if (rejections.fetch_add(1) % kInspectorSidecarWarnInterval == 0) {
      const std::string bytes = std::to_string(data.GetSize()) + " bytes";
      const char* reason = "malformed";
      if (data.GetSize() > kInspectorSidecarMaxBytes) {
        reason = "oversized";
      }
      const std::string message = std::string("Rejected ") + reason +
                                  " OHOS inspector sidecar: " + bytes;
      FML_LOG(WARNING) << message;
    }
  }
  if (auto response = message.response()) {
    response->CompleteEmpty();
  }
}

void PlatformMessageHandlerOHOS::HandlePlatformMessage(
    std::unique_ptr<flutter::PlatformMessage> message) {
  if (message->channel() == kInspectorSidecarChannel) {
    HandleInspectorSidecar(*message);
    return;
  }
  int response_id = next_response_id_.fetch_add(1);
  if (auto response = message->response()) {
    std::lock_guard lock(pending_responses_mutex_);
    pending_responses_[response_id] = response;
  }

  platform_task_runner_->PostTask(
      fml::MakeCopyable([response_id = response_id, napi_facede = napi_facade_,
                         message = std::move(message)]() mutable {
        napi_facede->FlutterViewHandlePlatformMessage(response_id,
                                                      std::move(message));
      }));
}

void PlatformMessageHandlerOHOS::InvokePlatformMessageResponseCallback(
    int response_id,
    std::unique_ptr<fml::Mapping> mapping) {
  if (!response_id) {
    return;
  }
  // TODO(gaaclarke): Move the jump to the ui thread here from
  // PlatformMessageResponseDart so we won't need to use a mutex anymore.
  fml::RefPtr<flutter::PlatformMessageResponse> message_response;
  {
    std::lock_guard lock(pending_responses_mutex_);
    auto it = pending_responses_.find(response_id);
    if (it == pending_responses_.end()) {
      return;
    }
    message_response = std::move(it->second);
    pending_responses_.erase(it);
  }

  message_response->Complete(std::move(mapping));
}

void PlatformMessageHandlerOHOS::InvokePlatformMessageEmptyResponseCallback(
    int response_id) {
  if (!response_id) {
    return;
  }
  fml::RefPtr<flutter::PlatformMessageResponse> message_response;
  {
    std::lock_guard lock(pending_responses_mutex_);
    auto it = pending_responses_.find(response_id);
    if (it == pending_responses_.end()) {
      return;
    }
    message_response = std::move(it->second);
    pending_responses_.erase(it);
  }
  message_response->CompleteEmpty();
}

}  // namespace flutter