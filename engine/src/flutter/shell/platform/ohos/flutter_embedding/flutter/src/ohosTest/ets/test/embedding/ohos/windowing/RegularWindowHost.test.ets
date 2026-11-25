/*
 * Copyright (c) 2026 Huawei Device Co., Ltd. All rights reserved.
 * Use of this source code is governed by a BSD-style license that can be
 * found in the LICENSE_HW file.
 */

import { describe, expect, it, Level } from '@ohos/hypium';
import window from '@ohos.window';
import UIAbility from '@ohos.app.ability.UIAbility';
import { common } from '@kit.AbilityKit';
import { AbilityHostMode, RegularWindowHost } from
  '../../../../../../main/ets/embedding/ohos/windowing/RegularWindowHost';
import { WindowHostContext } from
  '../../../../../../main/ets/embedding/ohos/windowing/WindowHostContext';
import { RegularWindowCreationRequest, WindowArchetype, WindowConstraints } from
  '../../../../../../main/ets/embedding/ohos/windowing/WindowingUtils';
import FlutterAbilityLaunchConfigs from
  '../../../../../../main/ets/embedding/ohos/FlutterAbilityLaunchConfigs';
import { FlutterView } from '../../../../../../main/ets/view/FlutterView';
import { FakeAbility, FakeAbilityContext, FakeFlutterView, FakeHostContext, FakeWindow,
  FakeWindowStage, regularRequest, sleep } from './Fakes';

/** Regular host with deterministic display math and production lifecycle hooks. */
class TestRegularHost extends RegularWindowHost {
  testDpr: number = 1.0;

  constructor(ctx: WindowHostContext, viewId: number, mode: AbilityHostMode,
    request: RegularWindowCreationRequest, ability?: UIAbility) {
    super(ctx, viewId, mode, request, WindowArchetype.REGULAR, ability);
  }

  protected densityPixels(_win: window.Window | undefined): number {
    return this.testDpr;
  }

  protected ClampToVirtualScreen(size: window.Size): window.Size {
    return size;
  }
}

/** Adopted main-window fixture using only local window and ability fakes. */
class AdoptedFixture {
  ctx: FakeHostContext = new FakeHostContext();
  ability: FakeAbility = new FakeAbility();
  stage: FakeWindowStage = new FakeWindowStage();
  main: FakeWindow = new FakeWindow();
  mainView: FakeFlutterView = new FakeFlutterView();
  host: TestRegularHost;

  constructor(viewId: number, width: number, height: number, hasMainView: boolean = true) {
    if (hasMainView) {
      this.ability.mainView = this.mainView as ESObject as FlutterView;
    }
    this.stage.mainWindow = this.main as ESObject as window.Window;
    this.ctx.stage = this.stage as ESObject as window.WindowStage;
    this.host = new TestRegularHost(this.ctx, viewId, AbilityHostMode.ADOPTED,
      regularRequest(width, height, 'Adopted'), this.ability as ESObject as UIAbility);
  }
}

/** Spawned ability fixture with a regular main host as its launcher. */
class SpawnedFixture {
  ctx: FakeHostContext = new FakeHostContext();
  launcherContext: FakeAbilityContext = new FakeAbilityContext();
  launcherAbility: FakeAbility = new FakeAbility();
  launcherWindow: FakeWindow = new FakeWindow();
  launcherHost: TestRegularHost;
  host: TestRegularHost;

  constructor(viewId: number, width: number = 100, height: number = 50,
    title: string = 'Spawned', constraints?: WindowConstraints) {
    this.launcherAbility.context = this.launcherContext as ESObject as common.UIAbilityContext;
    this.launcherHost = new TestRegularHost(this.ctx, 0, AbilityHostMode.ADOPTED,
      regularRequest(0, 0, ''), this.launcherAbility as ESObject as UIAbility);
    this.launcherHost.setWindow(this.launcherWindow as ESObject as window.Window);
    this.ctx.hosts.set('0', this.launcherHost);
    this.host = new TestRegularHost(this.ctx, viewId, AbilityHostMode.SPAWNED,
      regularRequest(width, height, title, constraints));
    this.host.testDpr = 2.0;
  }

