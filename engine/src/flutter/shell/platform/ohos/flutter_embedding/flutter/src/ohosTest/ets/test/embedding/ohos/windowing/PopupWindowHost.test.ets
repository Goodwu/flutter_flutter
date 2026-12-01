/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, expect, it, Level } from '@ohos/hypium';
import window from '@ohos.window';
import { PopupWindowHost } from
  '../../../../../../main/ets/embedding/ohos/windowing/PopupWindowHost';
import { BirthPlacement } from
  '../../../../../../main/ets/embedding/ohos/windowing/TooltipWindowHost';
import { WindowPositionResult } from
  '../../../../../../main/ets/embedding/engine/FlutterNapi';
import { WindowArchetype } from
  '../../../../../../main/ets/embedding/ohos/windowing/WindowingUtils';
import { WindowHostContext } from
  '../../../../../../main/ets/embedding/ohos/windowing/WindowHostContext';
import { FlutterView } from '../../../../../../main/ets/view/FlutterView';
import FlutterEngine from '../../../../../../main/ets/embedding/engine/FlutterEngine';
import { FakeWindow, FakeHostContext, FakeRect, FakeFlutterView, FakeFlutterEngine,
  FakeTextInputHandler, fakeBusinessError, sleep, popupRequest } from './Fakes';

/** Concrete subclass exposing the protected hooks (tooltip-test parity). */
class TestPopupHost extends PopupWindowHost {
  constructor(ctx: WindowHostContext, viewId: number, parentViewId: number) {
    super(ctx, viewId, popupRequest(parentViewId));
  }

  // ---- computePlacementRect seams ----

  testDpr: number = 2.0;

  /** 0 → returns placePhysical (PHYSICAL px); else "no positioner". */
  placementRc: number = 1;
  placePhysical: window.Rect = { left: 160, top: 240, width: 250, height: 100 };

  /** Positioner args per call (child W/H, parent L/T/W/H, work L/T/W/H —
   * all PHYSICAL). */
  placementArgs: Array<number> = new Array<number>();
  placementCalls: number = 0;
  workAreaPhysicalRect: window.Rect = { left: 0, top: 0, width: 1000, height: 800 };

  protected computePlacement(pos: WindowPositionResult,
                             childSize: window.Size,
                             parentRect: window.Rect,
                             workArea: window.Rect): boolean {
    this.placementArgs = [childSize.width, childSize.height,
      parentRect.left, parentRect.top, parentRect.width, parentRect.height,
      workArea.left, workArea.top, workArea.width, workArea.height];
    this.placementCalls += 1;
    if (this.placementRc === 0) {
      pos.set(this.placePhysical.left, this.placePhysical.top,
        this.placePhysical.width, this.placePhysical.height);
      return true;
    }
    return false;
  }

  protected async workAreaPhysical(): Promise<window.Rect> {
    return this.workAreaPhysicalRect;
  }

  async systemWorkAreaForTest(): Promise<window.Rect> {
    return super.workAreaPhysical();
  }

  computePlacementForTest(): boolean {
    const pos = new WindowPositionResult();
    return super.computePlacement(pos, { width: 100, height: 50 },
      { left: 0, top: 0, width: 500, height: 500 },
      { left: 0, top: 0, width: 1000, height: 800 });
  }

  protected densityPixels(_parentWnd: window.Window | undefined): number {
    return this.testDpr;
  }

  async placementRectForTest(parentWnd: window.Window,
                             logical: window.Size): Promise<BirthPlacement> {
    return this.computePlacementRect(parentWnd, logical);
  }

  private lastPositionUpdate: Promise<void> | null = null;

  updatePosition(): Promise<void> {
    const pending = super.updatePosition();
    this.lastPositionUpdate = pending;
    return pending;
  }

  /** Awaits the exact Promise scheduled by didUpdateViewSize, without timers. */
  async waitForPositionUpdate(): Promise<void> {
    const pending = this.lastPositionUpdate;
    if (pending !== null) {
      await pending;
    }
  }
}

// Parent-move tracking / policy close is deliberately NOT host-side; the
// window's lifetime policy belongs to the framework.

