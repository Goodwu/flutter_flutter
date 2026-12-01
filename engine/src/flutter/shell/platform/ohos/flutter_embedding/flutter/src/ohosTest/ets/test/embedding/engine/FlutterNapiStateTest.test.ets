/*
 * Copyright (C) 2024 Huawei Device Co., Ltd.
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
import FlutterNapi, { HybridCompositionHandler, AccessibilityDelegate }
  from '../../../../../main/ets/embedding/engine/FlutterNapi';
import { PlatformMessageHandler } from '../../../../../main/ets/embedding/engine/dart/PlatformMessageHandler';
import { EngineLifecycleListener } from '../../../../../main/ets/embedding/engine/FlutterEngine';
import { Action } from '../../../../../main/ets/embedding/engine/systemchannels/AccessibilityChannel';
import Any from '../../../../../main/ets/plugin/common/Any';
import FlutterManager from '../../../../../main/ets/embedding/ohos/FlutterManager';
import TouchEventProcessor from '../../../../../main/ets/embedding/ohos/TouchEventProcessor';
import { WindowConstraints } from '../../../../../main/ets/embedding/ohos/windowing/WindowingUtils';
import resourceManager from '@ohos.resourceManager';
import window from '@ohos.window';
import { setShellHolderIdForGuardTest } from './CoveragePierceHelpers';
import { describe, expect, it } from '@ohos/hypium';

/**
 * State-machine / pure-logic coverage for FlutterNapi.
 *
 * Uses a fresh FlutterNapi instance per test so the private-field injections
 * never leak between cases (the existing FlutterNapiTest shares one instance).
 * All native-bound happy paths (isAttached()==true leading into `flutter.*`
 * calls) are intentionally avoided; we drive the detached / guard / cached /
 * injected arms that are pure ETS state logic. Static `hasInit` mutations are
 * save/restored around each use to stay order-independent.
 */

class FakePlatformMessageHandler implements PlatformMessageHandler {
  fromDartCount: number = 0;
  responseCount: number = 0;
  lastChannel: string = '';

  handleMessageFromDart(channel: String, _message: ArrayBuffer, _replyId: number, _messageData: number): void {
    this.fromDartCount++;
    this.lastChannel = channel as string;
  }

  handlePlatformMessageResponse(_replyId: number, _reply: ArrayBuffer): void {
    this.responseCount++;
  }
}

class FakeHybridCompositionHandler implements HybridCompositionHandler {
  displayPlatformViewCount: number = 0;
  displayOverlayCount: number = 0;
  displayMutatorsCount: number = 0;
  hidePlatformViewCount: number = 0;
  showOverlayCount: number = 0;
  hideOverlayCount: number = 0;
  beginFrameCount: number = 0;
  endFrameCount: number = 0;

  onDisplayPlatformViewHybrid(_viewId: number, _x: number, _y: number, _width: number,
    _height: number, _viewWidth: number, _viewHeight: number): void {
    this.displayPlatformViewCount++;
  }

  onDisplayOverlayHybrid(_viewId: number, _x: number, _y: number, _width: number, _height: number): void {
    this.displayOverlayCount++;
  }

  onDisplayMutatorsHybrid(_viewId: number, _data: number[]): void {
    this.displayMutatorsCount++;
  }

  hidePlatformViewHybrid(_viewId: number): void {
    this.hidePlatformViewCount++;
  }

  showOverlaySurfaceHybrid(): void {
    this.showOverlayCount++;
  }

  hideOverlaySurfaceHybrid(): void {
    this.hideOverlayCount++;
  }

  onBeginFrameHybrid(): void {
    this.beginFrameCount++;
  }

  onEndFrameHybrid(): void {
    this.endFrameCount++;
  }
}

class FakeEngineLifecycleListener implements EngineLifecycleListener {
  restartCount: number = 0;
  willDestroyCount: number = 0;

  onPreEngineRestart(): void {
    this.restartCount++;
  }

  onEngineWillDestroy(): void {
    this.willDestroyCount++;
  }
}

class FakeAccessibilityDelegate implements AccessibilityDelegate {
  stateCount: number = 0;
  lastState: Boolean | null = null;

