/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, expect, it, Level } from '@ohos/hypium';
import window from '@ohos.window';
import { DialogWindowHost } from
  '../../../../../../main/ets/embedding/ohos/windowing/DialogWindowHost';
import { WindowArchetype, WindowConstraints, WindowSizeRequest } from
  '../../../../../../main/ets/embedding/ohos/windowing/WindowingUtils';
import { WindowHostContext } from
  '../../../../../../main/ets/embedding/ohos/windowing/WindowHostContext';
import { FlutterView } from '../../../../../../main/ets/view/FlutterView';
import FlutterEngine from '../../../../../../main/ets/embedding/engine/FlutterEngine';
import { FakeHostContext, FakeWindow, FakeFlutterView, FakeFlutterEngine,
  fakeBusinessError, dialogRequest } from './Fakes';

/** Concrete subclass exposing the protected hooks of DialogWindowHost. */
class TestDialogHost extends DialogWindowHost {
  constructor(ctx: WindowHostContext, viewId: number, parentViewId: number, w: number, h: number,
    title: string = '') {
    super(ctx, viewId, dialogRequest(parentViewId, w, h, title));
  }

  protected densityPixels(_win: window.Window | undefined): number {
    return 1.0;
  }
}

function preferredSize(width: number, height: number): WindowSizeRequest {
  const size = new WindowSizeRequest();
  size.hasPreferredViewSize = width > 0 && height > 0;
  size.preferredViewWidth = width;
  size.preferredViewHeight = height;
  return size;
}

/** Local parent, child view and subwindow fixture for the full attach path. */
class DialogAttachFixture {
  ctx: FakeHostContext = new FakeHostContext();
  parent: FakeWindow = new FakeWindow();
  own: FakeWindow = new FakeWindow();
  engine: FakeFlutterEngine = new FakeFlutterEngine();
  parentView: FakeFlutterView = new FakeFlutterView();
  childView: FakeFlutterView = new FakeFlutterView();
  host: TestDialogHost;

  constructor(viewId: number, hasParentView: boolean = true, hasEngine: boolean = true,
    width: number = 100, height: number = 80, title: string = 'Dialog title',
    hasChildView: boolean = true) {
    this.parent.subWindow = this.own as ESObject as window.Window;
    const parentHost = new TestDialogHost(this.ctx, 0, 0, 0, 0);
    parentHost.setWindow(this.parent as ESObject as window.Window);
    if (hasParentView) {
      this.parentView.attached = hasEngine;
      this.parentView.engine = hasEngine ? this.engine as ESObject as FlutterEngine : null;
      parentHost.setFlutterView(this.parentView as ESObject as FlutterView);
    }
    this.ctx.hosts.set('0', parentHost);
    this.host = new TestDialogHost(this.ctx, viewId, 0, width, height, title);
    if (hasChildView) {
      this.ctx.registerFlutterView(String(viewId), this.childView as ESObject as FlutterView);
      this.host.setFlutterView(this.childView as ESObject as FlutterView);
    }
  }
}

