/*
 * Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

#define FML_USED_ON_EMBEDDER

#include <gtest/gtest.h>
#include <memory>
#include <string>
#include "flutter/fml/mapping.h"
#include "flutter/fml/memory/ref_counted.h"
#include "flutter/fml/memory/ref_ptr.h"
#include "flutter/fml/message_loop_impl.h"
#include "flutter/fml/task_runner.h"
#include "flutter/lib/ui/window/platform_message.h"
#include "flutter/lib/ui/window/platform_message_response.h"
#include "flutter/shell/platform/ohos/accessibility/ohos_semantics_inspector.h"
#include "flutter/shell/platform/ohos/napi/platform_view_ohos_napi.h"
#include "flutter/shell/platform/ohos/platform_message_handler_ohos.h"

namespace flutter {
namespace testing {

// Mock PlatformMessageResponse that tracks Complete/CompleteEmpty calls
class MockPlatformMessageResponse : public PlatformMessageResponse {
 public:
  static fml::RefPtr<MockPlatformMessageResponse> Create() {
    return fml::AdoptRef(new MockPlatformMessageResponse());
  }

  void Complete(std::unique_ptr<fml::Mapping> data) override {
    is_complete_called_ = true;
    if (data) {
      complete_data_ =
          std::string(data->GetMapping(), data->GetMapping() + data->GetSize());
    }
  }

  void CompleteEmpty() override { is_complete_empty_called_ = true; }

  bool is_complete_called() const { return is_complete_called_; }
  bool is_complete_empty_called() const { return is_complete_empty_called_; }
  const std::string& complete_data() const { return complete_data_; }

 private:
  MockPlatformMessageResponse() = default;
  ~MockPlatformMessageResponse() override = default;

  bool is_complete_called_ = false;
  bool is_complete_empty_called_ = false;
  std::string complete_data_;
};

class PlatformMessageHandlerOHOSTest : public ::testing::Test {
 protected:
  void SetUp() override {
    loop_ = fml::MessageLoopImpl::Create(nullptr);
    ASSERT_TRUE(loop_);
    task_runner_ = fml::MakeRefCounted<fml::TaskRunner>(loop_);
    napi_facade_ = std::make_shared<PlatformViewOHOSNapi>(nullptr);
    handler_ = std::make_unique<PlatformMessageHandlerOHOS>(napi_facade_,
                                                            task_runner_);
  }

  void TearDown() override {
    handler_.reset();
    napi_facade_.reset();
    task_runner_ = nullptr;
    loop_->Terminate();
    loop_ = nullptr;
  }

  std::shared_ptr<PlatformViewOHOSNapi> napi_facade_;
  fml::RefPtr<fml::MessageLoopImpl> loop_;
  fml::RefPtr<fml::TaskRunner> task_runner_;
  std::unique_ptr<PlatformMessageHandlerOHOS> handler_;
};

TEST(InspectorSidecarTest, ValidatesBoundedMessages) {
  const std::string valid =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":2,"nodes":[)"
      R"({"id":7,"fontSize":12.5,"backgroundColor":4279312947}]})";
  EXPECT_TRUE(ValidateInspectorSidecar(valid.data(), valid.size()));
  const std::string nullable =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":2,"nodes":[{"id":7,"fontSize":null,"backgroundColor":null}]})";
  EXPECT_TRUE(ValidateInspectorSidecar(nullable.data(), nullable.size()));
  const std::string wrong_version =
      R"({"version":2,"viewId":0,"epoch":1,"sequence":2,"nodes":[]})";
  EXPECT_FALSE(
      ValidateInspectorSidecar(wrong_version.data(), wrong_version.size()));
  const std::string duplicate_id =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":2,"nodes":[)"
      R"({"id":7,"fontSize":1,"backgroundColor":null},)"
      R"({"id":7,"fontSize":2,"backgroundColor":null}]})";
  EXPECT_FALSE(
      ValidateInspectorSidecar(duplicate_id.data(), duplicate_id.size()));
  const std::string malformed =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":2,"nodes":[{"id":7,"fontSize":"x","backgroundColor":null}]})";
  EXPECT_FALSE(ValidateInspectorSidecar(malformed.data(), malformed.size()));
  const std::string oversized(1024 * 1024 + 1, ' ');
  EXPECT_FALSE(ValidateInspectorSidecar(oversized.data(), oversized.size()));
  EXPECT_FALSE(ValidateInspectorSidecar(nullptr, 0));
  const std::string other_view =
      R"({"version":1,"viewId":1,"epoch":1,"sequence":2,"nodes":[]})";
  EXPECT_FALSE(ValidateInspectorSidecar(other_view.data(), other_view.size()));
  InspectorSidecarUpdate parsed;
  ASSERT_TRUE(ParseInspectorSidecar(valid.data(), valid.size(), &parsed));
  ASSERT_EQ(parsed.nodes.size(), 1u);
  EXPECT_EQ(parsed.epoch, 1u);
  EXPECT_EQ(parsed.sequence, 2u);
  EXPECT_EQ(parsed.nodes[0].id, 7);
  EXPECT_DOUBLE_EQ(parsed.nodes[0].font_size, 12.5);
  EXPECT_EQ(parsed.nodes[0].background_color, 4279312947);
  ASSERT_TRUE(ParseInspectorSidecar(nullable.data(), nullable.size(), &parsed));
  EXPECT_TRUE(std::isnan(parsed.nodes[0].font_size));
  EXPECT_EQ(parsed.nodes[0].background_color, -1);
  EXPECT_TRUE(parsed.nodes[0].spans.empty());
}

// Rich-text runs are optional and follow the node's three base members.
TEST(InspectorSidecarTest, ValidatesSpanAndOptionalMembers) {
  const std::string with_spans =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":24,"backgroundColor":null,"spans":[)"
      "{\"text\":\"a\\\"b\",\"fontSize\":24},"
      R"({"text":"c","fontSize":null}]}]})";
  InspectorSidecarUpdate parsed;
  ASSERT_TRUE(
      ParseInspectorSidecar(with_spans.data(), with_spans.size(), &parsed));
  ASSERT_EQ(parsed.nodes[0].spans.size(), 2u);
  EXPECT_EQ(parsed.nodes[0].spans[0].text, "a\"b");
  EXPECT_DOUBLE_EQ(parsed.nodes[0].spans[0].fontSize, 24.0);
  EXPECT_TRUE(std::isnan(parsed.nodes[0].spans[1].fontSize));

  const std::string text_not_string =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,)"
      R"("spans":[{"text":7,"fontSize":1}]}]})";
  EXPECT_FALSE(
      ValidateInspectorSidecar(text_not_string.data(), text_not_string.size()));
  const std::string negative_font =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,)"
      R"("spans":[{"text":"a","fontSize":-1}]}]})";
  EXPECT_FALSE(
      ValidateInspectorSidecar(negative_font.data(), negative_font.size()));
  const std::string extra_member =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,)"
      R"("spans":[{"text":"a","fontSize":null,"x":1}]}]})";
  EXPECT_FALSE(
      ValidateInspectorSidecar(extra_member.data(), extra_member.size()));
  // A repeated optional member is a malformed message and must be rejected.
  const std::string duplicate_optional =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,)"
      R"("scrollable":true,"scrollable":false}]})";
  EXPECT_FALSE(ValidateInspectorSidecar(duplicate_optional.data(),
                                        duplicate_optional.size()));
  const std::string spans_not_array =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,"spans":7}]})";
  EXPECT_FALSE(
      ValidateInspectorSidecar(spans_not_array.data(), spans_not_array.size()));
}

TEST_F(PlatformMessageHandlerOHOSTest, InspectorSidecarCompletesResponse) {
  auto response = MockPlatformMessageResponse::Create();
  auto message = std::make_unique<PlatformMessage>(
      "flutter/ohos_inspector_sidecar_experiment", response);
  handler_->HandlePlatformMessage(std::move(message));
  EXPECT_TRUE(response->is_complete_empty_called());
}

TEST_F(PlatformMessageHandlerOHOSTest, RestartRejectsQueuedOldSidecar) {
  constexpr double kFirstFontSize = 11;
  constexpr double kRestartFontSize = 20;
  auto bridge = std::make_shared<SemanticsBridge>();
  auto mutex = std::make_shared<std::mutex>();
  bridge->inspector_snapshot_ = std::make_shared<InspectorSnapshot>();
  SemanticsNodeUpdates nodes;
  SemanticsNode root;
  root.id = 0;
  nodes[0] = root;
  bridge->UpdateNodeTree(nodes);
  handler_->SetSemanticsBridge(bridge, mutex);
  const auto send = [this](const std::string& json) {
    auto data = fml::MallocMapping::Copy(
        reinterpret_cast<const uint8_t*>(json.data()), json.size());
    handler_->HandlePlatformMessage(std::make_unique<PlatformMessage>(
        "flutter/ohos_inspector_sidecar_experiment", std::move(data), nullptr));
  };
  send(
      R"({"version":1,"viewId":0,"epoch":42,"sequence":1,"nodes":[{"id":0,"fontSize":11,"backgroundColor":0}]})");
  task_runner_->PostTask([&] {
    EXPECT_EQ(bridge->tree_.FindNodeById(0)->fontSize, kFirstFontSize);
    send(
        R"({"version":1,"viewId":0,"epoch":43,"sequence":1,"nodes":[{"id":0,"fontSize":99,"backgroundColor":0}]})");
    handler_->OnPreEngineRestart();
    EXPECT_TRUE(std::isnan(bridge->tree_.FindNodeById(0)->fontSize));
    EXPECT_EQ(bridge->inspector_snapshot_->Read()->find("fontSize"),
              std::string::npos);
    task_runner_->PostTask([&] {
      EXPECT_TRUE(std::isnan(bridge->tree_.FindNodeById(0)->fontSize));
      send(
          R"({"version":1,"viewId":0,"epoch":1,"sequence":1,"nodes":[{"id":0,"fontSize":20,"backgroundColor":0}]})");
      task_runner_->PostTask([&] {
        EXPECT_EQ(bridge->tree_.FindNodeById(0)->fontSize, kRestartFontSize);
        loop_->Terminate();
      });
    });
  });
  loop_->Run();
}

// DoesHandlePlatformMessageOnPlatformThread should return true
TEST_F(PlatformMessageHandlerOHOSTest,
       DoesHandlePlatformMessageOnPlatformThreadReturnsTrue) {
  EXPECT_TRUE(handler_->DoesHandlePlatformMessageOnPlatformThread());
}

// InvokePlatformMessageResponseCallback with non-existent response_id should
// return early
TEST_F(PlatformMessageHandlerOHOSTest,
       InvokeResponseCallbackWithUnknownIdReturnsEarly) {
  auto mapping =
      fml::MallocMapping::Copy(reinterpret_cast<const uint8_t*>("hello"), 5);
  handler_->InvokePlatformMessageResponseCallback(
      999, std::make_unique<fml::MallocMapping>(std::move(mapping)));
  SUCCEED();
}

// InvokePlatformMessageEmptyResponseCallback with non-existent response_id
// should return early
TEST_F(PlatformMessageHandlerOHOSTest,
       InvokeEmptyResponseCallbackWithUnknownIdReturnsEarly) {
  handler_->InvokePlatformMessageEmptyResponseCallback(999);
  SUCCEED();
}

// HandlePlatformMessage with a response should store the response into
// pending_responses_ (covers if (auto response = message->response()) true
// branch)
TEST_F(PlatformMessageHandlerOHOSTest,
       HandlePlatformMessageWithResponseRegistersPending) {
  auto mock_response = MockPlatformMessageResponse::Create();
  auto message =
      std::make_unique<PlatformMessage>("test_channel", mock_response);
  // PostTask only enqueues without executing; napi_env=nullptr won't crash
  handler_->HandlePlatformMessage(std::move(message));
  // response_id starts at 1; verify Invoke can find the pending response
  auto mapping =
      fml::MallocMapping::Copy(reinterpret_cast<const uint8_t*>("data"), 4);
  handler_->InvokePlatformMessageResponseCallback(
      1, std::make_unique<fml::MallocMapping>(std::move(mapping)));
  EXPECT_TRUE(mock_response->is_complete_called());
}

// HandlePlatformMessage without a response
// (covers if (auto response = message->response()) false branch)
// Verifies: messages without a response are not registered, so subsequent
// Invoke cannot find that id; but messages with a response (incrementing id)
// can still be invoked normally.
TEST_F(PlatformMessageHandlerOHOSTest,
       HandlePlatformMessageWithoutResponseSkipsRegistration) {
  // id=1: message without response — should NOT be registered
  auto message_no_response = std::make_unique<PlatformMessage>(
      "test_channel", fml::RefPtr<PlatformMessageResponse>());
  handler_->HandlePlatformMessage(std::move(message_no_response));

  // id=2: message with response — should be registered
  auto mock_response = MockPlatformMessageResponse::Create();
  auto message_with_response =
      std::make_unique<PlatformMessage>("test_channel", mock_response);
  handler_->HandlePlatformMessage(std::move(message_with_response));

  // Invoke id=1 (unregistered) — should not complete anything
  handler_->InvokePlatformMessageEmptyResponseCallback(1);
  EXPECT_FALSE(mock_response->is_complete_empty_called());

  // Invoke id=2 (registered) — should complete the response
  handler_->InvokePlatformMessageEmptyResponseCallback(2);
  EXPECT_TRUE(mock_response->is_complete_empty_called());
}

// InvokePlatformMessageResponseCallback finds the pending response and calls
// Complete (covers happy path: response_id matches ->
// message_response->Complete)
TEST_F(PlatformMessageHandlerOHOSTest,
       InvokeResponseCallbackCompletesPendingResponse) {
  auto mock_response = MockPlatformMessageResponse::Create();
  auto message =
      std::make_unique<PlatformMessage>("test_channel", mock_response);
  handler_->HandlePlatformMessage(std::move(message));

  auto mapping =
      fml::MallocMapping::Copy(reinterpret_cast<const uint8_t*>("hello"), 5);
  handler_->InvokePlatformMessageResponseCallback(
      1, std::make_unique<fml::MallocMapping>(std::move(mapping)));
  EXPECT_TRUE(mock_response->is_complete_called());
  EXPECT_EQ(mock_response->complete_data(), "hello");
}

// InvokePlatformMessageEmptyResponseCallback finds the pending response and
// calls CompleteEmpty (covers happy path: response_id matches ->
// message_response->CompleteEmpty)
TEST_F(PlatformMessageHandlerOHOSTest,
       InvokeEmptyResponseCallbackCompletesPendingResponse) {
  auto mock_response = MockPlatformMessageResponse::Create();
  auto message =
      std::make_unique<PlatformMessage>("test_channel", mock_response);
  handler_->HandlePlatformMessage(std::move(message));

  handler_->InvokePlatformMessageEmptyResponseCallback(1);
  EXPECT_TRUE(mock_response->is_complete_empty_called());
}

// Zero-ID guard: even with a registered response, calling with response_id=0
// should not trigger the callback. First register a response (id=1), then
// call with 0 to verify no trigger, and finally with the correct id=1 to
// verify it does trigger.
TEST_F(PlatformMessageHandlerOHOSTest,
       InvokeResponseCallbackWithZeroIdDoesNotCompleteRegisteredResponse) {
  auto mock_response = MockPlatformMessageResponse::Create();
  auto message =
      std::make_unique<PlatformMessage>("test_channel", mock_response);
  handler_->HandlePlatformMessage(std::move(message));

  // response_id=0 should be ignored even though id=1 is registered
  handler_->InvokePlatformMessageResponseCallback(0, nullptr);
  EXPECT_FALSE(mock_response->is_complete_called());

  // Correct id=1 should trigger the callback
  auto mapping =
      fml::MallocMapping::Copy(reinterpret_cast<const uint8_t*>("data"), 4);
  handler_->InvokePlatformMessageResponseCallback(
      1, std::make_unique<fml::MallocMapping>(std::move(mapping)));
  EXPECT_TRUE(mock_response->is_complete_called());
}

// Zero-ID guard (Empty variant): even with a registered response, calling
// InvokePlatformMessageEmptyResponseCallback with response_id=0 should not
// trigger CompleteEmpty.
TEST_F(PlatformMessageHandlerOHOSTest,
       InvokeEmptyResponseCallbackWithZeroIdDoesNotCompleteRegisteredResponse) {
  auto mock_response = MockPlatformMessageResponse::Create();
  auto message =
      std::make_unique<PlatformMessage>("test_channel", mock_response);
  handler_->HandlePlatformMessage(std::move(message));

  // response_id=0 should be ignored even though id=1 is registered
  handler_->InvokePlatformMessageEmptyResponseCallback(0);
  EXPECT_FALSE(mock_response->is_complete_empty_called());

  // Correct id=1 should trigger the callback
  handler_->InvokePlatformMessageEmptyResponseCallback(1);
  EXPECT_TRUE(mock_response->is_complete_empty_called());
}

TEST(InspectorSidecarTest, ParsesOptionalSpanAndScrollable) {
  const std::string with_flags =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":22,"backgroundColor":null,"span":true,"scrollable":true},)"
      R"({"id":9,"fontSize":null,"backgroundColor":null,"scrollable":false}]})";
  InspectorSidecarUpdate parsed;
  ASSERT_TRUE(
      ParseInspectorSidecar(with_flags.data(), with_flags.size(), &parsed));
  ASSERT_EQ(parsed.nodes.size(), 2u);
  EXPECT_TRUE(parsed.nodes[0].is_span);
  EXPECT_EQ(parsed.nodes[0].scrollable, 1);
  EXPECT_FALSE(parsed.nodes[1].is_span);
  EXPECT_EQ(parsed.nodes[1].scrollable, 0);
  // Without the members the defaults leave both to the framework tree.
  const std::string plain =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null}]})";
  ASSERT_TRUE(ParseInspectorSidecar(plain.data(), plain.size(), &parsed));
  EXPECT_FALSE(parsed.nodes[0].is_span);
  EXPECT_EQ(parsed.nodes[0].scrollable, -1);
  const std::string not_bool =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,"span":1}]})";
  EXPECT_FALSE(ValidateInspectorSidecar(not_bool.data(), not_bool.size()));
  const std::string unknown =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,"spans":[],)"
      R"("span":false,"scrollable":true,"extra":1}]})";
  EXPECT_FALSE(ValidateInspectorSidecar(unknown.data(), unknown.size()));
}

TEST(InspectorSidecarTest, ParsesSpanRectsAndBoxes) {
  const std::string message =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,)"
      R"("spans":[{"text":"a","fontSize":24,"rect":[1,2,3,4.5]},)"
      R"({"text":"b","fontSize":null}],)"
      R"("boxes":[{"rect":[10,20,110,70],"backgroundColor":4280427042},)"
      R"({"rect":[0,0,0,0],"backgroundColor":0}]}]})";
  InspectorSidecarUpdate parsed;
  ASSERT_TRUE(ParseInspectorSidecar(message.data(), message.size(), &parsed));
  ASSERT_EQ(parsed.nodes[0].spans.size(), 2u);
  EXPECT_TRUE(parsed.nodes[0].spans[0].hasRect);
  EXPECT_EQ(parsed.nodes[0].spans[0].rect, SkRect::MakeLTRB(1, 2, 3, 4.5f));
  EXPECT_FALSE(parsed.nodes[0].spans[1].hasRect);
  ASSERT_EQ(parsed.nodes[0].boxes.size(), 2u);
  EXPECT_EQ(parsed.nodes[0].boxes[0].rect, SkRect::MakeLTRB(10, 20, 110, 70));
  EXPECT_EQ(parsed.nodes[0].boxes[0].backgroundColor, 4280427042);
  EXPECT_EQ(parsed.nodes[0].boxes[1].backgroundColor, 0);
}

TEST(InspectorSidecarTest, RejectsMalformedRectsAndBoxes) {
  const auto reject = [](const std::string& members) {
    const std::string message =
        R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
        R"({"id":8,"fontSize":1,"backgroundColor":null,)" +
        members + "}]}";
    EXPECT_FALSE(ValidateInspectorSidecar(message.data(), message.size()));
  };
  // A rect has four finite edges.
  reject(R"("spans":[{"text":"a","fontSize":1,"rect":[1,2,3]}])");
  reject(R"("spans":[{"text":"a","fontSize":1,"rect":[1,2,3,"x"]}])");
  reject(R"("spans":[{"text":"a","fontSize":1,"rect":7}])");
  // A box has exactly a rect and a non-negative color.
  reject(R"("boxes":[{"rect":[0,0,1,1],"backgroundColor":-1}])");
  reject(R"("boxes":[{"rect":[0,0,1,1]}])");
  reject(R"("boxes":[{"rect":[0,0,1,1],"backgroundColor":1,"x":1}])");
  reject(R"("boxes":7)");
}

TEST(InspectorSidecarTest, RejectsMoreThan64RunsOrBoxesPerNode) {
  std::string spans;
  std::string boxes;
  for (int i = 0; i < 65; ++i) {
    spans += R"({"text":"a","fontSize":1},)";
    boxes += R"({"rect":[0,0,1,1],"backgroundColor":1},)";
  }
  spans.pop_back();
  boxes.pop_back();
  for (const std::string& members :
       {R"("spans":[)" + spans + "]", R"("boxes":[)" + boxes + "]"}) {
    const std::string message =
        R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
        R"({"id":8,"fontSize":1,"backgroundColor":null,)" +
        members + "}]}";
    EXPECT_FALSE(ValidateInspectorSidecar(message.data(), message.size()));
  }
}

TEST(InspectorSidecarTest, AcceptsExactly64RunsOrBoxesPerNode) {
  // The framework caps runs and boxes at 64 too, so a rich text with more
  // runs arrives here with exactly that many: the cap is inclusive.
  constexpr int kEntries = 64;
  const auto message = [](const std::string& members) {
    return R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
           R"({"id":8,"fontSize":1,"backgroundColor":null,)" +
           members + "}]}";
  };
  std::string spans;
  std::string boxes;
  for (int i = 0; i < kEntries; ++i) {
    spans += R"({"text":"a","fontSize":1},)";
    boxes += R"({"rect":[0,0,1,1],"backgroundColor":1},)";
  }
  spans.pop_back();
  boxes.pop_back();
  for (const std::string& members :
       {R"("spans":[)" + spans + "]", R"("boxes":[)" + boxes + "]"}) {
    const std::string text = message(members);
    InspectorSidecarUpdate parsed;
    ASSERT_TRUE(ParseInspectorSidecar(text.data(), text.size(), &parsed));
    EXPECT_EQ(parsed.nodes[0].spans.size() + parsed.nodes[0].boxes.size(),
              static_cast<size_t>(kEntries));
  }
}

TEST(InspectorSidecarTest, RejectsWrongTypesAndBadRects) {
  const auto message = [](const std::string& node) {
    return R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)" +
           node + "]}";
  };
  const auto rejected = [&message](const std::string& node) {
    const std::string text = message(node);
    EXPECT_FALSE(ValidateInspectorSidecar(text.data(), text.size()));
  };
  const std::string base = R"("fontSize":1,"backgroundColor":null)";
  // scrollable is a boolean or absent.
  rejected(R"({"id":8,)" + base + R"(,"scrollable":1})");
  rejected(R"({"id":8,)" + base + R"(,"scrollable":"true"})");
  // Every base member is required, whatever else the node carries.
  rejected(R"({"id":8,"backgroundColor":null,"scrollable":true})");
  rejected(R"({"id":8,"fontSize":1,"scrollable":true})");
  rejected(R"({"fontSize":1,"backgroundColor":null})");
  // The rect of a box and of a Span node's paragraph are four finite edges.
  rejected(R"({"id":8,)" + base +
           R"(,"boxes":[{"rect":[1,2,3],"backgroundColor":1}])");
  const std::string rect_as_text = "\"0,0,1,1\"";
  rejected(R"({"id":8,)" + base + R"(,"boxes":[{"rect":)" + rect_as_text +
           R"(,"backgroundColor":1}])");
  rejected(R"({"id":8,)" + base +
           R"(,"boxes":[{"rect":[1,2,3,null],"backgroundColor":1}])");
  rejected(R"({"id":8,)" + base + R"(,"span":true,"rect":[1,2,3]})");
  rejected(R"({"id":8,)" + base + R"(,"span":true,"rect":7})");
  // The rect belongs to a Span node.
  rejected(R"({"id":8,)" + base + R"(,"rect":[1,2,3,4]})");
}

TEST(InspectorSidecarTest, ParsesTheRectOfASpanNodesParagraph) {
  const std::string message =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":22,"backgroundColor":null,"span":true,)"
      R"("rect":[1,2,3,4.5]},)"
      R"({"id":9,"fontSize":22,"backgroundColor":null,"span":true}]})";
  InspectorSidecarUpdate parsed;
  ASSERT_TRUE(ParseInspectorSidecar(message.data(), message.size(), &parsed));
  ASSERT_EQ(parsed.nodes.size(), 2u);
  EXPECT_TRUE(parsed.nodes[0].has_rect);
  EXPECT_EQ(parsed.nodes[0].rect, SkRect::MakeLTRB(1, 2, 3, 4.5f));
  // Absent, the Span node keeps its own rect.
  EXPECT_FALSE(parsed.nodes[1].has_rect);
}

TEST(InspectorSidecarTest, KeepsTextAfterAnEmbeddedNul) {
  // jsonEncode writes U+0000 as "\u0000", so the message carries no raw NUL
  // byte; the decoded text must not stop at the embedded one.
  const std::string message =
      R"({"version":1,"viewId":0,"epoch":1,"sequence":3,"nodes":[)"
      R"({"id":8,"fontSize":1,"backgroundColor":null,)"
      R"("spans":[{"text":"A\u0000B","fontSize":1}]}]})";
  InspectorSidecarUpdate parsed;
  ASSERT_TRUE(ParseInspectorSidecar(message.data(), message.size(), &parsed));
  EXPECT_EQ(parsed.nodes[0].spans[0].text, std::string("A\0B", 3));
}

}  // namespace testing
}  // namespace flutter