/** Decorated parent: frame (100,200 1000x800) + (10,20) inset → content
 * rect (110,220 980x760) in physical px. */
function decoratedParent(): FakeWindow {
  const fake = new FakeWindow();
  fake.props.windowRect = new FakeRect(100, 200, 1000, 800) as ESObject as window.Rect;
  fake.props.drawableRect = new FakeRect(10, 20, 980, 760) as ESObject as window.Rect;
  return fake;
}

/** Host with `own` as its OS window and a view-0 parent host. */
function mountedHost(ctx: FakeHostContext, own: FakeWindow,
                     parent: FakeWindow, viewId: number): TestPopupHost {
  const parentHost = new TestPopupHost(ctx, 0, 0);
  parentHost.setWindow(parent as ESObject as window.Window);
  ctx.hosts.set('0', parentHost);
  const host = new TestPopupHost(ctx, viewId, 0);
  host.setWindow(own as ESObject as window.Window);
  return host;
}

/** Fully local attach fixture; the pre-registered child avoids real FlutterView
 * and FlutterEngine construction. */
class PopupAttachFixture {
  ctx: FakeHostContext = new FakeHostContext();
  parent: FakeWindow = new FakeWindow();
  own: FakeWindow = new FakeWindow();
  engine: FakeFlutterEngine = new FakeFlutterEngine();
  parentView: FakeFlutterView = new FakeFlutterView();
  childView: FakeFlutterView = new FakeFlutterView();
  host: TestPopupHost;

  constructor(viewId: number, hasParentView: boolean = true, hasEngine: boolean = true,
    hasChildView: boolean = true) {
    this.parent.subWindow = this.own as ESObject as window.Window;
    const parentHost = new TestPopupHost(this.ctx, 0, 0);
    parentHost.setWindow(this.parent as ESObject as window.Window);
    if (hasParentView) {
      this.parentView.attached = hasEngine;
      this.parentView.engine = hasEngine ? this.engine as ESObject as FlutterEngine : null;
      parentHost.setFlutterView(this.parentView as ESObject as FlutterView);
    }
    this.ctx.hosts.set('0', parentHost);
    this.host = new TestPopupHost(this.ctx, viewId, 0);
    if (hasChildView) {
      this.ctx.registerFlutterView(String(viewId), this.childView as ESObject as FlutterView);
      this.host.setFlutterView(this.childView as ESObject as FlutterView);
    }
  }
}

