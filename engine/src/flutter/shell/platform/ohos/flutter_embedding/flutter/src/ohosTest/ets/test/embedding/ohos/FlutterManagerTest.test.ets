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
import { beforeAll, describe, expect, it } from '@ohos/hypium';
import { window } from '@kit.ArkUI';
import UIAbility from '@ohos.app.ability.UIAbility';
import FlutterManager, { FullScreenListener, DragDropCallback, DefaultFullScreenListener } from '../../../../../main/ets/embedding/ohos/FlutterManager';
import FlutterNapi from '../../../../../main/ets/embedding/engine/FlutterNapi';
import { FlutterView } from '../../../../../main/ets/view/FlutterView';
import { FakeAbility, FakeAbilityContext, FakeRect, FakeWindow, FakeWindowStage,
  regularRequest, dialogRequest, tooltipRequest, popupRequest } from './windowing/Fakes';
import { WindowConstraints } from '../../../../../main/ets/embedding/ohos/windowing/WindowingUtils';
import { TooltipWindowHost } from '../../../../../main/ets/embedding/ohos/windowing/TooltipWindowHost';
import { PopupWindowHost } from '../../../../../main/ets/embedding/ohos/windowing/PopupWindowHost';
import common from '@ohos.app.ability.common';
import { Context } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import Any from '../../../../../main/ets/plugin/common/Any';

/** Ability whose hostedViewId is 0 before the manager stamps it. */
class HostedViewIdHolder {
  hostedViewId: number = 0;
  // bindEntryAbilityToView reads the view through this (real FlutterAbility
  // carries it; the fake has none).
  getFlutterView(): FlutterView | null {
    return null;
  }
}
class DragDropCallbackImpl implements DragDropCallback {
  do(event: Object, extraParams: string): void {
    // no-op
  }
}
class TestFullScreenListener implements FullScreenListener {
  useFullScreen(): boolean { return false; }
  setUseFullScreen(_useFullScreen: boolean, _context?: Context | null | undefined): void {}
  setUseFullScreenForFreeWindow(_useFullScreen: boolean, _context?: Context | null | undefined): void {}
  onScreenStateChanged(_data: window.WindowStatusType): void {}
}

class SystemBarCall {
  bar: string;
  visible: boolean;
  animation: boolean | undefined;

  constructor(bar: string, visible: boolean, animation: boolean | undefined) {
    this.bar = bar;
    this.visible = visible;
    this.animation = animation;
  }
}

/** Local recording seams; the shared windowing fakes remain unchanged. */
class ManagerWindowFake extends FakeWindow {
  systemBarCalls: Array<SystemBarCall> = new Array<SystemBarCall>();
  freeWindowCalls: number = 0;
  throwOnFreeWindowCall: number = -1;
  throwOnSystemBar: boolean = false;
  freeWindowResult: Any = undefined;
  decorProbeResult: Any = undefined;
  throwOnDecorProbe: boolean = false;
  throwOnWindowStatus: boolean = false;

  setSpecificSystemBarEnabled(specificSystemBar: string, isVisible: boolean,
    enableAnimation?: boolean): void {
    this.systemBarCalls.push(new SystemBarCall(specificSystemBar, isVisible, enableAnimation));
    if (this.throwOnSystemBar) {
      throw new Error('system-bar-failed');
    }
  }

  isInFreeWindowMode(): boolean {
    this.freeWindowCalls += 1;
    if (this.freeWindowCalls === this.throwOnFreeWindowCall) {
      throw new Error('free-window-probe-failed');
    }
    if (this.freeWindowResult !== undefined) {
      return this.freeWindowResult as boolean;
    }
    return this.inFreeWindowMode;
  }

  getWindowDecorVisible(): boolean {
    if (this.throwOnDecorProbe) {
      throw new Error('decor-probe-failed');
    }
    if (this.decorProbeResult !== undefined) {
      return this.decorProbeResult as boolean;
    }
    return super.getWindowDecorVisible();
  }

  getWindowStatus(): window.WindowStatusType {
    if (this.throwOnWindowStatus) {
      throw new Error('window-status-failed');
    }
    return super.getWindowStatus();
  }
}

class ManagerStageFake extends FakeWindowStage {
  onCount: number = 0;
  offCount: number = 0;
  throwOnOff: boolean = false;

  on(event: string, callback: Function): void {
    this.onCount += 1;
    super.on(event, callback);
  }

  off(event: string, callback: Function): void {
    this.offCount += 1;
    if (this.throwOnOff) {
      throw new Error('stage-off-failed');
    }
    super.off(event, callback);
  }
}

class ManagerAbilityFake extends FakeAbility {
  hostedViewId: number = 0;
}

class PaddingViewFake {
  topCalls: Array<number | undefined> = new Array<number | undefined>();
  bottomCalls: Array<number | undefined> = new Array<number | undefined>();

  setPaddingTop(paddingTop?: number): void {
    this.topCalls.push(paddingTop);
  }

  setPaddingBottom(paddingBottom?: number): void {
    this.bottomCalls.push(paddingBottom);
  }
}

/** A completely isolated manager and its fake ability/stage/window triple. */
class ManagerFixture {
  manager: FlutterManager;
  ability: ManagerAbilityFake;
  stage: ManagerStageFake;
  mainWindow: ManagerWindowFake;
  context: Context;