export default function dialogWindowHostTest() {
  describe('DialogWindowHost.constructor', () => {
    it('passes the DIALOG archetype', Level.LEVEL0, () => {
      const ctx = new FakeHostContext();
      const host: TestDialogHost = new TestDialogHost(ctx, 1, 0, 100, 80);
      expect(host.archetype).assertEqual(WindowArchetype.DIALOG);
    });
  });

  describe('DialogWindowHost.getInitialRect', () => {
    it('centers a valid preferred size over the owner frame', Level.LEVEL0, () => {
      const host = new TestDialogHost(new FakeHostContext(), 1, 0, 100, 80);
      const owner = new FakeWindow();
      owner.props.setWindowRect(100, 200, 1000, 800);

      const rect = host.getInitialRect(preferredSize(100, 80), new WindowConstraints(),
        owner as ESObject as window.Window);

      expect(rect.left).assertEqual(550);
      expect(rect.top).assertEqual(560);
      expect(rect.width).assertEqual(100);
      expect(rect.height).assertEqual(80);
    });

    it('applies minimum and maximum constraints to the preferred size', Level.LEVEL0, () => {
      const host = new TestDialogHost(new FakeHostContext(), 1, 0, 100, 80);
      const owner = new FakeWindow();
      const constraints = new WindowConstraints();
      constraints.hasViewConstraints = true;
      constraints.viewMinWidth = 120;
      constraints.viewMinHeight = 90;
      constraints.viewMaxWidth = 150;
      constraints.viewMaxHeight = 140;

      const enlarged = host.getInitialRect(preferredSize(100, 80), constraints,
        owner as ESObject as window.Window);
      const shrunk = host.getInitialRect(preferredSize(200, 180), constraints,
        owner as ESObject as window.Window);

      expect(enlarged.width).assertEqual(120);
      expect(enlarged.height).assertEqual(90);
      expect(shrunk.width).assertEqual(150);
      expect(shrunk.height).assertEqual(140);
    });

    it('uses the system origin and zero size for an invalid preferred size', Level.LEVEL0, () => {
      const host = new TestDialogHost(new FakeHostContext(), 1, 0, 100, 80);
      const owner = new FakeWindow();

      const rect = host.getInitialRect(preferredSize(0, 0), new WindowConstraints(),
        owner as ESObject as window.Window);

      expect(rect.left).assertEqual(0);
      expect(rect.top).assertEqual(0);
      expect(rect.width).assertEqual(0);
      expect(rect.height).assertEqual(0);
    });

    it('keeps the preferred size but uses the system origin when owner props fail', Level.LEVEL0, () => {
      const host = new TestDialogHost(new FakeHostContext(), 1, 0, 100, 80);
      const owner = new FakeWindow();
      owner.propsThrows = true;

      const rect = host.getInitialRect(preferredSize(100, 80), new WindowConstraints(),
        owner as ESObject as window.Window);

      expect(rect.left).assertEqual(0);
      expect(rect.top).assertEqual(0);
      expect(rect.width).assertEqual(100);
      expect(rect.height).assertEqual(80);
    });

    it('uses the system origin when no owner window is available', Level.LEVEL0, () => {
      const host = new TestDialogHost(new FakeHostContext(), 1, 0, 100, 80);

      const rect = host.getInitialRect(preferredSize(100, 80), new WindowConstraints(), undefined);

      expect(rect.left).assertEqual(0);
      expect(rect.top).assertEqual(0);
      expect(rect.width).assertEqual(100);
      expect(rect.height).assertEqual(80);
    });
  });

  describe('DialogWindowHost.attach', () => {
    it('creates a centered modal subwindow and attaches the child', Level.LEVEL0, async () => {
      const fixture = new DialogAttachFixture(20);

      await fixture.host.attach();

      expect(fixture.parent.createSubWindowCount).assertEqual(1);
      expect(fixture.parent.createSubWindowName).assertEqual('Dialog-20');
      const options = fixture.parent.createSubWindowOptions!;
      expect(options.title).assertEqual('Dialog title');
      expect(options.decorEnabled).assertEqual(false);
      expect(options.isModal).assertEqual(true);
      expect(options.modalityType).assertEqual(window.ModalityType.WINDOW_MODALITY);
      expect(options.maximizeSupported).assertEqual(false);
      const rect = options.windowRect!;
      expect(rect.left).assertEqual(430);
      expect(rect.top).assertEqual(340);
      expect(rect.width).assertEqual(100);
      expect(rect.height).assertEqual(80);
      expect(fixture.childView.attachCalls).assertEqual(1);
      expect(fixture.childView.engine).assertEqual(fixture.engine as ESObject as FlutterEngine);
      expect(fixture.own.loadContentCount).assertEqual(1);
      expect(fixture.own.loadContentPage).assertEqual('pages/FlutterWindowPage');
      expect(fixture.own.loadContentStorage!.get<string>('viewId')).assertEqual('20');
      expect(fixture.own.showCount).assertEqual(1);
      expect(fixture.own.windowEventCb).not().assertUndefined();
      expect(fixture.own.destroyCount).assertEqual(0);
    });

    it('omits the initial rectangle when no preferred size is available',
      Level.LEVEL0, async () => {
        const fixture = new DialogAttachFixture(21, true, true, 0, 0, '');

        await fixture.host.attach();

        expect(fixture.parent.createSubWindowOptions!.windowRect).assertUndefined();
        expect(fixture.own.showCount).assertEqual(1);
      });

    it('fails before creating a subwindow when the parent window is absent',
      Level.LEVEL0, async () => {
        const ctx = new FakeHostContext();
        const host = new TestDialogHost(ctx, 22, 0, 100, 80);

        await host.attach();

        expect(host.getWindow()).assertNull();
        expect(ctx.removedHosts.includes(22)).assertTrue();
      });

    it('cleans bookkeeping when subwindow creation rejects', Level.LEVEL0, async () => {
      const fixture = new DialogAttachFixture(23);
      fixture.parent.rejectCreateSubWindow = true;

      await fixture.host.attach();

      expect(fixture.childView.attachCalls).assertEqual(0);
      expect(fixture.childView.detachCalls).assertEqual(0);
      expect(fixture.own.destroyCount).assertEqual(0);
      expect(fixture.ctx.removedHosts.includes(23)).assertTrue();
    });

    it('destroys the subwindow when the parent view is absent', Level.LEVEL0, async () => {
      const fixture = new DialogAttachFixture(24, false);

      await fixture.host.attach();

      expect(fixture.childView.attachCalls).assertEqual(0);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.loadContentCount).assertEqual(0);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.deletedViews.includes('24')).assertTrue();
      expect(fixture.ctx.removedHosts.includes(24)).assertTrue();
    });

    it('destroys the subwindow when the parent engine is absent', Level.LEVEL0, async () => {
      const fixture = new DialogAttachFixture(25, true, false);

      await fixture.host.attach();

      expect(fixture.childView.attachCalls).assertEqual(0);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(25)).assertTrue();
    });

    it('creates a missing child then fails safely without an engine', Level.LEVEL0, async () => {
      const fixture = new DialogAttachFixture(32, true, false, 100, 80, '', false);

      await fixture.host.attach();

      const created = fixture.ctx.getFlutterView('32');
      expect(created).not().assertNull();
      expect(created!.getFlutterEngine()).assertNull();
      expect(created!.isAttachedToFlutterEngine()).assertEqual(false);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(32)).assertTrue();
      fixture.ctx.deleteFlutterView('32', created!);
    });

    it('destroys the subwindow when content loading rejects', Level.LEVEL0, async () => {
      const fixture = new DialogAttachFixture(26);
      fixture.own.loadContentErr = fakeBusinessError(1300001);

      await fixture.host.attach();

      expect(fixture.childView.attachCalls).assertEqual(1);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.showCount).assertEqual(0);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(26)).assertTrue();
    });

    it('destroys the subwindow when showing rejects', Level.LEVEL0, async () => {
      const fixture = new DialogAttachFixture(27);
      fixture.own.rejectShow = true;

      await fixture.host.attach();

      expect(fixture.own.loadContentCount).assertEqual(1);
      expect(fixture.own.showCount).assertEqual(1);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(27)).assertTrue();
    });
  });

  describe('DialogWindowHost.window events', () => {
    it('detaches and cleans bookkeeping when the OS destroys the dialog',
      Level.LEVEL0, async () => {
        const fixture = new DialogAttachFixture(28);
        await fixture.host.attach();
        const onEvent = fixture.own.windowEventCb!;

        onEvent(window.WindowEventType.WINDOW_INACTIVE);
        expect(fixture.childView.detachCalls).assertEqual(0);
        onEvent(window.WindowEventType.WINDOW_DESTROYED);

        expect(fixture.childView.detachCalls).assertEqual(1);
        expect(fixture.ctx.deletedViews.includes('28')).assertTrue();
        expect(fixture.ctx.removedHosts.includes(28)).assertTrue();
        expect(fixture.own.destroyCount).assertEqual(0);
      });
  });

  describe('DialogWindowHost.closeHost', () => {
    it('contains destroy callback errors and cleans bookkeeping', Level.LEVEL0, () => {
      const fixture = new DialogAttachFixture(29);
      fixture.host.setWindow(fixture.own as ESObject as window.Window);
      fixture.own.destroyErr = fakeBusinessError(1300002);

      fixture.host.destroy();

      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.childView.detachCalls).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(29)).assertTrue();
    });

    it('contains a synchronous destroy failure', Level.LEVEL0, () => {
      const fixture = new DialogAttachFixture(30);
      fixture.host.setWindow(fixture.own as ESObject as window.Window);
      fixture.own.destroyThrows = true;

      fixture.host.destroy();

      expect(fixture.own.destroyCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(30)).assertTrue();
    });

    it('accepts teardown without a subwindow', Level.LEVEL0, () => {
      const ctx = new FakeHostContext();
      const host = new TestDialogHost(ctx, 31, 0, 100, 80);

      host.destroy();

      expect(host.getWindow()).assertNull();
      expect(ctx.removedHosts.includes(31)).assertTrue();
    });
  });
}