  accessibilityStateChange(state: Boolean): void {
    this.stateCount++;
    this.lastState = state;
  }
}

class FakeInspectorFrameNode {
  id: number = 7;
}

class FakeWindowManager {
  tooltipViewId: number = -1;
  popupViewId: number = -1;
  sizeViewId: number = -1;
  width: number = -1;
  height: number = -1;

  updateTooltipPosition(viewId: number): void {
    this.tooltipViewId = viewId;
  }

  updatePopupPosition(viewId: number): void {
    this.popupViewId = viewId;
  }

  didUpdateViewSize(viewId: number, width: number, height: number): void {
    this.sizeViewId = viewId;
    this.width = width;
    this.height = height;
  }
}

class FakeWindowHost {
  destroyCount: number = 0;
  activateCount: number = 0;
  width: number = -1;
  height: number = -1;
  title: string = '';
  maximized: boolean | null = null;
  minimized: boolean | null = null;
  fullscreen: boolean | null = null;
  limits: window.WindowLimits | null = null;

  destroy(): void {
    this.destroyCount++;
  }

  setWindowSize(width: number, height: number): void {
    this.width = width;
    this.height = height;
  }

  setWindowTitle(title: string): void {
    this.title = title;
  }

  setWindowMaximized(maximized: boolean): void {
    this.maximized = maximized;
  }

  setWindowMinimized(minimized: boolean): void {
    this.minimized = minimized;
  }

  setWindowFullscreen(fullscreen: boolean): void {
    this.fullscreen = fullscreen;
  }

  setWindowLimits(limits: window.WindowLimits): void {
    this.limits = limits;
  }

  activate(): void {
    this.activateCount++;
  }
}

class FakeTouchEventProcessor {
  touchCount: number = 0;
  mouseCount: number = 0;
  axisCount: number = 0;
  lastTouch: Array<string> | null = null;
  lastMouse: Array<string> | null = null;
  lastAxis: Array<string> | null = null;

  postTouchEvent(strings: Array<string>): void {
    this.touchCount++;
    this.lastTouch = strings;
  }

  postMouseEvent(strings: Array<string>): void {
    this.mouseCount++;
    this.lastMouse = strings;
  }

  postAxisEvent(strings: Array<string>): void {
    this.axisCount++;
    this.lastAxis = strings;
  }
}