  constructor() {
    this.manager = new FlutterManager();
    this.ability = new ManagerAbilityFake();
    this.stage = new ManagerStageFake();
    this.mainWindow = new ManagerWindowFake();
    this.context = getContext();
    this.ability.context = this.context as common.UIAbilityContext;
    this.stage.mainWindow = this.mainWindow as ESObject as window.Window;
    const ability = this.ability as ESObject as UIAbility;
    this.manager.pushUIAbility(ability);
    this.manager.pushWindowStage(ability, this.stage as ESObject as window.WindowStage);
  }

  dispose(): void {
    const ability = this.ability as ESObject as UIAbility;
    this.manager.popWindowStage(ability);
    this.manager.popUIAbility(ability);
  }
}

class RecordingTooltipHost extends TooltipWindowHost {
  positionCalls: number = 0;
  sizeCalls: Array<Array<number>> = new Array<Array<number>>();

  constructor(manager: FlutterManager, viewId: number) {
    super(manager, viewId, tooltipRequest(0));
  }

  updatePosition(): Promise<void> {
    this.positionCalls += 1;
    return Promise.resolve();
  }

  didUpdateViewSize(width: number, height: number): void {
    this.sizeCalls.push([width, height]);
  }
}

class RecordingPopupHost extends PopupWindowHost {
  positionCalls: number = 0;
  sizeCalls: Array<Array<number>> = new Array<Array<number>>();

  constructor(manager: FlutterManager, viewId: number) {
    super(manager, viewId, popupRequest(0));
  }

  updatePosition(): Promise<void> {
    this.positionCalls += 1;
    return Promise.resolve();
  }

  didUpdateViewSize(width: number, height: number): void {
    this.sizeCalls.push([width, height]);
  }
}

class CascadeHostFake {
  viewId: number;
  closeCount: number = 0;
  parent: UIAbility | null = null;
  throwsOnClose: boolean;

  constructor(viewId: number, throwsOnClose: boolean = false) {
    this.viewId = viewId;
    this.throwsOnClose = throwsOnClose;
  }

  closeForCascade(parent: UIAbility): void {
    this.closeCount += 1;
    this.parent = parent;
    if (this.throwsOnClose) {
      throw new Error('cascade-close-failed');
    }
  }
}

class ManagerHostFake {
  window: Any = null;
  ability: Any = null;
  views: Array<Any> = new Array<Any>();

  setWindow(win: Any): void {
    this.window = win;
  }

  setAbility(ability: Any): void {
    this.ability = ability;
  }

  setFlutterView(view: Any): void {
    this.views.push(view);
  }
}

function sleep(time: number): Promise<void> {
  return new Promise<void>((resolve: Function) => setTimeout(resolve, time));
}

const flutterManager: FlutterManager = FlutterManager.getInstance();
const uiAbility = flutterManager.getUIAbility(getContext());