  addSpawnedAbility(): FakeAbilityContext {
    const context = new FakeAbilityContext();
    const ability = new FakeAbility();
    ability.context = context as ESObject as common.UIAbilityContext;
    this.host.setAbility(ability as ESObject as UIAbility);
    return context;
  }
}

export default function regularWindowHostTest() {
  describe('RegularWindowHost.adopted attach', () => {
    it('adopts the main view and window and applies the preferred size',
      Level.LEVEL0, async () => {
        const fixture = new AdoptedFixture(10, 100, 80);

        await fixture.host.attach();

        expect(fixture.host.getAbility()).assertEqual(fixture.ability as ESObject as UIAbility);
        expect(fixture.host.getFlutterView()).assertEqual(fixture.mainView as ESObject as FlutterView);
        expect(fixture.host.getWindow()).assertEqual(fixture.main as ESObject as window.Window);
        expect(fixture.main.resizeCalls.length).assertEqual(1);
        expect(fixture.main.resizeCalls[0][0]).assertEqual(100);
        expect(fixture.main.resizeCalls[0][1]).assertEqual(80);
        expect(fixture.main.windowEventCb).not().assertUndefined();
      });

    it('handles the OS close event after adopting the main window', Level.LEVEL0, async () => {
      const fixture = new AdoptedFixture(11, 100, 80);
      await fixture.host.attach();
      const onEvent = fixture.main.windowEventCb!;

      onEvent(window.WindowEventType.WINDOW_INACTIVE);
      expect(fixture.mainView.detachCalls).assertEqual(0);
      onEvent(window.WindowEventType.WINDOW_DESTROYED);

      expect(fixture.mainView.detachCalls).assertEqual(1);
      expect(fixture.ctx.deletedViews.includes('11')).assertTrue();
      expect(fixture.ctx.removedHosts.includes(11)).assertTrue();
    });

    it('continues without a main view or preferred size', Level.LEVEL0, async () => {
      const fixture = new AdoptedFixture(12, 0, 0, false);

      await fixture.host.attach();

      expect(fixture.host.getFlutterView()).assertNull();
      expect(fixture.host.getWindow()).assertEqual(fixture.main as ESObject as window.Window);
      expect(fixture.main.resizeCalls.length).assertEqual(0);
    });

    it('cleans bookkeeping when the main window lookup throws', Level.LEVEL0, async () => {
      const fixture = new AdoptedFixture(13, 100, 80);
      fixture.stage.getMainThrows = true;

      await fixture.host.attach();

      expect(fixture.host.getWindow()).assertNull();
      expect(fixture.ctx.deletedViews.includes('13')).assertTrue();
      expect(fixture.ctx.removedHosts.includes(13)).assertTrue();
    });

    it('continues preferred sizing when event registration throws', Level.LEVEL0, async () => {
      const fixture = new AdoptedFixture(14, 100, 80);
      fixture.main.onThrows = true;

      await fixture.host.attach();

      expect(fixture.main.resizeCalls.length).assertEqual(1);
      expect(fixture.main.windowEventCb).assertUndefined();
    });
  });

  describe('RegularWindowHost.spawned attach', () => {
    it('passes view metadata constraints and outer size to startAbility',
      Level.LEVEL0, async () => {
        const constraints = new WindowConstraints();
        constraints.hasViewConstraints = true;
        constraints.viewMinWidth = 80;
        constraints.viewMinHeight = 40;
        constraints.viewMaxWidth = 300;
        constraints.viewMaxHeight = 200;
        const fixture = new SpawnedFixture(20, 100, 50, 'Document', constraints);
        fixture.launcherWindow.decorHeightVp = 11;

        await fixture.host.attach();

        expect(fixture.launcherContext.startAbilityCount).assertEqual(1);
        const want = fixture.launcherContext.startedWants[0];
        expect(want.bundleName).assertEqual('com.example.flutter_tester');
        expect(want.abilityName).assertEqual('RegularWindowAbility');
        const parameters = want.parameters!;
        expect(parameters[FlutterAbilityLaunchConfigs.EXTRA_FLUTTER_VIEW_ID]).assertEqual('20');
        expect(parameters[FlutterAbilityLaunchConfigs.EXTRA_FLUTTER_PREFERRED_WIDTH]).assertEqual(100);
        expect(parameters[FlutterAbilityLaunchConfigs.EXTRA_FLUTTER_PREFERRED_HEIGHT]).assertEqual(50);
        expect(parameters[FlutterAbilityLaunchConfigs.EXTRA_FLUTTER_WINDOW_TITLE]).assertEqual('Document');
        expect(parameters['instanceKey']).assertEqual('20');
        const options = fixture.launcherContext.startedOptions[0]!;
        expect(options.minWindowWidth).assertEqual(80);
        expect(options.minWindowHeight).assertEqual(40);
        expect(options.maxWindowWidth).assertEqual(300);
        expect(options.maxWindowHeight).assertEqual(200);
        expect(options.windowWidth).assertEqual(200);
        expect(options.windowHeight).assertEqual(122);
        expect(fixture.ctx.removedHosts.includes(20)).assertEqual(false);
      });

    it('cleans a failed launch and tolerates a missing spawned ability',
      Level.LEVEL0, async () => {
        const fixture = new SpawnedFixture(21);
        fixture.launcherContext.rejectStart = true;

        await fixture.host.attach();

        expect(fixture.launcherContext.startAbilityCount).assertEqual(1);
        expect(fixture.ctx.removedHosts.includes(21)).assertTrue();
        expect(fixture.ctx.deletedAbilities.includes(21)).assertTrue();
      });
  });

  describe('RegularWindowHost.ability teardown', () => {
    it('contains terminate rejection and cleans bookkeeping', Level.LEVEL0, async () => {
      const fixture = new SpawnedFixture(30);
      const context = fixture.addSpawnedAbility();
      context.rejectTerminate = true;

      fixture.host.destroy();
      await sleep(0);

      expect(context.terminateCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(30)).assertTrue();
      expect(fixture.ctx.deletedAbilities.includes(30)).assertTrue();
    });

    it('contains a synchronous terminate failure', Level.LEVEL0, () => {
      const fixture = new SpawnedFixture(31);
      const context = fixture.addSpawnedAbility();
      context.terminateThrows = true;

      fixture.host.destroy();

      expect(context.terminateCount).assertEqual(1);
      expect(fixture.ctx.removedHosts.includes(31)).assertTrue();
    });

    it('does not terminate the cascade parent itself', Level.LEVEL0, () => {
      const fixture = new SpawnedFixture(32);
      const context = fixture.addSpawnedAbility();
      const parent = fixture.host.getAbility()!;

      fixture.host.closeForCascade(parent);

      expect(context.terminateCount).assertEqual(0);
      expect(fixture.ctx.removedHosts.includes(32)).assertTrue();
    });

    it('terminates a different spawned ability during cascade close', Level.LEVEL0, () => {
      const fixture = new SpawnedFixture(33);
      const childContext = fixture.addSpawnedAbility();
      const parentContext = new FakeAbilityContext();
      const parent = new FakeAbility();
      parent.context = parentContext as ESObject as common.UIAbilityContext;

      fixture.host.closeForCascade(parent as ESObject as UIAbility);

      expect(childContext.terminateCount).assertEqual(1);
      expect(parentContext.terminateCount).assertEqual(0);
      expect(fixture.ctx.removedHosts.includes(33)).assertTrue();
    });
  });

  describe('RegularWindowHost.setWindowTitle', () => {
    it('accepts a title update without a window', Level.LEVEL0, () => {
      const fixture = new SpawnedFixture(40);

      fixture.host.setWindowTitle('Unavailable');

      expect(fixture.host.getWindow()).assertNull();
    });

    it('contains title rejection from the adopted window', Level.LEVEL0, async () => {
      const fixture = new AdoptedFixture(41, 0, 0);
      await fixture.host.attach();
      fixture.main.rejectTitle = true;

      fixture.host.setWindowTitle('Document');
      await sleep(0);

      expect(fixture.main.titles.length).assertEqual(1);
      expect(fixture.main.titles[0]).assertEqual('Document');
    });
  });
}