export default function FlutterNapiStateTest() {
  describe('FlutterNapiStateTest', () => {

    it('TestCheckImplementedBothArms', 0, () => {
      const napi = new FlutterNapi();
      // default hasImplemented=false -> L258 T (log) -> returns false
      expect(napi.checkImplemented('m')).assertEqual(false);
      napi.hasImplemented = true;
      expect(napi.checkImplemented('m')).assertEqual(true);
    })

    it('TestIsAttachedBothArms', 0, () => {
      const napi = new FlutterNapi();
      expect(napi.isAttached()).assertEqual(false);
      napi.nativeShellHolderId = 5;
      expect(napi.isAttached()).assertEqual(true);
    })

    it('TestNotifyLowMemoryWarningBothArms', 0, () => {
      // detached: L342 T -> log + return
      const detached = new FlutterNapi();
      let threw = false;
      try {
        detached.notifyLowMemoryWarning();
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
      // attached: L342 F -> empty-stub nativeNotifyLowMemoryWarning (no throw)
      const attached = new FlutterNapi();
      attached.nativeShellHolderId = 5;
      threw = false;
      try {
        attached.notifyLowMemoryWarning();
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    })

    it('TestHandlePlatformMessageResponseCallsHandler', 0, () => {
      const napi = new FlutterNapi();
      const handler = new FakePlatformMessageHandler();
      napi.platformMessageHandler = handler;
      napi.handlePlatformMessageResponse(1, new ArrayBuffer(0));
      expect(handler.responseCount).assertEqual(1);
    })

    it('TestHandlePlatformMessageResponseNoHandler', 0, () => {
      const napi = new FlutterNapi();
      let threw = false;
      try {
        napi.handlePlatformMessageResponse(1, new ArrayBuffer(0));
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    })

    it('TestHandlePlatformMessageDispatchWhenReady', 0, () => {
      const napi = new FlutterNapi();
      const handler = new FakePlatformMessageHandler();
      napi.platformMessageHandler = handler;
      napi.handlePlatformMessage('test/channel', new ArrayBuffer(0), 2, 3);
      expect(handler.fromDartCount).assertEqual(1);
      expect(handler.lastChannel).assertEqual('test/channel');
    })

    it('TestHandlePlatformMessageQueuesDuringPreload', 0, () => {
      const napi = new FlutterNapi();
      const handler = new FakePlatformMessageHandler();
      napi.platformMessageHandler = handler;
      napi.setPreloading(); // ready = false
      napi.handlePlatformMessage('queued/channel', new ArrayBuffer(0), 2, 3);
      expect(handler.fromDartCount).assertEqual(0); // not dispatched
      napi.processPendingMessages(); // drains queue
      expect(handler.fromDartCount).assertEqual(1);
      expect(handler.lastChannel).assertEqual('queued/channel');
    })

    it('TestSetPreloadingSecondCallNoop', 0, () => {
      const napi = new FlutterNapi();
      napi.setPreloading(); // first: L640 T
      expect((napi as Any).firstPreloading).assertEqual(false);
      (napi as Any).readyForHandleMessage = true;
      napi.setPreloading(); // second: L640 F (firstPreloading already false)
      expect((napi as Any).readyForHandleMessage).assertEqual(true);
    })

    it('TestProcessPendingMessagesEmptyNoHandler', 0, () => {
      const napi = new FlutterNapi();
      let threw = false;
      try {
        napi.processPendingMessages();
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    })

    it('TestProcessPendingMessagesKeepsWhenNoHandler', 0, () => {
      const napi = new FlutterNapi();
      napi.handlePlatformMessage('no/handler', new ArrayBuffer(0), 1, 0); // enqueued
      napi.processPendingMessages(); // while(1>0 && null-handler) -> false, stays queued
      expect((napi as Any).pendingMessages.length).assertEqual(1);
    })

    it('TestLifecycleListenerDispatchAndRemove', 0, () => {
      const napi = new FlutterNapi();
      const listener = new FakeEngineLifecycleListener();
      napi.addEngineLifecycleListener(listener);
      napi.onPreEngineRestart();
      expect(listener.restartCount).assertEqual(1);
      napi.removeEngineLifecycleListener(listener);
      napi.onPreEngineRestart();
      expect(listener.restartCount).assertEqual(1); // removed, no dispatch
    })

    it('TestHybridDispatchCallsHandler', 0, () => {
      const napi = new FlutterNapi();
      const handler = new FakeHybridCompositionHandler();
      (napi as Any).hybridCompositionHandler = handler;
      napi.onDisplayPlatformViewHybrid(1, 0, 0, 10, 10, 10, 10);
      napi.onDisplayOverlayHybrid(1, 0, 0, 10, 10);
      napi.onDisplayMutatorsHybrid(1, [1, 2]);
      napi.hidePlatformViewHybrid(1);
      napi.showOverlaySurfaceHybrid();
      napi.hideOverlaySurfaceHybrid();
      napi.onBeginFrameHybrid();
      napi.onEndFrameHybrid();
      expect(handler.displayPlatformViewCount).assertEqual(1);
      expect(handler.displayOverlayCount).assertEqual(1);
      expect(handler.displayMutatorsCount).assertEqual(1);
      expect(handler.hidePlatformViewCount).assertEqual(1);
      expect(handler.showOverlayCount).assertEqual(1);
      expect(handler.hideOverlayCount).assertEqual(1);
      expect(handler.beginFrameCount).assertEqual(1);
      expect(handler.endFrameCount).assertEqual(1);
    })

    it('TestHybridDispatchNoHandler', 0, () => {
      const napi = new FlutterNapi();
      let threw = false;
      try {
        napi.onDisplayPlatformViewHybrid(1, 0, 0, 10, 10, 10, 10);
        napi.onDisplayOverlayHybrid(1, 0, 0, 10, 10);
        napi.onDisplayMutatorsHybrid(1, [1]);
        napi.hidePlatformViewHybrid(1);
        napi.showOverlaySurfaceHybrid();
        napi.hideOverlaySurfaceHybrid();
        napi.onBeginFrameHybrid();
        napi.onEndFrameHybrid();
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    })

    it('TestDispatchSemanticsActionBothArms', 0, () => {
      const detached = new FlutterNapi();
      let threw = false;
      try {
        detached.dispatchSemanticsAction(1, Action.TAP, 1);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // detached: else arm
      const attached = new FlutterNapi();
      attached.nativeShellHolderId = 5;
      threw = false;
      try {
        attached.dispatchSemanticsAction(1, Action.TAP, 1);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // attached: empty-stub T arm
    })

    it('TestSetAccessibilityDelegateBothArms', 0, () => {
      const delegate = new FakeAccessibilityDelegate();
      const detached = new FlutterNapi();
      let threw = false;
      try {
        detached.setAccessibilityDelegate(delegate, 1);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // detached: else arm
      const attached = new FlutterNapi();
      attached.nativeShellHolderId = 5;
      attached.setAccessibilityDelegate(delegate, 1); // T arm: stores delegate
      expect(attached.accessibilityDelegate).assertEqual(delegate);
    })

    it('TestAccessibilityStateChangeDelegateCalled', 0, () => {
      const napi = new FlutterNapi();
      const delegate = new FakeAccessibilityDelegate();
      napi.accessibilityDelegate = delegate;
      let threw = false;
      try {
        napi.accessibilityStateChange(true);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // L1012 T, L1016 F (detached)
      expect(delegate.stateCount).assertEqual(1);
      expect(delegate.lastState).assertEqual(true);
    })

    it('TestAccessibilityStateChangeNoDelegate', 0, () => {
      const napi = new FlutterNapi();
      let threw = false;
      try {
        napi.accessibilityStateChange(true);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // L1012 F, L1016 F
    })

    it('TestIsHybridCompositionEnabledCachedValues', 0, () => {
      const napi = new FlutterNapi();
      (napi as Any).hybridCompositionEnabledCached = true;
      expect(napi.isHybridCompositionEnabled()).assertEqual(true);
      (napi as Any).hybridCompositionEnabledCached = false;
      expect(napi.isHybridCompositionEnabled()).assertEqual(false);
    })

    it('TestIsHybridCompositionEnabledDetached', 0, () => {
      const napi = new FlutterNapi();
      // cached null -> L811 F; nativeShellHolderId null -> L814 T -> false
      expect(napi.isHybridCompositionEnabled()).assertEqual(false);
    })

    it('TestOnTouchEventDetached', 0, () => {
      const napi = new FlutterNapi();
      let threw = false;
      try {
        napi.onTouchEvent([]);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // L1366 F: detached no-op
    })

    it('TestOnTouchEventHybridEnabledSkips', 0, () => {
      const napi = new FlutterNapi();
      napi.nativeShellHolderId = 5;
      (napi as Any).hybridCompositionEnabledCached = true; // isHybridCompositionEnabled L811 T
      // arbiter null -> hasTextureViews false -> L1369 T -> return before postTouchEvent
      let threw = false;
      try {
        napi.onTouchEvent([]);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    })

    it('TestSpawnReturnsPresetInstance', 0, () => {
      const napi = new FlutterNapi();
      const preset = new FlutterNapi();
      (napi as Any).nextSpawnNapi = preset;
      const ret = napi.spawn('f', 'p', 'r', ['a']);
      expect(ret).assertEqual(preset); // L519 T
      expect((napi as Any).nextSpawnNapi).assertEqual(null); // cleared
    })

    it('TestSpawnAsyncReturnsPresetInstance', 0, async (done: Function) => {
      const napi = new FlutterNapi();
      const preset = new FlutterNapi();
      (napi as Any).nextSpawnNapi = preset;
      const ret = await napi.spawnAsync('f', 'p', 'r', ['a']);
      expect(ret).assertEqual(preset); // L545 T
      expect((napi as Any).nextSpawnNapi).assertEqual(null);
      done();
    })

    it('TestDetachedMessageGuardsNoThrow', 0, () => {
      const napi = new FlutterNapi();
      let threw = false;
      try {
        napi.dispatchEmptyPlatformMessage('ch', 1);
        napi.dispatchPlatformMessage('ch', new ArrayBuffer(0), 0, 1);
        napi.invokePlatformMessageEmptyResponseCallback(1);
        napi.invokePlatformMessageResponseCallback(1, new ArrayBuffer(0), 0);
        napi.setSemanticsEnabledWithRespId(true, 1);
        napi.setSemanticsEnabled(true);
        napi.setFontWeightScale(1.0);
        napi.setFlutterNavigationAction(1, true);
        napi.dispatchTouchToEngine([]);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    })

    it('TestTextureDetachedGuardReturns', 0, () => {
      const napi = new FlutterNapi();
      expect(napi.registerTexture(1)).assertEqual(0);
      expect(napi.getTextureNativeWindowId(1)).assertEqual(0);
      expect(napi.getTextureNativeWindowPtr(1)).assertEqual(BigInt('0'));
      expect(napi.setExternalNativeImage(1, 0)).assertEqual(false);
      expect(napi.setExternalNativeImagePtr(1, BigInt('0'))).assertEqual(false);
      expect(napi.resetExternalTexture(1, false)).assertEqual(0);
    })

    it('TestTextureDetachedNoThrow', 0, () => {
      const napi = new FlutterNapi();
      let threw = false;
      try {
        napi.unregisterTexture(1);
        napi.setTextureBackGroundColor(1, 0xFFFFFFFF);
        napi.setTextureBufferSize(1, 100, 100);
        napi.notifyTextureResizing(1, 100, 100);
        napi.enableFrameCache(true);
        napi.setPipVisible(true);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false);
    })

    it('TestOnFirstFramePreloadSetsFlag', 0, () => {
      const napi = new FlutterNapi();
      napi.onFirstFrame(1); // L671 T: preload flag set
      expect(napi.isPreloadedFlutterUi).assertEqual(true);
      expect(napi.isDisplayingFlutterUi).assertEqual(false);
    })

    it('TestOnFirstFrameNotPreloadStateMachine', 0, () => {
      const napi = new FlutterNapi();
      napi.onFirstFrame(0); // L671 F -> processPendingMessages, L675 F -> set displaying
      expect(napi.isDisplayingFlutterUi).assertEqual(true);
      napi.onFirstFrame(0); // L675 T: already displaying -> early return
      expect(napi.isDisplayingFlutterUi).assertEqual(true);
    })

    it('TestXComponentDisPatchMouseWheelNonMouse', 0, () => {
      const napi = new FlutterNapi();
      const event: PanGestureEvent = {
        offsetX: 0,
        offsetY: 0,
        velocityX: 0,
        velocityY: 0,
        fingerList: [],
        velocity: 0,
        target: null as ESObject as EventTarget,
        timestamp: 0,
        source: SourceType.Unknown,
        pressure: 0,
        tiltX: 0,
        tiltY: 0,
        sourceTool: SourceTool.Unknown
      };
      let threw = false;
      try {
        napi.xComponentDisPatchMouseWheel('xc', 'type', event);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // L1091 T: not a mouse source
    })

    it('TestXComponentDisPatchMouseWheelNoValidFinger', 0, () => {
      const napi = new FlutterNapi();
      const event: PanGestureEvent = {
        offsetX: 0,
        offsetY: 0,
        velocityX: 0,
        velocityY: 0,
        fingerList: [],
        velocity: 0,
        target: null as ESObject as EventTarget,
        timestamp: 0,
        source: SourceType.Mouse,
        pressure: 0,
        tiltX: 0,
        tiltY: 0,
        sourceTool: SourceTool.Unknown
      };
      let threw = false;
      try {
        napi.xComponentDisPatchMouseWheel('xc', 'type', event);
      } catch (_e) {
        threw = true;
      }
      expect(threw).assertEqual(false); // L1091 F + L1095 T: mouse but no valid finger
    })

    it('TestInspectorDetachedGuards', 0, () => {
      const napi = new FlutterNapi();
      const frameNode = new FakeInspectorFrameNode();
      napi.registerInspectorTreeGetter(frameNode);
      napi.unregisterInspectorTreeGetter(frameNode);
      expect(napi.nativeShellHolderId).assertEqual(null);
      expect(napi.isAttached()).assertEqual(false);
    })

    it('TestHasInitFalseGuards', 0, () => {
      const savedHasInit: boolean = (FlutterNapi as Any).hasInit as boolean;
      (FlutterNapi as Any).hasInit = false;
      try {
        const napi = new FlutterNapi();
        napi.attachToNative();
        expect(napi.nativeShellHolderId).assertEqual(null);
        napi.runBundleAndSnapshotFromLibrary('bundle', 'main', 'main.dart',
          {} as resourceManager.ResourceManager, ['--trace-startup']);
        expect(napi.isRunningDart).assertEqual(false);
        expect(napi.nativeShellHolderId).assertEqual(null);
      } finally {
        (FlutterNapi as Any).hasInit = savedHasInit;
      }
      expect((FlutterNapi as Any).hasInit).assertEqual(savedHasInit);
    })

    it('TestZeroHolderMessageGuards', 0, () => {
      const napi = new FlutterNapi();
      setShellHolderIdForGuardTest(napi, 0);
      napi.dispatchEmptyPlatformMessage('zero/empty', 11);
      napi.dispatchPlatformMessage('zero/data', new ArrayBuffer(4), 2, 12);
      napi.invokePlatformMessageEmptyResponseCallback(13);
      napi.invokePlatformMessageResponseCallback(14, new ArrayBuffer(3), 1);
      expect(napi.nativeShellHolderId).assertEqual(0);
      expect(napi.isAttached()).assertEqual(true);
    })

    it('TestAccessibilityDetachedDoesNotStoreDelegate', 0, () => {
      const napi = new FlutterNapi();
      const delegate = new FakeAccessibilityDelegate();
      napi.setAccessibilityDelegate(delegate, 21);
      napi.accessibilityStateChange(false);
      expect(napi.accessibilityDelegate).assertEqual(null);
      expect(delegate.stateCount).assertEqual(0);
      expect(delegate.lastState).assertEqual(null);
    })

    it('TestTextureDetachedAndZeroHolderGuardMatrix', 0, () => {
      const pixelMap = {} as PixelMap;
      const detached = new FlutterNapi();
      detached.setTextureBackGroundPixelMap(31, pixelMap);
      expect(detached.getTextureNativeWindowId(31)).assertEqual(0);
      expect(detached.getTextureNativeWindowPtr(31)).assertEqual(BigInt('0'));
      expect(detached.setExternalNativeImage(31, 32)).assertEqual(false);
      expect(detached.setExternalNativeImagePtr(31, BigInt('32'))).assertEqual(false);
      expect(detached.resetExternalTexture(31, true)).assertEqual(0);
      expect(detached.nativeShellHolderId).assertEqual(null);

      const zero = new FlutterNapi();
      setShellHolderIdForGuardTest(zero, 0);
      zero.setTextureBackGroundPixelMap(41, pixelMap);
      expect(zero.getTextureNativeWindowId(41)).assertEqual(0);
      expect(zero.getTextureNativeWindowPtr(41)).assertEqual(BigInt('0'));
      expect(zero.setExternalNativeImage(41, 42)).assertEqual(false);
      expect(zero.setExternalNativeImagePtr(41, BigInt('42'))).assertEqual(false);
      expect(zero.resetExternalTexture(41, false)).assertEqual(0);
      expect(zero.nativeShellHolderId).assertEqual(0);
    })

    it('TestWindowManagerForwardArguments', 0, () => {
      const napi = new FlutterNapi();
      const manager = new FakeWindowManager();
      const originalManager = FlutterManager.getInstance();
      const managerClass: Any = FlutterManager as Any;
      managerClass.instance = manager;
      try {
        napi.updateTooltipPosition(5101);
        napi.updatePopupPosition(5102);
        napi.didUpdateViewSize(5103, 640, 480);
        expect(manager.tooltipViewId).assertEqual(5101);
        expect(manager.popupViewId).assertEqual(5102);
        expect(manager.sizeViewId).assertEqual(5103);
        expect(manager.width).assertEqual(640);
        expect(manager.height).assertEqual(480);
      } finally {
        managerClass.instance = originalManager;
      }
      expect(FlutterManager.getInstance() === originalManager).assertEqual(true);
    })

    it('TestWindowHostForwardArguments', 0, () => {
      const viewId: number = 5201;
      const napi = new FlutterNapi();
      const host = new FakeWindowHost();
      const manager = new FlutterManager();
      const managerState: Any = manager as Any;
      const originalManager = FlutterManager.getInstance();
      const managerClass: Any = FlutterManager as Any;
      const constraints = new WindowConstraints();
      constraints.hasViewConstraints = true;
      constraints.viewMinWidth = 10;
      constraints.viewMinHeight = 20;
      constraints.viewMaxWidth = 300;
      constraints.viewMaxHeight = 400;
      managerClass.instance = manager;
      try {
        managerState.windowHosts.set(viewId, host);
        napi.destroyWindowHost(viewId);
        napi.setWindowSize(viewId, 640, 480);
        napi.setWindowTitle(viewId, 'state-title');
        napi.setWindowMaximized(viewId, true);
        napi.setWindowMinimized(viewId, false);
        napi.setWindowFullscreen(viewId, true);
        napi.setWindowConstraints(viewId, constraints);
        napi.activateWindow(viewId);

        expect(host.destroyCount).assertEqual(1);
        expect(host.width).assertEqual(640);
        expect(host.height).assertEqual(480);
        expect(host.title).assertEqual('state-title');
        expect(host.maximized).assertEqual(true);
        expect(host.minimized).assertEqual(false);
        expect(host.fullscreen).assertEqual(true);
        expect(host.limits?.minWidth).assertEqual(10);
        expect(host.limits?.minHeight).assertEqual(20);
        expect(host.limits?.maxWidth).assertEqual(300);
        expect(host.limits?.maxHeight).assertEqual(400);
        expect(host.activateCount).assertEqual(1);
      } finally {
        managerState.windowHosts.delete(viewId);
        managerClass.instance = originalManager;
      }
      expect(managerState.windowHosts.has(viewId)).assertEqual(false);
      expect(FlutterManager.getInstance() === originalManager).assertEqual(true);
    })

    it('TestMouseAxisAndTextureArbiterForwarding', 0, () => {
      const processor = new FakeTouchEventProcessor();
      const originalProcessor = TouchEventProcessor.getInstance();
      const processorClass: Any = TouchEventProcessor as Any;
      const napi = new FlutterNapi();
      processorClass.instance = processor;
      try {
        setShellHolderIdForGuardTest(napi, 0);
        (napi as Any).hybridCompositionEnabledCached = true;
        let arbiterCount: number = 0;
        napi.setTextureTouchArbiter((): boolean => {
          arbiterCount++;
          return true;
        });
        const touch: Array<string> = ['touch', '1'];
        const mouse: Array<string> = ['mouse', '2'];
        const axis: Array<string> = ['axis', '3'];
        napi.onTouchEvent(touch);
        napi.onMouseEvent(mouse);
        napi.onAxisEvent(axis);

        expect(arbiterCount).assertEqual(1);
        expect(processor.touchCount).assertEqual(1);
        expect(processor.mouseCount).assertEqual(1);
        expect(processor.axisCount).assertEqual(1);
        expect(processor.lastTouch === touch).assertEqual(true);
        expect(processor.lastMouse === mouse).assertEqual(true);
        expect(processor.lastAxis === axis).assertEqual(true);

        napi.setTextureTouchArbiter((): boolean => false);
        napi.onTouchEvent(['ignored']);
        expect(processor.touchCount).assertEqual(1);
      } finally {
        processorClass.instance = originalProcessor;
      }
      expect(TouchEventProcessor.getInstance() === originalProcessor).assertEqual(true);
    })
  })
}