export default function FlutterManagerTest() {
  describe('FlutterManagerTest', () => {
    beforeAll(async () => {
      // Skip beforeAll setup in JsUnit env (uiAbility is null when not in
      // a UIAbility lifecycle). The it() tests below don't depend on
      // beforeAll setup succeeding.
      if (uiAbility === null || uiAbility === undefined) {
        return;
      }
      const windowStage = flutterManager.getWindowStage(uiAbility);
      await sleep(1000);
      flutterManager.pushWindowStage(uiAbility, windowStage);
      await sleep(1000);
      flutterManager.popWindowStage(uiAbility);
      await sleep(1000);
      flutterManager.pushUIAbility(uiAbility);
      await sleep(1000);
      flutterManager.popUIAbility(uiAbility);

    })

    it('TestSetFullScreenListener', 0, async (done: Function) => {
      class MyFullScreenListener implements FullScreenListener {
        useFullScreen(): boolean {
          return true;
        }

        setUseFullScreen(useFullScreen: boolean): void {
          console.info("uitest: setUseFullScreen useFullScreen " + useFullScreen);
        }

        setUseFullScreenForFreeWindow(useFullScreen: boolean): void {
          console.info("uitest: setUseFullScreenForFreeWindow useFullScreen " + useFullScreen);
        }

        onScreenStateChanged(data: window.WindowStatusType): void {
          console.info("uitest: onScreenStateChanged");
        }
      }

      const listener: FullScreenListener = new MyFullScreenListener();
      flutterManager.setFullScreenListener(listener);
      await sleep(1000);
      const result = flutterManager.getFullScreenListener();
      expect(result).not().assertNull();
      done();
    })

    it('TestFullScreen', 0, async (done: Function) => {
      const result = flutterManager.useFullScreen();
      expect(result).assertTrue();
      flutterManager.setUseFullScreen(result);
      flutterManager.clear();
      done();
    })

    it('TestSetUseFullScreenForFreeWindow', 0, (done: Function) => {
      class RecordingFullScreenListener implements FullScreenListener {
        freeWindowArg: boolean = false;
        callCount: number = 0;

        useFullScreen(): boolean {
          return true;
        }

        setUseFullScreen(useFullScreen: boolean): void {
        }

        setUseFullScreenForFreeWindow(useFullScreen: boolean): void {
          this.freeWindowArg = useFullScreen;
          this.callCount = this.callCount + 1;
        }

        onScreenStateChanged(data: window.WindowStatusType): void {
        }
      }

      const listener = new RecordingFullScreenListener();
      flutterManager.setFullScreenListener(listener);

      flutterManager.setUseFullScreenForFreeWindow(true, null);
      expect(listener.callCount).assertEqual(1);
      expect(listener.freeWindowArg).assertTrue();

      flutterManager.setUseFullScreenForFreeWindow(false, null);
      expect(listener.callCount).assertEqual(2);
      expect(listener.freeWindowArg).assertEqual(false);
      done();
    })

    it('TestIsInFreeWindowModeSupported', 0, (done: Function) => {
      const result = flutterManager.isInFreeWindowModeSupported(null);
      expect(result === true || result === false).assertTrue();
      done();
    })

    it('TestIsInFreeMultiWindowMode', 0, (done: Function) => {
      const result = flutterManager.isInFreeMultiWindowMode(null);
      expect(result === true || result === false).assertTrue();
      done();
    })

    it('TestMultiWindowBookkeeping', 0, (done: Function) => {
      const ability = new FakeAbility() as ESObject as UIAbility;
      // Implicit view 0 has no main view yet.
      expect(flutterManager.getHostWindowByView(0)).assertUndefined();
      expect(flutterManager.getWindowStage(ability)).assertUndefined();
      expect(flutterManager.getHostWindowByView(9001)).assertUndefined();
      done();
    })

    it('TestRegisterViewAbilityAdoptsView0', 0, (done: Function) => {
      const holder = new HostedViewIdHolder();
      const ability = holder as ESObject as UIAbility;
      flutterManager.pushUIAbility(ability);
      try {
        flutterManager.registerViewAbility(0, ability);
        expect(flutterManager.getAbilityByView(0) === ability).assertTrue();
        // Registration adopts view 0's window; with no windowStage (UT env)
        // the adopted host fails attach and removes itself — nothing dangles.
        expect(flutterManager.getHostWindowByView(0)).assertUndefined();
      } finally {
        flutterManager.popUIAbility(ability);
      }
      done();
    })

    it('TestRegisterViewAbilityStampsHostedViewId', 0, (done: Function) => {
      const holder = new HostedViewIdHolder();
      const ability = holder as ESObject as UIAbility;
      try {
        flutterManager.registerViewAbility(9501, ability);
        expect(holder.hostedViewId).assertEqual(9501);
        // A later registration re-stamps (no guard — the registrar owns the id).
        flutterManager.registerViewAbility(9502, ability);
        expect(holder.hostedViewId).assertEqual(9502);
        expect(flutterManager.getAbilityByView(9502) === ability).assertTrue();
      } finally {
        flutterManager.popUIAbility(ability);
      }
      done();
    })

    it('TestGetAbilityByViewIdMapBookkeeping', 0, (done: Function) => {
      // viewId→ability bookkeeping: the first 0-registrar is the main
      // ability; a spawned registration keys its own numeric id; a later
      // 0-registration cannot clobber the incumbent. Entries live for the
      // process (view ids are monotonic — a dead ability's entry is inert).
      const main = new HostedViewIdHolder();
      const mainAbility = main as ESObject as UIAbility;
      const spawned = new HostedViewIdHolder();
      const spawnedAbility = spawned as ESObject as UIAbility;
      flutterManager.pushUIAbility(mainAbility);
      flutterManager.pushUIAbility(spawnedAbility);
      // Isolation: entries live for the process, so earlier suites may have
      // recorded the implicit view id already — and this test must not leak
      // its own registrations into later suites either.
      flutterManager.deleteViewAbility(0);
      flutterManager.deleteViewAbility(9801);
      try {
        flutterManager.registerViewAbility(0, mainAbility);
        expect(flutterManager.getAbilityByView(0) === mainAbility).assertTrue();
        flutterManager.registerViewAbility(9801, spawnedAbility);
        expect(flutterManager.getAbilityByView(9801) === spawnedAbility).assertTrue();
        flutterManager.registerViewAbility(0, spawnedAbility);
        expect(flutterManager.getAbilityByView(0) === mainAbility).assertTrue();
      } finally {
        flutterManager.deleteViewAbility(0);
        flutterManager.deleteViewAbility(9801);
        flutterManager.popUIAbility(mainAbility);
        flutterManager.popUIAbility(spawnedAbility);
      }
      done();
    })

    it('TestSetSubWindowPageName', 0, (done: Function) => {
      flutterManager.setSubWindowPageName('pages/MyWindowPage');
      expect(flutterManager.subWindowPage()).assertEqual('pages/MyWindowPage');
      flutterManager.setSubWindowPageName('');
      expect(flutterManager.subWindowPage()).assertEqual('pages/MyWindowPage');
      done();
    })

    it('TestCreateWindowPerArchetype', 0, (done: Function) => {
      // No parent ability resolves in the UT process → every host fails attach
      // cleanly and removes itself. Covers all four per-archetype creators
      // (dialog: both the modal parent set and the modeless sentinel).
      try {
        flutterManager.createRegularWindow(9101, regularRequest(200, 150, 'host'));
        flutterManager.createDialogWindow(9102, dialogRequest(999, 200, 150, 'dialog'));
        flutterManager.createDialogWindow(9103, dialogRequest(-1, 200, 150, 'modeless'));
        flutterManager.createTooltipWindow(9104, tooltipRequest(999));
        flutterManager.createPopupWindow(9105, popupRequest(999));
      } catch (e) {
      }
      expect(flutterManager.getHostWindowByView(9101)).assertUndefined();
      done();
    })

    it('TestCreateRegularWindowAndBindEntry', 0, (done: Function) => {
      try {
        flutterManager.createRegularWindow(9110, regularRequest(300, 200, 'win'));
        flutterManager.bindEntryAbilityToView(9111, regularRequest(300, 200, 'adopted'));
      } catch (e) {
      }
      done();
    })

    it('TestWindowPropertySettersNoHost', 0, (done: Function) => {
      // The napi setters resolve the host via getHostWindowByView(); an untracked view
      // resolves to undefined and the call is a logged no-op.
      const flutterNapi = new FlutterNapi();
      try {
        expect(flutterManager.getHostWindowByView(9201)).assertUndefined();
        flutterNapi.setWindowSize(9201, 100, 100);
        flutterNapi.setWindowTitle(9201, 't');
        flutterNapi.setWindowMaximized(9201, true);
        flutterNapi.setWindowMinimized(9201, true);
        flutterNapi.setWindowFullscreen(9201, true);
        const constraints = new WindowConstraints();
        constraints.hasViewConstraints = true;
        constraints.viewMinWidth = 50;
        constraints.viewMinHeight = 50;
        constraints.viewMaxWidth = 500;
        constraints.viewMaxHeight = 500;
        flutterNapi.setWindowConstraints(9201, constraints);
        flutterNapi.activateWindow(9201);
      } catch (e) {
      }
      done();
    })

    it('TestDestroyWindowHostGuards', 0, (done: Function) => {
      const flutterNapi = new FlutterNapi();
      try {
        flutterNapi.destroyWindowHost(0);
        flutterNapi.destroyWindowHost(9202);
      } catch (e) {
      }
      done();
    })

    it('TestNotifyWindowActivated', 0, (done: Function) => {
      try {
        flutterManager.notifyWindowActivated(9204, true);
        flutterManager.notifyWindowActivated(9204, false);
      } catch (e) {
      }
      done();
    })

    it('TestCascadeCloseChildrenNoHosts', 0, (done: Function) => {
      const ability = new FakeAbility() as ESObject as UIAbility;
      try {
        flutterManager.cascadeCloseChildren(ability);
      } catch (e) {
      }
      done();
    })

    it('TestExitApplicationNoMainHost', 0, (done: Function) => {
      try {
        flutterManager.exitApplication();
      } catch (e) {
      }
      done();
    })

    // NOTE: TestDensityPixels was dropped — the manager no longer carries a
    // density accessor (the seam moved to FlutterWindowHost.densityPixels).

    // NOTE: ensureParentRectListener / ensureSubWindowRectListener (and the
    // throttled reanchor path) were removed by the upstream windowing-anchor
    // refactor in oh-3.44.9-dev; the specs covering them are dropped here.

    it('TestRemoveHostDoesNotThrow', 0, (done: Function) => {
      // Registered and unknown numeric viewId removals (covers removeHost only).
      flutterManager.removeHost(9302);
      flutterManager.removeHost(9303);
      done();
    })

    it('TestDragCallbacksAccessors', 0, async (done: Function) => {
      const enterCbs = flutterManager.getDragEnterCbs();
      const moveCbs = flutterManager.getDragMoveCbs();
      const leaveCbs = flutterManager.getDragLeaveCbs();
      const dropCbs = flutterManager.getDropCbs();
      expect(enterCbs).not().assertNull();
      expect(moveCbs).not().assertNull();
      expect(leaveCbs).not().assertNull();
      expect(dropCbs).not().assertNull();
      done();
    })

    it('TestAddRemoveDragCallbacks', 0, async (done: Function) => {
      const cb: DragDropCallback = new DragDropCallbackImpl();
      const enterId = flutterManager.addDragEnterCb(cb);
      const moveId = flutterManager.addDragMoveCb(cb);
      const leaveId = flutterManager.addDragLeaveCb(cb);
      const dropId = flutterManager.addDropCb(cb);
      flutterManager.removeDragEnterCb(enterId);
      flutterManager.removeDragMoveCb(moveId);
      flutterManager.removeDragLeaveCb(leaveId);
      flutterManager.removeDropCb(dropId);
      done();
    })

    it('TestHasFlutterView', 0, async (done: Function) => {
      const result = flutterManager.hasFlutterView('non-existent-view');
      expect(result).assertFalse();
      done();
    })

    it('TestGetFlutterViewById', 0, async (done: Function) => {
      const view = flutterManager.getFlutterView('non-existent-view');
      expect(view).assertNull();
      done();
    })

    it('TestDeleteFlutterView', 0, async (done: Function) => {
      let threw = false;
      try { flutterManager.deleteFlutterView('non-existent'); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
      done();
    })

    it('TestGetUIAbility with no context', 0, () => {
      const ability = flutterManager.getUIAbility();
      expect(ability).not().assertNull();
    })

    it('TestGetUIAbility with context', 0, () => {
      const ctx = getContext();
      const ability = flutterManager.getUIAbility(ctx);
      expect(ability).not().assertNull();
    })

    it('TestGetWindowId does not throw', 0, () => {
      const ctx = getContext();
      let threw = false;
      try { flutterManager.getWindowId(getContext()); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('TestGetNextFlutterViewId returns string', 0, () => {
      const id = flutterManager.getNextFlutterViewId();
      expect(typeof id).assertEqual('string');
    })

    it('TestSetSpecificSystemBarEnabled does not throw with non-existent view', 0, () => {
      let threw = false;
      try {
        flutterManager.setSpecificSystemBarEnabled('non-existent', 'status', true);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('TestHandleWindowDecorSafeArea does not throw', 0, () => {
      const ctx = getContext();
      let threw = false;
      try {
        flutterManager.handleWindowDecorSafeArea('non-existent', ctx);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('TestSetFullScreenChangeListener does not throw', 0, () => {
      let threw = false;
      try {
        const listener: FullScreenListener = new TestFullScreenListener();
        flutterManager.setFullScreenListener(listener);
      } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('TestPopUIAbility does not throw', 0, () => {
      let threw = false;
      try { const ctx = getContext();
      const ability = flutterManager.getUIAbility(ctx);
      if (ability) { flutterManager.popUIAbility(ability); } } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })

    it('TestIsWindowDecorSafeAreaAvoidSupported does not throw', 0, () => {
      const ctx = getContext();
      let threw = false;
      try { flutterManager.isWindowDecorSafeAreaAvoidSupported(ctx); } catch (e) { threw = true; }
      expect(threw).assertEqual(false);
    })
  })

  describe('FlutterManager.covSupplement', () => {
    it('setSpecificSystemBarEnabled applies status bar padding and arguments', 0, () => {
      const fixture = new ManagerFixture();
      const view = new PaddingViewFake();
      fixture.manager.registerFlutterView('status-view', view as ESObject as FlutterView);
      fixture.mainWindow.avoidArea.topRect.height = 24;
      try {
        fixture.manager.setSpecificSystemBarEnabled('status-view', 'status', false, true,
          fixture.context);
        expect(fixture.mainWindow.systemBarCalls.length).assertEqual(1);
        const call = fixture.mainWindow.systemBarCalls[0];
        expect(call.bar).assertEqual('status');
        expect(call.visible).assertEqual(false);
        expect(call.animation).assertEqual(true);
        expect(view.topCalls.length).assertEqual(1);
        expect(view.topCalls[0]).assertEqual(24);
        expect(view.bottomCalls.length).assertEqual(0);
      } finally {
        fixture.dispose();
      }
    })

    it('setSpecificSystemBarEnabled routes both navigation bar types', 0, () => {
      const fixture = new ManagerFixture();
      const view = new PaddingViewFake();
      fixture.manager.registerFlutterView('navigation-view', view as ESObject as FlutterView);
      try {
        fixture.mainWindow.avoidArea.bottomRect.height = 0;
        fixture.manager.setSpecificSystemBarEnabled('navigation-view', 'navigation', true, false,
          fixture.context);
        expect(view.bottomCalls.length).assertEqual(0);

        fixture.mainWindow.avoidArea.bottomRect.height = 18;
        fixture.manager.setSpecificSystemBarEnabled('navigation-view', 'navigationIndicator', false,
          true, fixture.context);
        expect(fixture.mainWindow.systemBarCalls.length).assertEqual(2);
        expect(fixture.mainWindow.systemBarCalls[0].bar).assertEqual('navigation');
        expect(fixture.mainWindow.systemBarCalls[1].bar).assertEqual('navigationIndicator');
        expect(view.bottomCalls.length).assertEqual(1);
        expect(view.bottomCalls[0]).assertEqual(18);
      } finally {
        fixture.dispose();
      }
    })

    it('handleWindowDecorSafeArea follows window decoration state', 0, () => {
      const fixture = new ManagerFixture();
      const view = new PaddingViewFake();
      fixture.manager.registerFlutterView('decor-view', view as ESObject as FlutterView);
      try {
        fixture.mainWindow.windowStatus = window.WindowStatusType.MAXIMIZE;
        fixture.manager.handleWindowDecorSafeArea('decor-view', fixture.context);
        expect(view.topCalls.length).assertEqual(0);
        if (deviceInfo.sdkApiVersion < 18) {
          return;
        }

        fixture.mainWindow.windowStatus = window.WindowStatusType.FLOATING;
        fixture.mainWindow.decorVisible = true;
        fixture.manager.handleWindowDecorSafeArea('decor-view', fixture.context);
        expect(view.topCalls.length).assertEqual(1);
        expect(view.topCalls[0]).assertUndefined();

        fixture.mainWindow.decorVisible = false;
        fixture.mainWindow.titleButtonRect = null;
        fixture.manager.handleWindowDecorSafeArea('decor-view', fixture.context);
        expect(view.topCalls.length).assertEqual(2);
        expect(view.topCalls[1]).assertUndefined();

        fixture.mainWindow.titleButtonRect = new FakeRect(0, 0, 20, 14) as ESObject as window.Rect;
        fixture.manager.handleWindowDecorSafeArea('decor-view', fixture.context);
        expect(view.topCalls.length).assertEqual(3);
        expect(view.topCalls[2]).assertEqual(vp2px(14));
      } finally {
        fixture.dispose();
      }
    })

    it('position and size updates route only to matching host types', 0, () => {
      const manager = new FlutterManager();
      const tooltip = new RecordingTooltipHost(manager, 9401);
      const popup = new RecordingPopupHost(manager, 9402);
      const state: Any = manager as Any;
      state.windowHosts.set(9401, tooltip);
      state.windowHosts.set(9402, popup);
      try {
        manager.updateTooltipPosition(9402);
        manager.updatePopupPosition(9401);
        expect(tooltip.positionCalls).assertEqual(0);
        expect(popup.positionCalls).assertEqual(0);

        manager.updateTooltipPosition(9401);
        manager.updatePopupPosition(9402);
        expect(tooltip.positionCalls).assertEqual(1);
        expect(popup.positionCalls).assertEqual(1);

        manager.didUpdateViewSize(9401, 320, 180);
        manager.didUpdateViewSize(9402, 640, 360);
        manager.didUpdateViewSize(9999, 1, 1);
        expect(tooltip.sizeCalls.length).assertEqual(1);
        expect(tooltip.sizeCalls[0][0]).assertEqual(320);
        expect(tooltip.sizeCalls[0][1]).assertEqual(180);
        expect(popup.sizeCalls.length).assertEqual(1);
        expect(popup.sizeCalls[0][0]).assertEqual(640);
        expect(popup.sizeCalls[0][1]).assertEqual(360);
      } finally {
        manager.removeHost(9401);
        manager.removeHost(9402);
      }
    })

    it('window stage listener registration is idempotent and removable', 0, () => {
      const fixture = new ManagerFixture();
      const ability = fixture.ability as ESObject as UIAbility;
      const stage = fixture.stage as ESObject as window.WindowStage;
      try {
        expect(fixture.stage.onCount).assertEqual(1);
        fixture.manager.pushWindowStage(ability, stage);
        expect(fixture.stage.onCount).assertEqual(1);
        expect(fixture.manager.getWindowStage(ability) === stage).assertTrue();

        fixture.manager.popWindowStage(ability);
        expect(fixture.stage.offCount).assertEqual(1);
        expect(fixture.manager.getWindowStage(ability)).assertUndefined();
        fixture.manager.popWindowStage(ability);
        expect(fixture.stage.offCount).assertEqual(1);
      } finally {
        fixture.dispose();
      }
    })

    it('free window probes return values and contain API failures', 0, () => {
      const fixture = new ManagerFixture();
      try {
        fixture.mainWindow.inFreeWindowMode = true;
        const supported = fixture.manager.isInFreeWindowModeSupported(fixture.context);
        expect(supported).assertEqual(deviceInfo.sdkApiVersion >= 22);
        expect(fixture.manager.isInFreeMultiWindowMode(fixture.context))
          .assertEqual(deviceInfo.sdkApiVersion >= 22);
        if (deviceInfo.sdkApiVersion >= 22) {
          fixture.mainWindow.inFreeWindowMode = false;
          expect(fixture.manager.isInFreeMultiWindowMode(fixture.context)).assertEqual(false);

          fixture.mainWindow.throwOnFreeWindowCall = fixture.mainWindow.freeWindowCalls + 1;
          expect(fixture.manager.isInFreeWindowModeSupported(fixture.context)).assertEqual(false);

          fixture.mainWindow.inFreeWindowMode = true;
          fixture.mainWindow.throwOnFreeWindowCall = fixture.mainWindow.freeWindowCalls + 2;
          expect(fixture.manager.isInFreeMultiWindowMode(fixture.context)).assertEqual(false);
        }
      } finally {
        fixture.dispose();
      }
    })

    it('cascadeCloseChildren checks the main ability and continues after failure', 0, () => {
      const manager = new FlutterManager();
      const main = new ManagerAbilityFake();
      const mainAbility = main as ESObject as UIAbility;
      const otherAbility = new ManagerAbilityFake() as ESObject as UIAbility;
      const throwingHost = new CascadeHostFake(9501, true);
      const recordingHost = new CascadeHostFake(9502);
      const state: Any = manager as Any;
      manager.registerViewAbility(0, mainAbility);
      state.windowHosts.set(9501, throwingHost);
      state.windowHosts.set(9502, recordingHost);
      try {
        manager.cascadeCloseChildren(otherAbility);
        expect(throwingHost.closeCount).assertEqual(0);
        expect(recordingHost.closeCount).assertEqual(0);

        manager.cascadeCloseChildren(mainAbility);
        expect(throwingHost.closeCount).assertEqual(1);
        expect(recordingHost.closeCount).assertEqual(1);
        expect(throwingHost.parent === mainAbility).assertTrue();
        expect(recordingHost.parent === mainAbility).assertTrue();
      } finally {
        manager.removeHost(9501);
        manager.removeHost(9502);
        manager.deleteViewAbility(0);
      }
    })

    it('exitApplication terminates the main ability and handles rejection', 0,
      async (done: Function) => {
        const manager = new FlutterManager();
        const ability = new ManagerAbilityFake();
        const context = new FakeAbilityContext();
        ability.context = context as ESObject as common.UIAbilityContext;
        const uiAbility = ability as ESObject as UIAbility;
        manager.registerViewAbility(0, uiAbility);
        try {
          manager.exitApplication();
          expect(context.terminateCount).assertEqual(1);

          context.rejectTerminate = true;
          manager.exitApplication();
          await sleep(0);
          expect(context.terminateCount).assertEqual(2);
        } finally {
          manager.deleteViewAbility(0);
        }
        done();
      })

    it('DefaultFullScreenListener preserves minimize and maps screen states', 0, () => {
      const listener = new DefaultFullScreenListener();
      expect(listener.useFullScreen()).assertEqual(true);
      listener.onScreenStateChanged(window.WindowStatusType.MINIMIZE);
      expect(listener.useFullScreen()).assertEqual(true);
      listener.onScreenStateChanged(window.WindowStatusType.UNDEFINED);
      expect(listener.useFullScreen()).assertEqual(false);
      listener.onScreenStateChanged(window.WindowStatusType.MINIMIZE);
      expect(listener.useFullScreen()).assertEqual(false);
      listener.onScreenStateChanged(window.WindowStatusType.FULL_SCREEN);
      expect(listener.useFullScreen()).assertEqual(true);
      listener.onScreenStateChanged(window.WindowStatusType.UNDEFINED);
      listener.onScreenStateChanged(window.WindowStatusType.SPLIT_SCREEN);
      expect(listener.useFullScreen()).assertEqual(true);
      listener.onScreenStateChanged(window.WindowStatusType.UNDEFINED);
      listener.onScreenStateChanged(window.WindowStatusType.FLOATING);
      expect(listener.useFullScreen()).assertEqual(true);
      listener.onScreenStateChanged(window.WindowStatusType.UNDEFINED);
      listener.onScreenStateChanged(window.WindowStatusType.MAXIMIZE);
      expect(listener.useFullScreen()).assertEqual(true);
    })

    it('DefaultFullScreenListener setters use the isolated manager stage', 0, () => {
      const managerClass: Any = FlutterManager as Any;
      const previousInstance: Any = managerClass.instance;
      const fixture = new ManagerFixture();
      const listener = new DefaultFullScreenListener();
      try {
        managerClass.instance = fixture.manager;
        listener.setUseFullScreen(false, fixture.context);
        expect(listener.useFullScreen()).assertEqual(false);
        listener.onScreenStateChanged(window.WindowStatusType.FULL_SCREEN);
        expect(listener.useFullScreen()).assertEqual(false);

        listener.setUseFullScreenForFreeWindow(true, fixture.context);
        expect(listener.useFullScreen()).assertEqual(true);
        expect(fixture.mainWindow.fullScreenLayoutCalls.length).assertEqual(2);
        expect(fixture.mainWindow.fullScreenLayoutCalls[0]).assertEqual(false);
        expect(fixture.mainWindow.fullScreenLayoutCalls[1]).assertEqual(true);
        expect(fixture.mainWindow.maximizeCount).assertEqual(deviceInfo.sdkApiVersion >= 14 ? 1 : 0);
      } finally {
        managerClass.instance = previousInstance;
        fixture.dispose();
      }
      expect(FlutterManager.getInstance() === previousInstance).assertTrue();
    })
  })

  describe('FlutterManager.additionalCoverage', () => {
    it('drag callback lists copy registered values before removal', 0, () => {
      const manager = new FlutterManager();
      const callback = new DragDropCallbackImpl();
      const enter = manager.addDragEnterCb(callback);
      const move = manager.addDragMoveCb(callback);
      const leave = manager.addDragLeaveCb(callback);
      const drop = manager.addDropCb(callback);
      expect(manager.getDragEnterCbs().length).assertEqual(1);
      expect(manager.getDragMoveCbs().length).assertEqual(1);
      expect(manager.getDragLeaveCbs().length).assertEqual(1);
      expect(manager.getDropCbs().length).assertEqual(1);
      manager.removeDragEnterCb(enter);
      manager.removeDragMoveCb(move);
      manager.removeDragLeaveCb(leave);
      manager.removeDropCb(drop);
      expect(manager.getDragEnterCbs().length).assertEqual(0);
    });

    it('spawned ability names and view deletion preserve registry invariants', 0, () => {
      const manager = new FlutterManager();
      manager.setSpawnedAbilityName('CustomRegularAbility');
      expect(manager.spawnedAbilityName()).assertEqual('CustomRegularAbility');
      manager.setSpawnedAbilityName('');
      expect(manager.spawnedAbilityName()).assertEqual('CustomRegularAbility');

      const view = new PaddingViewFake();
      manager.registerFlutterView('view-delete', view as Any as FlutterView);
      expect(manager.hasFlutterView('view-delete')).assertEqual(true);
      (manager as Any).putFlutterView('view-delete');
      expect(manager.getFlutterView('view-delete')).assertNull();
      manager.registerFlutterView('view-delete', view as Any as FlutterView);
      manager.deleteFlutterView('view-delete', view as Any as FlutterView);
      expect(manager.getFlutterView('view-delete')).assertNull();
    });

    it('registerViewAbility forwards an existing view and duplicate bind is a no-op', 0, () => {
      const fixture = new ManagerFixture();
      const host = new ManagerHostFake();
      const view = new PaddingViewFake();
      const ability = fixture.ability as Any as UIAbility;
      (fixture.manager as Any).windowHosts.set(71, host);
      fixture.manager.registerFlutterView('71', view as Any as FlutterView);
      try {
        fixture.manager.registerViewAbility(71, ability);
        expect(fixture.ability.hostedViewId).assertEqual(71);
        expect(host.window === fixture.mainWindow).assertEqual(true);
        expect(host.ability === ability).assertEqual(true);
        expect(host.views.length).assertEqual(2);
        expect(host.views[1] === view).assertEqual(true);

        fixture.manager.bindEntryAbilityToView(71, regularRequest(100, 100, 'duplicate'));
        expect((fixture.manager as Any).windowHosts.get(71) === host).assertEqual(true);
      } finally {
        fixture.manager.removeHost(71);
        fixture.manager.deleteViewAbility(71);
        fixture.dispose();
      }
    });

    it('native activation failure is contained and the static method is restored', 0, () => {
      const manager = new FlutterManager();
      const napiClass: Any = FlutterNapi as Any;
      const original: Any = napiClass.nativeNotifyWindowActivated;
      napiClass.nativeNotifyWindowActivated = (_viewId: number, _activated: boolean): void => {
        throw new Error('activation-failed');
      };
      try {
        manager.notifyWindowActivated(72, true);
      } finally {
        napiClass.nativeNotifyWindowActivated = original;
      }
      expect(napiClass.nativeNotifyWindowActivated === original).assertEqual(true);
    });

    it('exitApplication contains a synchronous terminateSelf failure', 0, () => {
      const manager = new FlutterManager();
      const ability = new ManagerAbilityFake();
      const context = new FakeAbilityContext();
      context.terminateThrows = true;
      ability.context = context as Any as common.UIAbilityContext;
      manager.registerViewAbility(0, ability as Any as UIAbility);
      try {
        manager.exitApplication();
        expect(context.terminateCount).assertEqual(1);
      } finally {
        manager.deleteViewAbility(0);
      }
    });

    it('window stage off failure still removes listener bookkeeping', 0, () => {
      const fixture = new ManagerFixture();
      const ability = fixture.ability as Any as UIAbility;
      fixture.stage.throwOnOff = true;
      try {
        fixture.manager.popWindowStage(ability);
        expect(fixture.manager.getWindowStage(ability)).assertUndefined();
        fixture.manager.popWindowStage(ability);
        expect(fixture.stage.offCount).assertEqual(1);
      } finally {
        fixture.stage.throwOnOff = false;
        fixture.dispose();
      }
    });

    it('free window and window id guards handle absent and invalid windows', 0, () => {
      const fixture = new ManagerFixture();
      const mainWindow = fixture.stage.mainWindow;
      try {
        fixture.stage.mainWindow = undefined;
        expect(fixture.manager.isInFreeWindowModeSupported(fixture.context)).assertEqual(false);
        expect(fixture.manager.isInFreeMultiWindowMode(fixture.context)).assertEqual(false);
        expect(fixture.manager.getWindowId(fixture.context)).assertEqual(0);

        fixture.stage.mainWindow = mainWindow;
        fixture.mainWindow.freeWindowResult = 1;
        expect(fixture.manager.isInFreeWindowModeSupported(fixture.context)).assertEqual(false);
        expect(fixture.manager.isInFreeMultiWindowMode(fixture.context)).assertEqual(false);

        fixture.stage.getMainThrows = true;
        expect(fixture.manager.getWindowId(fixture.context)).assertEqual(0);
        fixture.stage.getMainThrows = false;

        fixture.manager.popWindowStage(fixture.ability as Any as UIAbility);
        expect(fixture.manager.getWindowId(fixture.context)).assertEqual(0);
      } finally {
        fixture.stage.mainWindow = mainWindow;
        fixture.dispose();
      }
    });

    it('system bar failures and missing window objects are contained', 0, () => {
      const fixture = new ManagerFixture();
      const view = new PaddingViewFake();
      const mainWindow = fixture.stage.mainWindow;
      const ability = fixture.ability as Any as UIAbility;
      fixture.manager.registerFlutterView('system-bar-guard', view as Any as FlutterView);
      try {
        fixture.manager.popWindowStage(ability);
        fixture.manager.setSpecificSystemBarEnabled('system-bar-guard', 'status', true, false,
          fixture.context);
        expect(fixture.mainWindow.systemBarCalls.length).assertEqual(0);

        fixture.manager.pushWindowStage(ability, fixture.stage as Any as window.WindowStage);
        fixture.stage.mainWindow = undefined;
        fixture.manager.setSpecificSystemBarEnabled('system-bar-guard', 'status', true, false,
          fixture.context);
        expect(fixture.mainWindow.systemBarCalls.length).assertEqual(0);

        fixture.stage.mainWindow = mainWindow;
        fixture.mainWindow.throwOnSystemBar = true;
        fixture.manager.setSpecificSystemBarEnabled('system-bar-guard', 'status', true, false,
          fixture.context);
        expect(fixture.mainWindow.systemBarCalls.length).assertEqual(1);
      } finally {
        fixture.stage.mainWindow = mainWindow;
        fixture.dispose();
      }
    });

    it('window decoration probes handle missing and throwing APIs', 0, () => {
      const fixture = new ManagerFixture();
      const view = new PaddingViewFake();
      const mainWindow = fixture.stage.mainWindow;
      fixture.manager.registerFlutterView('decor-guard', view as Any as FlutterView);
      try {
        fixture.manager.handleWindowDecorSafeArea('missing-decor-view', fixture.context);
        fixture.stage.mainWindow = undefined;
        expect(fixture.manager.isWindowDecorSafeAreaAvoidSupported(fixture.context)).assertEqual(false);
        fixture.manager.handleWindowDecorSafeArea('decor-guard', fixture.context);

        fixture.stage.mainWindow = mainWindow;
        fixture.mainWindow.decorProbeResult = 1;
        expect(fixture.manager.isWindowDecorSafeAreaAvoidSupported(fixture.context)).assertEqual(false);
        fixture.mainWindow.decorProbeResult = undefined;
        fixture.mainWindow.throwOnDecorProbe = true;
        expect(fixture.manager.isWindowDecorSafeAreaAvoidSupported(fixture.context)).assertEqual(false);
        fixture.mainWindow.throwOnDecorProbe = false;
        fixture.mainWindow.throwOnWindowStatus = true;
        fixture.manager.handleWindowDecorSafeArea('decor-guard', fixture.context);
        expect(view.topCalls.length).assertEqual(0);
      } finally {
        fixture.stage.mainWindow = mainWindow;
        fixture.dispose();
      }
    });

    it('DefaultFullScreenListener enters immersive maximize when supported', 0, () => {
      const managerClass: Any = FlutterManager as Any;
      const previous: Any = managerClass.instance;
      const fixture = new ManagerFixture();
      const listener = new DefaultFullScreenListener();
      try {
        managerClass.instance = fixture.manager;
        if (deviceInfo.deviceType === '2in1' && deviceInfo.sdkApiVersion >= 14) {
          listener.setUseFullScreen(true, fixture.context);
          expect(fixture.mainWindow.maximizeCount).assertEqual(1);
          expect(listener.useFullScreen()).assertEqual(true);
        }
      } finally {
        managerClass.instance = previous;
        fixture.dispose();
      }
      expect(managerClass.instance === previous).assertEqual(true);
    });
  });
}