export default function popupWindowHostTest() {
  describe('PopupWindowHost.constructor', () => {
    it('passes the POPUP archetype', Level.LEVEL0, () => {
      const ctx = new FakeHostContext();
      const host: PopupWindowHost = new PopupWindowHost(ctx, 1, popupRequest(0));
      expect(host.archetype).assertEqual(WindowArchetype.POPUP);
      expect(host.viewId).assertEqual(1);
      expect(host.parentViewId).assertEqual(0);
    });
  });

  describe('PopupWindowHost.attach', () => {
    it('attaches a preregistered child and configures the popup window',
      Level.LEVEL0, async () => {
        const fixture = new PopupAttachFixture(20);
        const channel = fixture.engine.channel!;
        const previousHandler = new FakeTextInputHandler();
        channel.textInputMethodHandler = previousHandler;

        await fixture.host.attach();

        expect(fixture.parent.createSubWindowCount).assertEqual(1);
        expect(fixture.parent.createSubWindowName).assertEqual('Popup-20');
        const options = fixture.parent.createSubWindowOptions!;
        expect(options.title).assertEqual('Popup-20');
        expect(options.decorEnabled).assertEqual(false);
        expect(options.isModal).assertEqual(false);
        expect(options.maximizeSupported).assertEqual(false);
        const rect = options.windowRect!;
        expect(rect.left).assertEqual(-10000);
        expect(rect.top).assertEqual(-10000);
        expect(rect.width).assertEqual(800);
        expect(rect.height).assertEqual(400);
        expect(fixture.childView.attachCalls).assertEqual(1);
        expect(fixture.childView.attached).assertTrue();
        expect(channel.handlerHistory.length).assertEqual(1);
        expect(channel.handlerHistory[0]).assertEqual(previousHandler);
        expect(channel.textInputMethodHandler).assertEqual(previousHandler);
        expect(fixture.own.loadContentCount).assertEqual(1);
        expect(fixture.own.loadContentPage).assertEqual('pages/FlutterWindowPage');
        expect(fixture.own.focusableCalls.length).assertEqual(1);
        expect(fixture.own.focusableCalls[0]).assertEqual(false);
        expect(fixture.own.showCount).assertEqual(1);
        expect(fixture.own.lastShowOptions!.focusOnShow).assertEqual(false);
        expect(fixture.own.backgroundColor).assertEqual('#00000000');
        expect(fixture.own.shadowRadius).assertEqual(0);
        expect(fixture.own.cornerRadius).assertEqual(0);
        expect(fixture.parent.windowEventCb).not().assertUndefined();
        expect(fixture.parent.sizeChangeCb).not().assertUndefined();
        expect(fixture.own.destroyCount).assertEqual(0);
      });

    it('reports creation failure without attaching the child', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(21);
      fixture.parent.rejectCreateSubWindow = true;

      await fixture.host.attach();

      expect(fixture.parent.createSubWindowCount).assertEqual(1);
      expect(fixture.childView.attachCalls).assertEqual(0);
      expect(fixture.childView.detachCalls).assertEqual(0);
      expect(fixture.host.getWindow()).assertNull();
      expect(fixture.own.loadContentCount).assertEqual(0);
      expect(fixture.own.destroyCount).assertEqual(0);
      expect(fixture.ctx.removedHosts.includes(21)).assertTrue();
    });

    it('destroys the subwindow when content loading rejects', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(22);
      fixture.own.loadContentErr = fakeBusinessError(1300001);

      await fixture.host.attach();

      expect(fixture.childView.attachCalls).assertEqual(1);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.loadContentCount).assertEqual(1);
      expect(fixture.own.showCount).assertEqual(0);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.deletedViews.includes('22')).assertTrue();
      expect(fixture.ctx.removedHosts.includes(22)).assertTrue();
      expect(fixture.parent.windowEventCb).assertUndefined();
    });

    it('destroys the subwindow when showing rejects', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(23);
      fixture.own.rejectShow = true;

      await fixture.host.attach();

      expect(fixture.own.loadContentCount).assertEqual(1);
      expect(fixture.own.focusableCalls[0]).assertEqual(false);
      expect(fixture.own.showCount).assertEqual(1);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(23)).assertTrue();
      expect(fixture.parent.sizeChangeCb).assertUndefined();
    });

    it('rejects attach when the parent view is absent', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(24, false);

      await fixture.host.attach();

      expect(fixture.parent.createSubWindowCount).assertEqual(1);
      expect(fixture.childView.attachCalls).assertEqual(0);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.loadContentCount).assertEqual(0);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(24)).assertTrue();
    });

    it('rejects attach when the parent engine is absent', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(25, true, false);

      await fixture.host.attach();

      expect(fixture.childView.attachCalls).assertEqual(0);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.loadContentCount).assertEqual(0);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.deletedViews.includes('25')).assertTrue();
      expect(fixture.ctx.removedHosts.includes(25)).assertTrue();
    });

    it('creates a missing child then fails safely without an engine', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(50, true, false, false);

      await fixture.host.attach();

      const created = fixture.ctx.getFlutterView('50');
      expect(created).not().assertNull();
      expect(created!.getFlutterEngine()).assertNull();
      expect(created!.isAttachedToFlutterEngine()).assertEqual(false);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(50)).assertTrue();
      fixture.ctx.deleteFlutterView('50', created!);
    });

    it('keeps attach successful when focus and corner styling reject', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(26);
      fixture.own.rejectFocusable = true;
      fixture.own.rejectCornerRadius = true;

      await fixture.host.attach();

      expect(fixture.own.focusableCalls[0]).assertEqual(false);
      expect(fixture.own.focusable).assertEqual(true);
      expect(fixture.own.backgroundColor).assertEqual('#00000000');
      expect(fixture.own.shadowRadius).assertEqual(0);
      expect(fixture.own.cornerRadius).assertEqual(-1);
      expect(fixture.own.showCount).assertEqual(1);
      expect(fixture.own.destroyCount).assertEqual(0);
      expect(fixture.parent.windowEventCb).not().assertUndefined();
      expect(fixture.parent.sizeChangeCb).not().assertUndefined();
    });
  });

  describe('PopupWindowHost.computePlacementRect', () => {
    it('anchors at the positioner result verbatim (physical domain)',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const parent = decoratedParent();
        const host = new TestPopupHost(ctx, 5, 0);
        host.placementRc = 0;
        const birth = await host.placementRectForTest(
          parent as ESObject as window.Window, { width: 400, height: 200 });
        expect(birth.placed).assertTrue();
        expect(birth.rect.left).assertEqual(160);
        expect(birth.rect.top).assertEqual(240);
        expect(birth.rect.width).assertEqual(250);
        expect(birth.rect.height).assertEqual(100);
        done();
      });

    it('feeds the positioner funnel-physical size + parent content rect + work area, all physical',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const parent = decoratedParent();
        const host = new TestPopupHost(ctx, 6, 0);
        host.placementRc = 0;
        await host.placementRectForTest(
          parent as ESObject as window.Window, { width: 400, height: 200 });
        const a = host.placementArgs;
        expect(a.length).assertEqual(10);
        expect(a[0]).assertEqual(800);   // funnel 400x200 × dpr 2
        expect(a[1]).assertEqual(400);
        expect(a[2]).assertEqual(110);   // content rect, physical
        expect(a[3]).assertEqual(220);
        expect(a[4]).assertEqual(980);
        expect(a[5]).assertEqual(760);
        expect(a[6]).assertEqual(0);     // work area, physical
        expect(a[7]).assertEqual(0);
        expect(a[8]).assertEqual(1000);
        expect(a[9]).assertEqual(800);
        done();
      });

    it('keeps default system placement when there is no positioner (rc !== 0)',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const parent = decoratedParent();
        const host = new TestPopupHost(ctx, 7, 0);
        host.placementRc = 1;
        const birth = await host.placementRectForTest(
          parent as ESObject as window.Window, { width: 400, height: 200 });
        expect(birth.placed).assertFalse();
        expect(birth.rect.left).assertEqual(0);
        expect(birth.rect.top).assertEqual(0);
        expect(birth.rect.width).assertEqual(800);  // funnel × dpr
        expect(birth.rect.height).assertEqual(400);
        expect(host.placementArgs[0]).assertEqual(800);
        expect(host.placementArgs[1]).assertEqual(400);
        done();
      });

    it('applies a positioner shrink to the birth size (win32 rect verbatim)',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const parent = decoratedParent();
        const host = new TestPopupHost(ctx, 8, 0);
        host.placementRc = 0;
        host.placePhysical = { left: 160, top: 240, width: 120, height: 80 };
        const birth = await host.placementRectForTest(
          parent as ESObject as window.Window, { width: 400, height: 200 });
        expect(birth.placed).assertTrue();
        expect(birth.rect.width).assertEqual(120);
        expect(birth.rect.height).assertEqual(80);
        done();
      });

    it('floors the size at 1px when the positioner returns degenerate dims',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const parent = decoratedParent();
        const host = new TestPopupHost(ctx, 9, 0);
        host.placementRc = 0;
        host.placePhysical = { left: 160, top: 240, width: 0, height: 0 };
        const birth = await host.placementRectForTest(
          parent as ESObject as window.Window, { width: 400, height: 200 });
        expect(birth.placed).assertTrue();
        expect(birth.rect.left).assertEqual(160);
        expect(birth.rect.top).assertEqual(240);
        expect(birth.rect.width).assertEqual(1);  // floored at 1px, no funnel
        expect(birth.rect.height).assertEqual(1);
        done();
      });
  });

  describe('PopupWindowHost.didUpdateViewSize', () => {
    it('feeds the stored content size (physical, verbatim) to the positioner, not the funnel size',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const own = new FakeWindow();
        const parent = new FakeWindow();
        const host = mountedHost(ctx, own, parent, 11);
        host.placementRc = 0;

        // No content report yet → early-out (birth stays offscreen).
        await host.updatePosition();
        expect(host.placementCalls).assertEqual(0);

        host.didUpdateViewSize(600, 300);
        await sleep(0);
        expect(host.placementCalls).assertEqual(1);
        expect(host.placementArgs[0]).assertEqual(600);
        expect(host.placementArgs[1]).assertEqual(300);
        done();
      });

    it('dedups unchanged content sizes (win32 DidUpdateViewSize early-out)',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const own = new FakeWindow();
        const parent = new FakeWindow();
        const host = mountedHost(ctx, own, parent, 12);
        host.placementRc = 0;

        host.didUpdateViewSize(600, 300);
        host.didUpdateViewSize(600, 300);  // unchanged → no re-placement
        await sleep(0);
        expect(host.placementCalls).assertEqual(1);
        done();
      });

    it('coalesces reports arriving while a placement is in flight (latest wins)',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const own = new FakeWindow();
        const parent = new FakeWindow();
        const host = mountedHost(ctx, own, parent, 13);
        host.placementRc = 0;

        // Three reports while the first placement is in flight → two runs,
        // the re-run seeing the LATEST size (physical).
        host.didUpdateViewSize(600, 300);
        host.didUpdateViewSize(700, 350);
        host.didUpdateViewSize(800, 400);
        await sleep(0);
        await sleep(0);
        expect(host.placementCalls).assertEqual(2);
        expect(host.placementArgs[0]).assertEqual(800);
        expect(host.placementArgs[1]).assertEqual(400);
        done();
      });

    it('resizes then moves the sub-window to the positioner rect (physical)',
      Level.LEVEL0, async (done: Function) => {
        const ctx = new FakeHostContext();
        const own = new FakeWindow();
        const parent = new FakeWindow();
        const host = mountedHost(ctx, own, parent, 14);
        host.placementRc = 0;
        host.didUpdateViewSize(600, 300);
        await sleep(0);
        await sleep(0);
        expect(own.resizeCalls.length).assertEqual(1);
        expect(own.resizeCalls[0][0]).assertEqual(250);
        expect(own.resizeCalls[0][1]).assertEqual(100);
        expect(own.moveCalls.length).assertEqual(1);
        expect(own.moveCalls[0][0]).assertEqual(160);
        expect(own.moveCalls[0][1]).assertEqual(240);
        done();
      });
  });

  describe('PopupWindowHost.updatePosition failures', () => {
    it('continues moving when resize rejects', Level.LEVEL0, async () => {
      const ctx = new FakeHostContext();
      const own = new FakeWindow();
      const parent = new FakeWindow();
      const host = mountedHost(ctx, own, parent, 30);
      host.placementRc = 0;
      own.rejectResize = true;

      host.didUpdateViewSize(600, 300);
      await host.waitForPositionUpdate();

      expect(host.placementCalls).assertEqual(1);
      expect(own.resizeCalls.length).assertEqual(1);
      expect(own.resizeCalls[0][0]).assertEqual(250);
      expect(own.resizeCalls[0][1]).assertEqual(100);
      expect(own.moveCalls.length).assertEqual(1);
      expect(own.moveCalls[0][0]).assertEqual(160);
      expect(own.moveCalls[0][1]).assertEqual(240);
    });

    it('contains move rejection and retries without a duplicate resize',
      Level.LEVEL0, async () => {
        const ctx = new FakeHostContext();
        const own = new FakeWindow();
        const parent = new FakeWindow();
        const host = mountedHost(ctx, own, parent, 31);
        host.placementRc = 0;
        own.rejectMove = true;

        host.didUpdateViewSize(600, 300);
        await host.waitForPositionUpdate();

        expect(own.resizeCalls.length).assertEqual(1);
        expect(own.moveCalls.length).assertEqual(1);
        own.rejectMove = false;
        await host.updatePosition();
        expect(host.placementCalls).assertEqual(2);
        expect(own.resizeCalls.length).assertEqual(1);
        expect(own.moveCalls.length).assertEqual(2);
        expect(own.moveCalls[1][0]).assertEqual(160);
        expect(own.moveCalls[1][1]).assertEqual(240);
      });
  });

  describe('PopupWindowHost.parent driven dismissal', () => {
    it('ignores unchanged parent size and closes on a real resize',
      Level.LEVEL0, async () => {
        const fixture = new PopupAttachFixture(32);
        await fixture.host.attach();
        const onSize = fixture.parent.sizeChangeCb!;

        onSize({ width: 1000, height: 800 });

        expect(fixture.own.destroyCount).assertEqual(0);
        expect(fixture.childView.detachCalls).assertEqual(0);
        expect(fixture.parent.sizeChangeCb).assertEqual(onSize);
        onSize({ width: 900, height: 800 });
        expect(fixture.own.destroyCount).assertEqual(1);
        expect(fixture.childView.detachCalls).assertEqual(1);
        expect(fixture.parent.windowEventCb).assertUndefined();
        expect(fixture.parent.sizeChangeCb).assertUndefined();
        expect(fixture.ctx.deletedViews.includes('32')).assertTrue();
        expect(fixture.ctx.removedHosts.includes(32)).assertTrue();
      });

    it('closes and unregisters handlers on parent inactive event',
      Level.LEVEL0, async () => {
        const fixture = new PopupAttachFixture(33);
        await fixture.host.attach();
        const onEvent = fixture.parent.windowEventCb!;

        onEvent(window.WindowEventType.WINDOW_INACTIVE);

        expect(fixture.own.destroyCount).assertEqual(1);
        expect(fixture.childView.detachCalls).assertEqual(1);
        expect(fixture.parent.windowEventCb).assertUndefined();
        expect(fixture.parent.sizeChangeCb).assertUndefined();
        expect(fixture.ctx.deletedViews.includes('33')).assertTrue();
        expect(fixture.ctx.removedHosts.includes(33)).assertTrue();
      });
  });

  describe('PopupWindowHost.window events', () => {
    it('stores child size events and handles OS destruction', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(40);
      await fixture.host.attach();
      const storage = fixture.own.loadContentStorage!;

      fixture.own.sizeChangeCb!({ width: 320, height: 240 });

      expect(storage.get<number>('windowWidth')).assertEqual(320);
      expect(storage.get<number>('windowHeight')).assertEqual(240);
      const onEvent = fixture.own.windowEventCb!;
      onEvent(window.WindowEventType.WINDOW_INACTIVE);
      expect(fixture.childView.detachCalls).assertEqual(0);
      onEvent(window.WindowEventType.WINDOW_DESTROYED);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.ctx.deletedViews.includes('40')).assertTrue();
      expect(fixture.ctx.removedHosts.includes(40)).assertTrue();
      expect(fixture.own.destroyCount).assertEqual(0);
    });
  });

  describe('PopupWindowHost.additional placement paths', () => {
    it('falls back when parent properties throw during placement', Level.LEVEL0, async () => {
      const parent = decoratedParent();
      parent.propsThrows = true;
      const host = new TestPopupHost(new FakeHostContext(), 41, 0);

      const birth = await host.placementRectForTest(parent as ESObject as window.Window,
        { width: 400, height: 200 });

      expect(birth.placed).assertEqual(false);
      expect(birth.rect.width).assertEqual(800);
      expect(birth.rect.height).assertEqual(400);
      expect(host.placementCalls).assertEqual(0);
    });

    it('returns when the parent window is unavailable', Level.LEVEL0, async () => {
      const host = new TestPopupHost(new FakeHostContext(), 42, 0);
      host.setWindow(new FakeWindow() as ESObject as window.Window);
      host.placementRc = 0;

      host.didUpdateViewSize(600, 300);
      await host.waitForPositionUpdate();

      expect(host.placementCalls).assertEqual(0);
    });

    it('returns without moving when the positioner declines', Level.LEVEL0, async () => {
      const own = new FakeWindow();
      const host = mountedHost(new FakeHostContext(), own, new FakeWindow(), 43);
      host.placementRc = 1;

      host.didUpdateViewSize(600, 300);
      await host.waitForPositionUpdate();

      expect(host.placementCalls).assertEqual(1);
      expect(own.resizeCalls.length).assertEqual(0);
      expect(own.moveCalls.length).assertEqual(0);
    });

    it('uses the initial logical size after the content size clears', Level.LEVEL0, async () => {
      const own = new FakeWindow();
      const host = mountedHost(new FakeHostContext(), own, new FakeWindow(), 44);
      host.placementRc = 0;
      host.didUpdateViewSize(600, 300);
      await host.waitForPositionUpdate();
      host.placePhysical = { left: 180, top: 260, width: 260, height: 120 };

      host.didUpdateViewSize(0, 0);
      await host.waitForPositionUpdate();

      expect(host.placementCalls).assertEqual(2);
      expect(host.placementArgs[0]).assertEqual(800);
      expect(host.placementArgs[1]).assertEqual(400);
      expect(own.moveCalls.length).assertEqual(2);
      expect(own.moveCalls[1][0]).assertEqual(180);
      expect(own.moveCalls[1][1]).assertEqual(260);
    });

    it('reads the system work area without module replacement', Level.LEVEL0, async () => {
      const host = new TestPopupHost(new FakeHostContext(), 45, 0);

      const area = await host.systemWorkAreaForTest();

      expect(area.width > 0).assertTrue();
      expect(area.height > 0).assertTrue();
    });

    it('calls the native positioner without a native shell holder', Level.LEVEL0, () => {
      const host = new TestPopupHost(new FakeHostContext(), 46, 0);

      const placed = host.computePlacementForTest();

      expect(typeof placed).assertEqual('boolean');
    });
  });

  describe('PopupWindowHost.parent listener failures', () => {
    it('closes on the first size event when the initial parent rect read fails',
      Level.LEVEL0, async () => {
        const fixture = new PopupAttachFixture(47);
        fixture.parent.propsThrowOnRead = 2;
        await fixture.host.attach();

        fixture.parent.sizeChangeCb!({ width: 1000, height: 800 });

        expect(fixture.own.destroyCount).assertEqual(1);
        expect(fixture.childView.detachCalls).assertEqual(1);
        expect(fixture.ctx.removedHosts.includes(47)).assertTrue();
      });

    it('contains parent handler unregistration failure', Level.LEVEL0, async () => {
      const fixture = new PopupAttachFixture(48);
      await fixture.host.attach();
      fixture.parent.offThrows = true;

      fixture.host.destroy();

      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(48)).assertTrue();
    });

    it('accepts teardown without a subwindow', Level.LEVEL0, () => {
      const ctx = new FakeHostContext();
      const host = new TestPopupHost(ctx, 49, 0);

      host.destroy();

      expect(host.getWindow()).assertNull();
      expect(ctx.removedHosts.includes(49)).assertTrue();
    });
  });

  describe('PopupWindowHost.teardown failures', () => {
    it('restores the text input handler when destroy throws',
      Level.LEVEL0, () => {
        const fixture = new PopupAttachFixture(34);
        const channel = fixture.engine.channel!;
        const previousHandler = new FakeTextInputHandler();
        channel.textInputMethodHandler = previousHandler;
        fixture.childView.attached = true;
        fixture.childView.engine = fixture.engine as ESObject as FlutterEngine;
        fixture.childView.clearTextInputHandlerOnDetach = true;
        fixture.host.setWindow(fixture.own as ESObject as window.Window);
        fixture.own.destroyThrows = true;

        fixture.host.destroy();

        expect(fixture.childView.detachCalls).assertEqual(1);
        expect(channel.handlerHistory.length).assertEqual(2);
        expect(channel.handlerHistory[0]).assertNull();
        expect(channel.handlerHistory[1]).assertEqual(previousHandler);
        expect(channel.textInputMethodHandler).assertEqual(previousHandler);
        expect(fixture.own.destroyCount).assertEqual(1);
        expect(fixture.ctx.removedHosts.includes(34)).assertTrue();
      });

    it('contains destroy callback errors and cleans bookkeeping', Level.LEVEL0, () => {
      const fixture = new PopupAttachFixture(35);
      fixture.host.setWindow(fixture.own as ESObject as window.Window);
      fixture.own.destroyErr = fakeBusinessError(1300002);

      fixture.host.destroy();

      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.deletedViews.includes('35')).assertTrue();
      expect(fixture.ctx.removedHosts.includes(35)).assertTrue();
    });
  });
}
